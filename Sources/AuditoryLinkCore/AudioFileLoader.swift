import Foundation
import AVFoundation

/// v0.12: errors from loading a local reference audio file for analysis.
/// Every case maps to a stable machine-readable `code` (used as error.details.reason).
public enum AudioReferenceError: Error, CustomStringConvertible {
    case notFound(String)
    case unsupportedFormat(String)
    case tooLarge(Int)
    case invalidRange(String)
    case decodeFailed(String)
    case empty(String)

    public var code: String {
        switch self {
        case .notFound: return "reference_not_found"
        case .unsupportedFormat: return "reference_unsupported_format"
        case .tooLarge: return "reference_too_large"
        case .invalidRange: return "reference_invalid_range"
        case .decodeFailed: return "reference_decode_failed"
        case .empty: return "reference_empty"
        }
    }

    public var description: String { return message }

    public var message: String {
        switch self {
        case .notFound(let p): return "레퍼런스 파일을 찾을 수 없습니다: \(p)"
        case .unsupportedFormat(let ext): return "지원하지 않는 레퍼런스 오디오 형식입니다(\(ext)). WAV·AIFF·MP3·M4A·AAC·CAF·FLAC을 지원합니다."
        case .tooLarge(let bytes): return "레퍼런스 파일이 너무 큽니다(\(bytes) B, 최대 \(AudioFileLoader.maxFileBytes) B)."
        case .invalidRange(let m): return "레퍼런스 구간이 올바르지 않습니다: \(m)"
        case .decodeFailed(let m): return "레퍼런스 파일을 디코드하지 못했습니다: \(m)"
        case .empty(let m): return "레퍼런스 구간에 분석할 오디오가 없습니다: \(m)"
        }
    }
}

/// v0.12: the default reference selection kept by the app (main window drag & drop / picker)
/// and persisted to `reference.json` (0600) in the app home directory.
public struct ReferenceSelection: Codable, Equatable {
    public var path: String
    public var startSec: Double?
    public var endSec: Double?

    public init(path: String, startSec: Double? = nil, endSec: Double? = nil) {
        self.path = path
        self.startSec = startSec
        self.endSec = endSec
    }
}

/// v0.12: reads a local reference audio file (WAV/AIFF/MP3/M4A/AAC/CAF/FLAC) with AVFoundation and
/// returns 48 kHz stereo float samples for the selected segment (max 30 s), ready for `MixAnalyzer`.
///
/// Only derived measurements leave this loader — no raw audio is returned from the HTTP/MCP layer.
public enum AudioFileLoader {

    public static let supportedExtensions: Set<String> = ["wav", "wave", "aif", "aiff", "aifc", "mp3", "m4a", "aac", "caf", "flac"]
    public static let maxReferenceSeconds: Double = 30.0
    public static let maxFileBytes: Int = 500 * 1024 * 1024

    public struct LoadedReference {
        public let left: [Float]
        public let right: [Float]
        public let sampleRate: Int
        public let sourceSampleRate: Double
        public let sourceChannels: Int
        public let fileDurationSec: Double
        public let startSec: Double
        public let endSec: Double
        public let frameCount: Int
        public let resampled: Bool
        public let fileSizeBytes: Int
        public let truncatedToMaxSeconds: Bool

        public var durationMs: Int {
            return frameCount > 0 ? max(1, Int((Double(frameCount) / Double(ALSampleRate) * 1000.0).rounded())) : 0
        }
    }

