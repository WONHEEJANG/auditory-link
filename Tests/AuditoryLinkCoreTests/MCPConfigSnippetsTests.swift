import XCTest
@testable import AuditoryLinkCore

/// v0.6: menu bar onboarding — one-click MCP config snippets.
final class MCPConfigSnippetsTests: XCTestCase {

    func testClaudeDesktopSnippetIsValidJSONWithCommandAndRecipient() {
        let text = MCPConfigSnippets.claudeDesktop(commandPath: "/tmp/auditory-link-mcp", recipient: "claude-desktop")
        guard let data = text.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let servers = obj["mcpServers"] as? [String: Any],
              let entry = servers["auditory-link"] as? [String: Any] else {
            return XCTFail("not valid config JSON: \(text)")
        }
        XCTAssertEqual(entry["command"] as? String, "/tmp/auditory-link-mcp")
        let env = entry["env"] as? [String: String] ?? [:]
        XCTAssertEqual(env["AUDITORY_LINK_RECIPIENT"], "claude-desktop")
    }

    func testCodexTOMLSnippetHasSectionCommandAndRecipient() {
        let text = MCPConfigSnippets.codexTOML(commandPath: "/tmp/auditory-link-mcp", recipient: "codex")
        XCTAssertTrue(text.contains("[mcp_servers.auditory-link]"), text)
        XCTAssertTrue(text.contains("command = \"/tmp/auditory-link-mcp\""), text)
        XCTAssertTrue(text.contains("AUDITORY_LINK_RECIPIENT = \"codex\""), text)
    }

    func testGenericSnippetDefaults() {
        let text = MCPConfigSnippets.genericJSON()
        guard let data = text.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let servers = obj["mcpServers"] as? [String: Any],
              let entry = servers["auditory-link"] as? [String: Any] else {
            return XCTFail("not valid generic JSON: \(text)")
        }
        XCTAssertEqual(entry["command"] as? String, MCPConfigSnippets.defaultMCPPath)
        XCTAssertEqual((entry["args"] as? [Any])?.count, 0)
        let env = entry["env"] as? [String: String] ?? [:]
        XCTAssertEqual(env["AUDITORY_LINK_RECIPIENT"], "mcp-client")
    }
}
