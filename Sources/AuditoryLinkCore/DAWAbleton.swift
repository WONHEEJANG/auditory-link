import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

// MARK: - Minimal XML tree for .als parsing

final class XMLTreeNode {
    let name: String
    var attributes: [String: String] = [:]
    var children: [XMLTreeNode] = []
    var text: String = ""

    init(name: String) {
        self.name = name
    }

    func child(_ name: String) -> XMLTreeNode? {
        return children.first { $0.name == name }
    }

    func childrenNamed(_ name: String) -> [XMLTreeNode] {
        return children.filter { $0.name == name }
    }

    func descendant(_ name: String) -> XMLTreeNode? {
        for c in children {
            if c.name == name { return c }
            if let found = c.descendant(name) { return found }
        }
        return nil
    }

    func descendants(_ name: String) -> [XMLTreeNode] {
        var out: [XMLTreeNode] = []
        for c in children {
            if c.name == name { out.append(c) }
            out.append(contentsOf: c.descendants(name))
        }
        return out
    }
}

final class ALSTreeParser: NSObject, XMLParserDelegate {
    var root: XMLTreeNode?
    private var stack: [XMLTreeNode] = []

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let node = XMLTreeNode(name: elementName)
        node.attributes = attributeDict
        if let parent = stack.last {
            parent.children.append(node)
        } else {
            root = node
        }
        stack.append(node)
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        if !stack.isEmpty { stack.removeLast() }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        stack.last?.text += string
    }
}

// MARK: - ALS attribute helpers

private func alsValueString(_ node: XMLTreeNode?) -> String? {
    guard let n = node else { return nil }
    if let v = n.attributes["Value"] { return v }
    if let v = n.attributes["Manual"] { return v }
    let trimmed = n.text.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? nil : trimmed
}

private func alsManualString(_ node: XMLTreeNode?) -> String? {
    guard let n = node else { return nil }
    if let manual = n.child("Manual") {
        if let v = manual.attributes["Value"] { return v }
        if let v = manual.attributes["Manual"] { return v }
    }
    if let v = n.attributes["Value"] { return v }
    if let manual = n.descendant("Manual"), let v = manual.attributes["Value"] { return v }
    return nil
}

private func alsDouble(_ node: XMLTreeNode?) -> Double? {
    guard let s = alsManualString(node) else { return nil }
    return Double(s)
}

private func alsBool(_ node: XMLTreeNode?) -> Bool? {
    guard let s = alsManualString(node) else { return nil }
    let lower = s.lowercased()
    if lower == "true" || s == "1" { return true }
    if lower == "false" || s == "0" { return false }
    return nil
}

private func alsTargetId(_ node: XMLTreeNode?) -> String? {
    guard let n = node else { return nil }
    if let attr = n.attributes["Id"] { return attr }
    if let attr = n.attributes["Value"] { return attr }
    if let childId = n.child("Id") {
        if let v = childId.attributes["Value"] { return v }
        if let txt = alsValueString(childId) { return txt }
    }
    return nil
}

private func alsRoutingString(_ node: XMLTreeNode?) -> String? {
    guard let n = node else { return nil }
    let upper = alsValueString(n.child("UpperDisplayString"))
    let lower = alsValueString(n.child("LowerDisplayString"))
    let target = alsValueString(n.child("Target"))
    var parts: [String] = []
    if let u = upper, !u.isEmpty { parts.append(u) }
    if let l = lower, !l.isEmpty { parts.append(l) }
    if !parts.isEmpty { return parts.joined(separator: " ") }
    return target
}

private func alsExtractLiveVersion(_ creator: String) -> String? {
    // "Ableton Live 12.0.1"
    if let range = creator.range(of: "Ableton Live") {
        let rest = creator[range.upperBound...].trimmingCharacters(in: .whitespaces)
        return rest.isEmpty ? nil : rest
    }
    return nil
}

private func alsDecodeTimeSignature(_ raw: Double) -> DAWTimeSignature? {
    // Live encodes (numerator - 1) + 99 * log2(denominator): 201 = 4/4, 300 = 3/4? (3-1)+99*2=200; 6/8 = 302.
    let v = Int(raw.rounded())
    guard v >= 0 else { return nil }
    let denomPow = v / 99
    let numerator = (v % 99) + 1
    guard denomPow >= 0, denomPow <= 6 else { return nil }
    let denominator = 1 << denomPow
    return DAWTimeSignature(numerator: numerator, denominator: denominator)
}

private func alsMixerNode(_ trackNode: XMLTreeNode?) -> XMLTreeNode? {
    guard let track = trackNode else { return nil }
    guard let dc = track.child("DeviceChain") else { return nil }
    if let m = dc.child("Mixer") { return m }
    if let inner = dc.child("DeviceChain"), let m = inner.child("Mixer") { return m }
    return dc.descendant("Mixer")
}

private func alsDevicesContainer(_ deviceChain: XMLTreeNode?) -> XMLTreeNode? {
    guard let dc = deviceChain else { return nil }
    if let devices = dc.child("Devices") { return devices }
    if let inner = dc.child("DeviceChain"), let devices = inner.child("Devices") { return devices }
    return dc.descendant("Devices")
}

// MARK: - Ableton Live Set (.als) parser

/// v0.5: .als has no song-level sample-rate field. The only rate Live stores is the audio
/// file's `SampleRef/DefaultSampleRate`; we report it when present (first rate found) and
/// note when several differ.
private func alsScanSampleRate(liveSet: XMLTreeNode) -> (rate: Double?, warning: String?) {
    var rates: [Double] = []
    for ref in liveSet.descendants("SampleRef") {
        if let sr = alsDouble(ref.child("DefaultSampleRate")), sr.isFinite, sr > 0 {
            rates.append(sr.rounded())
        }
    }
    let unique = Array(Set(rates)).sorted()
    if unique.isEmpty {
        return (nil, "ALS에는 세트 샘플레이트 필드가 없고 SampleRef/DefaultSampleRate도 없어 sample_rate_hz를 비웁니다.")
    }
    if unique.count > 1 {
        let list = unique.map { String(format: "%.0f", $0) }.joined(separator: ", ")
        return (unique[0], "SampleRef/DefaultSampleRate가 여러 값(\(list) Hz)입니다. sample_rate_hz는 첫 값 \(String(format: "%.0f", unique[0])) Hz를 사용합니다.")
    }
    return (unique[0], nil)
}