    /// Expands `~`, resolves relative paths against the current directory and checks that the target
    /// is an existing regular audio file with a supported extension and a sane size.
    public static func validatePath(_ raw: String) throws -> URL {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw AudioReferenceError.notFound(raw) }
        let expanded = (trimmed as NSString).expandingTildeInPath
        let url = URL(fileURLWithPath: expanded).standardizedFileURL
        let ext = url.pathExtension.lowercased()
        guard supportedExtensions.contains(ext) else { throw AudioReferenceError.unsupportedFormat(ext.isEmpty ? "(none)" : ext) }
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue else {
            throw AudioReferenceError.notFound(trimmed)
        }
        let attrs = (try? fm.attributesOfItem(atPath: url.path)) ?? [:]
        if let size = attrs[.size] as? NSNumber, size.intValue > maxFileBytes {
            throw AudioReferenceError.tooLarge(size.intValue)
        }
        return url
    }

    /// Loads the segment [startSec, endSec) (default: from startSec up to +30 s or EOF) of a local audio
    /// file as 48 kHz stereo float samples.
    public static func load(path: String, startSec: Double? = nil, endSec: Double? = nil, maxSeconds: Double = maxReferenceSeconds) throws -> LoadedReference {
        let url = try validatePath(path)
        let start = startSec ?? 0.0
        guard start.isFinite, start >= 0 else {
            throw AudioReferenceError.invalidRange("reference_start_sec는 0 이상이어야 합니다.")
        }
        if let e = endSec, (!e.isFinite || e <= start) {
            throw AudioReferenceError.invalidRange("reference_end_sec는 reference_start_sec보다 커야 합니다.")
        }
        let limit = max(0.5, min(maxSeconds, maxReferenceSeconds))
        let fileSize = ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.intValue ?? 0

        let file: AVAudioFile
        do {
            file = try AVAudioFile(forReading: url)
        } catch {
            throw AudioReferenceError.decodeFailed(error.localizedDescription)
        }
        let proc = file.processingFormat
        let sourceSR = proc.sampleRate
        let sourceChannels = Int(proc.channelCount)
        guard sourceSR > 0, sourceChannels >= 1 else {
            throw AudioReferenceError.decodeFailed("processing format is invalid (sr \(sourceSR), ch \(sourceChannels))")
        }
        let fileFrames = file.length
        let fileDuration = fileFrames > 0 ? Double(fileFrames) / sourceSR : 0.0
        if fileDuration > 0, start >= fileDuration {
            throw AudioReferenceError.invalidRange(String(format: "reference_start_sec %.2f s가 파일 길이 %.2f s 이상입니다.", start, fileDuration))
        }
        let startFrame = AVAudioFramePosition((start * sourceSR).rounded())
        let maxFrames = Int(limit * sourceSR)
        // An explicit end beyond EOF is treated as EOF (the read loop stops at frameLength == 0).
        let endCapFrames: Int? = endSec.map { Int(($0 * sourceSR).rounded(.down)) }
        let truncated: Bool = {
            let cappedByRange = endCapFrames.map { Int(startFrame) + maxFrames < $0 } ?? true
            let fileHasMore = fileFrames <= 0 || fileFrames > startFrame + AVAudioFramePosition(maxFrames)
            return cappedByRange && fileHasMore
        }()

        var accL: [Float] = []
        var accR: [Float] = []
        accL.reserveCapacity(min(maxFrames, 48000 * 10))
        accR.reserveCapacity(min(maxFrames, 48000 * 10))

        file.framePosition = startFrame
        let chunk: AVAudioFrameCount = 16384
        var framesRead = 0
        while framesRead < maxFrames {
            var want = min(Int(chunk), maxFrames - framesRead)
            if let cap = endCapFrames {
                let remainToEnd = cap - (Int(startFrame) + framesRead)
                if remainToEnd <= 0 { break }
                want = min(want, remainToEnd)
            }
            guard let buf = AVAudioPCMBuffer(pcmFormat: proc, frameCapacity: AVAudioFrameCount(want)) else {
                throw AudioReferenceError.decodeFailed("could not allocate PCM buffer")
            }
            do {
                try file.read(into: buf, frameCount: AVAudioFrameCount(want))
            } catch {
                if framesRead == 0 {
                    throw AudioReferenceError.decodeFailed(error.localizedDescription)
                }
                break
            }
            let n = Int(buf.frameLength)
            if n == 0 { break }
            guard let channelData = buf.floatChannelData else {
                throw AudioReferenceError.decodeFailed("PCM buffer has no float channel data")
            }
            let leftPtr = channelData[0]
            if sourceChannels >= 2 {
                let rightPtr = channelData[1]
                accL.append(contentsOf: UnsafeBufferPointer(start: leftPtr, count: n))
                accR.append(contentsOf: UnsafeBufferPointer(start: rightPtr, count: n))
            } else {
                // Mono reference file: duplicate the single channel so the stereo analysis has L = R.
                let mono = Array(UnsafeBufferPointer(start: leftPtr, count: n))
                accL.append(contentsOf: mono)
                accR.append(contentsOf: mono)
            }
            framesRead += n
            if framesRead >= maxFrames { break }
        }
        guard framesRead > 0 else {
            throw AudioReferenceError.empty(String(format: "선택 구간(%.2f s~)에 오디오 프레임이 없습니다.", start))
        }

        var outL = accL
        var outR = accR
        let resampled = abs(sourceSR - Double(ALSampleRate)) > 0.5
        if resampled {
            (outL, outR) = try resampleTo48kStereo(left: outL, right: outR, sourceRate: sourceSR)
        }
        let maxOutFrames = Int(maxSeconds * Double(ALSampleRate))
        if outL.count > maxOutFrames {
            outL = Array(outL.prefix(maxOutFrames))
            outR = Array(outR.prefix(maxOutFrames))
        }
        let actualEnd = start + Double(framesRead) / sourceSR

        return LoadedReference(
            left: outL,
            right: outR,
            sampleRate: ALSampleRate,
            sourceSampleRate: sourceSR,
            sourceChannels: sourceChannels,
            fileDurationSec: fileDuration > 0 ? fileDuration : actualEnd,
            startSec: start,
            endSec: min(actualEnd, fileDuration > 0 ? fileDuration : actualEnd),
            frameCount: min(outL.count, outR.count),
            resampled: resampled,
            fileSizeBytes: fileSize,
            truncatedToMaxSeconds: truncated
        )
    }

    /// Resamples stereo float buffers to 48 kHz with AVAudioConverter (band-limited sample rate conversion).
    private static func resampleTo48kStereo(left: [Float], right: [Float], sourceRate: Double) throws -> ([Float], [Float]) {
        let n = min(left.count, right.count)
        guard n > 0 else { return ([], []) }
        guard let srcFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sourceRate, channels: 2, interleaved: false),
              let dstFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(ALSampleRate), channels: 2, interleaved: false),
              let converter = AVAudioConverter(from: srcFormat, to: dstFormat) else {
            throw AudioReferenceError.decodeFailed("could not create AVAudioConverter (\(sourceRate) Hz → \(ALSampleRate) Hz)")
        }
        guard let inBuf = AVAudioPCMBuffer(pcmFormat: srcFormat, frameCapacity: AVAudioFrameCount(n)),
              let inCh = inBuf.floatChannelData else {
            throw AudioReferenceError.decodeFailed("could not allocate input buffer")
        }
        inBuf.frameLength = AVAudioFrameCount(n)
        left.withUnsafeBufferPointer { ptr in
            if let base = ptr.baseAddress { inCh[0].update(from: base, count: n) }
        }
        right.withUnsafeBufferPointer { ptr in
            if let base = ptr.baseAddress { inCh[1].update(from: base, count: n) }
        }

        let ratio = Double(ALSampleRate) / sourceRate
        let outCapacity = AVAudioFrameCount(Double(n) * ratio) + 8192
        guard let outBuf = AVAudioPCMBuffer(pcmFormat: dstFormat, frameCapacity: outCapacity) else {
            throw AudioReferenceError.decodeFailed("could not allocate output buffer")
        }
        var outL: [Float] = []
        var outR: [Float] = []
        outL.reserveCapacity(Int(Double(n) * ratio) + 64)
        outR.reserveCapacity(Int(Double(n) * ratio) + 64)
        var fed = false
        var iterations = 0
        while iterations < 1024 {
            iterations += 1
            outBuf.frameLength = 0
            var convError: NSError?
            let status = converter.convert(to: outBuf, error: &convError) { _, inputStatus in
                if fed {
                    inputStatus.pointee = .endOfStream
                    return nil
                }
                fed = true
                inputStatus.pointee = .haveData
                return inBuf
            }
            if let e = convError {
                throw AudioReferenceError.decodeFailed("resample failed: \(e.localizedDescription)")
            }
            if status == .error {
                throw AudioReferenceError.decodeFailed("resample failed (AVAudioConverterStatus.error)")
            }
            let produced = Int(outBuf.frameLength)
            if produced > 0, let outCh = outBuf.floatChannelData {
                outL.append(contentsOf: UnsafeBufferPointer(start: outCh[0], count: produced))
                outR.append(contentsOf: UnsafeBufferPointer(start: outCh[1], count: produced))
            }
            if status == .endOfStream { break }
        }
        return (outL, outR)
    }
}
