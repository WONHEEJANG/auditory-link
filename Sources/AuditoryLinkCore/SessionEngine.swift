import Foundation

public struct RangeRecord: Equatable {
    public let rangeId: String
    public let sessionId: String
    public let passId: String
    public let recipient: String
    public let startAbs: Int
    public let endAbs: Int
    public let durationMs: Int
    public let epoch: Int
    public let snapshotId: String

    public var frameCount: Int { endAbs - startAbs }
}

public struct MeasuredRange {
    public let record: RangeRecord
    public let windows: [WindowMetrics]
    public let snapshotId: String
}

public struct EngineStateSnapshot {
    public let sessionId: String
    public let passId: String
    public let snapshotId: String
    public let transport: TransportState
    public let capturing: Bool
    public let availableFrames: Int
    public let passOpenedAt: Date?
    public let lastAudioAt: Date?
}

/// Owns the 30 s ring buffer, playback-pass detection, session/range IDs, and range validity.
///
/// State machine (audio-only heuristic, FR-10/FR-11):
///   idle     — no playback observed in this session yet.
///   playing  — non-silent audio received; frames are appended to the current pass.
///   stopped  — >= 1 s of silence; the trailing silence is trimmed, the buffer keeps the last
///              audio and stays readable for 60 s. New audio opens a new pass (pass_id++),
///              which invalidates every earlier range_id.
public final class SessionEngine {
    public let capacityFrames: Int
    public let windowFrames: Int
    private let ring: RingBuffer
    private let lock = NSLock()
    private let clock: () -> Double

    private var capturing = false
    private var transport: TransportState = .idle
    private var sessionCounter = 0
    private var sessionId = "s0"
    private var passCounter = 0
    private var passId = "p0"
    private var passOpenedAt: Date? = nil
    private var lastAudioAt: Date? = nil
    private var lastAudioTime: Double? = nil
    private var lastFrameEnd: Double? = nil
    private var silentTailFrames = 0
    private var stoppedAt: Double? = nil
    private var epoch = 0
    private var snapshotCounter = 0
    private var snapshotId = "snap-0"
    private var rangeCounter = 0
    private var ranges: [String: RangeRecord] = [:]
    private var rangeOrder: [String] = []

    /// Fired (outside the lock) when ranges are invalidated (new pass, stop-and-clear, new session).
    public var onEpochChanged: (() -> Void)?
    /// Fired (outside the lock) when the transport state or pass changes.
    public var onSnapshotChanged: (() -> Void)?