private func alsNormalized(_ value: Double?, minV: Double?, maxV: Double?) -> Double? {
    guard let v = value, let mn = minV, let mx = maxV, mx > mn else { return nil }
    return min(1.0, max(0.0, (v - mn) / (mx - mn)))
}

public enum AbletonProjectParser {
    public static func parse(url: URL) throws -> DAWSession {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw DAWParseError.fileNotFound(url.path)
        }
        let xmlData = try DAWGzip.decompressFile(url)
        return try parse(xmlData: xmlData, filePath: url.path)
    }

    public static func parse(xmlData: Data, filePath: String? = nil) throws -> DAWSession {
        let delegate = ALSTreeParser()
        let parser = XMLParser(data: xmlData)
        parser.delegate = delegate
        guard parser.parse(), let root = delegate.root else {
            throw DAWParseError.invalidFormat("ALS XML parse failed: \(parser.parserError?.localizedDescription ?? "unknown error")")
        }
        guard root.name == "Ableton" else {
            throw DAWParseError.invalidFormat("not an Ableton Live Set (root <\(root.name)>)")
        }
        guard let liveSet = root.child("LiveSet") else {
            throw DAWParseError.invalidFormat("ALS has no LiveSet element")
        }
        let creator = root.attributes["Creator"] ?? root.attributes["Version"] ?? "Ableton Live"
        let dawVersion = alsExtractLiveVersion(creator) ?? root.attributes["Version"]

        let mainTrack = liveSet.child("MainTrack") ?? liveSet.child("MasterTrack")
        let mainMixer = alsMixerNode(mainTrack)

        // Tempo
        var tempo: Double? = nil
        if let t = alsDouble(mainMixer?.child("Tempo")) {
            tempo = t
        } else if let ev = mainMixer?.child("Tempo")?.child("ArrangerAutomation")?.child("Events")?.children.first {
            tempo = Double(ev.attributes["Value"] ?? "")
        } else if let t = alsDouble(liveSet.descendant("Tempo")) {
            tempo = t
        }

        // Time signature
        var timeSignature: DAWTimeSignature? = nil
        if let tsNode = mainMixer?.child("TimeSignature") {
            let num = alsDouble(tsNode.child("TimeSignatureNumerator"))
            let den = alsDouble(tsNode.child("TimeSignatureDenominator"))
            if let n = num, let d = den, n > 0, d > 0 {
                timeSignature = DAWTimeSignature(numerator: Int(n.rounded()), denominator: Int(d.rounded()))
            } else if let raw = alsDouble(tsNode) {
                timeSignature = alsDecodeTimeSignature(raw)
            }
        }
        if timeSignature == nil, let ts = mainMixer?.descendant("TimeSignature"), let raw = alsDouble(ts) {
            timeSignature = alsDecodeTimeSignature(raw)
        }

        // Return track names (send destinations are indexed by return-track order)
        let trackNodes = liveSet.child("Tracks")?.children.filter {
            ["AudioTrack", "MidiTrack", "ReturnTrack", "GroupTrack"].contains($0.name)
        } ?? []
        var returnNames: [String] = []
        for tr in trackNodes where tr.name == "ReturnTrack" {
            if let nameNode = tr.child("Name") {
                let user = alsValueString(nameNode.child("UserName")) ?? ""
                let eff = alsValueString(nameNode.child("EffectiveName")) ?? ""
                returnNames.append(!user.isEmpty ? user : (eff.isEmpty ? "Return \(returnNames.count + 1)" : eff))
            } else {
                returnNames.append("Return \(returnNames.count + 1)")
            }
        }

        // SendsPre (pre-fader flags per send slot) — best effort
        var sendPreFlags: [Bool] = []
        if let sendsPre = liveSet.child("SendsPre") {
            for child in sendsPre.children {
                if let v = alsBool(child) {
                    sendPreFlags.append(v)
                } else if let v = child.attributes["Value"] {
                    sendPreFlags.append(v.lowercased() == "true" || v == "1")
                }
            }
        }

        // v0.5: main-track automation targets (Tempo, TimeSignature, Master mixer) so envelopes
        // on any track that point at these ids get readable names.
        var mainTargets: [String: String] = [:]
        if let id = alsTargetId(mainMixer?.child("Tempo")?.child("AutomationTarget")) { mainTargets[id] = "Tempo" }
        if let id = alsTargetId(mainMixer?.child("TimeSignature")?.child("AutomationTarget")) { mainTargets[id] = "TimeSignature" }
        if let id = alsTargetId(mainMixer?.child("Volume")?.child("AutomationTarget")) { mainTargets[id] = "Master.Volume" }
        if let id = alsTargetId(mainMixer?.child("Pan")?.child("AutomationTarget")) { mainTargets[id] = "Master.Pan" }

        // Master track
        let master = parseMaster(mainTrack: mainTrack, tempo: tempo, automationTargets: &mainTargets)

        // v0.5: sample rate from SampleRef/DefaultSampleRate (ALS stores no set-level rate).
        let sampleRateScan = alsScanSampleRate(liveSet: liveSet)
        var warnings: [String] = []
        if let w = sampleRateScan.warning { warnings.append(w) }

        // Locators
        var markers: [DAWMarker] = []
        if let locators = liveSet.child("Locators")?.child("Locators") {
            for (i, loc) in locators.childrenNamed("Locator").enumerated() {
                let name = alsValueString(loc.child("Name")) ?? ""
                let time = alsDouble(loc.child("Time")) ?? loc.attributes["Time"].flatMap { Double($0) }
                let id = loc.attributes["Id"] ?? "locator-\(i)"
                markers.append(DAWMarker(
                    id: "locator-\(id)",
                    name: name,
                    kind: "locator",
                    positionBeats: time,
                    positionSeconds: time.flatMap { b in tempo.map { b * 60.0 / $0 } },
                    endBeats: nil,
                    endSeconds: nil,
                    color: nil
                ))
            }
        }

        // Transport / loop / selection / playhead
        let transportNode = liveSet.child("Transport")
        var loopEnabled = false
        var loopStartBeats: Double? = nil
        var loopEndBeats: Double? = nil
        let loopNode = transportNode?.child("Loop") ?? transportNode
        if let loopNode = loopNode {
            let loopOnValue: Bool? = alsBool(loopNode.child("LoopOn")) ?? alsBool(loopNode.child("Loop"))
            if let on = loopOnValue {
                loopEnabled = on
            }
            loopStartBeats = alsDouble(loopNode.child("LoopStart"))
            loopEndBeats = alsDouble(loopNode.child("LoopEnd"))
            if loopEndBeats == nil, let len = alsDouble(loopNode.child("LoopLength")), let start = loopStartBeats {
                loopEndBeats = start + len
            }
        } else if let onDirect = alsBool(liveSet.child("LoopOn")) {
            loopEnabled = onDirect
        }
        let loop = DAWLoopInfo(
            enabled: loopEnabled,
            startBeat: loopStartBeats,
            endBeat: loopEndBeats,
            startSeconds: loopStartBeats.flatMap { b in tempo.map { b * 60.0 / $0 } },
            endSeconds: loopEndBeats.flatMap { b in tempo.map { b * 60.0 / $0 } }
        )

        var playhead: DAWPlayhead? = nil
        if let currentTime = alsDouble(transportNode?.child("CurrentTime") ?? liveSet.child("CurrentTime")) {
            playhead = DAWPlayhead(
                beat: currentTime,
                seconds: tempo.map { currentTime * 60.0 / $0 },
                timecode: nil,
                sample: nil,
                bar: nil,
                beatInBar: nil
            )
        }

        var selection: DAWRange? = nil
        if let ts = liveSet.child("TimeSelection") {
            let anchor = alsDouble(ts.child("AnchorTime"))
            let end = alsDouble(ts.child("EndTime"))
            if anchor != nil || end != nil {
                selection = DAWRange(
                    startBeat: anchor,
                    endBeat: end,
                    startSeconds: anchor.flatMap { b in tempo.map { b * 60.0 / $0 } },
                    endSeconds: end.flatMap { b in tempo.map { b * 60.0 / $0 } }
                )
            }
        }

        // Tracks
        var tracks: [DAWTrack] = []
        for (i, trackNode) in trackNodes.enumerated() {
            tracks.append(parseTrack(trackNode, index: i + 1, tempo: tempo, returnNames: returnNames, sendPreFlags: sendPreFlags, baseTargets: mainTargets))
        }

        let fileURL = filePath.map { URL(fileURLWithPath: $0) }
        let projectName = fileURL?.deletingPathExtension().lastPathComponent ?? "Untitled"

        return DAWSession(
            adapterId: "ableton",
            dawName: "Ableton Live",
            dawVersion: dawVersion,
            source: "project_file",
            live: false,
            projectName: projectName,
            projectPath: filePath,
            projectFormat: "als",
            tempoBpm: tempo,
            timeSignature: timeSignature,
            sampleRateHz: sampleRateScan.rate,
            playhead: playhead,
            selection: selection,
            loop: loop,
            markers: markers,
            master: master,
            tracks: tracks,
            transport: nil,
            warnings: warnings
        )
    }

    private static func parseMaster(mainTrack: XMLTreeNode?, tempo: Double?, automationTargets: inout [String: String]) -> DAWTrack? {
        guard let main = mainTrack else { return nil }
        let mixer = alsMixerNode(main)
        let volRaw = alsDouble(mixer?.child("Volume"))
        let pan = alsDouble(mixer?.child("Pan"))
        var muted = false
        if let speaker = mixer?.child("Speaker") {
            if let on = alsBool(speaker) { muted = !on }
        } else if let ta = mixer?.child("TrackActivator") {
            if let on = alsBool(ta) { muted = !on }
        }
        let soloed = alsBool(mixer?.child("SoloSink")) ?? alsBool(mixer?.child("Solo")) ?? false
        let deviceChain = main.child("DeviceChain")
        let devices = parseDevices(deviceChain: deviceChain, tempo: tempo, automationTargets: &automationTargets)
        return DAWTrack(
            id: "master",
            index: 0,
            name: "Master",
            type: "master",
            muted: muted,
            soloed: soloed,
            armed: false,
            volumeDb: volRaw.flatMap { alLinearToDb($0) },
            volumeRaw: volRaw,
            pan: pan,
            color: nil,
            inputRouting: nil,
            outputRouting: nil,
            parentId: nil,
            folderDepth: 0,
            sends: [],
            plugins: devices,
            clips: [],
            automation: [],
            peakDb: nil
        )
    }

    private static func parseTrack(_ node: XMLTreeNode, index: Int, tempo: Double?, returnNames: [String], sendPreFlags: [Bool], baseTargets: [String: String] = [:]) -> DAWTrack {
        let kindTag = node.name
        let id = node.attributes["Id"] ?? "track-\(index)"
        let nameNode = node.child("Name")
        let userName = alsValueString(nameNode?.child("UserName")) ?? ""
        let effectiveName = alsValueString(nameNode?.child("EffectiveName")) ?? ""
        let name = !userName.isEmpty ? userName : effectiveName
        var type = "audio"
        switch kindTag {
        case "MidiTrack": type = "midi"
        case "GroupTrack": type = "bus"
        case "ReturnTrack": type = "return"
        case "AudioTrack": type = "audio"
        default: type = "audio"
        }
        var color: String? = nil
        if let cNode = node.child("Color") ?? node.child("ColorIndex"), let v = alsDouble(cNode) {
            color = alRGBColorHex(Int(v.rounded()))
        }
        let deviceChain = node.child("DeviceChain")
        let mixer = alsMixerNode(node)

        let volRaw = alsDouble(mixer?.child("Volume"))
        let pan = alsDouble(mixer?.child("Pan")) ?? alsDouble(mixer?.child("SplitStereoPanL"))
        var muted = false
        if let speaker = mixer?.child("Speaker") {
            if let on = alsBool(speaker) { muted = !on }
        } else if let ta = mixer?.child("TrackActivator") {
            if let on = alsBool(ta) { muted = !on }
        }
        let soloed = alsBool(mixer?.child("SoloSink")) ?? alsBool(mixer?.child("Solo")) ?? false
        let armed = alsBool(node.child("Arm") ?? node.child("DeviceChain")?.child("MainSequencer")?.child("Arm") ?? node.descendant("Arm")) ?? false

        // Routing
        let audioIn = alsRoutingString(deviceChain?.child("AudioInputRouting"))
        let midiIn = alsRoutingString(deviceChain?.child("MidiInputRouting"))
        let audioOut = alsRoutingString(deviceChain?.child("AudioOutputRouting"))
        let midiOut = alsRoutingString(deviceChain?.child("MidiOutputRouting"))
        let inputRouting = kindTag == "MidiTrack" ? (midiIn ?? audioIn) : (audioIn ?? midiIn)
        let outputRouting = audioOut ?? midiOut

        // Sends
        var sends: [DAWSend] = []
        if let holders = mixer?.child("Sends")?.childrenNamed("TrackSendHolder") {
            for (i, holder) in holders.enumerated() {
                let sendNode = holder.child("Send")
                let raw = alsDouble(sendNode) ?? 0
                let enabled = alsBool(holder.child("EnabledByUser")) ?? alsBool(holder.child("Active")) ?? true
                let lag = raw > 0 ? 20.0 * log10(raw) : -200.0
                if !enabled || raw <= 0.0005 || lag <= -65.0 { continue }
                let dest = i < returnNames.count ? returnNames[i] : "Return \(i + 1)"
                let pre = i < sendPreFlags.count ? sendPreFlags[i] : false
                sends.append(DAWSend(
                    destination: dest,
                    destinationTrackId: nil,
                    destinationIndex: i + 1,
                    levelDb: alLinearToDb(raw),
                    levelRaw: raw,
                    mode: pre ? "pre_fader" : "post_fader",
                    preFader: pre,
                    muted: false
                ))
            }
        }

        // Automation target map for readable lane names (main-track targets first, track targets override)
        var targets: [String: String] = baseTargets
        for (nodeName, label) in [("Volume", "Volume"), ("Pan", "Pan"), ("Speaker", "Speaker"), ("SoloSink", "SoloSink"), ("Send", "Send")] {
            if let targetId = alsTargetId(mixer?.child(nodeName)?.child("AutomationTarget") ?? mixer?.child(nodeName)?.child("Send")?.child("AutomationTarget")) {
                targets[targetId] = label
            }
        }

        // Devices
        let plugins = parseDevices(deviceChain: deviceChain, tempo: tempo, automationTargets: &targets)

        // Clips (arrangement + session)
        let clips = parseClips(trackNode: node, tempo: tempo)
        let automation = parseAutomation(node: node, targetMap: targets, tempo: tempo)

        let parentGroup = alsDouble(node.child("TrackGroupId")).map { Int($0.rounded()) }
        var parentId: String? = nil
        if let g = parentGroup, g >= 0 { parentId = String(g) }

        // v0.5: track freeze state + TrackDelay (Value in seconds, or samples when IsValueSampleBased)
        let frozen = alsBool(node.child("Freeze"))
        let delayNode = node.child("TrackDelay")
        let trackDelayRaw = delayNode.flatMap { alsDouble($0.child("Value") ?? $0) }
        let trackDelaySampleBased = delayNode.flatMap { alsBool($0.child("IsValueSampleBased")) }

        return DAWTrack(
            id: id,
            index: index,
            name: name,
            type: type,
            muted: muted,
            soloed: soloed,
            armed: armed,
            volumeDb: volRaw.flatMap { alLinearToDb($0) },
            volumeRaw: volRaw,
            pan: pan,
            color: color,
            inputRouting: inputRouting,
            outputRouting: outputRouting,
            parentId: parentId,
            folderDepth: nil,
            sends: sends,
            plugins: plugins,
            clips: clips,
            automation: automation,
            peakDb: nil,
            frozen: frozen,
            trackDelayRaw: trackDelayRaw,
            trackDelaySampleBased: trackDelaySampleBased
        )
    }

    private static func parseDevices(deviceChain: XMLTreeNode?, tempo: Double?, automationTargets: inout [String: String]) -> [DAWPlugin] {
        guard let container = alsDevicesContainer(deviceChain) else { return [] }
        var plugins: [DAWPlugin] = []
        let skipParamNames: Set<String> = [
            "On", "LomId", "LomIdView", "IsExpanded", "BreakoutIsExpanded", "ModulationSourceCount",
            "Pointee", "LastSelectedTimeableIndex", "LastSelectedClipEnvelopeIndex", "LastPresetRef",
            "LockedScripts", "IsFolded", "ShouldShowPresetName", "UserName", "Annotation", "SourceContext",
            "ViewData", "MpeEnabled", "MpePitchBendUsesTuning", "MpeSettings", "PluginDesc", "ParameterList",
            "AutomationTarget", "ModulationTarget", "MidiCCOnOffThresholds", "PresetRef", "AxisX", "AxisY",
            "SideChain", "IsPlaceholderDevice", "BranchDeviceId", "DeviceType", "ComponentType",
            "ComponentSubType", "ComponentManufacturer", "ComponentFlags"
        ]
        for deviceNode in container.children {
            let tag = deviceNode.name
            var productName = tag
            var manufacturer: String? = "Ableton"
            var format = "builtin"
            var isInstrument: Bool? = nil
            let pluginDesc = deviceNode.child("PluginDesc")
            if tag == "PluginDevice" || tag == "AuPluginDevice" || pluginDesc != nil {
                if let vst3 = pluginDesc?.child("Vst3PluginInfo") {
                    format = "VST3"
                    if let n = alsValueString(vst3.child("Name")) ?? vst3.attributes["Name"], !n.isEmpty { productName = n }
                    manufacturer = alsValueString(vst3.child("Manufacturer"))
                    if let dt = alsDouble(vst3.child("DeviceType")) { isInstrument = Int(dt.rounded()) == 1 }
                } else if let vst = pluginDesc?.child("VstPluginInfo") {
                    format = "VST"
                    if let n = alsValueString(vst.child("PlugName")) ?? vst.attributes["PlugName"], !n.isEmpty { productName = n }
                    manufacturer = alsValueString(vst.child("Manufacturer"))
                    if let cat = alsValueString(vst.child("Category")) { _ = cat }
                } else if let au = pluginDesc?.child("AuPluginInfo") {
                    format = "AU"
                    if let n = alsValueString(au.child("Name")) ?? au.attributes["Name"], !n.isEmpty { productName = n }
                    manufacturer = alsValueString(au.child("Manufacturer")) ?? manufacturer
                } else {
                    format = "plugin"
                    productName = tag
                }
                if manufacturer == "Ableton" && format != "builtin" { manufacturer = nil }
            } else if tag == "InstrumentDevice" || tag == "MidiInstrument" {
                format = "builtin"
                manufacturer = "Ableton"
                isInstrument = true
            }
            let user = alsValueString(deviceNode.child("UserName")) ?? ""
            let customName: String? = (user.isEmpty || user == productName) ? nil : user
            var bypassed = false
            if let on = alsBool(deviceNode.child("On")) {
                bypassed = !on
            }
            var params: [DAWPluginParameter] = []
            var paramIndex = 0
            if let paramList = deviceNode.child("ParameterList") {
                for p in paramList.childrenNamed("PluginFloatParameter") + paramList.childrenNamed("PluginIntParameter") + paramList.childrenNamed("PluginBoolParameter") {
                    let pname = alsValueString(p.child("ParameterName")) ?? alsValueString(p.child("Name")) ?? "param_\(paramIndex)"
                    let valueNode = p.child("ParameterValue") ?? p
                    let value = alsDouble(valueNode)
                    let minV = alsDouble(valueNode.child("MidiControllerRange")?.child("Min"))
                    let maxV = alsDouble(valueNode.child("MidiControllerRange")?.child("Max"))
                    if let targetId = alsTargetId(p.child("AutomationTarget") ?? valueNode.child("AutomationTarget")) {
                        automationTargets[targetId] = "\(productName).\(pname)"
                    }
                    params.append(DAWPluginParameter(index: paramIndex, name: pname, value: value, minValue: minV, maxValue: maxV, defaultValue: nil, unit: nil, normalizedValue: alsNormalized(value, minV: minV, maxV: maxV)))
                    paramIndex += 1
                }
            } else {
                for child in deviceNode.children where !skipParamNames.contains(child.name) {
                    guard let manualNode = child.child("Manual"), let value = alsDouble(manualNode) else { continue }
                    // Only numeric parameters are included (skip boolean flags / enum metadata)
                    if let raw = alsManualString(manualNode), raw.lowercased() == "true" || raw.lowercased() == "false" { continue }
                    let minV = alsDouble(manualNode.child("MidiControllerRange")?.child("Min"))
                    let maxV = alsDouble(manualNode.child("MidiControllerRange")?.child("Max"))
                    if let targetId = alsTargetId(child.child("AutomationTarget")) {
                        automationTargets[targetId] = "\(productName).\(child.name)"
                    }
                    params.append(DAWPluginParameter(index: paramIndex, name: child.name, value: value, minValue: minV, maxValue: maxV, defaultValue: nil, unit: nil, normalizedValue: alsNormalized(value, minV: minV, maxV: maxV)))
                    paramIndex += 1
                }
            }
            plugins.append(DAWPlugin(
                name: productName,
                manufacturer: manufacturer,
                format: format,
                bypassed: bypassed,
                offline: nil,
                isInstrument: isInstrument,
                customName: customName,
                file: nil,
                presetName: nil,
                parameters: params
            ))
        }
        return plugins
    }

    private static func parseAutomation(node: XMLTreeNode, targetMap: [String: String], tempo: Double?) -> [DAWAutomationLane] {
        guard let envelopes = node.child("AutomationEnvelopes")?.child("Envelopes") else { return [] }
        var lanes: [DAWAutomationLane] = []
        for (i, env) in envelopes.childrenNamed("AutomationEnvelope").enumerated() {
            let pointeeNode = env.child("EnvelopeTarget")?.descendant("PointeeId")
            let targetId = alsTargetId(pointeeNode) ?? alsTargetId(env.child("EnvelopeTarget")) ?? ""
            var points: [DAWAutomationPoint] = []
            let events = env.child("Automation")?.child("Events")?.children ?? []
            for ev in events {
                guard let timeStr = ev.attributes["Time"], let time = Double(timeStr) else { continue }
                if time < -1_000_000 { continue } // Live's "before song" initial value
                let valStr = ev.attributes["Value"] ?? ""
                var value = Double(valStr)
                if value == nil {
                    if valStr.lowercased() == "true" { value = 1.0 }
                    else if valStr.lowercased() == "false" { value = 0.0 }
                }
                guard let v = value else { continue }
                points.append(DAWAutomationPoint(timeBeats: time, timeSeconds: tempo.map { time * 60.0 / $0 }, value: v, shape: nil))
            }
            let laneName = targetMap[targetId] ?? "envelope_\(i)"
            lanes.append(DAWAutomationLane(
                id: env.attributes["Id"] ?? "env-\(i)",
                name: laneName,
                targetId: targetId.isEmpty ? nil : targetId,
                enabled: true,
                points: points
            ))
        }
        return lanes
    }

    private static func parseClips(trackNode: XMLTreeNode, tempo: Double?) -> [DAWClip] {
        var clips: [DAWClip] = []
        let mainSeq = trackNode.child("DeviceChain")?.child("MainSequencer")
        var counter = 0
        // Arrangement clips
        let arrangementEvents = mainSeq?.child("ClipTimeable")?.child("ArrangerAutomation")?.child("Events")
            ?? mainSeq?.descendant("ArrangerAutomation")?.child("Events")
        if let events = arrangementEvents {
            for clipNode in events.children where clipNode.name == "MidiClip" || clipNode.name == "AudioClip" {
                counter += 1
                clips.append(parseClip(clipNode, fallbackIndex: counter, tempo: tempo, location: "arrangement", slotIndex: nil))
            }
        }
        // Session clips
        if let slots = mainSeq?.child("ClipSlotList")?.childrenNamed("ClipSlot") {
            for (slotIndex, slotContainer) in slots.enumerated() {
                guard let inner = slotContainer.child("ClipSlot"), let value = inner.child("Value") else { continue }
                if let clipNode = value.children.first(where: { $0.name == "MidiClip" || $0.name == "AudioClip" }) {
                    counter += 1
                    clips.append(parseClip(clipNode, fallbackIndex: counter, tempo: tempo, location: "session", slotIndex: slotIndex))
                }
            }
        }
        return clips
    }

    private static func parseClip(_ node: XMLTreeNode, fallbackIndex: Int, tempo: Double?, location: String, slotIndex: Int?) -> DAWClip {
        let id = node.attributes["Id"] ?? "clip-\(fallbackIndex)"
        let name = alsValueString(node.child("Name")) ?? "Clip"
        let isMidi = node.name == "MidiClip"
        let type = isMidi ? "midi" : "audio"
        var startBeat: Double? = nil
        if let attrTime = node.attributes["Time"], let t = Double(attrTime) {
            startBeat = t
        } else if let childTime = node.child("Time") {
            startBeat = alsDouble(childTime)
        }
        var lengthBeats: Double? = nil
        if let attrDur = node.attributes["Duration"], let d = Double(attrDur) {
            lengthBeats = d
        } else if let childDur = node.child("Duration") {
            lengthBeats = alsDouble(childDur)
        }
        if lengthBeats == nil, let loopEnd = alsDouble(node.child("Loop")?.child("LoopEnd")) {
            lengthBeats = loopEnd - (startBeat ?? 0)
        }
        let muted = alsBool(node.child("Disabled")) ?? alsBool(node.child("IsDisabled")) ?? alsBool(node.child("Mute")) ?? false
        let looped = alsBool(node.child("Loop")?.child("LoopOn"))
        var color: String? = nil
        if let c = alsDouble(node.child("Color") ?? node.child("ColorIndex")) {
            color = alRGBColorHex(Int(c.rounded()))
        }
        var sourceFile: String? = nil
        var clipSampleRate: Double? = nil
        if let sampleRef = node.child("SampleRef") {
            let fileRef = sampleRef.child("FileRef")
            let path = alsValueString(fileRef?.child("Path")) ?? alsValueString(sampleRef.child("FileRef")?.child("RelativePath")) ?? alsValueString(fileRef?.child("RelativePath"))
            if let p = path, !p.isEmpty {
                sourceFile = p
            } else if let legacyName = alsValueString(fileRef?.child("Name")) {
                sourceFile = legacyName
            }
            if let sr = alsDouble(sampleRef.child("DefaultSampleRate")), sr.isFinite, sr > 0 {
                clipSampleRate = sr
            }
        }
        // v0.5: audio clip warp mode / pitch shift (PitchCoarse semitones + PitchFine cents)
        let warpMode = isMidi ? nil : alsDouble(node.child("WarpMode"))
        var pitchSemitones: Double? = nil
        if !isMidi {
            let coarse = alsDouble(node.child("PitchCoarse"))
            let fine = alsDouble(node.child("PitchFine"))
            if coarse != nil || fine != nil {
                pitchSemitones = (coarse ?? 0) + (fine ?? 0) / 100.0
            }
        }
        var notes: [DAWNote] = []
        if isMidi, let keyTracks = node.child("Notes")?.child("KeyTracks")?.childrenNamed("KeyTrack") {
            let clipStart = location == "arrangement" ? (startBeat ?? 0) : 0
            for kt in keyTracks {
                var pitch: Int? = nil
                if let mk = kt.child("MidiKey") {
                    if let v = mk.attributes["Value"], let p = Int(v) { pitch = p }
                    else if let p = alsDouble(mk).map({ Int($0.rounded()) }) { pitch = p }
                }
                if pitch == nil, let attr = kt.attributes["MidiKey"], let p = Int(attr) { pitch = p }
                if pitch == nil, let idAttr = kt.attributes["Id"], let p = Int(idAttr), p >= 0, p <= 127 { pitch = p }
                guard let p = pitch else { continue }
                let noteNodes = kt.child("Notes")?.children.filter { $0.name == "MidiNoteEvent" || $0.name == "MidiNote" } ?? []
                for nn in noteNodes {
                    if let enabled = nn.attributes["IsEnabled"], enabled.lowercased() == "false" { continue }
                    guard let time = Double(nn.attributes["Time"] ?? ""),
                          let dur = Double(nn.attributes["Duration"] ?? ""),
                          let vel = Double(nn.attributes["Velocity"] ?? "") else { continue }
                    notes.append(DAWNote(
                        pitch: p,
                        velocity: Int(vel.rounded()),
                        startBeat: clipStart + time,
                        durationBeats: dur,
                        channel: 1
                    ))
                }
            }
            notes.sort { a, b in
                if a.startBeat != b.startBeat { return a.startBeat < b.startBeat }
                return a.pitch < b.pitch
            }
        }
        return DAWClip(
            id: id,
            name: name,
            type: type,
            startBeat: startBeat,
            lengthBeats: lengthBeats,
            startSeconds: startBeat.flatMap { b in tempo.map { b * 60.0 / $0 } },
            lengthSeconds: lengthBeats.flatMap { b in tempo.map { b * 60.0 / $0 } },
            muted: muted,
            looped: looped,
            location: location,
            sourceFile: sourceFile,
            color: color,
            notes: notes,
            warpMode: warpMode,
            pitchSemitones: pitchSemitones,
            sampleRateHz: clipSampleRate
        )
    }
}

