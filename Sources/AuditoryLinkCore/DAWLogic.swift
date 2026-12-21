import Foundation
import CoreFoundation
#if canImport(AppKit)
import AppKit
#endif

// MARK: - Logic Pro process / open project detection

public struct LogicProcessInfo: Equatable {
    public var running: Bool
    public var processIdentifiers: [Int32]
    public var openProjectPaths: [String]

    public init(running: Bool = false, processIdentifiers: [Int32] = [], openProjectPaths: [String] = []) {
        self.running = running
        self.processIdentifiers = processIdentifiers
        self.openProjectPaths = openProjectPaths
    }
}

public protocol LogicProcessDetecting {
    func detect() -> LogicProcessInfo
}

/// Detects a running Logic Pro via NSWorkspace (macOS) and looks for an open `.logicx`
/// project among the process's open files with `/usr/sbin/lsof`.
public final class DefaultLogicProcessDetector: LogicProcessDetecting {
    public init() {}

    public func detect() -> LogicProcessInfo {
        var info = LogicProcessInfo()
        #if canImport(AppKit)
        let bundleIDs: Set<String> = ["com.apple.logic10", "com.apple.logicpro"]
        let apps = NSWorkspace.shared.runningApplications.filter { app in
            guard let bid = app.bundleIdentifier?.lowercased() else { return false }
            return bundleIDs.contains(bid)
        }
        var pids: [Int32] = []
        for app in apps {
            pids.append(app.processIdentifier)
            // Also include helper processes that hold the project file open (e.g. Logic Pro X Helpers)
        }
        if !pids.isEmpty {
            info.running = true
            info.processIdentifiers = pids
            var paths: [String] = []
            for pid in pids {
                for p in DefaultLogicProcessDetector.openLogicProjects(pid: pid) where !paths.contains(p) {
                    paths.append(p)
                }
            }
            info.openProjectPaths = paths
        }
        #endif
        return info
    }

    static func openLogicProjects(pid: Int32) -> [String] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        process.arguments = ["-p", String(pid), "-Fn"]
        let outPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return []
        }
        let data = outPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let text = String(data: data, encoding: .utf8) ?? ""
        var roots: [String] = []
        for line in text.components(separatedBy: "\n") where line.hasPrefix("n") {
            let path = String(line.dropFirst())
            guard let range = path.range(of: ".logicx") else { continue }
            let root = String(path[..<range.upperBound])
            if !root.isEmpty && !roots.contains(root) {
                roots.append(root)
            }
        }
        return roots
    }
}

// MARK: - v0.5: Standard MIDI File (SMF) summary parser + .logicx media scanner

public enum SMFFileParser {
    private struct ByteReader {
        let bytes: [UInt8]
        var index: Int = 0

        var remaining: Int { return bytes.count - index }

        mutating func u8() -> Int? {
            guard index < bytes.count else { return nil }
            let v = Int(bytes[index])
            index += 1
            return v
        }

        mutating func u16() -> Int? {
            guard index + 1 < bytes.count else { return nil }
            let v = (Int(bytes[index]) << 8) | Int(bytes[index + 1])
            index += 2
            return v
        }

        mutating func u32() -> Int? {
            guard index + 3 < bytes.count else { return nil }
            let v = (Int(bytes[index]) << 24) | (Int(bytes[index + 1]) << 16) | (Int(bytes[index + 2]) << 8) | Int(bytes[index + 3])
            index += 4
            return v
        }

        mutating func advance(_ n: Int) -> Bool {
            guard n >= 0, index + n <= bytes.count else { return false }
            index += n
            return true
        }

        mutating func take(_ n: Int) -> [UInt8]? {
            guard n >= 0, index + n <= bytes.count else { return nil }
            let out = Array(bytes[index..<(index + n)])
            index += n
            return out
        }

        mutating func varLen() -> Int? {
            var value = 0
            var count = 0
            while true {
                guard let b = u8() else { return nil }
                value = (value << 7) | (b & 0x7F)
                count += 1
                if (b & 0x80) == 0 { return value }
                if count >= 5 { return nil }
            }
        }
    }

    private struct RawNote {
        var startTick: Int
        var endTick: Int
        var pitch: Int
        var channel: Int
    }

    private struct RawTempo {
        var tick: Int
        var microsecondsPerQuarter: Int
    }

    private struct RawTimeSig {
        var tick: Int
        var numerator: Int
        var denominator: Int
    }

