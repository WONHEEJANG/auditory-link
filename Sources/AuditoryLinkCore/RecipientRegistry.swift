import Foundation

/// SEC-01/02/05 (v0.2, hardened in v0.3): recipient (client alias) registry.
///
/// Every request carries the caller's alias in `X-AuditoryLink-Recipient` (the MCP server sends
/// `AUDITORY_LINK_RECIPIENT`, or the MCP client name). The registry lets the user declare which
/// aliases are known and, optionally, reject every request from an alias that is not listed.
///
/// Sources (later wins):
///   1. `<home>/recipients.json` — `{ "require_registered": true, "recipients": ["claude-desktop", "codex"] }`
///   2. env `AUDITORY_LINK_RECIPIENTS` (comma separated) replaces the alias list
///   3. env `AUDITORY_LINK_REQUIRE_REGISTERED=1` forces default-deny for unlisted aliases
///
/// v0.3 hardening:
///   - Aliases match case-insensitively (stored and compared lowercased).
///   - If `recipients.json` exists but is not a valid config object, the registry
///     fails closed (`requireRegistered == true`, no aliases) and reports
///     `configError`, instead of silently falling back to the open default.
///   - A missing file keeps the previous open default.
public struct RecipientRegistry: Equatable {
    public let registered: [String]
    public let requireRegistered: Bool
    /// Non-nil when `recipients.json` existed but could not be parsed as a config.
    public let configError: String?

    public init(registered: [String] = [], requireRegistered: Bool = false, configError: String? = nil) {
        var seen = Set<String>()
        var out: [String] = []
        for raw in registered {
            let alias = RecipientRegistry.normalize(raw)
            if alias == "unknown-client" || seen.contains(alias) { continue }
            seen.insert(alias)
            out.append(alias)
        }
        self.registered = out
        self.requireRegistered = requireRegistered
        self.configError = configError
    }

    /// Canonical alias form: sanitized, trimmed and lowercased.
    public static func normalize(_ raw: String) -> String {
        return alSanitizeRecipient(raw).lowercased()
    }

    public func isRegistered(_ recipient: String) -> Bool {
        return registered.contains(RecipientRegistry.normalize(recipient))
    }

    /// true when the recipient may use the API. With `requireRegistered` off, every alias is allowed.
    public func isAllowed(_ recipient: String) -> Bool {
        if !requireRegistered { return true }
        return isRegistered(recipient)
    }

    public var summaryJSON: [String: Any] {
        return [
            "require_registered": requireRegistered,
            "registered": registered,
            "config_error": configError ?? NSNull()
        ]
    }

    public static func load(home: URL,
                            environment: [String: String] = ProcessInfo.processInfo.environment) -> RecipientRegistry {
        var aliases: [String] = []
        var require = false
        let fileURL = home.appendingPathComponent("recipients.json")
        if FileManager.default.fileExists(atPath: fileURL.path) {
            guard let data = try? Data(contentsOf: fileURL),
                  let parsed = try? JSONSerialization.jsonObject(with: data),
                  let obj = parsed as? [String: Any] else {
                // Config exists but is broken: fail closed rather than open.
                return RecipientRegistry(registered: [], requireRegistered: true,
                                         configError: "recipients_config_invalid")
            }
            if let rawList = obj["recipients"] {
                guard let list = rawList as? [String] else {
                    return RecipientRegistry(registered: [], requireRegistered: true,
                                             configError: "recipients_config_invalid")
                }
                aliases = list
            }
            if let rawRequire = obj["require_registered"] {
                guard let req = rawRequire as? Bool else {
                    return RecipientRegistry(registered: [], requireRegistered: true,
                                             configError: "recipients_config_invalid")
                }
                require = req
            }
        }
        if let envList = environment["AUDITORY_LINK_RECIPIENTS"], !envList.isEmpty {
            aliases = envList.split(separator: ",").map { String($0) }
        }
        if let envReq = environment["AUDITORY_LINK_REQUIRE_REGISTERED"], !envReq.isEmpty {
            require = (envReq == "1" || envReq.lowercased() == "true")
        }
        return RecipientRegistry(registered: aliases, requireRegistered: require)
    }
}