// MARK: - AbletonOSC live client (UDP, default 127.0.0.1:11000 → replies on source port)

public struct AbletonOSCLiveState {
    public var tempo: Double? = nil
    public var signatureNumerator: Int? = nil
    public var signatureDenominator: Int? = nil
    public var currentSongTime: Double? = nil
    public var isPlaying: Bool? = nil
    public var songLength: Double? = nil
    public var loop: Bool? = nil
    public var loopStart: Double? = nil
    public var loopLength: Double? = nil
    public var trackNames: [String] = []
    public var trackVolume: [Int: Double] = [:]
    public var trackPanning: [Int: Double] = [:]
    public var trackMute: [Int: Bool] = [:]
    public var trackSolo: [Int: Bool] = [:]
    public var trackArm: [Int: Bool] = [:]
    public var successfulQueries: Int = 0
    public var failedQueries: Int = 0

    public var hasAnyData: Bool {
        return tempo != nil || !trackNames.isEmpty || currentSongTime != nil || isPlaying != nil
    }
}

public final class AbletonOSCClient {
    public let host: String
    public let port: UInt16
    public let replyPort: UInt16
    public let transport: OSCDatagramTransport
    public let timeout: TimeInterval

    public init(host: String = "127.0.0.1", port: UInt16 = 11000, replyPort: UInt16 = 11001, transport: OSCDatagramTransport = UDPOSCTransport(), timeout: TimeInterval = 0.3) {
        self.host = host
        self.port = port
        self.replyPort = replyPort
        self.transport = transport
        self.timeout = timeout
    }