    /// Parses a Standard MIDI File (format 0/1/2) into a compact summary. Returns nil when the
    /// file is not a structurally valid SMF (bad header, truncated data, missing MTrk chunks).
    public static func summarize(data: Data, path: String) -> DAWBundledMidi? {
        var r = ByteReader(bytes: [UInt8](data))
        guard r.remaining >= 14 else { return nil }
        guard let header = r.take(4), header == Array("MThd".utf8) else { return nil }
        // Header chunk: 4-byte length followed by the chunk payload (6 fixed bytes + any extension).
        guard let headerLen = r.u32(), headerLen >= 6, r.advance(headerLen) else { return nil }
        // Fixed header bytes (format, ntrks, division) sit at data offsets 8..13.
        guard data.count >= 14 else { return nil }
        let b = [UInt8](data)
        let format = (Int(b[8]) << 8) | Int(b[9])
        let declaredTracks = (Int(b[10]) << 8) | Int(b[11])
        let division = (Int(b[12]) << 8) | Int(b[13])
        var ppq: Int? = nil
        var smpteText: String? = nil
        var ticksPerSecond: Double? = nil
        if (division & 0x8000) != 0 {
            let fpsByte = (division >> 8) & 0xFF
            let fps = Double(256 - fpsByte) // two's complement negative frames/sec (e.g. 0xE8 = -24)
            let ticksPerFrame = division & 0xFF
            if fps > 0, ticksPerFrame > 0 {
                smpteText = String(format: "%.0f fps * %d ticks/frame", fps, ticksPerFrame)
                ticksPerSecond = fps * Double(ticksPerFrame)
            } else {
                return nil
            }
        } else {
            guard division > 0 else { return nil }
            ppq = division
        }

        var notes: [RawNote] = []
        var tempos: [RawTempo] = []
        var timeSigs: [RawTimeSig] = []
        struct TrackAcc {
            var index: Int
            var name: String?
            var eventCount: Int = 0
            var noteCount: Int = 0
            var minPitch: Int?
            var maxPitch: Int?
            var channels: [Int] = []
            var firstNoteTick: Int?
            var lastNoteEndTick: Int?
        }
        var trackAccs: [TrackAcc] = []
        var trackIsValid = true

        var trackIndex = 0
        while r.remaining > 0 {
            guard let chunkId = r.take(4) else { break }
            guard let chunkLen = r.u32() else { return nil }
            guard let chunkData = r.take(chunkLen) else { return nil }
            if chunkId != Array("MTrk".utf8) { continue } // skip unknown chunks
            trackIndex += 1
            var acc = TrackAcc(index: trackIndex)
            var tr = ByteReader(bytes: chunkData)
            var runningStatus: Int? = nil
            var absTick = 0
            var pending: [String: [(tick: Int, channel: Int, pitch: Int)]] = [:]
            var reachedEnd = false
            while tr.remaining > 0 {
                guard let delta = tr.varLen() else { trackIsValid = false; break }
                absTick += delta
                guard let first = tr.u8() else { trackIsValid = false; break }
                var status = first
                if status < 0x80 {
                    guard let rs = runningStatus else { trackIsValid = false; break }
                    status = rs
                    tr.index -= 1 // the byte we read is the first data byte
                }
                if status < 0xF0 {
                    runningStatus = status
                    let hi = status & 0xF0
                    let channel = (status & 0x0F) + 1
                    acc.eventCount += 1
                    if hi == 0xC0 || hi == 0xD0 {
                        guard tr.advance(1) else { trackIsValid = false; break }
                    } else {
                        guard let d1 = tr.u8(), let d2 = tr.u8() else { trackIsValid = false; break }
                        if hi == 0x90 && d2 > 0 {
                            pending["\(channel)-\(d1)", default: []].append((tick: absTick, channel: channel, pitch: d1))
                        } else if hi == 0x80 || (hi == 0x90 && d2 == 0) {
                            let key = "\(channel)-\(d1)"
                            if var stack = pending[key], !stack.isEmpty {
                                let on = stack.removeFirst()
                                pending[key] = stack
                                notes.append(RawNote(startTick: on.tick, endTick: max(on.tick, absTick), pitch: d1, channel: on.channel))
                                acc.noteCount += 1
                                acc.minPitch = min(acc.minPitch ?? d1, d1)
                                acc.maxPitch = max(acc.maxPitch ?? d1, d1)
                                if !acc.channels.contains(channel) { acc.channels.append(channel) }
                                acc.firstNoteTick = min(acc.firstNoteTick ?? on.tick, on.tick)
                                acc.lastNoteEndTick = max(acc.lastNoteEndTick ?? absTick, absTick)
                            }
                        }
                    }
                } else if status == 0xF0 || status == 0xF7 {
                    acc.eventCount += 1
                    guard let len = tr.varLen(), tr.advance(len) else { trackIsValid = false; break }
                } else if status == 0xFF {
                    guard let metaType = tr.u8() else { trackIsValid = false; break }
                    guard let len = tr.varLen(), let payload = tr.take(len) else { trackIsValid = false; break }
                    acc.eventCount += 1
                    if metaType == 0x2F {
                        reachedEnd = true
                        break
                    } else if metaType == 0x51, payload.count >= 3 {
                        let us = (Int(payload[0]) << 16) | (Int(payload[1]) << 8) | Int(payload[2])
                        if us > 0 { tempos.append(RawTempo(tick: absTick, microsecondsPerQuarter: us)) }
                    } else if metaType == 0x58, payload.count >= 2 {
                        let num = Int(payload[0])
                        let den = 1 << min(6, Int(payload[1]))
                        if num > 0 { timeSigs.append(RawTimeSig(tick: absTick, numerator: num, denominator: den)) }
                    } else if metaType == 0x03 {
                        let text = String(bytes: payload, encoding: .utf8) ?? String(bytes: payload, encoding: .isoLatin1) ?? ""
                        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty { acc.name = trimmed }
                    }
                } else {
                    // Unknown system message: cannot reliably continue this track.
                    trackIsValid = false
                    break
                }
            }
            _ = reachedEnd
            // Close notes still sounding at end of track.
            for (_, stack) in pending {
                for on in stack {
                    notes.append(RawNote(startTick: on.tick, endTick: max(on.tick, absTick), pitch: on.pitch, channel: on.channel))
                    acc.noteCount += 1
                    acc.minPitch = min(acc.minPitch ?? on.pitch, on.pitch)
                    acc.maxPitch = max(acc.maxPitch ?? on.pitch, on.pitch)
                    if !acc.channels.contains(on.channel) { acc.channels.append(on.channel) }
                    acc.firstNoteTick = min(acc.firstNoteTick ?? on.tick, on.tick)
                    acc.lastNoteEndTick = max(acc.lastNoteEndTick ?? absTick, absTick)
                }
            }
            acc.channels.sort()
            trackAccs.append(acc)
            if !trackIsValid { break }
        }
        if !trackIsValid { return nil }
        _ = declaredTracks

        // Tempo map for tick -> seconds conversion. Default 120 BPM before the first tempo event.
        let sortedTempos = tempos.sorted { $0.tick < $1.tick }
        func seconds(forTick tick: Int) -> Double {
            if let tps = ticksPerSecond, tps > 0 { return Double(tick) / tps }
            guard let ppq = ppq, ppq > 0 else { return 0 }
            var secs = 0.0
            var prevTick = 0
            var usPerQuarter = 500_000
            for t in sortedTempos {
                if t.tick >= tick { break }
                secs += Double(t.tick - prevTick) * (Double(usPerQuarter) / 1_000_000.0) / Double(ppq)
                prevTick = t.tick
                usPerQuarter = t.microsecondsPerQuarter
            }
            secs += Double(tick - prevTick) * (Double(usPerQuarter) / 1_000_000.0) / Double(ppq)
            return secs
        }

        let tempoSummaries: [DAWMidiTempoEvent] = sortedTempos.map { t in
            DAWMidiTempoEvent(tick: t.tick, seconds: seconds(forTick: t.tick), bpm: 60_000_000.0 / Double(t.microsecondsPerQuarter))
        }
        let timeSigSummaries: [DAWMidiTimeSignature] = timeSigs.sorted { $0.tick < $1.tick }.map { ts in
            DAWMidiTimeSignature(tick: ts.tick, seconds: seconds(forTick: ts.tick), numerator: ts.numerator, denominator: ts.denominator)
        }
        let trackSummaries: [DAWMidiTrackSummary] = trackAccs.map { acc in
            DAWMidiTrackSummary(
                index: acc.index,
                name: acc.name,
                eventCount: acc.eventCount,
                noteCount: acc.noteCount,
                minPitch: acc.minPitch,
                maxPitch: acc.maxPitch,
                channels: acc.channels,
                firstNoteSeconds: acc.firstNoteTick.map { seconds(forTick: $0) },
                lastNoteEndSeconds: acc.lastNoteEndTick.map { seconds(forTick: $0) }
            )
        }
        let lastEndTick = trackAccs.compactMap { $0.lastNoteEndTick }.max()
        let formatName: String
        switch format {
        case 0: formatName = "smf_type0"
        case 1: formatName = "smf_type1"
        case 2: formatName = "smf_type2"
        default: formatName = "smf_type\(format)"
        }
        return DAWBundledMidi(
            path: path,
            format: formatName,
            ticksPerQuarterNote: ppq,
            smpteDivision: smpteText,
            trackCount: trackAccs.count,
            totalNotes: notes.count,
            durationSeconds: lastEndTick.map { seconds(forTick: $0) },
            tempos: tempoSummaries,
            timeSignatures: timeSigSummaries,
            tracks: trackSummaries
        )
    }
}

/// v0.5: lists media files inside a `.logicx` bundle and summarizes bundled Standard MIDI Files.
public enum LogicMediaScanner {
    public static let maxMediaFiles = 500
    public static let maxMidiBytes = 5 * 1024 * 1024
    private static let audioExtensions: Set<String> = ["wav", "aif", "aiff", "aifc", "caf", "mp3", "m4a", "flac", "ogg", "rf64"]
    private static let midiExtensions: Set<String> = ["mid", "midi", "smf"]

    public static func scan(bundle: URL) -> (files: [DAWMediaFile], midi: [DAWBundledMidi], truncated: Bool, warnings: [String]) {
        let fm = FileManager.default
        let bundlePath = bundle.standardizedFileURL.path
        let prefix = bundlePath.hasSuffix("/") ? bundlePath : bundlePath + "/"
        var files: [DAWMediaFile] = []
        var midiSummaries: [DAWBundledMidi] = []
        var warnings: [String] = []
        var truncated = false
        var midiCandidates: [(url: URL, relPath: String, size: Int?)] = []

        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey]
        guard let enumerator = fm.enumerator(at: bundle, includingPropertiesForKeys: keys, options: [], errorHandler: { _, error in
            warnings.append("번들 내부를 일부 읽지 못했습니다: \(error.localizedDescription)")
            return true
        }) else {
            return (files, midiSummaries, truncated, ["Logic 번들 내부를 열거하지 못했습니다."])
        }
        for case let url as URL in enumerator {
            let values = try? url.resourceValues(forKeys: Set(keys))
            if values?.isSymbolicLink == true {
                // Never follow symlinks out of the bundle.
                if values?.isDirectory == true { enumerator.skipDescendants() }
                continue
            }
            if values?.isDirectory == true { continue }
            let std = url.standardizedFileURL.path
            guard std.hasPrefix(prefix) else { continue } // path traversal guard
            let rel = String(std.dropFirst(prefix.count))
            let ext = url.pathExtension.lowercased()
            let isMidi = midiExtensions.contains(ext)
            let inMedia = rel == "Media" || rel.hasPrefix("Media/")
            if !inMedia && !isMidi { continue }
            if files.count >= maxMediaFiles {
                truncated = true
                continue
            }
            let kind = midiExtensions.contains(ext) ? "midi" : (audioExtensions.contains(ext) ? "audio" : "other")
            let size = values?.fileSize
            files.append(DAWMediaFile(path: rel, name: url.lastPathComponent, kind: kind, sizeBytes: size))
            if isMidi {
                midiCandidates.append((url: url, relPath: rel, size: size))
            }
        }
        if truncated {
            warnings.append("번들 Media/ 파일이 \(maxMediaFiles)개를 넘어 목록을 자릅니다.")
        }
        files.sort { $0.path < $1.path }
        for cand in midiCandidates {
            if let size = cand.size, size > maxMidiBytes {
                warnings.append("MIDI 파일이 너무 커서 요약을 건너뜁니다(>\(maxMidiBytes) B): \(cand.relPath)")
                continue
            }
            guard let data = try? Data(contentsOf: cand.url) else {
                warnings.append("MIDI 파일을 읽지 못했습니다: \(cand.relPath)")
                continue
            }
            if data.count > maxMidiBytes {
                warnings.append("MIDI 파일이 너무 커서 요약을 건너뜁니다(>\(maxMidiBytes) B): \(cand.relPath)")
                continue
            }
            if let summary = SMFFileParser.summarize(data: data, path: cand.relPath) {
                midiSummaries.append(summary)
            } else {
                warnings.append("MIDI 파일을 해석하지 못했습니다(손상되었거나 SMF가 아님): \(cand.relPath)")
            }
        }
        midiSummaries.sort { $0.path < $1.path }
        return (files, midiSummaries, truncated, warnings)
    }
}

