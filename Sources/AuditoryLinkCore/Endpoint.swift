import Foundation

/// Written once by the app at `~/Library/Application Support/AuditoryLink/endpoint.json` with mode 0600.
/// The per-install bearer token is the local IPC credential: without it, the HTTP server answers 401.
public struct EndpointInfo: Codable, Equatable {
    public var schema: Int = 1
    public var version: String = ALVersion
    public var host: String = "127.0.0.1"
    public var port: Int
    public var token: String
    public var pid: Int32
    public var createdAt: String
    /// Only present when the app runs with AUDITORY_LINK_TEST_MODE=1 (headless CI self-test).
    public var consentKey: String? = nil
}

public enum EndpointStoreError: Error, CustomStringConvertible {
    case notFound(URL)
    case insecurePermissions(path: String, mode: Int)
    case invalidContent(String)
    public var description: String {
        switch self {
        case .notFound(let url): return "endpoint file not found: \(url.path)"
        case .insecurePermissions(let path, let mode): return "endpoint file permissions too open (\(String(mode, radix: 8))) at \(path); expected 0600"
        case .invalidContent(let s): return "invalid endpoint file: \(s)"
        }
    }
}

public enum EndpointStore {
    public static func defaultHomeDirectory() -> URL {
        let env = ProcessInfo.processInfo.environment
        if let h = env["AUDITORY_LINK_HOME"], !h.isEmpty {
            return URL(fileURLWithPath: h, isDirectory: true)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent("AuditoryLink", isDirectory: true)
    }

    public static func endpointURL(home: URL) -> URL {
        return home.appendingPathComponent("endpoint.json")
    }

    public static func auditURL(home: URL) -> URL {
        return home.appendingPathComponent("audit.jsonl")
    }

    public static func ensureDirectory(_ dir: URL) throws {
        let fm = FileManager.default
        if !fm.fileExists(atPath: dir.path) {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
    }

    public static func writeEndpoint(_ info: EndpointInfo, home: URL) throws {
        try ensureDirectory(home)
        let url = endpointURL(home: home)
        let data = try JSONEncoder().encode(info)
        let tmp = home.appendingPathComponent("endpoint.json.tmp-\(alRandomHex(4))")
        let fm = FileManager.default
        fm.createFile(atPath: tmp.path, contents: data, attributes: [.posixPermissions: 0o600])
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tmp.path)
        if fm.fileExists(atPath: url.path) {
            try fm.removeItem(at: url)
        }
        try fm.moveItem(at: tmp, to: url)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    public static func readEndpoint(at url: URL, verifyPermissions: Bool = true) throws -> EndpointInfo {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { throw EndpointStoreError.notFound(url) }
        if verifyPermissions {
            if let attrs = try? fm.attributesOfItem(atPath: url.path),
               let perms = attrs[.posixPermissions] as? NSNumber {
                let mode = perms.intValue
                if (mode & 0o077) != 0 {
                    throw EndpointStoreError.insecurePermissions(path: url.path, mode: mode)
                }
            }
        }
        let data = try Data(contentsOf: url)
        do {
            return try JSONDecoder().decode(EndpointInfo.self, from: data)
        } catch {
            throw EndpointStoreError.invalidContent("\(error)")
        }
    }

    public static func readEndpoint(home: URL) throws -> EndpointInfo {
        return try readEndpoint(at: endpointURL(home: home))
    }

    public static func removeEndpoint(home: URL, onlyIfPID pid: Int32) {
        let url = endpointURL(home: home)
        if let info = try? readEndpoint(at: url, verifyPermissions: false), info.pid == pid {
            try? FileManager.default.removeItem(at: url)
        }
    }

    public static func currentEndpointURL() -> URL {
        let env = ProcessInfo.processInfo.environment
        if let p = env["AUDITORY_LINK_ENDPOINT"], !p.isEmpty {
            return URL(fileURLWithPath: p)
        }
        return endpointURL(home: defaultHomeDirectory())
    }
}