    public func exchange(_ message: OSCMessage) -> OSCMessage? {
        guard let raw = transport.exchange(message.encoded(), host: host, port: port, timeout: timeout) else { return nil }
        return OSCMessage.decode(raw)
    }

    public func query(_ address: String, arguments: [OSCValue] = []) -> OSCMessage? {
        return exchange(OSCMessage(address: address, arguments: arguments))
    }

    public func probe() -> Bool {
        guard let reply = query("/live/song/get/tempo") else { return false }
        return reply.arguments.first?.doubleValue != nil
    }

    private func valueArgument(_ reply: OSCMessage?, expectsIndex: Bool) -> OSCValue? {
        guard let args = reply?.arguments, !args.isEmpty else { return nil }
        if expectsIndex && args.count >= 2 { return args.last }
        return args.first
    }

    public func fetchLiveState(maxTracks: Int = 64) -> AbletonOSCLiveState {
        var st = AbletonOSCLiveState()
        func track(_ addr: String, _ index: Int) -> OSCMessage? {
            return query(addr, arguments: [.int(Int32(index))])
        }
        guard let tempoReply = query("/live/song/get/tempo") else {
            st.failedQueries += 1
            return st
        }
        if let v = valueArgument(tempoReply, expectsIndex: false)?.doubleValue {
            st.tempo = v
            st.successfulQueries += 1
        } else {
            st.failedQueries += 1
            return st
        }
        if let r = query("/live/song/get/signature_numerator"), let v = valueArgument(r, expectsIndex: false)?.intValue {
            st.signatureNumerator = v; st.successfulQueries += 1
        }
        if let r = query("/live/song/get/signature_denominator"), let v = valueArgument(r, expectsIndex: false)?.intValue {
            st.signatureDenominator = v; st.successfulQueries += 1
        }
        if let r = query("/live/song/get/current_song_time"), let v = valueArgument(r, expectsIndex: false)?.doubleValue {
            st.currentSongTime = v; st.successfulQueries += 1
        }
        if let r = query("/live/song/get/is_playing"), let v = valueArgument(r, expectsIndex: false)?.boolValue {
            st.isPlaying = v; st.successfulQueries += 1
        }
        if let r = query("/live/song/get/song_length"), let v = valueArgument(r, expectsIndex: false)?.doubleValue {
            st.songLength = v; st.successfulQueries += 1
        }
        if let r = query("/live/song/get/loop"), let v = valueArgument(r, expectsIndex: false)?.boolValue {
            st.loop = v; st.successfulQueries += 1
        }
        if let r = query("/live/song/get/loop_start"), let v = valueArgument(r, expectsIndex: false)?.doubleValue {
            st.loopStart = v; st.successfulQueries += 1
        }
        if let r = query("/live/song/get/loop_length"), let v = valueArgument(r, expectsIndex: false)?.doubleValue {
            st.loopLength = v; st.successfulQueries += 1
        }
        if let r = query("/live/song/get/track_names") {
            let names = r.arguments.compactMap { $0.stringValue }
            if !names.isEmpty {
                st.trackNames = names
                st.successfulQueries += 1
            }
        }
        let count = min(st.trackNames.count, max(0, maxTracks))
        for i in 0..<count {
            if let r = track("/live/track/get/volume", i), let v = valueArgument(r, expectsIndex: true)?.doubleValue {
                st.trackVolume[i] = v; st.successfulQueries += 1
            }
            if let r = track("/live/track/get/panning", i), let v = valueArgument(r, expectsIndex: true)?.doubleValue {
                st.trackPanning[i] = v; st.successfulQueries += 1
            }
            if let r = track("/live/track/get/mute", i), let v = valueArgument(r, expectsIndex: true)?.boolValue {
                st.trackMute[i] = v; st.successfulQueries += 1
            }
            if let r = track("/live/track/get/solo", i), let v = valueArgument(r, expectsIndex: true)?.boolValue {
                st.trackSolo[i] = v; st.successfulQueries += 1
            }
            if let r = track("/live/track/get/arm", i), let v = valueArgument(r, expectsIndex: true)?.boolValue {
                st.trackArm[i] = v; st.successfulQueries += 1
            }
        }
        return st
    }
}

