import Foundation

/// Local JSONL audit log (SEC-05). Records who asked for what and the outcome only:
/// timestamp, recipient alias, request ID, tool, duration, result/reason/error code.
/// Never records audio, measured values, or message text.
public final class AuditLog {
    public let fileURL: URL
    private let lock = NSLock()
    private var lastPrune: Date = .distantPast

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    private func ensureFile() {
        let dir = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        if !FileManager.default.fileExists(atPath: fileURL.path) {
            FileManager.default.createFile(atPath: fileURL.path, contents: Data(), attributes: [.posixPermissions: 0o600])
        }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }

    public func log(event: String, tool: String? = nil, recipient: String? = nil, requestId: String? = nil, durationMs: Int? = nil, result: String, reason: String? = nil, errorCode: String? = nil, now: Date = Date()) {
        lock.lock()
        defer { lock.unlock() }
        ensureFile()
        pruneLocked(now: now)
        var obj: [String: Any] = [
            "ts": alISO8601(now),
            "event": event,
            "result": result
        ]
        obj["tool"] = tool ?? NSNull()
        obj["recipient"] = recipient ?? NSNull()
        obj["request_id"] = requestId ?? NSNull()
        obj["duration_ms"] = durationMs ?? NSNull()
        obj["reason"] = reason ?? NSNull()
        obj["error_code"] = errorCode ?? NSNull()
        let line = alJSONString(obj) + "\n"
        if let handle = try? FileHandle(forWritingTo: fileURL) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data(line.utf8))
        } else if let data = line.data(using: .utf8) {
            try? data.write(to: fileURL)
        }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }

    public func prune(now: Date = Date(), retentionDays: Int = ALAuditRetentionDays) {
        lock.lock()
        defer { lock.unlock() }
        pruneLocked(now: now, retentionDays: retentionDays)
    }

    private func pruneLocked(now: Date, retentionDays: Int = ALAuditRetentionDays) {
        if now.timeIntervalSince(lastPrune) < 3600 { return }
        lastPrune = now
        guard let content = try? String(contentsOf: fileURL, encoding: .utf8) else { return }
        let cutoff = now.addingTimeInterval(-Double(retentionDays) * 86400.0)
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var kept: [String] = []
        var changed = false
        for line in content.split(separator: "\n") {
            let s = String(line)
            guard let data = s.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let tsString = obj["ts"] as? String,
                  let ts = parser.date(from: tsString) else {
                changed = true
                continue
            }
            if ts >= cutoff {
                kept.append(s)
            } else {
                changed = true
            }
        }
        if changed {
            let newContent = kept.isEmpty ? "" : kept.joined(separator: "\n") + "\n"
            try? newContent.data(using: .utf8)?.write(to: fileURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        }
    }

    /// Reads entries as JSON objects (used by tests / diagnostics).
    public func readEntries() -> [[String: Any]] {
        lock.lock()
        defer { lock.unlock() }
        guard let content = try? String(contentsOf: fileURL, encoding: .utf8) else { return [] }
        var out: [[String: Any]] = []
        for line in content.split(separator: "\n") {
            if let data = String(line).data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                out.append(obj)
            }
        }
        return out
    }

    /// Forces the next `log` call to re-run pruning (tests).
    public func resetPruneClock() {
        lock.lock()
        lastPrune = .distantPast
        lock.unlock()
    }
}