// MARK: - v0.7: Logic ProjectData (binary) best-effort context

/// v0.8: a Logic timeline marker event (qSvE sequence classId 0x16, 48-byte marker event 0x12).
/// `tick` is measured from the project start in 960 ticks per quarter note; `link` matches the
/// `qSxT` text record header offset 0x0A that carries the marker name (RTF).
public struct LogicProjectDataMarker: Equatable {
    public var tick: Int
    public var link: Int
    public var name: String?

    public init(tick: Int, link: Int, name: String? = nil) {
        self.tick = tick
        self.link = link
        self.name = name
    }
}

/// v0.8: a Logic tempo event (qSvE sequence classId 3, 32-byte event 0x60).
public struct LogicProjectDataTempoChange: Equatable {
    public var tick: Int
    public var bpm: Double

    public init(tick: Int, bpm: Double) {
        self.tick = tick
        self.bpm = bpm
    }
}

/// v0.9: a Logic time-signature entry from the qSvE role-1 sequence (80-byte header + 48-byte changes).
public struct LogicProjectDataTimeSignature: Equatable {
    public var tick: Int
    public var numerator: Int
    public var denominator: Int

    public init(tick: Int, numerator: Int, denominator: Int) {
        self.tick = tick
        self.numerator = numerator
        self.denominator = denominator
    }
}

/// v0.9: a named qeSM role-0x17 sequence (track / MIDI sequence) with its record idx.
/// `idx` matches the qSvE role-0x17 note-event sequence that belongs to the same sequence.
public struct LogicProjectDataTrackSequence: Equatable {
    public var idx: Int
    public var name: String

    public init(idx: Int, name: String) {
        self.idx = idx
        self.name = name
    }
}

/// v0.9: note ticks (960 PPQ, from the sequence origin) read from a qSvE role-0x17 note-event sequence.
public struct LogicProjectDataNoteSequence: Equatable {
    public var idx: Int
    public var noteCount: Int
    public var noteTicks: [Int]
    public var truncated: Bool

    public init(idx: Int, noteCount: Int, noteTicks: [Int], truncated: Bool = false) {
        self.idx = idx
        self.noteCount = noteCount
        self.noteTicks = noteTicks
        self.truncated = truncated
    }
}

/// Best-effort, read-only summary extracted from `Alternatives/<nnn>/ProjectData`.
/// The file is a 24-byte header followed by a flat run of records. Each record has a 36-byte
/// header (4-byte tag stored reversed at 0, classId u16 at +6, payloadSize u32 at +0x1C) followed
/// by its payload. Track names (qeSM sequences, classId 0x17), mixer channel-strip names (AuCO),
/// timeline markers (qSvE classId 0x16 + qSxT names), tempo events (qSvE classId 3), time-signature
/// changes (qSvE classId 1) and MIDI note-event ticks (qSvE classId 0x17) are read; everything
/// else is skipped without touching the project.
public struct LogicProjectDataSummary: Equatable {
    public var trackNames: [String]
    public var channelStripNames: [String]
    public var recordCount: Int
    public var noteSequenceCount: Int
    public var formatValid: Bool
    public var markers: [LogicProjectDataMarker]
    public var tempoChanges: [LogicProjectDataTempoChange]
    public var markerFormatUnexpected: Bool
    public var timeSignatures: [LogicProjectDataTimeSignature]
    public var timeSignatureFormatUnexpected: Bool
    public var trackSequences: [LogicProjectDataTrackSequence]
    public var noteSequences: [LogicProjectDataNoteSequence]

    public init(trackNames: [String], channelStripNames: [String], recordCount: Int, noteSequenceCount: Int, formatValid: Bool, markers: [LogicProjectDataMarker] = [], tempoChanges: [LogicProjectDataTempoChange] = [], markerFormatUnexpected: Bool = false, timeSignatures: [LogicProjectDataTimeSignature] = [], timeSignatureFormatUnexpected: Bool = false, trackSequences: [LogicProjectDataTrackSequence] = [], noteSequences: [LogicProjectDataNoteSequence] = []) {
        self.trackNames = trackNames
        self.channelStripNames = channelStripNames
        self.recordCount = recordCount
        self.noteSequenceCount = noteSequenceCount
        self.formatValid = formatValid
        self.markers = markers
        self.tempoChanges = tempoChanges
        self.markerFormatUnexpected = markerFormatUnexpected
        self.timeSignatures = timeSignatures
        self.timeSignatureFormatUnexpected = timeSignatureFormatUnexpected
        self.trackSequences = trackSequences
        self.noteSequences = noteSequences
    }
}

/// v0.8: plain-text extraction for Logic marker names stored as Cocoa RTF in `qSxT` records.
public enum LogicRTFText {
    private static let ignorableDestinations: Set<String> = [
        "fonttbl", "colortbl", "expandedcolortbl", "pict", "info", "stylesheet", "listtable",
        "listoverridetable", "revtim", "rsidtbl", "generator", "themedata", "colorschememapping",
        "latentstyles", "datastore", "filetbl", "footnote", "annotation", "bkmkstart", "bkmkend",
        "shppict", "nonshppict", "object", "fldinst"
    ]

    private static func hexVal(_ b: UInt8) -> Int? {
        switch b {
        case 0x30...0x39: return Int(b - 0x30)
        case 0x41...0x46: return Int(b - 0x41) + 10
        case 0x61...0x66: return Int(b - 0x61) + 10
        default: return nil
        }
    }