/// Ableton Live adapter: `.als` (gzip XML) project parser + optional AbletonOSC live state.
public final class AbletonAdapter {
    public let projectPath: String?
    public let oscEnabled: Bool
    public let oscHost: String
    public let oscPort: UInt16
    public let oscReplyPort: UInt16
    private let oscTransport: OSCDatagramTransport
    private let fileManager: FileManager
    private let lock = NSLock()
    private var cachedKey: String?
    private var cachedSession: DAWSession?

    public init(projectPath: String?, oscEnabled: Bool, oscHost: String = "127.0.0.1", oscPort: UInt16 = 11000, oscReplyPort: UInt16 = 11001, oscTransport: OSCDatagramTransport = UDPOSCTransport(), fileManager: FileManager = .default) {
        self.projectPath = projectPath
        self.oscEnabled = oscEnabled
        self.oscHost = oscHost
        self.oscPort = oscPort
        self.oscReplyPort = oscReplyPort
        self.oscTransport = oscTransport
        self.fileManager = fileManager
    }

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

        var liveState: AbletonOSCLiveState? = nil
        var oscError: String? = nil
        if oscEnabled {
            let client = AbletonOSCClient(host: oscHost, port: oscPort, replyPort: oscReplyPort, transport: oscTransport)
            let state = client.fetchLiveState()
            if state.hasAnyData {
                liveState = state
            } else {
                oscError = "AbletonOSC 응답 없음 (udp \(oscHost):\(oscPort)) — Ableton Live에서 AbletonOSC Remote Script가 실행 중인지, 포트가 맞는지 확인하세요."
            }
        }

