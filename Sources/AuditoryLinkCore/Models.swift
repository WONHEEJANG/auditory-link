import Foundation

// MARK: - Protocol constants (Auditory Link v0.4)

public let ALVersion = "0.10"
public let ALSampleRate = 48000
public let ALChannels = 2
public let ALWindowMs = 250
public let ALWindowFrames = 12000            // 250 ms at 48 kHz
public let ALFramesPerMs = 48
public let ALMaxBufferSeconds = 30
public let ALMaxBufferFrames = 1_440_000     // 30 s at 48 kHz stereo
public let ALMaxMeasureMs = 30000
public let ALMaxMeasureWindows = 120
public let ALMaxAudioMs = 8000
public let ALDefaultAudioMs = 4000
public let ALApprovalTTLSeconds = 30
public let ALApprovalCooldownSeconds = 60  // v0.3 re-prompt cooldown after expiry/denial
public let ALAuditRetentionDays = 7
public let ALStopGraceSeconds = 1.0          // silence gap that ends a playback pass
public let ALDiscardAfterStopSeconds = 60.0  // stopped buffer is discarded after 60 s
public let ALSilenceThreshold: Float = 1e-6  // below this peak a chunk counts as digital silence

// MARK: - Errors

public enum ALErrorCode: String {
    case noSignal = "NO_SIGNAL"
    case notEnoughAudio = "NOT_ENOUGH_AUDIO"
    case staleRange = "STALE_RANGE"
    case policyDenied = "POLICY_DENIED"
    case approvalPending = "APPROVAL_PENDING"
    case unsupported = "UNSUPPORTED"
    case tooLarge = "TOO_LARGE"
    case badRequest = "BAD_REQUEST"
    case unauthorized = "UNAUTHORIZED"
    case notFound = "NOT_FOUND"
    case internalError = "INTERNAL"
    case appNotRunning = "APP_NOT_RUNNING"
    case recipientNotRegistered = "RECIPIENT_NOT_REGISTERED"

    public var httpStatus: Int {
        switch self {
        case .badRequest: return 400
        case .unauthorized: return 401
        case .policyDenied, .recipientNotRegistered: return 403
        case .notFound: return 404
        case .noSignal, .notEnoughAudio, .approvalPending: return 409
        case .staleRange: return 410
        case .tooLarge: return 413
        case .unsupported: return 422
        case .internalError, .appNotRunning: return 500
        }
    }
}

public struct ALError: Error {
    public let code: ALErrorCode
    public let message: String
    public let details: [String: Any]

    public init(_ code: ALErrorCode, _ message: String, details: [String: Any] = [:]) {
        self.code = code
        self.message = message
        self.details = details
    }

    public func jsonObject(requestId: String) -> [String: Any] {
        var err: [String: Any] = ["code": code.rawValue, "message": message]
        if !details.isEmpty { err["details"] = details }
        return ["version": ALVersion, "request_id": requestId, "error": err]
    }
}

// MARK: - Small helpers

public func alISO8601(_ date: Date) -> String {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    formatter.timeZone = TimeZone(secondsFromGMT: 0)
    return formatter.string(from: date)
}

public func alRound(_ value: Double, _ places: Int) -> Double {
    let factor = pow(10.0, Double(places))
    return (value * factor).rounded() / factor
}

public func alRandomHex(_ bytes: Int = 8) -> String {
    var generator = SystemRandomNumberGenerator()
    var out = ""
    for _ in 0..<bytes {
        let b = UInt8.random(in: 0...255, using: &generator)
        out += String(format: "%02x", b)
    }
    return out
}

public func alRandomToken(bytes: Int = 32) -> String {
    var generator = SystemRandomNumberGenerator()
    var data = Data(capacity: bytes)
    for _ in 0..<bytes {
        data.append(UInt8.random(in: 0...255, using: &generator))
    }
    return data.base64EncodedString()
        .replacingOccurrences(of: "+", with: "-")
        .replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: "=", with: "")
}