    private static func encoding(forCodePage cp: Int) -> String.Encoding {
        if cp == 949 {
            let cf = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.dosKorean.rawValue))
            return String.Encoding(rawValue: cf)
        }
        return .utf8
    }

    /// Extracts the visible text of the first RTF body found in `payload` (nil when no RTF).
    public static func extract(from payload: [UInt8]) -> String? {
        let marker: [UInt8] = [0x7B, 0x5C, 0x72, 0x74, 0x66] // "{\\rtf"
        var start = -1
        if payload.count >= marker.count {
            var i = 0
            while i + marker.count <= payload.count {
                if Array(payload[i..<(i + marker.count)]) == marker { start = i; break }
                i += 1
            }
        }
        guard start >= 0 else { return nil }
        let bytes = Array(payload[start...])
        var depth = 0
        var skipDepth: Int? = nil
        var out = ""
        var byteRun: [UInt8] = []
        var codePage = 0
        var ucSkip = 1
        var pendingSkip = 0

        func flushRun() {
            guard !byteRun.isEmpty else { return }
            let data = Data(byteRun)
            byteRun = []
            if let s = String(data: data, encoding: LogicRTFText.encoding(forCodePage: codePage)) {
                out += s
            } else if let s = String(data: data, encoding: .utf8) {
                out += s
            } else {
                out += String(decoding: data, as: UTF8.self)
            }
        }

        var i = 0
        while i < bytes.count {
            let b = bytes[i]
            if b == 0x7B { // {
                depth += 1
                var ignorable = false
                let j = i + 1
                if j < bytes.count && bytes[j] == 0x5C { // \
                    if j + 1 < bytes.count && bytes[j + 1] == 0x2A { // \*
                        ignorable = true
                    } else {
                        var k = j + 1
                        var word = ""
                        while k < bytes.count, (bytes[k] >= 0x41 && bytes[k] <= 0x5A) || (bytes[k] >= 0x61 && bytes[k] <= 0x7A) {
                            word.append(Character(UnicodeScalar(bytes[k])))
                            k += 1
                        }
                        if ignorableDestinations.contains(word) { ignorable = true }
                    }
                }
                if skipDepth == nil && ignorable { skipDepth = depth }
                i += 1
                continue
            }
            if b == 0x7D { // }
                flushRun()
                if let sd = skipDepth, depth == sd { skipDepth = nil }
                depth = max(0, depth - 1)
                i += 1
                continue
            }
            if skipDepth != nil {
                i += 1
                continue
            }
            if b == 0x5C { // backslash
                i += 1
                guard i < bytes.count else { break }
                let c = bytes[i]
                if c == 0x27 { // \'hh
                    if i + 2 < bytes.count, let hi = hexVal(bytes[i + 1]), let lo = hexVal(bytes[i + 2]) {
                        byteRun.append(UInt8(hi * 16 + lo))
                        i += 3
                    } else {
                        i += 1
                    }
                    continue
                }
                if c == 0x5C || c == 0x7B || c == 0x7D {
                    flushRun()
                    out.unicodeScalars.append(UnicodeScalar(c))
                    i += 1
                    continue
                }
                if c == 0x7E { // \~
                    flushRun()
                    out.append("\u{00A0}")
                    i += 1
                    continue
                }
                if c == 0x2D || c == 0x5F { i += 1; continue } // \- \_
                if c == 0x0A || c == 0x0D { flushRun(); out.append("\n"); i += 1; continue }
                if c == 0x75 { // \uN
                    i += 1
                    var sign = 1
                    if i < bytes.count && bytes[i] == 0x2D { sign = -1; i += 1 }
                    var num = 0
                    while i < bytes.count, bytes[i] >= 0x30 && bytes[i] <= 0x39 { num = num * 10 + Int(bytes[i] - 0x30); i += 1 }
                    if i < bytes.count && bytes[i] == 0x20 { i += 1 }
                    flushRun()
                    var code = sign * num
                    if code < 0 { code += 65536 }
                    if code >= 0 && code <= 0x10FFFF, let scalar = UnicodeScalar(UInt32(code)) { out.unicodeScalars.append(scalar) }
                    pendingSkip = ucSkip
                    continue
                }
                if (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) { // control word
                    var word = ""
                    while i < bytes.count, (bytes[i] >= 0x41 && bytes[i] <= 0x5A) || (bytes[i] >= 0x61 && bytes[i] <= 0x7A) {
                        word.append(Character(UnicodeScalar(bytes[i])))
                        i += 1
                    }
                    var sign = 1
                    var num = 0
                    var hasNum = false
                    if i < bytes.count && bytes[i] == 0x2D { sign = -1; i += 1 }
                    while i < bytes.count, bytes[i] >= 0x30 && bytes[i] <= 0x39 { num = num * 10 + Int(bytes[i] - 0x30); i += 1; hasNum = true }
                    if i < bytes.count && bytes[i] == 0x20 { i += 1 }
                    let param = sign * num
                    switch word {
                    case "ansicpg": if hasNum { codePage = param }
                    case "uc": if hasNum { ucSkip = max(0, param) }
                    case "par", "line": flushRun(); out.append("\n")
                    case "tab": flushRun(); out.append("\t")
                    default: break
                    }
                    continue
                }
                i += 1
                continue
            }
            if pendingSkip > 0 { pendingSkip -= 1; i += 1; continue }
            if b < 0x80 {
                flushRun()
                out.unicodeScalars.append(UnicodeScalar(b))
            } else {
                byteRun.append(b)
            }
            i += 1
        }
        flushRun()
        let trimmed = out.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

public enum LogicProjectDataParser {
    public static let maxFileBytes = 64 * 1024 * 1024
    public static let maxNames = 64
    public static let maxNameBytes = 400
    public static let maxMarkers = 64
    public static let maxTempoChanges = 64
    public static let maxTimeSignatures = 64
    public static let maxNoteSequences = 64
    public static let maxNotesPerSequence = 4096
    private static let noteSequenceClassId: UInt16 = 0x17
    private static let markerSequenceClassId: UInt16 = 0x16
    private static let tempoSequenceClassId: UInt16 = 3
    private static let timeSignatureSequenceClassId: UInt16 = 1
    private static let markerEventMarker: UInt32 = 0x12
    private static let tempoEventMarker: UInt32 = 0x60
    private static let timeSignatureEventMarker: UInt32 = 0x30
    private static let markerEventBytes = 48
    private static let tempoEventBytes = 32
    private static let timeSignatureHeaderBytes = 80
    private static let timeSignatureChangeBytes = 48
    private static let noteEventBytes = 32
    private static let sequenceTailBytes = 16
    private static let markerOriginTicks = 38400
    private static let maxNoteTicks = 10_000_000
    /// Display-only container / placeholder sequence names that are not user tracks
    /// (Logic localises these: e.g. "Automation" → "오토 메이션", "Untitled" → "무제").
    private static let containerNameKeys: Set<String> = [
        "trackautomationrootfolder", "trackalternatives", "globalharmonies",
        "automation", "오토메이션", "オートメーション", "trash", "휴지통", "untitled", "무제"
    ]

    enum SequenceParseResult { case notThisKind, ok, unexpected }

    static func normalizedKey(_ name: String) -> String {
        // Logic Pro 13 prefixes container sequences with markers such as "*" (e.g. "*오토 메이션").
        var s = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while let first = s.first, first == "*" || first == "•" || first == "-" {
            s.removeFirst()
        }
        return s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: " ", with: "")
    }

    private static func u16(_ bytes: [UInt8], _ offset: Int) -> UInt16 {
        return UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
    }

    private static func u32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        return UInt32(bytes[offset]) | (UInt32(bytes[offset + 1]) << 8) | (UInt32(bytes[offset + 2]) << 16) | (UInt32(bytes[offset + 3]) << 24)
    }

    private static func readableString(_ bytes: [UInt8]) -> String? {
        guard let raw = String(bytes: bytes, encoding: .utf8) else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        for scalar in trimmed.unicodeScalars where scalar.value < 0x20 && scalar != "\t" {
            return nil
        }
        return trimmed.precomposedStringWithCanonicalMapping
    }

    /// u16-length-prefixed UTF-8 name at record+0x34 (qeSM sequence / track name).
    private static func sequenceName(_ bytes: [UInt8], recordOffset: Int) -> String? {
        let field = recordOffset + 0x34
        guard field + 2 <= bytes.count else { return nil }
        let length = Int(u16(bytes, field))
        guard length > 0, length <= maxNameBytes, field + 2 + length <= bytes.count else { return nil }
        return readableString(Array(bytes[(field + 2)..<(field + 2 + length)]))
    }

    /// NUL-terminated channel-strip name at record+0x61 (mixer channel strip records).
    private static func channelStripName(_ bytes: [UInt8], recordOffset: Int) -> String? {
        let start = recordOffset + 0x61
        guard start < bytes.count else { return nil }
        var end = start
        while end < bytes.count, end - start < 32, bytes[end] != 0 { end += 1 }
        guard end > start else { return nil }
        return readableString(Array(bytes[start..<end]))
    }

    /// v0.8: marker events (48 bytes, marker 0x12) inside a qSvE sequence with classId 0x16.
    /// Position is stored with the 38,400-tick origin; link matches the qSxT name record.
    private static func parseMarkerSequence(_ bytes: [UInt8], payloadStart: Int, payloadSize: Int, into markers: inout [LogicProjectDataMarker]) -> SequenceParseResult {
        guard payloadSize >= 4, payloadStart + payloadSize <= bytes.count else { return .unexpected }
        guard u32(bytes, payloadStart) == markerEventMarker else { return .notThisKind }
        guard payloadSize >= sequenceTailBytes else { return .unexpected }
        let body = payloadSize - sequenceTailBytes
        guard body >= markerEventBytes, body % markerEventBytes == 0 else { return .unexpected }
        var q = payloadStart
        let limit = payloadStart + body
        while q + markerEventBytes <= limit {
            guard u32(bytes, q) == markerEventMarker else { return .unexpected }
            let position = Int(u32(bytes, q + 4))
            let link = Int(u32(bytes, q + 0x10))
            if position >= markerOriginTicks && markers.count < maxMarkers {
                markers.append(LogicProjectDataMarker(tick: position - markerOriginTicks, link: link, name: nil))
            }
            q += markerEventBytes
        }
        return .ok
    }

    /// v0.8: tempo events (32 bytes, marker 0x60) inside a qSvE sequence with classId 3.
    private static func parseTempoSequence(_ bytes: [UInt8], payloadStart: Int, payloadSize: Int, into changes: inout [LogicProjectDataTempoChange]) {
        guard payloadSize >= 4, payloadStart + payloadSize <= bytes.count else { return }
        guard u32(bytes, payloadStart) == tempoEventMarker else { return }
        guard payloadSize >= sequenceTailBytes else { return }
        let body = payloadSize - sequenceTailBytes
        guard body >= tempoEventBytes, body % tempoEventBytes == 0 else { return }
        var q = payloadStart
        let limit = payloadStart + body
        while q + tempoEventBytes <= limit {
            guard u32(bytes, q) == tempoEventMarker else { return }
            let position = Int(u32(bytes, q + 4))
            let bpm = Double(u32(bytes, q + 0x10)) / 10000.0
            if bpm > 0 && bpm < 1000 && position >= markerOriginTicks && changes.count < maxTempoChanges {
                changes.append(LogicProjectDataTempoChange(tick: position - markerOriginTicks, bpm: bpm))
            }
            q += tempoEventBytes
        }
        changes.sort { $0.tick < $1.tick }
    }

    /// v0.9: time-signature sequence (qSvE classId 1): an 80-byte header holding the first signature
    /// (denominator exponent at +0x0B, numerator at +0x0C, flag at +0x0F, position at +0x1C), then
    /// one 48-byte record per change, then the 16-byte tail.
    private static func parseTimeSignatureSequence(_ bytes: [UInt8], payloadStart: Int, payloadSize: Int, into out: inout [LogicProjectDataTimeSignature]) -> SequenceParseResult {
        guard payloadSize >= 4, payloadStart + payloadSize <= bytes.count else { return .unexpected }
        guard u32(bytes, payloadStart) == timeSignatureEventMarker else { return .notThisKind }
        guard payloadSize >= timeSignatureHeaderBytes + sequenceTailBytes else { return .unexpected }
        let body = payloadSize - sequenceTailBytes
        let changeBytes = body - timeSignatureHeaderBytes
        guard changeBytes >= 0, changeBytes % timeSignatureChangeBytes == 0 else { return .unexpected }
        func entry(at base: Int) -> LogicProjectDataTimeSignature? {
            let numerator = Int(bytes[base + 0x0C])
            let exp = Int(bytes[base + 0x0B])
            guard numerator >= 1, numerator <= 32, exp >= 0, exp <= 6 else { return nil }
            let pos1C = Int(u32(bytes, base + 0x1C))
            let pos04 = Int(u32(bytes, base + 0x04))
            let pos = pos1C >= markerOriginTicks ? pos1C : pos04
            let tick = pos >= markerOriginTicks ? pos - markerOriginTicks : 0
            return LogicProjectDataTimeSignature(tick: tick, numerator: numerator, denominator: 1 << exp)
        }
        guard let first = entry(at: payloadStart) else { return .unexpected }
        if out.count < maxTimeSignatures { out.append(first) }
        var q = payloadStart + timeSignatureHeaderBytes
        let limit = payloadStart + body
        while q + timeSignatureChangeBytes <= limit {
            guard u32(bytes, q) == timeSignatureEventMarker else { return .unexpected }
            if let change = entry(at: q), out.count < maxTimeSignatures { out.append(change) }
            q += timeSignatureChangeBytes
        }
        out.sort { $0.tick < $1.tick }
        return .ok
    }

    /// v0.9: note events (32 bytes) inside a qSvE role-0x17 sequence. Position at +0x04 uses the
    /// 38,400-tick origin; velocity +0x0B, pitch +0x0C. Events that fail the note-shaped check are
    /// skipped; the payload counts as a note sequence only when at least half the events are valid
    /// (Nacre's automation-like 20/43-group sequences have 0 valid events and are ignored).
    private static func parseNoteEventSequence(_ bytes: [UInt8], payloadStart: Int, payloadSize: Int, idx: Int) -> LogicProjectDataNoteSequence? {
        guard payloadSize >= noteEventBytes + sequenceTailBytes, payloadStart + payloadSize <= bytes.count else { return nil }
        let body = payloadSize - sequenceTailBytes
        guard body % noteEventBytes == 0 else { return nil }
        let total = body / noteEventBytes
        guard total > 0 else { return nil }
        var ticks: [Int] = []
        ticks.reserveCapacity(min(total, maxNotesPerSequence))
        var validCount = 0
        var truncated = false
        var q = payloadStart
        let limit = payloadStart + body
        while q + noteEventBytes <= limit {
            let pos = Int(u32(bytes, q + 4))
            let vel = Int(bytes[q + 0x0B])
            let pitch = Int(bytes[q + 0x0C])
            if pos >= markerOriginTicks, pos <= markerOriginTicks + maxNoteTicks, pitch <= 127, vel >= 1, vel <= 127 {
                validCount += 1
                if ticks.count < maxNotesPerSequence { ticks.append(pos - markerOriginTicks) } else { truncated = true }
            }
            q += noteEventBytes
        }
        guard validCount > 0, validCount * 2 >= total else { return nil }
        ticks.sort()
        return LogicProjectDataNoteSequence(idx: idx, noteCount: validCount, noteTicks: ticks, truncated: truncated)
    }

    public static func parse(data: Data) -> LogicProjectDataSummary? {
        let bytes = [UInt8](data)
        guard bytes.count >= 0x18, bytes[0] == 0x23, bytes[1] == 0x47, bytes[2] == 0xC0, bytes[3] == 0xAB else { return nil }
        let mseqTag: [UInt8] = Array("MSeq".utf8) // on disk the 4 bytes are stored reversed ("qeSM" on disk → tag "MSeq")
        let aucoTag: [UInt8] = Array("AuCO".utf8) // on disk "OCuA" → tag "AuCO"
        let svqTag: [UInt8] = Array("EvSq".utf8) // on disk "qSvE" → tag "EvSq"
        let txsTag: [UInt8] = Array("TxSq".utf8) // on disk "qSxT" → tag "TxSq"
        var pos = 0x18
        var recordCount = 0
        var noteSequenceCount = 0
        var trackNames: [String] = []
        var strips: [String] = []
        var markerEvents: [LogicProjectDataMarker] = []
        var tempoChanges: [LogicProjectDataTempoChange] = []
        var markerNames: [Int: String] = [:]
        var markerFormatUnexpected = false
        var timeSignatures: [LogicProjectDataTimeSignature] = []
        var timeSignatureFormatUnexpected = false
        var trackSequences: [LogicProjectDataTrackSequence] = []
        var noteSequences: [LogicProjectDataNoteSequence] = []
        var invalid = false
        while pos + 0x24 <= bytes.count {
            let tag: [UInt8] = [bytes[pos + 3], bytes[pos + 2], bytes[pos + 1], bytes[pos]]
            let classId = u16(bytes, pos + 6)
            let recordIdx = Int(u32(bytes, pos + 8))
            let payloadSize = Int(u32(bytes, pos + 0x1C))
            guard payloadSize <= bytes.count - pos - 0x24 else { invalid = true; break }
            if tag == mseqTag && classId == noteSequenceClassId {
                noteSequenceCount += 1
                if let name = sequenceName(bytes, recordOffset: pos), !containerNameKeys.contains(normalizedKey(name)) {
                    if trackSequences.count < maxNames {
                        trackSequences.append(LogicProjectDataTrackSequence(idx: recordIdx, name: name))
                    }
                    if trackNames.count < maxNames, trackNames.last != name { trackNames.append(name) }
                }
            } else if tag == aucoTag {
                if strips.count < maxNames, let name = channelStripName(bytes, recordOffset: pos), !strips.contains(name) {
                    strips.append(name)
                }
            } else if tag == svqTag && classId == markerSequenceClassId {
                if markerEvents.count < maxMarkers {
                    let result = parseMarkerSequence(bytes, payloadStart: pos + 0x24, payloadSize: payloadSize, into: &markerEvents)
                    if result == .unexpected { markerFormatUnexpected = true }
                }
            } else if tag == svqTag && classId == tempoSequenceClassId {
                if tempoChanges.count < maxTempoChanges {
                    parseTempoSequence(bytes, payloadStart: pos + 0x24, payloadSize: payloadSize, into: &tempoChanges)
                }
            } else if tag == svqTag && classId == timeSignatureSequenceClassId {
                if timeSignatures.count < maxTimeSignatures {
                    let result = parseTimeSignatureSequence(bytes, payloadStart: pos + 0x24, payloadSize: payloadSize, into: &timeSignatures)
                    if result == .unexpected { timeSignatureFormatUnexpected = true }
                }
            } else if tag == svqTag && classId == noteSequenceClassId {
                if noteSequences.count < maxNoteSequences, let seq = parseNoteEventSequence(bytes, payloadStart: pos + 0x24, payloadSize: payloadSize, idx: recordIdx) {
                    noteSequences.append(seq)
                }
            } else if tag == txsTag {
                let link = Int(u16(bytes, pos + 0x0A))
                if link > 0 && markerNames[link] == nil {
                    let start = pos + 0x24
                    let end = start + payloadSize
                    if end <= bytes.count, let name = LogicRTFText.extract(from: Array(bytes[start..<end])) {
                        markerNames[link] = name
                    }
                }
            }
            recordCount += 1
            pos += 0x24 + payloadSize
        }
        var markers = markerEvents
        for i in markers.indices {
            if let name = markerNames[markers[i].link] { markers[i].name = name }
        }
        markers.sort { $0.tick < $1.tick }
        let formatValid = !invalid && pos == bytes.count && recordCount > 0
        return LogicProjectDataSummary(trackNames: trackNames, channelStripNames: strips, recordCount: recordCount, noteSequenceCount: noteSequenceCount, formatValid: formatValid, markers: markers, tempoChanges: tempoChanges, markerFormatUnexpected: markerFormatUnexpected, timeSignatures: timeSignatures, timeSignatureFormatUnexpected: timeSignatureFormatUnexpected, trackSequences: trackSequences, noteSequences: noteSequences)
    }
}