        var warnings: [String] = []
        var finalSession: DAWSession? = fileSession
        if var s = fileSession {
            if let live = liveState {
                mergeOSC(&s, live: live)
                finalSession = s
            }
            if let err = oscError {
                s.warnings.append(err)
                finalSession = s
            }
            warnings = s.warnings
        } else if let live = liveState {
            let s = sessionFromOSC(live)
            finalSession = s
            warnings = s.warnings
        }

        if let session = finalSession {
            let liveConnected = liveState != nil
            var diag: [String: Any] = [
                "project_path": projectURL?.path ?? NSNull(),
                "osc_enabled": oscEnabled,
                "osc_endpoint": "\(oscHost):\(oscPort)",
                "osc_connected": liveConnected
            ]
            if let e = oscError { diag["osc_error"] = e }
            if let fe = fileError { diag["project_file_error"] = fe }
            let source = fileSession != nil ? "project_file" : "ableton_osc"
            let probe = DAWAdapterProbe(
                id: "ableton",
                name: "Ableton Live",
                connected: true,
                state: "connected",
                source: source,
                projectPath: projectURL?.path ?? projectPath,
                live: liveConnected,
                message: nil,
                diagnostics: diag,
                dataCapabilities: liveConnected ? DAWDataCapabilities.abletonLive : DAWDataCapabilities.ableton
            )
            return DAWLoadResult(session: session, probe: probe, warnings: warnings)
        }

