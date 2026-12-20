import Foundation

/// SEC-01/02/05 (v0.2): recipient (client alias) registry.
///
/// Every request carries the caller's alias in `X-AuditoryLink-Recipient` (the MCP server sends
/// `AUDITORY_LINK_RECIPIENT`, or the MCP client name). The registry lets the user declare which
/// aliases are known and, optionally, reject every request from an alias that is not listed.
///
/// Sources (later wins):
///   1. `<home>/recipients.json` — `{ "require_registered": true, "recipients": ["claude-desktop", "codex"] }`
///   2. env `AUDITORY_LINK_RECIPIENTS` (comma separated) replaces the alias list
///   3. env `AUDITORY_LINK_REQUIRE_REGISTERED=1` forces default-deny for unlisted aliases
public struct RecipientRegistry: Equatable {
    public let registered: [String]
    public let requireRegistered: Bool

    public init(registered: [String] = [], requireRegistered: Bool = false) {
        var seen = Set<String>()
        var out: [String] = []
        for raw in registered {
            let alias = alSanitizeRecipient(raw)
            if alias == "unknown-client" || seen.contains(alias) { continue }
            seen.insert(alias)
            out.append(alias)
        }
        self.registered = out
        self.requireRegistered = requireRegistered
    }

    public func isRegistered(_ recipient: String) -> Bool {
        return registered.contains(recipient)
    }

    /// true when the recipient may use the API. With `requireRegistered` off, every alias is allowed.
    public func isAllowed(_ recipient: String) -> Bool {
        if !requireRegistered { return true }
        return isRegistered(recipient)
    }

    public var summaryJSON: [String: Any] {
        return [
            "require_registered": requireRegistered,
            "registered": registered
        ]
    }

    public static func load(home: URL,
                            environment: [String: String] = ProcessInfo.processInfo.environment) -> RecipientRegistry {
        var aliases: [String] = []
        var require = false
        let fileURL = home.appendingPathComponent("recipients.json")
        if let data = try? Data(contentsOf: fileURL),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let list = obj["recipients"] as? [String] { aliases = list }
            if let req = obj["require_registered"] as? Bool { require = req }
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
