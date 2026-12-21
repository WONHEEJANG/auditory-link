import Foundation

/// v0.6: one-click MCP client configuration snippets for the menu bar onboarding section.
/// Pure string builders (no AppKit / pasteboard) so they are unit-testable in AuditoryLinkCore.
public enum MCPConfigSnippets {

    /// Installed location of the bundled stdio server inside `AuditoryLink.app`.
    public static let defaultMCPPath = "/Applications/AuditoryLink.app/Contents/MacOS/auditory-link-mcp"

    public static let claudeDesktopConfigHint = "~/Library/Application Support/Claude/claude_desktop_config.json"
    public static let codexConfigHint = "~/.codex/config.toml"

    private static func jsonString(_ object: [String: Any]) -> String {
        if JSONSerialization.isValidJSONObject(object),
           let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]),
           let text = String(data: data, encoding: .utf8) {
            return text
        }
        return "{}"
    }

    /// `mcpServers` JSON entry for Claude Desktop and other JSON-configured MCP clients.
    public static func claudeDesktop(commandPath: String = defaultMCPPath, recipient: String = "claude-desktop") -> String {
        let obj: [String: Any] = [
            "mcpServers": [
                "auditory-link": [
                    "command": commandPath,
                    "env": ["AUDITORY_LINK_RECIPIENT": recipient]
                ] as [String: Any]
            ]
        ]
        return jsonString(obj)
    }

    /// Same shape with no recipient preset (for clients that pass their own name).
    public static func genericJSON(commandPath: String = defaultMCPPath, recipient: String = "mcp-client") -> String {
        let obj: [String: Any] = [
            "mcpServers": [
                "auditory-link": [
                    "command": commandPath,
                    "args": [String](),
                    "env": ["AUDITORY_LINK_RECIPIENT": recipient]
                ] as [String: Any]
            ]
        ]
        return jsonString(obj)
    }

    /// `~/.codex/config.toml` snippet for Codex CLI.
    public static func codexTOML(commandPath: String = defaultMCPPath, recipient: String = "codex") -> String {
        return """
        [mcp_servers.auditory-link]
        command = "\(commandPath)"
        env = { AUDITORY_LINK_RECIPIENT = "\(recipient)" }
        """
    }
}
