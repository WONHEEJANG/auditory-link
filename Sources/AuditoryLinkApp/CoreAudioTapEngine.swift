import Foundation
import CoreAudio
import AudioToolbox
import AppKit
import AuditoryLinkCore

/// Core Audio process-tap capture engine (macOS 14.2+): global system output (excluding this app)
/// by default, or a single audio process. Never falls back to the microphone (PRD FR-08).
final class CoreAudioTapEngine {
    enum Target: Equatable {
        case systemOutput(excludeSelf: Bool)
        case process(pid: Int32)
    }

    struct FormatInfo {
        let sourceSampleRate: Double
        let channels: Int
        let resampled: Bool
    }

    enum State {
        case starting
        case running(FormatInfo)
        case permissionRequired(String)
        case failed(String)
        case stopped
    }

    struct ProcessChoice: Identifiable, Equatable {
        let pid: Int32
        let name: String
        let bundleID: String
        var id: Int32 { pid }
    }

    var onState: ((State) -> Void)?
    var onFrames: (([Float], [Float]) -> Void)?

    private var tapID: AudioObjectID = kAudioObjectUnknown
    private var aggregateID: AudioObjectID = kAudioObjectUnknown
    private var ioProcID: AudioDeviceIOProcID? = nil
    private let ioQueue = DispatchQueue(label: "com.wonheejang.auditorylink.io", qos: .userInitiated)
    private let stateLock = NSLock()
    private var running = false
    private var format = AudioStreamBasicDescription()
    private var sourceRate: Double = Double(ALSampleRate)
    private var lastCallbackTime: CFAbsoluteTime = 0
    private var watchdog: DispatchSourceTimer?
    private var resamplePosition: Double = 0
    private var prevL: Float = 0
    private var prevR: Float = 0
    private var hasPrev = false

    // MARK: - Public control