public func alConstantTimeEquals(_ a: String, _ b: String) -> Bool {
    let ab = Array(a.utf8)
    let bb = Array(b.utf8)
    if ab.count != bb.count { return false }
    var diff: UInt8 = 0
    for i in 0..<ab.count { diff |= ab[i] ^ bb[i] }
    return diff == 0
}

public func alSanitizeRecipient(_ raw: String?) -> String {
    guard let raw = raw, !raw.isEmpty else { return "unknown-client" }
    var out = ""
    for scalar in raw.unicodeScalars {
        if out.count >= 64 { break }
        if scalar == " " || scalar == "-" || scalar == "_" || scalar == "." || scalar == "@" ||
            (scalar >= "0" && scalar <= "9") || (scalar >= "a" && scalar <= "z") || (scalar >= "A" && scalar <= "Z") {
            out.unicodeScalars.append(scalar)
        }
    }
    let trimmed = out.trimmingCharacters(in: .whitespaces)
    return trimmed.isEmpty ? "unknown-client" : trimmed
}

public func alJSONData(_ object: Any) -> Data {
    if JSONSerialization.isValidJSONObject(object),
       let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) {
        return data
    }
    return Data("{}".utf8)
}

public func alJSONString(_ object: Any) -> String {
    return String(data: alJSONData(object), encoding: .utf8) ?? "{}"
}

// MARK: - Measurement models

public struct WindowMetrics {
    public let startMs: Int
    /// nil outer value = completely silent window (both channels all zeros).
    /// Inner nils = that channel was completely silent.
    public let rmsDbfs: [Double?]?
    public let peakDbfs: [Double?]?
    public let silent: Bool

    public var jsonObject: [String: Any] {
        var obj: [String: Any] = ["start_ms": startMs]
        obj["rms_dbfs"] = WindowMetrics.jsonArray(rmsDbfs)
        obj["peak_dbfs"] = WindowMetrics.jsonArray(peakDbfs)
        obj["silent"] = silent
        return obj
    }

    static func jsonArray(_ values: [Double?]?) -> Any {
        guard let values = values else { return NSNull() }
        return values.map { value -> Any in
            if let value = value { return value }
            return NSNull()
        }
    }

    /// Max of both channels' peak dBFS, nil when silent. Used by the level meter.
    public var maxPeakDbfs: Double? {
        guard let peakDbfs = peakDbfs else { return nil }
        let values = peakDbfs.compactMap { $0 }
        return values.max()
    }
}

// MARK: - Session / capture models

public enum CaptureState: String {
    case stopped
    case capturing
    case waitingPermission = "waiting_permission"
    case error
}

public enum TransportState: String {
    case idle
    case playing
    case stopped
}

public struct CaptureSourceInfo: Equatable {
    public var kind: String          // "system_output" | "process" | "test_wav"
    public var name: String
    public var processIdentifier: Int32?
    public var sampleRateHz: Int
    public var sourceSampleRateHz: Int
    public var resampled: Bool
    public var channels: [String]

    public init(kind: String, name: String, processIdentifier: Int32?, sampleRateHz: Int = ALSampleRate, sourceSampleRateHz: Int = ALSampleRate, resampled: Bool = false, channels: [String] = ["L", "R"]) {
        self.kind = kind
        self.name = name
        self.processIdentifier = processIdentifier
        self.sampleRateHz = sampleRateHz
        self.sourceSampleRateHz = sourceSampleRateHz
        self.resampled = resampled
        self.channels = channels
    }

    public var jsonObject: [String: Any] {
        var obj: [String: Any] = [
            "kind": kind,
            "name": name,
            "sample_rate_hz": sampleRateHz,
            "source_sample_rate_hz": sourceSampleRateHz,
            "resampled": resampled,
            "channels": channels
        ]
        if let pid = processIdentifier { obj["process_identifier"] = Int(pid) } else { obj["process_identifier"] = NSNull() }
        return obj
    }
}