// MARK: - Logic Pro (.logicx bundle) parser

public enum LogicProjectParser {
    private static func plistDict(at url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        guard let obj = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) else { return nil }
        return obj as? [String: Any]
    }

    private static func plistDouble(_ any: Any?) -> Double? {
        if let n = any as? NSNumber { return n.doubleValue }
        if let d = any as? Double { return d }
        if let i = any as? Int { return Double(i) }
        if let s = any as? String { return Double(s) }
        return nil
    }

    private static func plistInt(_ any: Any?) -> Int? {
        if let n = any as? NSNumber { return n.intValue }
        if let i = any as? Int { return i }
        if let s = any as? String { return Int(s) }
        return nil
    }

    /// Resolves a `.logicx` package or the folder form (`Project/Project.logicx`).
    public static func resolveBundle(_ url: URL) -> URL? {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else { return nil }
        if url.pathExtension.lowercased() == "logicx" { return url }
        if let children = try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil) {
            if let inner = children.first(where: { $0.pathExtension.lowercased() == "logicx" }) {
                return inner
            }
        }
        return nil
    }

    public static func parse(bundleURL: URL) throws -> DAWSession {
        let fm = FileManager.default
        guard let bundle = resolveBundle(bundleURL) else {
            throw DAWParseError.invalidFormat("not a .logicx bundle: \(bundleURL.path)")
        }
        let projectInfoURL = bundle.appendingPathComponent("Resources/ProjectInformation.plist")
        let projectInfo = plistDict(at: projectInfoURL)
        let alternativesDir = bundle.appendingPathComponent("Alternatives")
        var alternativeURL: URL? = nil
        let preferred = alternativesDir.appendingPathComponent("000")
        if fm.fileExists(atPath: preferred.path) {
            alternativeURL = preferred
        } else if let dirs = try? fm.contentsOfDirectory(at: alternativesDir, includingPropertiesForKeys: nil) {
            alternativeURL = dirs.filter { $0.hasDirectoryPath }.sorted { $0.lastPathComponent < $1.lastPathComponent }.first
        }
        guard let alt = alternativeURL else {
            throw DAWParseError.invalidFormat("logicx bundle has no Alternatives/<nnn> folder: \(bundle.path)")
        }
        let metaURL = alt.appendingPathComponent("MetaData.plist")
        guard let meta = plistDict(at: metaURL) else {
            throw DAWParseError.invalidFormat("logicx MetaData.plist missing or unreadable: \(metaURL.path)")
        }

        let lastSavedFrom = projectInfo?["LastSavedFrom"] as? String
        let variantNames = projectInfo?["VariantNames"] as? [String: Any]
        let altName = variantNames?[alt.lastPathComponent] as? String

        let tempo = plistDouble(meta["BeatsPerMinute"])
        let sampleRate = plistDouble(meta["SampleRate"])
        var timeSignature: DAWTimeSignature? = nil
        if let n = plistInt(meta["SongSignatureNumerator"]), let d = plistInt(meta["SongSignatureDenominator"]), n > 0, d > 0 {
            timeSignature = DAWTimeSignature(numerator: n, denominator: d)
        }
        let trackCount = max(0, plistInt(meta["NumberOfTracks"]) ?? 0)
        // v0.7: key signature — Logic stores the tonic in SongKey and the mode in SongGenderKey.
        var keySignature: String? = nil
        if let key = meta["SongKey"] as? String, !key.isEmpty {
            if let gender = meta["SongGenderKey"] as? String, !gender.isEmpty {
                keySignature = "\(key) \(gender.lowercased())"
            } else {
                keySignature = key
            }
        }
        var warnings: [String] = [
            "Logic .logicx는 plist 메타데이터(템포·박자표·샘플레이트·트랙 수·키·Logic 버전), DisplayState의 트랙 이름, ProjectData의 트랙 이름·믹서 채널 스트립 이름·타임라인 마커(이름·박·시간)·템포 이벤트·박자표 변화·트랙별 MIDI 노트 활동(노트 수·마커 구간별 활성 트랙), 번들 내 Media/ 파일 목록과 .mid 요약을 추출합니다. ProjectData의 플러그인·클립·오디오 리전(gRuA)·노트 상세(음고·길이·벨로시티)·오토메이션은 파싱하지 않습니다."
        ]

        // DisplayState.plist is undocumented; best-effort extraction of track names.
        var names: [String] = []
        let displayURL = alt.appendingPathComponent("DisplayState.plist")
        if let display = plistDict(at: displayURL) {
            names = extractTrackNames(from: display)
        }

        // v0.7: Logic Pro 13 no longer stores track names in DisplayState.plist — they live in the
        // binary ProjectData (qeSM sequence name at record+0x34, classId 0x17). Read-only best effort.
        let projectDataURL = alt.appendingPathComponent("ProjectData")
        var projectSummary: LogicProjectDataSummary? = nil
        if let attrs = try? FileManager.default.attributesOfItem(atPath: projectDataURL.path),
           let size = attrs[.size] as? NSNumber, size.intValue <= LogicProjectDataParser.maxFileBytes,
           let data = try? Data(contentsOf: projectDataURL, options: .mappedIfSafe) {
            projectSummary = LogicProjectDataParser.parse(data: data)
            if let summary = projectSummary {
                if !summary.formatValid {
                    warnings.append("ProjectData 레코드 구조가 예상과 달라 일부만 해석했습니다(\(summary.recordCount)개 레코드).")
                }
                if names.isEmpty && !summary.trackNames.isEmpty {
                    names = summary.trackNames
                    if trackCount > 0 && trackCount != names.count {
                        warnings.append("MetaData.plist NumberOfTracks=\(trackCount)와 ProjectData에서 찾은 트랙 이름 수=\(names.count)가 다릅니다 — 이름 목록을 우선 사용합니다.")
                    }
                }
                if summary.markerFormatUnexpected {
                    warnings.append("ProjectData 마커 시퀀스(qSvE 0x16)의 이벤트 레이아웃이 예상과 달라 일부 마커만 해석했습니다.")
                }
                if summary.timeSignatureFormatUnexpected {
                    warnings.append("ProjectData 박자표 시퀀스(qSvE classId 1)의 레이아웃이 예상과 달라 일부 박자표만 해석했습니다.")
                }
                if summary.noteSequences.contains(where: { $0.truncated }) {
                    warnings.append("ProjectData 노트 이벤트 시퀀스가 시퀀스당 \(LogicProjectDataParser.maxNotesPerSequence)개를 넘어 일부 노트만 집계했습니다.")
                }
            } else {
                warnings.append("ProjectData 형식을 해석하지 못했습니다(손상되었거나 새 버전 형식).")
            }
        } else if FileManager.default.fileExists(atPath: projectDataURL.path) {
            warnings.append("ProjectData가 너무 커서(>\(LogicProjectDataParser.maxFileBytes) B) 읽지 않았습니다.")
        }
        // v0.8: timeline markers (qSvE classId 0x16 events + qSxT RTF names) and tempo map.
        // v0.9: time-signature changes (qSvE classId 1) and per-track MIDI note activity (qSvE 0x17).
        var logicMarkers: [DAWMarker] = []
        var logicTempoMap: [DAWTempoPoint] = []
        var logicTimeSignatureChanges: [DAWTimeSignatureChange] = []
        var logicTrackActivity: [DAWTrackNoteActivity] = []
        var logicMarkerSections: [DAWMarkerSectionActivity] = []
        if let summary = projectSummary {
            if !summary.tempoChanges.isEmpty {
                let baseBpm = tempo ?? summary.tempoChanges[0].bpm
                var points: [DAWTempoPoint] = []
                if summary.tempoChanges[0].tick > 0, baseBpm > 0 {
                    points.append(DAWTempoPoint(timeSeconds: 0, beat: 0, bpm: baseBpm, shape: nil))
                }
                var prevBeat = 0.0
                var prevTime = 0.0
                var prevBpm = baseBpm
                for change in summary.tempoChanges.sorted(by: { $0.tick < $1.tick }) {
                    let beat = Double(max(0, change.tick)) / 960.0
                    let t = prevTime + (beat - prevBeat) * 60.0 / prevBpm
                    points.append(DAWTempoPoint(timeSeconds: t, beat: beat, bpm: change.bpm, shape: nil))
                    prevBeat = beat
                    prevTime = t
                    prevBpm = change.bpm
                }
                if points.count > 1 {
                    logicTempoMap = points
                }
            }
            let beatToSeconds: (Double) -> Double? = { beats in
                if logicTempoMap.count > 1 {
                    return DAWTempoMap(points: logicTempoMap).seconds(fromBeats: beats)
                }
                guard let bpm = tempo ?? summary.tempoChanges.first?.bpm, bpm > 0 else { return nil }
                return beats * 60.0 / bpm
            }
            if !summary.markers.isEmpty {
                for (i, marker) in summary.markers.enumerated() {
                    let beats = Double(marker.tick) / 960.0
                    logicMarkers.append(DAWMarker(
                        id: "logic-marker-\(i + 1)",
                        name: marker.name ?? "Marker \(i + 1)",
                        kind: "marker",
                        positionBeats: beats,
                        positionSeconds: beatToSeconds(beats),
                        endBeats: nil,
                        endSeconds: nil,
                        color: nil
                    ))
                }
            }
            // Time-signature changes: drop the initial signature and consecutive duplicates.
            let sortedSignatures = summary.timeSignatures.sorted { $0.tick < $1.tick }
            var previousSignature: LogicProjectDataTimeSignature? = sortedSignatures.first
            for ts in sortedSignatures.dropFirst() {
                if let prev = previousSignature, prev.numerator == ts.numerator, prev.denominator == ts.denominator { continue }
                previousSignature = ts
                let beats = Double(ts.tick) / 960.0
                logicTimeSignatureChanges.append(DAWTimeSignatureChange(beat: beats, timeSeconds: beatToSeconds(beats), numerator: ts.numerator, denominator: ts.denominator))
            }
            // Per-track note activity: pair a named qeSM track sequence with the qSvE note sequence
            // that shares its record idx.
            var notesByIdx: [Int: LogicProjectDataNoteSequence] = [:]
            for seq in summary.noteSequences where notesByIdx[seq.idx] == nil { notesByIdx[seq.idx] = seq }
            var usedTrackIndexes = Set<Int>()
            var trackTicks: [(trackId: String, name: String, ticks: [Int])] = []
            for seq in summary.trackSequences {
                var matchedIndex: Int? = nil
                for (i, n) in names.enumerated() where n == seq.name && !usedTrackIndexes.contains(i) {
                    matchedIndex = i
                    break
                }
                let trackId: String
                if let i = matchedIndex {
                    usedTrackIndexes.insert(i)
                    trackId = "logic-track-\(i + 1)"
                } else {
                    trackId = "logic-seq-\(seq.idx)"
                }
                let notes = notesByIdx[seq.idx]
                let ticks = notes?.noteTicks ?? []
                let firstBeat = ticks.first.map { Double($0) / 960.0 }
                let lastBeat = ticks.last.map { Double($0) / 960.0 }
                logicTrackActivity.append(DAWTrackNoteActivity(
                    trackId: trackId,
                    trackName: seq.name,
                    noteCount: notes?.noteCount ?? 0,
                    firstNoteBeat: firstBeat,
                    lastNoteBeat: lastBeat,
                    firstNoteSeconds: firstBeat.flatMap { beatToSeconds($0) },
                    lastNoteSeconds: lastBeat.flatMap { beatToSeconds($0) },
                    truncated: notes?.truncated ?? false
                ))
                if !ticks.isEmpty { trackTicks.append((trackId: trackId, name: seq.name, ticks: ticks)) }
            }
            if !summary.markers.isEmpty && !trackTicks.isEmpty {
                let sortedMarkers = summary.markers.sorted { $0.tick < $1.tick }
                for (i, marker) in sortedMarkers.enumerated() {
                    let startTick = marker.tick
                    let endTick: Int? = i + 1 < sortedMarkers.count ? sortedMarkers[i + 1].tick : nil
                    var active: [DAWMarkerSectionTrack] = []
                    for t in trackTicks {
                        let count: Int
                        if let end = endTick {
                            count = t.ticks.filter { $0 >= startTick && $0 < end }.count
                        } else {
                            count = t.ticks.filter { $0 >= startTick }.count
                        }
                        if count > 0 {
                            active.append(DAWMarkerSectionTrack(trackId: t.trackId, trackName: t.name, noteCount: count))
                        }
                    }
                    active.sort { a, b in
                        if a.noteCount != b.noteCount { return a.noteCount > b.noteCount }
                        return a.trackName < b.trackName
                    }
                    let startBeat = Double(startTick) / 960.0
                    let endBeat = endTick.map { Double($0) / 960.0 }
                    logicMarkerSections.append(DAWMarkerSectionActivity(
                        markerId: "logic-marker-\(i + 1)",
                        markerName: marker.name ?? "Marker \(i + 1)",
                        startBeat: startBeat,
                        endBeat: endBeat,
                        startSeconds: beatToSeconds(startBeat),
                        endSeconds: endBeat.flatMap { beatToSeconds($0) },
                        activeTracks: active
                    ))
                }
            }
        }
        let total = max(trackCount, names.count)
        var tracks: [DAWTrack] = []
        for i in 0..<total {
            let name = i < names.count ? names[i] : "Track \(i + 1)"
            tracks.append(DAWTrack(
                id: "logic-track-\(i + 1)",
                index: i + 1,
                name: name,
                type: "unknown",
                muted: false,
                soloed: false,
                armed: false,
                volumeDb: nil,
                volumeRaw: nil,
                pan: nil,
                color: nil,
                inputRouting: nil,
                outputRouting: nil,
                parentId: nil,
                folderDepth: nil,
                sends: [],
                plugins: [],
                clips: [],
                automation: [],
                peakDb: nil
            ))
        }
        if trackCount > 0 && names.isEmpty {
            warnings.append("DisplayState.plist/ProjectData에서 트랙 이름을 찾지 못해 1..\(trackCount) 자리 표시 이름을 사용합니다.")
        }
        let projectName = bundle.deletingPathExtension().lastPathComponent
        let mediaScan = LogicMediaScanner.scan(bundle: bundle)
        var allWarnings = warnings
        allWarnings.append(contentsOf: mediaScan.warnings)
        if let altName = altName, !altName.isEmpty {
            allWarnings.append("Logic alternative \(alt.lastPathComponent): \(altName)")
        }
        return DAWSession(
            adapterId: "logic",
            dawName: "Logic Pro",
            dawVersion: lastSavedFrom,
            source: "project_file",
            live: false,
            projectName: projectName,
            projectPath: bundle.path,
            projectFormat: "logicx",
            tempoBpm: tempo,
            timeSignature: timeSignature,
            sampleRateHz: sampleRate,
            playhead: nil,
            selection: nil,
            loop: nil,
            markers: logicMarkers,
            master: nil,
            tracks: tracks,
            transport: nil,
            warnings: allWarnings,
            tempoMap: logicTempoMap,
            mediaFiles: mediaScan.files,
            mediaFilesTruncated: mediaScan.truncated,
            bundledMidi: mediaScan.midi,
            keySignature: keySignature,
            mixerStrips: (projectSummary?.channelStripNames.isEmpty == false) ? projectSummary?.channelStripNames : nil,
            timeSignatureChanges: logicTimeSignatureChanges,
            trackActivity: logicTrackActivity.isEmpty ? nil : logicTrackActivity,
            markerSectionActivity: logicMarkerSections.isEmpty ? nil : logicMarkerSections
        )
    }

    private static func nameFromTrackDictionary(_ dict: [String: Any]) -> String? {
        for key in ["Name", "TrackName", "UserName", "EffectiveName", "Title"] {
            if let s = dict[key] as? String, !s.isEmpty { return s }
        }
        return nil
    }

    static func extractTrackNames(from root: Any) -> [String] {
        func search(_ value: Any, depth: Int) -> [String] {
            if depth > 8 { return [] }
            if let dict = value as? [String: Any] {
                for (key, child) in dict {
                    let lower = key.lowercased()
                    if lower.contains("track"), let arr = child as? [Any] {
                        var collected: [String] = []
                        for item in arr {
                            if let s = item as? String, !s.isEmpty {
                                collected.append(s)
                            } else if let d = item as? [String: Any], let n = nameFromTrackDictionary(d) {
                                collected.append(n)
                            }
                        }
                        if !collected.isEmpty { return collected }
                    }
                }
                for (_, child) in dict {
                    let found = search(child, depth: depth + 1)
                    if !found.isEmpty { return found }
                }
            } else if let arr = value as? [Any] {
                for item in arr {
                    let found = search(item, depth: depth + 1)
                    if !found.isEmpty { return found }
                }
            }
            return []
        }
        return search(root, depth: 0)
    }
}