        let state: String
        let message: String
        if projectURL != nil {
            if let fe = fileError, fileManager.fileExists(atPath: projectURL!.path) {
                state = "parse_error"
                message = "Ableton 프로젝트(.als)를 파싱하지 못했습니다: \(fe)"
            } else {
                state = "project_file_missing"
                message = "Ableton 프로젝트 파일을 찾을 수 없습니다: \(projectURL!.path)"
            }
        } else if oscEnabled {
            state = "unreachable"
            message = oscError ?? "AbletonOSC에 연결하지 못했습니다."
        } else {
            state = "not_configured"
            message = "Ableton 프로젝트(.als) 경로 또는 AbletonOSC 설정이 없습니다."
        }
        var diag: [String: Any] = [
            "project_path": projectPath ?? NSNull(),
            "osc_enabled": oscEnabled,
            "osc_endpoint": "\(oscHost):\(oscPort)",
            "requirements": [
                "Ableton 프로젝트(.als) 경로를 AUDITORY_LINK_DAW_PROJECT 또는 daw.json abletonProject로 지정",
                "또는 Ableton Live에 AbletonOSC Remote Script(ideoforms/AbletonOSC)를 설치하고 UDP 11000으로 AUDITORY_LINK_ABLETON_OSC=1 활성화"
            ]
        ]
        if let fe = fileError { diag["project_file_error"] = fe }
        if let e = oscError { diag["osc_error"] = e }
        let probe = DAWAdapterProbe(id: "ableton", name: "Ableton Live", connected: false, state: state, source: nil, projectPath: projectPath, live: false, message: message, diagnostics: diag, dataCapabilities: DAWDataCapabilities.ableton)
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
        let parsed = try AbletonProjectParser.parse(url: url)
        lock.lock()
        cachedKey = key
        cachedSession = parsed
        lock.unlock()
        return parsed
    }

    private func mergeOSC(_ session: inout DAWSession, live: AbletonOSCLiveState) {
        session.live = true
        if let t = live.tempo { session.tempoBpm = t }
        if let n = live.signatureNumerator, let d = live.signatureDenominator {
            session.timeSignature = DAWTimeSignature(numerator: n, denominator: d)
        }
        let bpm = session.tempoBpm ?? 120.0
        if let playing = live.isPlaying {
            session.transport = DAWTransportInfo(state: playing ? "playing" : "stopped", playing: playing, recording: nil)
        }
        if let beats = live.currentSongTime {
            var ph = session.playhead ?? DAWPlayhead()
            ph.beat = beats
            ph.seconds = beats * 60.0 / bpm
            session.playhead = ph
        }
        if let loopOn = live.loop {
            var loop = session.loop ?? DAWLoopInfo(enabled: loopOn)
            loop.enabled = loopOn
            if let start = live.loopStart {
                loop.startBeat = start
                loop.startSeconds = start * 60.0 / bpm
            }
            if let len = live.loopLength, let start = live.loopStart {
                let end = start + len
                loop.endBeat = end
                loop.endSeconds = end * 60.0 / bpm
            }
            session.loop = loop
        }
        for (i, name) in live.trackNames.enumerated() {
            if let idx = session.tracks.firstIndex(where: { $0.index == i + 1 }) {
                if !name.isEmpty { session.tracks[idx].name = name }
                if let v = live.trackVolume[i] {
                    session.tracks[idx].volumeRaw = v
                    session.tracks[idx].volumeDb = alLinearToDb(v)
                }
                if let p = live.trackPanning[i] { session.tracks[idx].pan = p }
                if let m = live.trackMute[i] { session.tracks[idx].muted = m }
                if let s = live.trackSolo[i] { session.tracks[idx].soloed = s }
                if let a = live.trackArm[i] { session.tracks[idx].armed = a }
            }
        }
    }

    private func sessionFromOSC(_ live: AbletonOSCLiveState) -> DAWSession {
        var tracks: [DAWTrack] = []
        for (i, name) in live.trackNames.enumerated() {
            let vol = live.trackVolume[i]
            tracks.append(DAWTrack(
                id: "ableton-osc-track-\(i + 1)",
                index: i + 1,
                name: name.isEmpty ? "Track \(i + 1)" : name,
                type: "unknown",
                muted: live.trackMute[i] ?? false,
                soloed: live.trackSolo[i] ?? false,
                armed: live.trackArm[i] ?? false,
                volumeDb: vol.flatMap { alLinearToDb($0) },
                volumeRaw: vol,
                pan: live.trackPanning[i],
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
        let bpm = live.tempo ?? 120.0
        let ts: DAWTimeSignature? = {
            if let n = live.signatureNumerator, let d = live.signatureDenominator { return DAWTimeSignature(numerator: n, denominator: d) }
            return nil
        }()
        let playhead: DAWPlayhead? = live.currentSongTime.map { b in DAWPlayhead(beat: b, seconds: b * 60.0 / bpm) }
        let loop: DAWLoopInfo? = {
            guard let on = live.loop else { return nil }
            let start = live.loopStart
            let end: Double? = (live.loopStart != nil && live.loopLength != nil) ? live.loopStart! + live.loopLength! : nil
            return DAWLoopInfo(enabled: on, startBeat: start, endBeat: end, startSeconds: start.map { $0 * 60.0 / bpm }, endSeconds: end.map { $0 * 60.0 / bpm })
        }()
        let transport: DAWTransportInfo? = live.isPlaying.map { DAWTransportInfo(state: $0 ? "playing" : "stopped", playing: $0, recording: nil) }
        return DAWSession(
            adapterId: "ableton",
            dawName: "Ableton Live",
            dawVersion: nil,
            source: "ableton_osc",
            live: true,
            projectName: nil,
            projectPath: nil,
            projectFormat: nil,
            tempoBpm: live.tempo,
            timeSignature: ts,
            sampleRateHz: nil,
            playhead: playhead,
            selection: nil,
            loop: loop,
            markers: [],
            master: nil,
            tracks: tracks,
            transport: transport,
            warnings: ["AbletonOSC 라이브 상태만 읽었습니다(.als 프로젝트 미지정: 플러그인·클립·MIDI·오토메이션·로케이터 없음)."]
        )
    }
}
