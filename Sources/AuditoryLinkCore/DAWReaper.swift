import Foundation

// MARK: - RPP tokenizer / block tree

public enum RPPEntry {
    case field(String, [String])
    case block(RPPBlock)
    case raw(String)
}

public struct RPPBlock {
    public let tag: String
    public let headerArgs: [String]
    public let entries: [RPPEntry]

    public init(tag: String, headerArgs: [String], entries: [RPPEntry]) {
        self.tag = tag
        self.headerArgs = headerArgs
        self.entries = entries
    }

    public func fieldValues(_ key: String) -> [[String]] {
        let upper = key.uppercased()
        var out: [[String]] = []
        for entry in entries {
            if case .field(let k, let args) = entry, k.uppercased() == upper {
                out.append(args)
            }
        }
        return out
    }

    public func firstField(_ key: String) -> [String]? {
        return fieldValues(key).first
    }

    public func childBlocks(_ tag: String? = nil) -> [RPPBlock] {
        var out: [RPPBlock] = []
        for entry in entries {
            if case .block(let b) = entry {
                if tag == nil || b.tag.uppercased() == tag!.uppercased() {
                    out.append(b)
                }
            }
        }
        return out
    }
}

public enum RPPParser {
    public static func tokenize(_ line: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var hasToken = false
        var quote: Character? = nil
        for ch in line {
            if let q = quote {
                if ch == q {
                    quote = nil
                } else {
                    current.append(ch)
                }
                hasToken = true
            } else if ch == "\"" || ch == "'" || ch == "`" {
                quote = ch
                hasToken = true
            } else if ch == " " || ch == "\t" {
                if hasToken {
                    tokens.append(current)
                    current = ""
                    hasToken = false
                }
            } else {
                current.append(ch)
                hasToken = true
            }
        }
        if hasToken { tokens.append(current) }
        return tokens
    }

    static func parseOpen(_ line: String) throws -> (tag: String, args: [String]) {
        var s = line.trimmingCharacters(in: .whitespaces)
        guard s.hasPrefix("<") else {
            throw DAWParseError.invalidFormat("RPP block must start with '<': \(line.prefix(60))")
        }
        s.removeFirst()
        var tag = ""
        var idx = s.startIndex
        while idx < s.endIndex {
            let ch = s[idx]
            if ch.isLetter || ch.isNumber || ch == "_" {
                tag.append(ch)
                idx = s.index(after: idx)
            } else {
                break
            }
        }
        guard !tag.isEmpty else {
            throw DAWParseError.invalidFormat("RPP block has no tag: \(line.prefix(60))")
        }
        let rest = idx < s.endIndex ? String(s[idx...]) : ""
        return (tag, tokenize(rest))
    }

    public static func parse(_ text: String) throws -> RPPBlock {
        let rawLines = text.components(separatedBy: "\n")
        let lines = rawLines.map { $0.hasSuffix("\r") ? String($0.dropLast()) : $0 }
        var index = 0
        while index < lines.count {
            let trimmed = lines[index].trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                index += 1
                continue
            }
            guard trimmed.hasPrefix("<") else {
                throw DAWParseError.invalidFormat("first non-empty RPP line is not a block: \(trimmed.prefix(80))")
            }
            let open = try parseOpen(trimmed)
            index += 1
            return try parseBlock(tag: open.tag, args: open.args, lines: lines, index: &index)
        }
        throw DAWParseError.invalidFormat("empty RPP file")
    }

    private static func parseBlock(tag: String, args: [String], lines: [String], index: inout Int) throws -> RPPBlock {
        var entries: [RPPEntry] = []
        while index < lines.count {
            let line = lines[index]
            index += 1
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            if trimmed == ">" {
                return RPPBlock(tag: tag, headerArgs: args, entries: entries)
            }
            if trimmed.hasPrefix("<") {
                let open = try parseOpen(trimmed)
                let child = try parseBlock(tag: open.tag, args: open.args, lines: lines, index: &index)
                entries.append(.block(child))
            } else if trimmed.hasPrefix("|") {
                entries.append(.raw(String(trimmed.dropFirst())))
            } else {
                let toks = tokenize(trimmed)
                if let first = toks.first {
                    entries.append(.field(first, Array(toks.dropFirst())))
                }
            }
        }
        // Tolerate a truncated file: return the block as parsed so far.
        return RPPBlock(tag: tag, headerArgs: args, entries: entries)
    }
}

// MARK: - Small parsing helpers

func rppInt(_ args: [String], _ i: Int) -> Int? {
    guard i >= 0, i < args.count else { return nil }
    let s = args[i].trimmingCharacters(in: .whitespaces)
    if let v = Int(s) { return v }
    if s.lowercased().hasPrefix("0x") { return Int(s.dropFirst(2), radix: 16) }
    if let d = Double(s) { return Int(d) }
    return nil
}

func rppDouble(_ args: [String], _ i: Int) -> Double? {
    guard i >= 0, i < args.count else { return nil }
    return Double(args[i].trimmingCharacters(in: .whitespaces))
}

func rppNormalizeGUID(_ raw: String) -> String {
    var s = raw.trimmingCharacters(in: .whitespaces)
    if s.hasPrefix("{") { s.removeFirst() }
    if s.hasSuffix("}") { s.removeLast() }
    return s
}

private func rppExtractTrailingParenthetical(_ raw: String) -> String? {
    let s = raw.trimmingCharacters(in: .whitespaces)
    guard s.hasSuffix(")"), let open = s.lastIndex(of: "(") else { return nil }
    let inner = s[s.index(after: open)..<s.index(before: s.endIndex)].trimmingCharacters(in: .whitespaces)
    return inner.isEmpty ? nil : inner
}

private func rppRemoveTrailingParenthetical(_ raw: String) -> String {
    let s = raw.trimmingCharacters(in: .whitespaces)
    guard s.hasSuffix(")"), let open = s.lastIndex(of: "(") else { return s }
    return String(s[..<open]).trimmingCharacters(in: .whitespaces)
}

private func rppInputRouting(_ recArgs: [String]) -> String? {
    guard let code = rppInt(recArgs, 1) else { return nil }
    if code == -1 { return "none" }
    if code >= 1 && code <= 16 { return "mono \(code)" }
    if code >= 1024 && code < 5056 {
        let pair = (code - 1024) / 2 + 1
        return "stereo \(pair)/\(pair + 1)"
    }
    if code == 5056 { return "virtual_midi_keyboard" }
    if code >= 5057 && code <= 5072 { return "midi_channel_\(code - 5056)" }
    if code == 5088 { return "all_midi_inputs" }
    if code >= 5089 && code <= 5104 { return "midi_channel_\(code - 5088)" }
    return "input_\(code)"
}

// MARK: - REAPER project (.rpp) parser