// MARK: - Logic adapter (bundle + running process detection)

public final class LogicAdapter {
    public let projectPath: String?
    private let detector: LogicProcessDetecting

    public init(projectPath: String?, detector: LogicProcessDetecting = DefaultLogicProcessDetector()) {
        self.projectPath = projectPath
        self.detector = detector
    }

    public func load() -> DAWLoadResult {
        let processInfo = detector.detect()
        var candidate: String? = nil
        if let p = projectPath, !p.isEmpty {
            candidate = alExpandPathURL(p).path
        } else if processInfo.running, let open = processInfo.openProjectPaths.first {
            candidate = open
        }

        if let path = candidate {
            let url = URL(fileURLWithPath: path)
            let exists = FileManager.default.fileExists(atPath: path)
            if exists {
                do {
                    let session = try LogicProjectParser.parse(bundleURL: url)
                    let diag: [String: Any] = [
                        "project_path": session.projectPath ?? path,
                        "alternative": "000",
                        "logic_process_running": processInfo.running,
                        "logic_process_ids": processInfo.processIdentifiers.map { Int($0) },
                        "open_logicx_paths": processInfo.openProjectPaths,
                        "extracted": ["tempo", "time_signature", "time_signature_changes", "sample_rate", "track_count", "track_names", "key_signature", "mixer_strips", "markers", "tempo_changes", "track_activity", "logic_version", "media_files", "bundled_midi"],
                        "media_file_count": session.mediaFiles?.count ?? 0,
                        "bundled_midi_count": session.bundledMidi?.count ?? 0,
                        "key_signature": session.keySignature ?? NSNull(),
                        "mixer_strip_count": session.mixerStrips?.count ?? 0,
                        "marker_count": session.markers.count,
                        "tempo_map_count": session.tempoMap.count,
                        "time_signature_change_count": session.timeSignatureChanges.count,
                        "track_activity_count": session.trackActivity?.count ?? 0,
                        "marker_section_count": session.markerSectionActivity?.count ?? 0,
                        "not_extracted": ["ProjectData: plugins", "clips", "audio_regions_gRuA", "midi_note_details", "automation", "playhead"]
                    ]
                    let probe = DAWAdapterProbe(
                        id: "logic",
                        name: "Logic Pro",
                        connected: true,
                        state: "connected",
                        source: "project_file",
                        projectPath: session.projectPath ?? path,
                        live: false,
                        message: nil,
                        diagnostics: diag,
                        dataCapabilities: DAWDataCapabilities.logic
                    )
                    return DAWLoadResult(session: session, probe: probe, warnings: session.warnings)
                } catch {
                    let probe = DAWAdapterProbe(
                        id: "logic",
                        name: "Logic Pro",
                        connected: false,
                        state: "parse_error",
                        source: nil,
                        projectPath: path,
                        live: false,
                        message: "Logic .logicx 번들을 파싱하지 못했습니다: \(error)",
                        diagnostics: [
                            "project_path": path,
                            "logic_process_running": processInfo.running,
                            "expected_layout": ["Resources/ProjectInformation.plist", "Alternatives/000/MetaData.plist", "Alternatives/000/DisplayState.plist"]
                        ],
                        dataCapabilities: DAWDataCapabilities.logic
                    )
                    return DAWLoadResult(session: nil, probe: probe, warnings: [])
                }
            } else {
                let probe = DAWAdapterProbe(
                    id: "logic",
                    name: "Logic Pro",
                    connected: false,
                    state: "project_file_missing",
                    source: nil,
                    projectPath: path,
                    live: false,
                    message: "Logic 프로젝트(.logicx)를 찾을 수 없습니다: \(path)",
                    diagnostics: [
                        "project_path": path,
                        "logic_process_running": processInfo.running,
                        "requirements": [
                            "AUDITORY_LINK_DAW_PROJECT 또는 daw.json logicProject에 .logicx 번들 경로 지정",
                            "또는 Logic Pro를 실행 중이면 열린 프로젝트를 lsof로 감지"
                        ]
                    ],
                    dataCapabilities: DAWDataCapabilities.logic
                )
                return DAWLoadResult(session: nil, probe: probe, warnings: [])
            }
        }

        let state: String
        let message: String
        if processInfo.running {
            state = "not_configured"
            message = "Logic Pro 프로세스는 실행 중이지만 열린 .logicx 프로젝트 파일을 찾지 못했습니다. 프로젝트 경로를 지정하세요."
        } else {
            state = "not_running"
            message = "Logic Pro 프로세스가 감지되지 않았고 .logicx 프로젝트 경로도 설정되지 않았습니다."
        }
        let probe = DAWAdapterProbe(
            id: "logic",
            name: "Logic Pro",
            connected: false,
            state: state,
            source: nil,
            projectPath: projectPath,
            live: false,
            message: message,
            diagnostics: [
                "logic_process_running": processInfo.running,
                "bundle_ids": ["com.apple.logic10", "com.apple.logicpro"],
                "requirements": [
                    "AUDITORY_LINK_DAW_PROJECT 또는 daw.json logicProject에 .logicx 번들 경로 지정",
                    "또는 Logic Pro 실행 중 열린 프로젝트 파일(lsof)을 감지"
                ]
            ],
            dataCapabilities: DAWDataCapabilities.logic
        )
        return DAWLoadResult(session: nil, probe: probe, warnings: [])
    }
}