    public init(capacityFrames: Int = ALMaxBufferFrames,
                windowFrames: Int = ALWindowFrames,
                clock: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime }) {
        self.capacityFrames = capacityFrames
        self.windowFrames = windowFrames
        self.ring = RingBuffer(capacity: capacityFrames)
        self.clock = clock
    }

    // MARK: - Snapshots

    public var currentSessionId: String {
        lock.lock(); defer { lock.unlock() }
        return sessionId
    }

    public var currentPassId: String {
        lock.lock(); defer { lock.unlock() }
        return passId
    }

    public func stateSnapshot() -> EngineStateSnapshot {
        lock.lock()
        defer { lock.unlock() }
        return EngineStateSnapshot(
            sessionId: sessionId,
            passId: passId,
            snapshotId: snapshotId,
            transport: transport,
            capturing: capturing,
            availableFrames: ring.framesInBuffer,
            passOpenedAt: passOpenedAt,
            lastAudioAt: lastAudioAt
        )
    }

    private func bumpSnapshotLocked() {
        snapshotCounter += 1
        snapshotId = "snap-\(snapshotCounter)"
    }

    // MARK: - Session lifecycle

    /// Starts a new capture session. Every previous session/range ID becomes stale.
    @discardableResult
    public func beginSession() -> String {
        lock.lock()
        sessionCounter += 1
        sessionId = "s\(sessionCounter)"
        capturing = true
        transport = .idle
        passId = "p0"
        passOpenedAt = nil
        lastAudioAt = nil
        lastAudioTime = nil
        lastFrameEnd = nil
        silentTailFrames = 0
        stoppedAt = nil
        ring.reset()
        ranges.removeAll()
        rangeOrder.removeAll()
        epoch += 1
        bumpSnapshotLocked()
        let sid = sessionId
        lock.unlock()
        onEpochChanged?()
        onSnapshotChanged?()
        return sid
    }

    /// Stop and clear (FR-07): capture halts, the buffer and all ranges are wiped, pending state is dropped.
    public func endAll() {
        lock.lock()
        capturing = false
        transport = .idle
        passId = "p0"
        passOpenedAt = nil
        lastAudioAt = nil
        lastAudioTime = nil
        lastFrameEnd = nil
        silentTailFrames = 0
        stoppedAt = nil
        ring.reset()
        ranges.removeAll()
        rangeOrder.removeAll()
        epoch += 1
        bumpSnapshotLocked()
        lock.unlock()
        onEpochChanged?()
        onSnapshotChanged?()
    }

    // MARK: - Audio ingest

    /// Appends a block of 48 kHz stereo frames. `at` is the monotonic time at the start of the block.
    public func ingest(left: [Float], right: [Float], at explicitTime: Double? = nil) {
        let n = min(left.count, right.count)
        guard n > 0 else { return }
        var changed = false
        var epochChanged = false

        lock.lock()
        guard capturing else {
            lock.unlock()
            return
        }
        let now = explicitTime ?? clock()
        let chunkEnd = now + Double(n) / Double(ALSampleRate)

        if transport == .stopped, let sAt = stoppedAt, now - sAt > ALDiscardAfterStopSeconds {
            discardBufferLocked()
            changed = true
            epochChanged = true
        }

        var peak: Float = 0
        for i in 0..<n {
            let a = abs(left[i])
            if a > peak { peak = a }
            let b = abs(right[i])
            if b > peak { peak = b }
        }
        let active = peak > ALSilenceThreshold

        if active {
            if transport == .playing, let lfe = lastFrameEnd, now - lfe > ALStopGraceSeconds {
                stopPlaybackLocked(at: lfe)
                changed = true
            }
            if transport == .playing {
                ring.append(left: left, right: right)
                silentTailFrames = 0
                lastAudioTime = chunkEnd
                lastFrameEnd = chunkEnd
                lastAudioAt = Date()
            } else {
                openPassLocked()
                epochChanged = true
                ring.append(left: left, right: right)
                silentTailFrames = 0
                lastAudioTime = chunkEnd
                lastFrameEnd = chunkEnd
                lastAudioAt = Date()
                transport = .playing
                changed = true
            }
        } else {
            switch transport {
            case .idle:
                break
            case .stopped:
                break
            case .playing:
                if let lfe = lastFrameEnd, now - lfe > ALStopGraceSeconds {
                    stopPlaybackLocked(at: lfe)
                    changed = true
                } else {
                    ring.append(left: left, right: right)
                    silentTailFrames += n
                    lastFrameEnd = chunkEnd
                    if let lat = lastAudioTime, chunkEnd - lat >= ALStopGraceSeconds {
                        stopPlaybackLocked(at: lat)
                        changed = true
                    }
                }
            }
        }
        if changed { bumpSnapshotLocked() }
        lock.unlock()

        if epochChanged { onEpochChanged?() }
        if changed { onSnapshotChanged?() }
    }

    /// Time-driven maintenance (60 s discard after stop). Call periodically or before requests.
    public func maintenance(now explicitTime: Double? = nil) {
        var changed = false
        var epochChanged = false
        lock.lock()
        if transport == .stopped, let sAt = stoppedAt {
            let now = explicitTime ?? clock()
            if now - sAt > ALDiscardAfterStopSeconds {
                discardBufferLocked()
                changed = true
                epochChanged = true
            }
        }
        lock.unlock()
        if epochChanged { onEpochChanged?() }
        if changed { onSnapshotChanged?() }
    }

    private func openPassLocked() {
        passCounter += 1
        passId = "p\(passCounter)"
        passOpenedAt = Date()
        epoch += 1
        ring.reset()
        ranges.removeAll()
        rangeOrder.removeAll()
        silentTailFrames = 0
        stoppedAt = nil
        lastAudioTime = nil
        lastFrameEnd = nil
        transport = .idle
    }

    private func stopPlaybackLocked(at time: Double) {
        ring.truncateTail(silentTailFrames)
        silentTailFrames = 0
        transport = .stopped
        stoppedAt = time
        lastFrameEnd = nil
        lastAudioTime = nil
    }

    private func discardBufferLocked() {
        ring.reset()
        transport = .idle
        passId = "p0"
        passOpenedAt = nil
        lastAudioAt = nil
        lastAudioTime = nil
        lastFrameEnd = nil
        silentTailFrames = 0
        stoppedAt = nil
        epoch += 1
        ranges.removeAll()
        rangeOrder.removeAll()
        bumpSnapshotLocked()
    }

    // MARK: - Ranges

    public func measureRange(sessionId requestedSession: String, durationMs: Int, recipient: String, now explicitTime: Double? = nil) throws -> MeasuredRange {
        var snapshot = ""

        lock.lock()
        if requestedSession != sessionId {
            let details: [String: Any] = ["current_session_id": sessionId, "reason": "session_changed"]
            lock.unlock()
            throw ALError(.staleRange, "세션이 변경되었습니다. get_session으로 새 세션을 확인하세요.", details: details)
        }
        let now = explicitTime ?? clock()
        if transport == .stopped, let sAt = stoppedAt, now - sAt > ALDiscardAfterStopSeconds {
            discardBufferLocked()
            lock.unlock()
            onEpochChanged?()
            lock.lock()
        }
        if !capturing {
            lock.unlock()
            throw ALError(.noSignal, "오디오 수집이 중지되어 있습니다. 앱 메뉴에서 수집을 재개하세요.", details: ["capture_state": "stopped", "session_id": sessionId])
        }
        let frames = durationMs * ALFramesPerMs
        if ring.framesInBuffer < frames {
            let available = ring.framesInBuffer
            let details: [String: Any] = [
                "available_ms": available / ALFramesPerMs,
                "available_windows": available / windowFrames,
                "requested_ms": durationMs,
                "transport": transport.rawValue,
                "pass_id": passId,
                "session_id": sessionId
            ]
            lock.unlock()
            throw ALError(.notEnoughAudio, "요청한 길이만큼 재생된 오디오가 없습니다. 가능한 길이는 available_ms입니다.", details: details)
        }
        guard let data = ring.readLast(frames) else {
            lock.unlock()
            throw ALError(.notEnoughAudio, "요청한 길이만큼 재생된 오디오가 없습니다.", details: ["available_ms": ring.framesInBuffer / ALFramesPerMs, "requested_ms": durationMs])
        }
        let endAbs = ring.totalFramesAppended
        let startAbs = endAbs - frames
        rangeCounter += 1
        let rid = "r\(rangeCounter)"
        let rec = RangeRecord(rangeId: rid, sessionId: sessionId, passId: passId, recipient: recipient, startAbs: startAbs, endAbs: endAbs, durationMs: durationMs, epoch: epoch, snapshotId: snapshotId)
        ranges[rid] = rec
        rangeOrder.append(rid)
        while rangeOrder.count > 512 {
            let old = rangeOrder.removeFirst()
            ranges.removeValue(forKey: old)
        }
        snapshot = snapshotId
        lock.unlock()

        let windows = Analyzer.measureWindows(left: data.left, right: data.right, windowFrames: windowFrames)
        return MeasuredRange(record: rec, windows: windows, snapshotId: snapshot)
    }

    public func validateRange(sessionId requestedSession: String, rangeId: String, recipient: String, now explicitTime: Double? = nil) throws -> RangeRecord {
        lock.lock()
        defer { lock.unlock() }
        if requestedSession != sessionId {
            throw ALError(.staleRange, "세션이 변경되었습니다. get_session으로 새 세션을 확인하세요.", details: ["current_session_id": sessionId, "reason": "session_changed"])
        }
        let now = explicitTime ?? clock()
        if transport == .stopped, let sAt = stoppedAt, now - sAt > ALDiscardAfterStopSeconds {
            discardBufferLocked()
            lock.unlock()
            onEpochChanged?()
            lock.lock()
        }
        guard let rec = ranges[rangeId] else {
            throw ALError(.staleRange, "유효하지 않거나 만료된 range_id입니다. measure_range로 새 구간을 만드세요.", details: ["reason": "unknown_or_expired", "session_id": sessionId, "pass_id": passId])
        }
        guard rec.epoch == epoch, rec.sessionId == sessionId, rec.passId == passId else {
            throw ALError(.staleRange, "재생 회차가 바뀌어 이 range_id는 더 이상 유효하지 않습니다. 새로 측정하세요.", details: ["reason": "pass_or_session_changed", "current_pass_id": passId, "current_session_id": sessionId])
        }
        guard rec.recipient == recipient else {
            throw ALError(.staleRange, "다른 수신처가 만든 range_id는 재사용할 수 없습니다. 이 수신처에서 measure_range를 다시 호출하세요.", details: ["reason": "recipient_mismatch"])
        }
        guard ring.oldestAbsoluteFrame <= rec.startAbs, rec.endAbs <= ring.totalFramesAppended else {
            throw ALError(.staleRange, "구간의 오디오가 30초 버퍼에서 밀려났거나 삭제되었습니다. 새로 측정하세요.", details: ["reason": "buffer_overwritten"])
        }
        return rec
    }

    /// Reads the last `durationMs` of a validated range (returns nil if no longer in buffer).
    public func readAudio(record: RangeRecord, durationMs: Int) -> (left: [Float], right: [Float])? {
        lock.lock()
        defer { lock.unlock() }
        let count = durationMs * ALFramesPerMs
        let start = record.endAbs - count
        guard start >= record.startAbs else { return nil }
        return ring.read(startAbsolute: start, count: count)
    }

    /// Reads the whole range.
    public func readRange(record: RangeRecord) -> (left: [Float], right: [Float])? {
        lock.lock()
        defer { lock.unlock() }
        return ring.read(startAbsolute: record.startAbs, count: record.frameCount)
    }

    /// v0.11 main-window dashboard: BS.1770-4 loudness of the most recent audio (up to `maxSeconds`).
    /// Derived measurement only — reads the ring buffer, never exports raw audio.
    public func recentLoudness(maxSeconds: Double = 10) -> MixAnalyzer.LoudnessResult {
        lock.lock()
        let count = min(ring.framesInBuffer, Int(maxSeconds * Double(ALSampleRate)))
        let copy = count > 0 ? ring.readLast(count) : nil
        lock.unlock()
        guard let data = copy else {
            return MixAnalyzer.LoudnessResult(integrated: nil, momentaryMax: nil, blockCount: 0, usedBlocks: 0)
        }
        return MixAnalyzer.computeLoudness(left: data.left, right: data.right, n: count)
    }

    /// v0.12: full MixAnalyzer analysis of the most recent audio (up to `maxSeconds`) — used by the
    /// main window for the live reference comparison / diagnostics line. Derived measurement only.
    public func recentAnalysis(maxSeconds: Double = 4.0) -> [String: Any]? {
        lock.lock()
        let count = min(ring.framesInBuffer, Int(maxSeconds * Double(ALSampleRate)))
        let copy = count > 0 ? ring.readLast(count) : nil
        lock.unlock()
        guard let data = copy, count > 0 else { return nil }
        return MixAnalyzer.analyze(left: data.left, right: data.right, sampleRate: ALSampleRate, durationMs: max(1, count / ALFramesPerMs))
    }

    /// v0.12: lightweight live meter (8-band shares + L/R correlation) of the most recent audio.
    public func recentMiniMeter(maxSeconds: Double = 1.5) -> MixAnalyzer.QuickMeterResult? {
        lock.lock()
        let count = min(ring.framesInBuffer, Int(maxSeconds * Double(ALSampleRate)))
        let copy = count > 0 ? ring.readLast(count) : nil
        lock.unlock()
        guard let data = copy, count > 0 else { return nil }
        return MixAnalyzer.quickMeter(left: data.left, right: data.right)
    }

    /// Level-meter data: up to `maxCount` 250 ms windows of the most recent audio in the buffer.
    public func meterWindows(maxCount: Int = ALMaxMeasureWindows) -> [WindowMetrics] {
        lock.lock()
        let wf = windowFrames
        let count = min(maxCount, ring.framesInBuffer / wf)
        if count == 0 {
            lock.unlock()
            return []
        }
        let copy = ring.readLast(count * wf)
        lock.unlock()
        guard let data = copy else { return [] }
        return Analyzer.measureWindows(left: data.left, right: data.right, windowFrames: wf)
    }
}