public enum REAPERProjectParser {
    private static let pluginTags: Set<String> = ["VST", "VSTI", "VST3", "VST3I", "AU", "AUI", "JS", "CLAP", "CLAPI", "LV2", "DX", "DXI"]
    private static let envelopeTags: Set<String> = [
        "VOLENV", "VOLENV2", "VOLENV3", "PANENV", "PANENV2", "MUTEENV", "WIDTHENV", "WIDTHENV2",
        "DUALPANENV", "DUALPANENVL", "DUALPANENV2", "DUALPANENVL2", "AUXVOLENV", "AUXPANENV", "AUXMUTEENV",
        "TEMPOENVEX", "MASTERVOLENV", "MASTERVOLENV2", "MASTERVOLENV3", "MASTERPANENV", "MASTERPANENV2",
        "MASTERWIDTHENV", "MASTERWIDTHENV2"
    ]

    public static func parse(url: URL) throws -> DAWSession {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw DAWParseError.fileNotFound(url.path)
        }
        guard let data = try? Data(contentsOf: url) else {
            throw DAWParseError.unreadable(url.path)
        }
        guard let text = String(data: data, encoding: .utf8) else {
            throw DAWParseError.invalidFormat("RPP is not UTF-8 text")
        }
        return try parse(text: text, filePath: url.path)
    }

    public static func parse(text: String, filePath: String? = nil) throws -> DAWSession {
        let root = try RPPParser.parse(text)
        guard root.tag.uppercased() == "REAPER_PROJECT" else {
            throw DAWParseError.invalidFormat("not a REAPER project (root <\(root.tag)>)")
        }
        let version = root.headerArgs.count >= 2 ? root.headerArgs[1] : nil
        let fileURL = filePath.map { URL(fileURLWithPath: $0) }
        let baseName = fileURL?.deletingPathExtension().lastPathComponent
        let title = root.firstField("TITLE")?.joined(separator: " ")
        let projectName: String
        if let t = title, !t.isEmpty {
            projectName = t
        } else if let b = baseName, !b.isEmpty {
            projectName = b
        } else {
            projectName = "Untitled"
        }

        var tempo = 120.0
        var timeSig = DAWTimeSignature(numerator: 4, denominator: 4)
        if let t = root.firstField("TEMPO") {
            if let bpm = rppDouble(t, 0), bpm > 0 { tempo = bpm }
            if let n = rppInt(t, 1), n > 0 { timeSig.numerator = n }
            if let d = rppInt(t, 2), d > 0 { timeSig.denominator = d }
        }
        // v0.5: tempo map — REAPER stores tempo markers / tempo envelope points in <TEMPOENVEX>
        // as `PT <time_seconds> <bpm> <shape> ...`. The root `TEMPO` line is the base tempo.
        var rawTempoPoints: [(time: Double, bpm: Double, shape: Int?)] = []
        for env in root.childBlocks("TEMPOENVEX") {
            for pt in env.fieldValues("PT") {
                guard let t = rppDouble(pt, 0), let bpm = rppDouble(pt, 1) else { continue }
                rawTempoPoints.append((time: t, bpm: bpm, shape: rppInt(pt, 2)))
            }
        }
        let tempoMap = DAWTempoMap(baseBpm: tempo, rawPoints: rawTempoPoints)
        func beatsFromSeconds(_ s: Double) -> Double { return tempoMap.beats(fromSeconds: s) }

        var sampleRate: Double? = nil
        if let sr = root.firstField("SAMPLERATE"), let v = rppDouble(sr, 0), v > 0 {
            sampleRate = v
        }

        var playhead: DAWPlayhead? = nil
        if let cursor = root.firstField("CURSOR"), let sec = rppDouble(cursor, 0) {
            playhead = DAWPlayhead(beat: beatsFromSeconds(sec), seconds: sec)
        }

        var selection: DAWRange? = nil
        var loopStartSec: Double? = nil
        var loopEndSec: Double? = nil
        if let sel = root.firstField("SELECTION"), let s = rppDouble(sel, 0), let e = rppDouble(sel, 1) {
            selection = DAWRange(startBeat: beatsFromSeconds(s), endBeat: beatsFromSeconds(e), startSeconds: s, endSeconds: e)
            loopStartSec = s
            loopEndSec = e
        }
        let loopOn = (rppInt(root.firstField("LOOP") ?? [], 0) ?? 0) != 0
        let loop = DAWLoopInfo(
            enabled: loopOn,
            startBeat: loopStartSec.map { beatsFromSeconds($0) },
            endBeat: loopEndSec.map { beatsFromSeconds($0) },
            startSeconds: loopStartSec,
            endSeconds: loopEndSec
        )

        let markers = parseMarkers(root: root, beatsFromSeconds: beatsFromSeconds)
        let master = parseMaster(root: root, tempoMap: tempoMap)
        let trackBlocks = root.childBlocks("TRACK")

        var tracks: [DAWTrack] = []
        var auxRecvs: [[[String]]] = []
        var openFolderIds: [String] = []
        for (i, tb) in trackBlocks.enumerated() {
            let parsed = parseTrack(
                tb,
                index: i + 1,
                tempoMap: tempoMap,
                parentId: openFolderIds.last,
                folderDepth: openFolderIds.count
            )
            tracks.append(parsed.track)
            auxRecvs.append(parsed.auxRecv)
            if parsed.isFolderStart {
                openFolderIds.append(parsed.track.id)
            }
            if parsed.isFolderEnd && !openFolderIds.isEmpty {
                openFolderIds.removeLast()
            }
        }

        // REAPER stores sends as AUXRECV on the destination track (source track index is 0-based).
        for (destIdx, recvs) in auxRecvs.enumerated() {
            guard destIdx < tracks.count else { continue }
            for args in recvs {
                guard let sourceZero = rppInt(args, 0), sourceZero >= 0, sourceZero < tracks.count, sourceZero != destIdx else { continue }
                let mode = rppInt(args, 1) ?? 0
                let vol = rppDouble(args, 2) ?? 1.0
                let muted = (rppInt(args, 4) ?? 0) != 0
                let dest = tracks[destIdx]
                let modeStr: String
                switch mode {
                case 0: modeStr = "post_fader"
                case 1: modeStr = "pre_fx"
                case 3: modeStr = "pre_fader"
                default: modeStr = "mode_\(mode)"
                }
                let send = DAWSend(
                    destination: dest.name.isEmpty ? dest.id : dest.name,
                    destinationTrackId: dest.id,
                    destinationIndex: dest.index,
                    levelDb: alLinearToDb(vol),
                    levelRaw: vol,
                    mode: modeStr,
                    preFader: mode != 0,
                    muted: muted
                )
                tracks[sourceZero].sends.append(send)
            }
        }

        return DAWSession(
            adapterId: "reaper",
            dawName: "REAPER",
            dawVersion: version,
            source: "project_file",
            live: false,
            projectName: projectName,
            projectPath: filePath,
            projectFormat: "rpp",
            tempoBpm: tempoMap.baseBpm,
            timeSignature: timeSig,
            sampleRateHz: sampleRate,
            playhead: playhead,
            selection: selection,
            loop: loop,
            markers: markers,
            master: master,
            tracks: tracks,
            transport: nil,
            warnings: [],
            tempoMap: tempoMap.points
        )
    }

    private static func parseMarkers(root: RPPBlock, beatsFromSeconds: (Double) -> Double) -> [DAWMarker] {
        struct RawMarker {
            var number: Int
            var pos: Double
            var name: String
            var flags: Int
            var color: String?
            var id: String?
        }
        var raw: [RawMarker] = []
        for args in root.fieldValues("MARKER") {
            guard args.count >= 2 else { continue }
            let number = rppInt(args, 0) ?? 0
            let pos = rppDouble(args, 1) ?? 0
            let name = args.count > 2 ? args[2] : ""
            let flags = rppInt(args, 3) ?? 0
            var color: String? = nil
            if args.count > 4, let c = rppInt(args, 4), c > 0 {
                let flagChar = args.count > 6 ? args[6].uppercased() : "R"
                if flagChar == "B" {
                    color = alRGBColorHex(c & 0xFFFFFF)
                } else {
                    color = alReaperColorHex(c)
                }
            }
            var id: String? = nil
            if args.count > 7 {
                id = rppNormalizeGUID(args[7])
            }
            raw.append(RawMarker(number: number, pos: pos, name: name, flags: flags, color: color, id: id))
        }
        var out: [DAWMarker] = []
        var regionStarts: [Int: RawMarker] = [:]
        for r in raw {
            let isRegion = (r.flags & 1) != 0
            if isRegion {
                if r.name.isEmpty, let start = regionStarts.removeValue(forKey: r.number) {
                    let id = (start.id?.isEmpty == false) ? start.id! : "reaper-region-\(r.number)"
                    out.append(DAWMarker(
                        id: id,
                        name: start.name,
                        kind: "region",
                        positionBeats: beatsFromSeconds(start.pos),
                        positionSeconds: start.pos,
                        endBeats: beatsFromSeconds(r.pos),
                        endSeconds: r.pos,
                        color: start.color
                    ))
                } else {
                    regionStarts[r.number] = r
                }
            } else {
                let id = (r.id?.isEmpty == false) ? r.id! : "reaper-marker-\(r.number)"
                out.append(DAWMarker(
                    id: id,
                    name: r.name,
                    kind: "marker",
                    positionBeats: beatsFromSeconds(r.pos),
                    positionSeconds: r.pos,
                    color: r.color
                ))
            }
        }
        for (number, start) in regionStarts {
            let id = (start.id?.isEmpty == false) ? start.id! : "reaper-region-\(number)"
            out.append(DAWMarker(
                id: id,
                name: start.name,
                kind: "region",
                positionBeats: beatsFromSeconds(start.pos),
                positionSeconds: start.pos,
                color: start.color
            ))
        }
        out.sort { ($0.positionSeconds ?? 0) < ($1.positionSeconds ?? 0) }
        return out
    }

    private static func parseMaster(root: RPPBlock, tempoMap: DAWTempoMap) -> DAWTrack? {
        let volArgs = root.firstField("MASTER_VOLUME") ?? root.firstField("MASTERVOLUME") ?? []
        let vol = rppDouble(volArgs, 0)
        let pan = rppDouble(volArgs, 1)
        let ms = rppInt(root.firstField("MASTERMUTESOLO") ?? [], 0) ?? 0
        let muted = (ms & 1) != 0
        let soloed = (ms & 2) != 0
        var plugins: [DAWPlugin] = []
        var automation: [DAWAutomationLane] = []
        for block in root.childBlocks() {
            let t = block.tag.uppercased()
            if t == "MASTERFXLIST" || t == "MASTERFXCHAIN" {
                let parsed = parseFXChain(block, tempoMap: tempoMap)
                plugins.append(contentsOf: parsed.plugins)
                automation.append(contentsOf: parsed.automation)
                for inner in block.childBlocks("FXCHAIN") {
                    let p2 = parseFXChain(inner, tempoMap: tempoMap)
                    plugins.append(contentsOf: p2.plugins)
                    automation.append(contentsOf: p2.automation)
                }
            } else if envelopeTags.contains(t) && t.hasPrefix("MASTER") {
                if let lane = parseEnvelope(block, tempoMap: tempoMap) {
                    automation.append(lane)
                }
            }
        }
        let hasMaster = vol != nil || root.firstField("MASTERMUTESOLO") != nil || root.firstField("MASTER_FX") != nil || !plugins.isEmpty
        guard hasMaster else { return nil }
        let color: String? = root.firstField("MASTERPEAKCOL").flatMap { args -> String? in
            guard let v = rppInt(args, 0) else { return nil }
            return alReaperColorHex(v)
        }
        let masterFxOn = (rppInt(root.firstField("MASTER_FX") ?? [], 0) ?? 1) != 0
        if !masterFxOn {
            for i in plugins.indices { plugins[i].bypassed = true }
        }
        return DAWTrack(
            id: "master",
            index: 0,
            name: "Master",
            type: "master",
            muted: muted,
            soloed: soloed,
            armed: false,
            volumeDb: vol.flatMap { alLinearToDb($0) },
            volumeRaw: vol,
            pan: pan,
            color: color,
            inputRouting: nil,
            outputRouting: "hardware",
            parentId: nil,
            folderDepth: 0,
            sends: [],
            plugins: plugins,
            clips: [],
            automation: automation,
            peakDb: nil
        )
    }

    private static func parseTrack(_ block: RPPBlock, index: Int, tempoMap: DAWTempoMap, parentId: String?, folderDepth: Int) -> (track: DAWTrack, auxRecv: [[String]], isFolderStart: Bool, isFolderEnd: Bool) {
        let headerGUID = block.headerArgs.first ?? ""
        let trackIdField = block.firstField("TRACKID")?.first
        let rawId = rppNormalizeGUID(trackIdField ?? headerGUID)
        let id = rawId.isEmpty ? "track-\(index)" : rawId
        let name = block.firstField("NAME")?.joined(separator: " ") ?? ""
        let volpan = block.firstField("VOLPAN") ?? []
        let volLinear = rppDouble(volpan, 0)
        let pan = rppDouble(volpan, 1)
        let mutesolo = block.firstField("MUTESOLO") ?? []
        let muted = (rppInt(mutesolo, 0) ?? 0) != 0
        let soloed = (rppInt(mutesolo, 1) ?? 0) != 0
        let rec = block.firstField("REC") ?? []
        let armed = (rppInt(rec, 0) ?? 0) != 0
        let inputRouting = rppInputRouting(rec)
        let mainsend = block.firstField("MAINSEND") ?? []
        let mainsendOn = (rppInt(mainsend, 0) ?? 1) != 0
        let hasHwOut = !block.fieldValues("HWOUT").isEmpty
        var outParts: [String] = []
        if mainsendOn { outParts.append("master") }
        if hasHwOut { outParts.append("hardware") }
        let outputRouting = outParts.isEmpty ? "none" : outParts.joined(separator: "+")
        var color: String? = nil
        if let pc = block.firstField("PEAKCOL"), let v = rppInt(pc, 0) {
            color = alReaperColorHex(v)
        }

        var plugins: [DAWPlugin] = []
        var automation: [DAWAutomationLane] = []
        for fx in block.childBlocks("FXCHAIN") {
            let parsed = parseFXChain(fx, tempoMap: tempoMap)
            plugins.append(contentsOf: parsed.plugins)
            automation.append(contentsOf: parsed.automation)
        }
        for child in block.childBlocks() where envelopeTags.contains(child.tag.uppercased()) {
            if let lane = parseEnvelope(child, tempoMap: tempoMap) {
                automation.append(lane)
            }
        }

        var clips: [DAWClip] = []
        var itemCounter = 0
        for item in block.childBlocks("ITEM") {
            itemCounter += 1
            clips.append(parseItem(item, index: itemCounter, tempoMap: tempoMap))
        }

        let auxRecv = block.fieldValues("AUXRECV")
        let isbus = block.firstField("ISBUS") ?? []
        let isFolderStart = (rppInt(isbus, 0) ?? 0) == 1
        let isFolderEnd = (rppInt(isbus, 0) ?? 0) == 2
        let hasMidiClip = clips.contains { $0.type == "midi" }
        let hasAudioClip = clips.contains { $0.type == "audio" }
        var type = "audio"
        if isFolderStart {
            type = "bus"
        } else if hasMidiClip {
            type = plugins.isEmpty ? "midi" : "instrument"
        } else if !hasAudioClip && !auxRecv.isEmpty {
            type = "bus"
        } else if hasAudioClip {
            type = "audio"
        } else if !clips.isEmpty {
            type = clips[0].type
        }

        let track = DAWTrack(
            id: id,
            index: index,
            name: name,
            type: type,
            muted: muted,
            soloed: soloed,
            armed: armed,
            volumeDb: volLinear.flatMap { alLinearToDb($0) },
            volumeRaw: volLinear,
            pan: pan,
            color: color,
            inputRouting: inputRouting,
            outputRouting: outputRouting,
            parentId: parentId,
            folderDepth: folderDepth,
            sends: [],
            plugins: plugins,
            clips: clips,
            automation: automation,
            peakDb: nil
        )
        return (track, auxRecv, isFolderStart, isFolderEnd)
    }

    private static func parseFXChain(_ block: RPPBlock, tempoMap: DAWTempoMap) -> (plugins: [DAWPlugin], automation: [DAWAutomationLane]) {
        var plugins: [DAWPlugin] = []
        var automation: [DAWAutomationLane] = []
        var pendingBypass = false
        var pendingOffline: Bool? = nil
        var currentIndex: Int? = nil
        for entry in block.entries {
            switch entry {
            case .field(let key, let args):
                let k = key.uppercased()
                if k == "BYPASS" {
                    pendingBypass = (rppInt(args, 0) ?? 0) != 0
                    pendingOffline = args.count > 1 ? ((rppInt(args, 1) ?? 0) != 0) : nil
                } else if k == "PRESETNAME" {
                    if let i = currentIndex, !args.isEmpty {
                        let preset = args.joined(separator: " ")
                        if !preset.isEmpty { plugins[i].presetName = preset }
                    }
                }
            case .block(let child):
                let tag = child.tag.uppercased()
                if pluginTags.contains(tag) {
                    var plugin = parsePluginBlock(child, bypassed: pendingBypass, offline: pendingOffline)
                    plugin.bypassed = pendingBypass
                    plugin.offline = pendingOffline
                    plugins.append(plugin)
                    currentIndex = plugins.count - 1
                    pendingBypass = false
                    pendingOffline = nil
                } else if tag == "PARMENV" {
                    if let i = currentIndex, let parsed = parseParmEnv(child, pluginName: plugins[i].name, tempoMap: tempoMap) {
                        plugins[i].parameters.append(parsed.parameter)
                        automation.append(parsed.lane)
                    }
                }
            case .raw:
                continue
            }
        }
        return (plugins, automation)
    }

    private static func parsePluginBlock(_ block: RPPBlock, bypassed: Bool, offline: Bool?) -> DAWPlugin {
        let tag = block.tag.uppercased()
        let args = block.headerArgs
        if tag == "JS" {
            let file = args.count > 0 ? args[0] : nil
            let display = args.count > 1 ? args[1] : ""
            let name = display.isEmpty ? (file ?? "JS FX") : display
            var params: [DAWPluginParameter] = []
            var sliderIndex = 0
            for entry in block.entries {
                var tokens: [String] = []
                switch entry {
                case .raw(let line):
                    tokens = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
                case .field(let key, let fargs):
                    if Double(key) != nil || key == "-" {
                        tokens = [key] + fargs
                    } else {
                        continue
                    }
                case .block:
                    continue
                }
                for tok in tokens {
                    if tok == "-" {
                        sliderIndex += 1
                        continue
                    }
                    if let v = Double(tok) {
                        params.append(DAWPluginParameter(index: sliderIndex, name: "slider\(sliderIndex + 1)", value: v))
                    }
                    sliderIndex += 1
                }
            }
            return DAWPlugin(name: name, manufacturer: "Cockos", format: "JS", bypassed: bypassed, offline: offline, isInstrument: false, customName: nil, file: file, presetName: nil, parameters: params)
        }
        let rawName = args.count > 0 ? args[0] : ""
        let fileName: String? = args.count > 1 ? args[1] : nil
        let displayField = args.count > 3 ? args[3] : ""
        var format = tag
        var isInstrument = false
        let lower = rawName.lowercased()
        if lower.hasPrefix("vst3i:") { format = "VST3"; isInstrument = true }
        else if lower.hasPrefix("vst3:") { format = "VST3" }
        else if lower.hasPrefix("vsti:") { format = "VST"; isInstrument = true }
        else if lower.hasPrefix("vst:") { format = "VST" }
        else if lower.hasPrefix("aui:") { format = "AU"; isInstrument = true }
        else if lower.hasPrefix("au:") { format = "AU" }
        else if lower.hasPrefix("clapi:") { format = "CLAP"; isInstrument = true }
        else if lower.hasPrefix("clap:") { format = "CLAP" }
        else if lower.hasPrefix("aax:") { format = "AAX" }
        else if lower.hasPrefix("lv2:") { format = "LV2" }
        else if lower.hasPrefix("js:") { format = "JS" }
        else if tag == "VSTI" || tag == "VST3I" || tag == "AUI" || tag == "CLAPI" { isInstrument = true }
        var stripped = rawName
        if let colon = rawName.firstIndex(of: ":") {
            let prefix = rawName[..<colon].lowercased()
            let known: Set<String> = ["vst3i", "vst3", "vsti", "vst", "aui", "au", "clap", "clapi", "aax", "lv2", "js", "dx", "dxi"]
            if known.contains(prefix) {
                stripped = String(rawName[rawName.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            }
        }
        let manufacturer = rppExtractTrailingParenthetical(rawName) ?? rppExtractTrailingParenthetical(stripped)
        let strippedNoMfr = rppRemoveTrailingParenthetical(stripped)
        var name = displayField.isEmpty ? strippedNoMfr : displayField
        if name.isEmpty { name = stripped.isEmpty ? rawName : stripped }
        return DAWPlugin(name: name, manufacturer: manufacturer, format: format, bypassed: bypassed, offline: offline, isInstrument: isInstrument, customName: nil, file: fileName, presetName: nil, parameters: [])
    }

    private static func parseParmEnv(_ block: RPPBlock, pluginName: String, tempoMap: DAWTempoMap) -> (parameter: DAWPluginParameter, lane: DAWAutomationLane)? {
        let args = block.headerArgs
        guard !args.isEmpty else { return nil }
        let idxToken = args[0].split(separator: ":").first.map(String.init) ?? ""
        let index = Int(idxToken) ?? 0
        let minValue = args.count > 1 ? Double(args[1]) : nil
        let maxValue = args.count > 2 ? Double(args[2]) : nil
        let center = args.count > 3 ? Double(args[3]) : nil
        var paramName = args.count > 4 ? args[4...].joined(separator: " ") : ""
        if paramName.isEmpty { paramName = "param \(index)" }
        let act = block.firstField("ACT") ?? []
        let enabled = (rppInt(act, 0) ?? 1) != 0
        let eg = block.firstField("EGUID")?.first
        var points: [DAWAutomationPoint] = []
        for pt in block.fieldValues("PT") {
            guard let t = rppDouble(pt, 0), let v = rppDouble(pt, 1) else { continue }
            points.append(DAWAutomationPoint(timeBeats: tempoMap.beats(fromSeconds: t), timeSeconds: t, value: v, shape: rppInt(pt, 2)))
        }
        let value = center ?? points.last?.value
        let param = DAWPluginParameter(index: index, name: paramName, value: value, minValue: minValue, maxValue: maxValue, defaultValue: center)
        let lane = DAWAutomationLane(
            id: eg.map { rppNormalizeGUID($0) },
            name: "\(pluginName): \(paramName)",
            targetId: args[0],
            enabled: enabled,
            points: points
        )
        return (param, lane)
    }

    private static func parseEnvelope(_ block: RPPBlock, tempoMap: DAWTempoMap) -> DAWAutomationLane? {
        let tag = block.tag.uppercased()
        let nameMap: [String: String] = [
            "VOLENV": "volume_pre_fx", "VOLENV2": "volume", "VOLENV3": "trim_volume",
            "PANENV": "pan_pre_fx", "PANENV2": "pan", "MUTEENV": "mute",
            "WIDTHENV": "width", "WIDTHENV2": "width",
            "DUALPANENV": "pan_left", "DUALPANENVL": "pan_left", "DUALPANENV2": "pan_left", "DUALPANENVL2": "pan_left",
            "TEMPOENVEX": "tempo", "AUXVOLENV": "send_volume", "AUXPANENV": "send_pan", "AUXMUTEENV": "send_mute",
            "MASTERVOLENV": "master_volume", "MASTERVOLENV2": "master_volume", "MASTERVOLENV3": "master_trim_volume",
            "MASTERPANENV": "master_pan", "MASTERPANENV2": "master_pan",
            "MASTERWIDTHENV": "master_width", "MASTERWIDTHENV2": "master_width"
        ]
        var name = nameMap[tag] ?? tag.lowercased()
        if let custom = block.firstField("NAME")?.joined(separator: " "), !custom.isEmpty {
            name = custom
        }
        let act = block.firstField("ACT") ?? []
        let enabled = (rppInt(act, 0) ?? 1) != 0
        let eg = block.firstField("EGUID")?.first
        var points: [DAWAutomationPoint] = []
        for pt in block.fieldValues("PT") {
            guard let t = rppDouble(pt, 0), let v = rppDouble(pt, 1) else { continue }
            points.append(DAWAutomationPoint(timeBeats: tempoMap.beats(fromSeconds: t), timeSeconds: t, value: v, shape: rppInt(pt, 2)))
        }
        return DAWAutomationLane(id: eg.map { rppNormalizeGUID($0) }, name: name, targetId: nil, enabled: enabled, points: points)
    }

    private static func findSourceBlock(_ block: RPPBlock) -> RPPBlock? {
        for entry in block.entries {
            if case .block(let child) = entry, child.tag.uppercased() == "SOURCE" {
                let first = (child.headerArgs.first ?? "").uppercased()
                if first == "SECTION", let inner = findSourceBlock(child) {
                    return inner
                }
                return child
            }
        }
        return nil
    }

    private static func parseItem(_ item: RPPBlock, index: Int, tempoMap: DAWTempoMap) -> DAWClip {
        let position = rppDouble(item.firstField("POSITION") ?? [], 0) ?? 0
        let length = rppDouble(item.firstField("LENGTH") ?? [], 0) ?? 0
        let muted = (rppInt(item.firstField("MUTE") ?? [], 0) ?? 0) != 0
        let looped: Bool? = item.firstField("LOOP").flatMap { rppInt($0, 0) }.map { $0 != 0 }
        let rawId = item.firstField("IGUID")?.first ?? item.firstField("GUID")?.first ?? "item-\(index)"
        let normalizedId = rppNormalizeGUID(rawId)
        let id = normalizedId.isEmpty ? "item-\(index)" : normalizedId
        let nameField = item.firstField("NAME")?.joined(separator: " ") ?? ""
        let source = findSourceBlock(item)
        var kind = "audio"
        var sourceFile: String? = nil
        var notes: [DAWNote] = []
        if let src = source {
            let srcType = (src.headerArgs.first ?? "").uppercased()
            let events = src.fieldValues("E")
            let isMidi = srcType == "MIDI" || src.firstField("HASDATA") != nil || !events.isEmpty
            if isMidi {
                kind = "midi"
                let ppqRaw = rppDouble(src.firstField("HASDATA") ?? [], 1) ?? 960.0
                let ppq = ppqRaw > 0 ? ppqRaw : 960.0
                let clipStartBeats = tempoMap.beats(fromSeconds: position)
                let clipLenBeats = tempoMap.beats(fromSeconds: position + length) - clipStartBeats
                var absTicks = 0.0
                var pending: [String: [(tick: Double, velocity: Int, channel: Int, pitch: Int)]] = [:]
                var built: [DAWNote] = []
                for ev in events {
                    guard ev.count >= 4 else { continue }
                    let delta = Double(ev[0]) ?? 0
                    absTicks += delta
                    guard let status = Int(ev[1], radix: 16) else { continue }
                    let type = status & 0xF0
                    let channel = (status & 0x0F) + 1
                    guard let d1 = Int(ev[2], radix: 16), let d2 = Int(ev[3], radix: 16) else { continue }
                    if type == 0x90 && d2 > 0 {
                        let key = "\(channel)-\(d1)"
                        pending[key, default: []].append((tick: absTicks, velocity: d2, channel: channel, pitch: d1))
                    } else if type == 0x80 || (type == 0x90 && d2 == 0) {
                        let key = "\(channel)-\(d1)"
                        if var stack = pending[key], let on = stack.popLast() {
                            pending[key] = stack
                            let startBeat = clipStartBeats + on.tick / ppq
                            let dur = max(0, (absTicks - on.tick) / ppq)
                            built.append(DAWNote(pitch: on.pitch, velocity: on.velocity, startBeat: startBeat, durationBeats: dur, channel: on.channel))
                        }
                    }
                }
                let endTick = clipLenBeats * ppq
                for (_, stack) in pending {
                    for on in stack {
                        let startBeat = clipStartBeats + on.tick / ppq
                        let dur = max(0, (endTick - on.tick) / ppq)
                        built.append(DAWNote(pitch: on.pitch, velocity: on.velocity, startBeat: startBeat, durationBeats: dur, channel: on.channel))
                    }
                }
                built.sort { a, b in
                    if a.startBeat != b.startBeat { return a.startBeat < b.startBeat }
                    return a.pitch < b.pitch
                }
                notes = built
            } else {
                kind = "audio"
                if let file = src.firstField("FILE")?.first {
                    sourceFile = file
                }
            }
        }
        var clipName = nameField
        if clipName.isEmpty {
            if let file = sourceFile {
                clipName = URL(fileURLWithPath: file).lastPathComponent
            } else {
                clipName = "Item \(index)"
            }
        }
        var color: String? = nil
        if let c = item.firstField("COLOR"), let v = rppInt(c, 0) {
            color = alReaperColorHex(v)
        }
        return DAWClip(
            id: id,
            name: clipName,
            type: kind,
            startBeat: tempoMap.beats(fromSeconds: position),
            lengthBeats: tempoMap.beats(fromSeconds: position + length) - tempoMap.beats(fromSeconds: position),
            startSeconds: position,
            lengthSeconds: length,
            muted: muted,
            looped: looped,
            location: "arrangement",
            sourceFile: sourceFile,
            color: color,
            notes: notes
        )
    }
}

// MARK: - REAPER Web Remote live state

public struct REAPERLiveTrack {
    public var number: Int
    public var name: String
    public var muted: Bool
    public var soloed: Bool
    public var armed: Bool
    public var hasFX: Bool
    public var isFolder: Bool
    public var volumeRaw: Double?
    public var pan: Double?
    public var peakDb: Double?
    public var color: String?
}

public struct REAPERLiveState {
    public var transport: DAWTransportInfo? = nil
    public var playhead: DAWPlayhead? = nil
    public var timeSignature: DAWTimeSignature? = nil
    public var loopEnabled: Bool? = nil
    public var master: REAPERLiveTrack? = nil
    public var tracks: [Int: REAPERLiveTrack] = [:]
    public var markers: [DAWMarker] = []
}

/// REAPER adapter: `.rpp` project file parser + optional REAPER Web Remote HTTP API
/// (`Preferences → Control/OSC/web → Web browser interface`, default port 8080).
public final class REAPERAdapter {
    public let projectPath: String?
    public let webBaseURL: URL?
    private let http: DAWHTTPTransport
    private let fileManager: FileManager
    private let lock = NSLock()
    private var cachedKey: String?
    private var cachedSession: DAWSession?

    public init(projectPath: String?, webBaseURL: URL?, httpTransport: DAWHTTPTransport = URLSessionDAWHTTPTransport(), fileManager: FileManager = .default) {
        self.projectPath = projectPath
        self.webBaseURL = webBaseURL
        self.http = httpTransport
        self.fileManager = fileManager
    }

    public static let capabilities = DAWDataCapabilities.reaper

    public func load() -> DAWLoadResult {
        var fileSession: DAWSession? = nil
        var fileError: String? = nil
        var projectURL: URL? = nil
        if let rawPath = projectPath, !rawPath.isEmpty {
            let url = alExpandPathURL(rawPath)
            projectURL = url
            if fileManager.fileExists(atPath: url.path) {
                do {
                    fileSession = try loadProjectFile(url)
                } catch {
                    fileError = "\(error)"
                }
            } else {
                fileError = "project file not found: \(url.path)"
            }
        }

        var liveState: REAPERLiveState? = nil
        var liveError: String? = nil
        if let base = webBaseURL {
            let fetched = fetchLive(base: base)
            liveState = fetched.state
            liveError = fetched.error
        }

        var warnings: [String] = []
        var finalSession: DAWSession? = fileSession
        if var s = fileSession {
            if let live = liveState {
                mergeLive(&s, live: live)
                finalSession = s
            }
            if let le = liveError {
                s.warnings.append("REAPER Web Remote 연결 실패: \(le)")
                finalSession = s
            }
            warnings = s.warnings
        } else if let live = liveState {
            var s = sessionFromLive(live)
            if let le = liveError { s.warnings.append(le) }
            finalSession = s
            warnings = s.warnings
        }

        if let session = finalSession {
            let liveConnected = liveState != nil
            var diag: [String: Any] = [
                "project_path": projectPath.map { alExpandPathURL($0).path } ?? NSNull(),
                "web_remote_url": webBaseURL?.absoluteString ?? NSNull(),
                "web_remote_connected": liveConnected
            ]
            if let le = liveError { diag["web_remote_error"] = le }
            if let fe = fileError { diag["project_file_error"] = fe }
            let source = fileSession != nil ? "project_file" : "reaper_web_remote"
            let probe = DAWAdapterProbe(
                id: "reaper",
                name: "REAPER",
                connected: true,
                state: "connected",
                source: source,
                projectPath: projectURL?.path ?? projectPath,
                live: liveConnected,
                message: nil,
                diagnostics: diag,
                dataCapabilities: liveConnected ? DAWDataCapabilities.reaperLive : DAWDataCapabilities.reaper
            )
            return DAWLoadResult(session: session, probe: probe, warnings: warnings)
        }

        let state: String
        let message: String
        if projectURL != nil {
            if let fe = fileError, fileManager.fileExists(atPath: projectURL!.path) {
                state = "parse_error"
                message = "REAPER 프로젝트를 파싱하지 못했습니다: \(fe)"
            } else {
                state = "project_file_missing"
                message = "REAPER 프로젝트 파일을 찾을 수 없습니다: \(projectURL!.path)"
            }
        } else if webBaseURL != nil {
            state = "unreachable"
            message = "REAPER Web Remote에 연결하지 못했습니다: \(liveError ?? "no response")"
        } else {
            state = "not_configured"
            message = "REAPER 프로젝트 파일(.rpp) 경로 또는 Web Remote URL이 설정되지 않았습니다."
        }
        var diag: [String: Any] = [
            "project_path": projectPath ?? NSNull(),
            "web_remote_url": webBaseURL?.absoluteString ?? NSNull(),
            "requirements": [
                "REAPER 프로젝트 경로(.rpp)를 AUDITORY_LINK_DAW_PROJECT 또는 daw.json projectPath로 지정",
                "또는 REAPER Preferences → Control/OSC/web에서 Web browser interface를 켜고 AUDITORY_LINK_REAPER_WEB_URL/포트를 지정"
            ]
        ]
        if let fe = fileError { diag["project_file_error"] = fe }
        if let le = liveError { diag["web_remote_error"] = le }
        let probe = DAWAdapterProbe(id: "reaper", name: "REAPER", connected: false, state: state, source: nil, projectPath: projectPath, live: false, message: message, diagnostics: diag, dataCapabilities: DAWDataCapabilities.reaper)
        return DAWLoadResult(session: nil, probe: probe, warnings: [])
    }

    private func loadProjectFile(_ url: URL) throws -> DAWSession {
        let attrs = try? fileManager.attributesOfItem(atPath: url.path)
        let mtime = (attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let size = (attrs?[.size] as? NSNumber)?.intValue ?? 0
        let key = "\(url.path)|\(mtime)|\(size)"
        lock.lock()
        if cachedKey == key, let cached = cachedSession {
            lock.unlock()
            return cached
        }
        lock.unlock()
        let parsed = try REAPERProjectParser.parse(url: url)
        lock.lock()
        cachedKey = key
        cachedSession = parsed
        lock.unlock()
        return parsed
    }

    private func fetchLive(base: URL) -> (state: REAPERLiveState?, error: String?) {
        var baseString = base.absoluteString
        while baseString.hasSuffix("/") { baseString.removeLast() }
        let commands = "/_/;TRANSPORT;BEATPOS;NTRACK;TRACK;MARKER;REGION;GET/REPEAT"
        guard let url = URL(string: baseString + commands) else {
            return (nil, "invalid REAPER Web Remote URL: \(base.absoluteString)")
        }
        let response = http.get(url, timeout: 0.6)
        if let err = response.error { return (nil, err) }
        guard response.status == 200 else { return (nil, "HTTP \(response.status)") }
        let text = response.bodyText
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return (nil, "empty response")
        }
        let state = REAPERAdapter.parseLiveResponse(text)
        if state.transport == nil && state.tracks.isEmpty {
            return (nil, "unrecognized REAPER Web Remote response")
        }
        return (state, nil)
    }

    public static func parseLiveResponse(_ text: String) -> REAPERLiveState {
        var st = REAPERLiveState()
        for rawLine in text.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
            if line.isEmpty { continue }
            let parts = line.components(separatedBy: "\t")
            guard let tag = parts.first else { continue }
            switch tag.uppercased() {
            case "TRANSPORT":
                guard parts.count >= 4, let playState = Int(parts[1]) else { continue }
                let stateStr: String
                switch playState {
                case 1: stateStr = "playing"
                case 2: stateStr = "paused"
                case 5, 6: stateStr = "recording"
                default: stateStr = "stopped"
                }
                let playing = playState == 1 || playState == 5
                let recording = playState == 5 || playState == 6
                st.transport = DAWTransportInfo(state: stateStr, playing: playing, recording: recording)
                var ph = st.playhead ?? DAWPlayhead()
                if parts.count > 2 { ph.seconds = Double(parts[2]) }
                if parts.count > 4 { ph.timecode = parts[4] }
                st.playhead = ph
                if parts.count > 3 { st.loopEnabled = (Int(parts[3]) ?? 0) != 0 }
            case "BEATPOS":
                guard parts.count >= 8 else { continue }
                var ph = st.playhead ?? DAWPlayhead()
                if let sec = Double(parts[2]) { ph.seconds = sec }
                if let fullBeat = Double(parts[3]) { ph.beat = fullBeat }
                if let measure = Int(parts[4]) { ph.bar = measure }
                if let bib = Double(parts[5]) { ph.beatInBar = bib }
                if let n = Int(parts[6]), let d = Int(parts[7]), n > 0, d > 0 {
                    st.timeSignature = DAWTimeSignature(numerator: n, denominator: d)
                }
                st.playhead = ph
            case "TRACK":
                guard parts.count >= 6, let number = Int(parts[1]) else { continue }
                let name = parts[2]
                let flags = Int(parts[3]) ?? 0
                let vol = Double(parts[4])
                let pan = Double(parts[5])
                var peakDb: Double? = nil
                if parts.count > 6, let rawPeak = Double(parts[6]), rawPeak > -1000 {
                    peakDb = rawPeak / 10.0
                }
                var color: String? = nil
                if parts.count > 13 {
                    color = REAPERAdapter.parseLiveColor(parts[13])
                }
                let lt = REAPERLiveTrack(
                    number: number,
                    name: name,
                    muted: (flags & 8) != 0,
                    soloed: (flags & (16 | 32)) != 0,
                    armed: (flags & 64) != 0,
                    hasFX: (flags & 4) != 0,
                    isFolder: (flags & 1) != 0,
                    volumeRaw: vol,
                    pan: pan,
                    peakDb: peakDb,
                    color: color
                )
                if number == 0 {
                    st.master = lt
                } else {
                    st.tracks[number] = lt
                }
            case "MARKER":
                guard parts.count >= 4, let pos = Double(parts[3]) else { continue }
                let color = parts.count > 4 ? REAPERAdapter.parseLiveColor(parts[4]) : nil
                st.markers.append(DAWMarker(id: "reaper-marker-\(parts[2])", name: parts[1], kind: "marker", positionBeats: nil, positionSeconds: pos, endBeats: nil, endSeconds: nil, color: color))
            case "REGION":
                guard parts.count >= 5, let start = Double(parts[3]), let end = Double(parts[4]) else { continue }
                let color = parts.count > 5 ? REAPERAdapter.parseLiveColor(parts[5]) : nil
                st.markers.append(DAWMarker(id: "reaper-region-\(parts[2])", name: parts[1], kind: "region", positionBeats: nil, positionSeconds: start, endBeats: nil, endSeconds: end, color: color))
            case "GET/REPEAT":
                if parts.count >= 2 {
                    st.loopEnabled = (Int(parts[1]) ?? 0) != 0
                }
            default:
                break
            }
        }
        return st
    }

    private static func parseLiveColor(_ raw: String) -> String? {
        let s = raw.trimmingCharacters(in: .whitespaces)
        if s.isEmpty || s == "0" { return nil }
        var value: Int? = nil
        if s.lowercased().hasPrefix("0x") {
            value = Int(s.dropFirst(2), radix: 16)
        } else {
            value = Int(s) ?? Int(s, radix: 16)
        }
        guard let v = value, v > 0 else { return nil }
        return alRGBColorHex(v & 0xFFFFFF)
    }

    private func mergeLive(_ session: inout DAWSession, live: REAPERLiveState) {
        session.live = true
        if let t = live.transport { session.transport = t }
        if let ph = live.playhead {
            var merged = session.playhead ?? DAWPlayhead()
            if let b = ph.beat { merged.beat = b }
            if let s = ph.seconds { merged.seconds = s }
            if let tc = ph.timecode { merged.timecode = tc }
            if let bar = ph.bar { merged.bar = bar }
            if let bib = ph.beatInBar { merged.beatInBar = bib }
            if let s = merged.seconds, merged.beat == nil, let b = session.beats(fromSeconds: s) {
                merged.beat = b
            }
            if let b = merged.beat, merged.seconds == nil, let s = session.seconds(fromBeats: b) {
                merged.seconds = s
            }
            session.playhead = merged
        }
        if let ts = live.timeSignature { session.timeSignature = ts }
        if let loopOn = live.loopEnabled {
            var loop = session.loop ?? DAWLoopInfo(enabled: loopOn)
            loop.enabled = loopOn
            session.loop = loop
        }
        if let lm = live.master {
            var master = session.master ?? DAWTrack(id: "master", index: 0, name: "Master", type: "master")
            if !lm.name.isEmpty {
                master.name = lm.name.lowercased() == "master" ? "Master" : lm.name
            }
            master.muted = lm.muted
            master.soloed = lm.soloed
            if let v = lm.volumeRaw {
                master.volumeRaw = v
                master.volumeDb = alLinearToDb(v)
            }
            if let p = lm.pan { master.pan = p }
            master.peakDb = lm.peakDb
            if let c = lm.color { master.color = c }
            session.master = master
        }
        for (num, lt) in live.tracks {
            if let i = session.tracks.firstIndex(where: { $0.index == num }) {
                if !lt.name.isEmpty { session.tracks[i].name = lt.name }
                session.tracks[i].muted = lt.muted
                session.tracks[i].soloed = lt.soloed
                session.tracks[i].armed = lt.armed
                if let v = lt.volumeRaw {
                    session.tracks[i].volumeRaw = v
                    session.tracks[i].volumeDb = alLinearToDb(v)
                }
                if let p = lt.pan { session.tracks[i].pan = p }
                session.tracks[i].peakDb = lt.peakDb
                if let c = lt.color { session.tracks[i].color = c }
            } else {
                let type = lt.isFolder ? "bus" : "audio"
                let tr = DAWTrack(
                    id: "reaper-track-\(num)",
                    index: num,
                    name: lt.name.isEmpty ? "Track \(num)" : lt.name,
                    type: type,
                    muted: lt.muted,
                    soloed: lt.soloed,
                    armed: lt.armed,
                    volumeDb: lt.volumeRaw.flatMap { alLinearToDb($0) },
                    volumeRaw: lt.volumeRaw,
                    pan: lt.pan,
                    color: lt.color,
                    peakDb: lt.peakDb
                )
                session.tracks.append(tr)
            }
        }
        session.tracks.sort { $0.index < $1.index }
        if session.markers.isEmpty && !live.markers.isEmpty {
            session.markers = live.markers.map { m in
                var copy = m
                if let sec = m.positionSeconds, let b = session.beats(fromSeconds: sec) { copy.positionBeats = b }
                if let sec = m.endSeconds, let b = session.beats(fromSeconds: sec) { copy.endBeats = b }
                return copy
            }
            session.markers.sort { ($0.positionSeconds ?? 0) < ($1.positionSeconds ?? 0) }
        }
    }

    private func sessionFromLive(_ live: REAPERLiveState) -> DAWSession {
        var tracks: [DAWTrack] = []
        for (_, lt) in live.tracks.sorted(by: { $0.key < $1.key }) {
            let type = lt.isFolder ? "bus" : "audio"
            tracks.append(DAWTrack(
                id: "reaper-track-\(lt.number)",
                index: lt.number,
                name: lt.name.isEmpty ? "Track \(lt.number)" : lt.name,
                type: type,
                muted: lt.muted,
                soloed: lt.soloed,
                armed: lt.armed,
                volumeDb: lt.volumeRaw.flatMap { alLinearToDb($0) },
                volumeRaw: lt.volumeRaw,
                pan: lt.pan,
                color: lt.color,
                peakDb: lt.peakDb
            ))
        }
        var master: DAWTrack? = nil
        if let lm = live.master {
            master = DAWTrack(
                id: "master",
                index: 0,
                name: "Master",
                type: "master",
                muted: lm.muted,
                soloed: lm.soloed,
                volumeDb: lm.volumeRaw.flatMap { alLinearToDb($0) },
                volumeRaw: lm.volumeRaw,
                pan: lm.pan,
                color: lm.color,
                peakDb: lm.peakDb
            )
        }
        let loopEnabled = live.loopEnabled ?? false
        return DAWSession(
            adapterId: "reaper",
            dawName: "REAPER",
            dawVersion: nil,
            source: "reaper_web_remote",
            live: true,
            projectName: nil,
            projectPath: nil,
            projectFormat: nil,
            tempoBpm: nil,
            timeSignature: live.timeSignature,
            sampleRateHz: nil,
            playhead: live.playhead,
            selection: nil,
            loop: DAWLoopInfo(enabled: loopEnabled),
            markers: live.markers,
            master: master,
            tracks: tracks,
            transport: live.transport,
            warnings: ["REAPER Web Remote 라이브 상태만 읽었습니다(프로젝트 파일 미지정: 플러그인·클립·MIDI·오토메이션 데이터 없음)."]
        )
    }
}