    func start(target: Target) {
        emit(.starting)
        if #available(macOS 14.2, *) {
            startAsync(target: target)
        } else {
            emit(.failed("Core Audio process tap API는 macOS 14.2 이상에서만 동작합니다."))
        }
    }

    @available(macOS 14.2, *)
    private func startAsync(target: Target) {
        ioQueue.async { [weak self] in
            self?.startLocked(target: target)
        }
    }

    func stop() {
        if #available(macOS 14.2, *) {
            stopAsync()
        } else {
            emit(.stopped)
        }
    }

    @available(macOS 14.2, *)
    private func stopAsync() {
        ioQueue.async { [weak self] in
            guard let self = self else { return }
            self.teardownLocked()
            self.emit(.stopped)
        }
    }

    private func emit(_ state: State) {
        DispatchQueue.main.async { [weak self] in
            self?.onState?(state)
        }
    }

    // MARK: - Start / teardown (ioQueue)

    @available(macOS 14.2, *)
    private func startLocked(target: Target) {
        teardownLocked()

        let description: CATapDescription
        switch target {
        case .process(let pid):
            guard let obj = processObject(forPID: pid), obj != kAudioObjectUnknown else {
                emit(.failed("선택한 프로세스(PID \(pid))의 Core Audio 객체를 찾지 못했습니다."))
                return
            }
            description = CATapDescription(stereoMixdownOfProcesses: [obj])
        case .systemOutput(let excludeSelf):
            var exclude: [AudioObjectID] = []
            if excludeSelf, let own = processObject(forPID: getpid()), own != kAudioObjectUnknown {
                exclude = [own]
            }
            description = CATapDescription(stereoGlobalTapButExcludeProcesses: exclude)
        }
        description.name = "Auditory Link"
        description.isPrivate = true
        description.muteBehavior = .unmuted

        var newTapID = AudioObjectID(kAudioObjectUnknown)
        let tapStatus = AudioHardwareCreateProcessTap(description, &newTapID)
        guard tapStatus == noErr, newTapID != kAudioObjectUnknown else {
            if tapStatus == -4 {
                emit(.failed("이 macOS에서는 Core Audio 탭을 사용할 수 없습니다 (OSStatus -4). macOS 14.2 이상이 필요합니다."))
            } else {
                emit(.permissionRequired("시스템 오디오 접근이 거부되었거나 만들 수 없습니다 (OSStatus \(tapStatus)). 시스템 설정 › 개인정보 보호 및 보안 › 화면 및 시스템 오디오 녹음에서 Auditory Link를 허용하세요."))
            }
            return
        }
        tapID = newTapID

        // Tap stream format.
        var asbd = AudioStreamBasicDescription()
        var fmtAddr = AudioObjectPropertyAddress(mSelector: kAudioTapPropertyFormat, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var fmtSize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        let fmtStatus = AudioObjectGetPropertyData(tapID, &fmtAddr, 0, nil, &fmtSize, &asbd)
        if fmtStatus != noErr || asbd.mSampleRate <= 0 {
            teardownLocked()
            emit(.failed("탭 스트림 형식을 읽지 못했습니다 (OSStatus \(fmtStatus))."))
            return
        }
        format = asbd

        // Private aggregate device clocked by the default output device, with the tap attached.
        var aggDict: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Auditory Link Tap",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: false,
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapUIDKey: description.uuid.uuidString,
                kAudioSubTapDriftCompensationKey: true
            ]]
        ]
        if let outputUID = defaultOutputUID() {
            aggDict[kAudioAggregateDeviceMainSubDeviceKey] = outputUID
            aggDict[kAudioAggregateDeviceSubDeviceListKey] = [[kAudioSubDeviceUIDKey: outputUID]]
        }
        var newAggregate = AudioObjectID(kAudioObjectUnknown)
        let aggStatus = AudioHardwareCreateAggregateDevice(aggDict as CFDictionary, &newAggregate)
        guard aggStatus == noErr, newAggregate != kAudioObjectUnknown else {
            teardownLocked()
            emit(.failed("집계 오디오 장치를 만들지 못했습니다 (OSStatus \(aggStatus))."))
            return
        }
        aggregateID = newAggregate

        // The aggregate's nominal rate is what the IO actually runs at (tap format can be stale with Bluetooth).
        var effectiveRate = asbd.mSampleRate
        var rateAddr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyNominalSampleRate, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var nominalRate: Float64 = 0
        var rateSize = UInt32(MemoryLayout<Float64>.size)
        if AudioObjectGetPropertyData(aggregateID, &rateAddr, 0, nil, &rateSize, &nominalRate) == noErr, nominalRate > 0 {
            effectiveRate = nominalRate
        }
        sourceRate = effectiveRate
        resamplePosition = 0
        hasPrev = false

        // NOTE: AudioDeviceCreateIOProcIDWithBlock can block while the TCC prompt is on screen.
        var proc: AudioDeviceIOProcID? = nil
        let ioStatus = AudioDeviceCreateIOProcIDWithBlock(&proc, aggregateID, ioQueue) { [weak self] _, inputData, _, _, _ in
            self?.handleAudio(inputData)
        }
        guard ioStatus == noErr, let procID = proc else {
            teardownLocked()
            emit(.failed("IO 프로시저를 만들지 못했습니다 (OSStatus \(ioStatus))."))
            return
        }
        ioProcID = procID

        let startStatus = AudioDeviceStart(aggregateID, procID)
        guard startStatus == noErr else {
            teardownLocked()
            emit(.failed("오디오 장치를 시작하지 못했습니다 (OSStatus \(startStatus))."))
            return
        }

        stateLock.lock()
        running = true
        stateLock.unlock()
        lastCallbackTime = CFAbsoluteTimeGetCurrent()

        let resampled = abs(effectiveRate - Double(ALSampleRate)) > 0.5
        emit(.running(FormatInfo(sourceSampleRate: effectiveRate, channels: Int(asbd.mChannelsPerFrame), resampled: resampled)))
        startWatchdogLocked()
    }

    @available(macOS 14.2, *)
    private func teardownLocked() {
        watchdog?.cancel()
        watchdog = nil
        stateLock.lock()
        running = false
        stateLock.unlock()

        if aggregateID != kAudioObjectUnknown {
            if let proc = ioProcID {
                AudioDeviceStop(aggregateID, proc)
                AudioDeviceDestroyIOProcID(aggregateID, proc)
            }
            AudioHardwareDestroyAggregateDevice(aggregateID)
        }
        ioProcID = nil
        aggregateID = kAudioObjectUnknown
        if tapID != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = kAudioObjectUnknown
        }
        resamplePosition = 0
        hasPrev = false
    }

    private func startWatchdogLocked() {
        watchdog?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: ioQueue)
        timer.schedule(deadline: .now() + 1.5, repeating: 1.5)
        timer.setEventHandler { [weak self] in
            guard let self = self else { return }
            self.stateLock.lock()
            let isRunning = self.running
            self.stateLock.unlock()
            guard isRunning else { return }
            let elapsed = CFAbsoluteTimeGetCurrent() - self.lastCallbackTime
            if elapsed > 3.0 {
                self.emit(.permissionRequired("오디오 콜백이 오지 않습니다. 시스템 설정 › 개인정보 보호 및 보안 › 화면 및 시스템 오디오 녹음에서 Auditory Link를 허용한 뒤 '권한 확인'을 누르세요."))
            }
        }
        watchdog = timer
        timer.resume()
    }

    // MARK: - Audio callback (real-time IO thread)

    private func handleAudio(_ inputData: UnsafePointer<AudioBufferList>) {
        let abl = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inputData))
        guard (format.mFormatFlags & kAudioFormatFlagIsFloat) != 0 else { return }
        var left: [Float] = []
        var right: [Float] = []
        let buffers = Int(abl.count)
        if buffers >= 2 && abl[0].mNumberChannels == 1 {
            guard let lp = abl[0].mData?.assumingMemoryBound(to: Float.self),
                  let rp = abl[1].mData?.assumingMemoryBound(to: Float.self) else { return }
            let ln = Int(abl[0].mDataByteSize) / MemoryLayout<Float>.size
            let rn = Int(abl[1].mDataByteSize) / MemoryLayout<Float>.size
            let n = min(ln, rn)
            guard n > 0 else { return }
            left = Array(UnsafeBufferPointer(start: lp, count: n))
            right = Array(UnsafeBufferPointer(start: rp, count: n))
        } else if buffers >= 1 {
            guard let ptr = abl[0].mData?.assumingMemoryBound(to: Float.self) else { return }
            let total = Int(abl[0].mDataByteSize) / MemoryLayout<Float>.size
            let ch = max(1, Int(abl[0].mNumberChannels))
            let frames = total / ch
            guard frames > 0 else { return }
            left = [Float](repeating: 0, count: frames)
            right = [Float](repeating: 0, count: frames)
            if ch >= 2 {
                for i in 0..<frames {
                    left[i] = ptr[i * ch]
                    right[i] = ptr[i * ch + 1]
                }
            } else {
                for i in 0..<frames {
                    left[i] = ptr[i]
                    right[i] = ptr[i]
                }
            }
        } else {
            return
        }
        lastCallbackTime = CFAbsoluteTimeGetCurrent()
        if abs(sourceRate - Double(ALSampleRate)) > 0.5 {
            let out = resample(left: left, right: right)
            onFrames?(out.0, out.1)
        } else {
            onFrames?(left, right)
        }
    }

    /// Streaming linear resampler to 48 kHz (only used when the output device runs at another rate; flagged as resampled).
    private func resample(left: [Float], right: [Float]) -> ([Float], [Float]) {
        let n = left.count
        guard n > 0 else { return ([], []) }
        let ratio = sourceRate / Double(ALSampleRate)
        if resamplePosition < 0 { resamplePosition = 0 }
        var outL: [Float] = []
        var outR: [Float] = []
        outL.reserveCapacity(Int(Double(n) / ratio) + 2)
        outR.reserveCapacity(Int(Double(n) / ratio) + 2)
        var pos = resamplePosition
        while pos < Double(n) {
            let i0 = Int(pos)
            let frac = Float(pos - Double(i0))
            let aL: Float
            let aR: Float
            if i0 == 0 {
                if hasPrev { aL = prevL; aR = prevR } else { aL = left[0]; aR = right[0] }
            } else {
                aL = left[i0 - 1]
                aR = right[i0 - 1]
            }
            let bL: Float = i0 < n ? left[i0] : aL
            let bR: Float = i0 < n ? right[i0] : aR
            outL.append(aL + (bL - aL) * frac)
            outR.append(aR + (bR - aR) * frac)
            pos += ratio
        }
        resamplePosition = pos - Double(n)
        prevL = left[n - 1]
        prevR = right[n - 1]
        hasPrev = true
        return (outL, outR)
    }

    // MARK: - Core Audio property helpers

    private func defaultOutputDeviceID() -> AudioObjectID {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var deviceID = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &deviceID)
        return status == noErr ? deviceID : kAudioObjectUnknown
    }

    private func defaultOutputUID() -> String? {
        let deviceID = defaultOutputDeviceID()
        guard deviceID != kAudioObjectUnknown else { return nil }
        var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceUID, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var uid: CFString = "" as CFString
        var size = UInt32(MemoryLayout<CFString>.size)
        let status = withUnsafeMutablePointer(to: &uid) { ptr -> OSStatus in
            AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, ptr)
        }
        guard status == noErr else { return nil }
        let value = uid as String
        return value.isEmpty ? nil : value
    }

    func processObject(forPID pid: Int32) -> AudioObjectID? {
        var pidValue = pid
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var objectID = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, UInt32(MemoryLayout<Int32>.size), &pidValue, &size, &objectID)
        guard status == noErr, objectID != kAudioObjectUnknown else { return nil }
        return objectID
    }

    /// Running GUI applications that have a Core Audio process object (candidate sources for per-process tap).
    static func listAudioProcesses(excludingSelf: Bool) -> [ProcessChoice] {
        let helper = CoreAudioTapEngine()
        var choices: [ProcessChoice] = []
        for app in NSWorkspace.shared.runningApplications {
            let pid = app.processIdentifier
            if pid <= 0 { continue }
            if excludingSelf && pid == getpid() { continue }
            if app.activationPolicy != .regular { continue }
            guard let object = helper.processObject(forPID: pid), object != kAudioObjectUnknown else { continue }
            let name = app.localizedName ?? app.bundleIdentifier ?? "PID \(pid)"
            choices.append(ProcessChoice(pid: pid, name: name, bundleID: app.bundleIdentifier ?? ""))
        }
        return choices.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}
