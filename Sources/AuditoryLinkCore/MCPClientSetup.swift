import Foundation

/// v0.12: one-click MCP client auto setup / diagnostics for the main window.
/// Pure Foundation (no AppKit) so detection and config merging are unit-testable with a temp home.
public enum MCPClientSetupError: Error, CustomStringConvertible {
    case unknownClient(String)
    case invalidExistingConfig(String)

    public var description: String {
        switch self {
        case .unknownClient(let id): return "알 수 없는 MCP 클라이언트입니다: \(id)"
        case .invalidExistingConfig(let path): return "기존 설정 파일을 JSON으로 해석하지 못했습니다: \(path) (파일을 그대로 두었습니다)"
        }
    }
}

public struct MCPClientDescriptor {
    public let id: String
    public let name: String
    public let configPath: String
    public let configDisplayPath: String
    public let format: String        // "json" | "toml"
    public let recipient: String
    public let installed: Bool
    public let configExists: Bool
    public let configured: Bool
    public let note: String
}

public struct MCPClientApplyResult {
    public let clientId: String
    public let clientName: String
    public let path: String
    public let changed: Bool
    public let backedUp: Bool
    public let backupPath: String?
    public let message: String
}

public enum MCPClientSetup {

    public static let clientIds = ["claude_desktop", "cursor", "codex"]

    public static func resolveCommandPath(bundleExecutableDirectory: String?) -> String {
        if let dir = bundleExecutableDirectory, !dir.isEmpty {
            let candidate = (dir as NSString).appendingPathComponent("auditory-link-mcp")
            if FileManager.default.isExecutableFile(atPath: candidate) { return candidate }
        }
        return MCPConfigSnippets.defaultMCPPath
    }

    private static func path(_ home: URL, _ relative: String) -> String {
        return home.appendingPathComponent(relative).path
    }

    private static func exists(_ p: String) -> Bool {
        return FileManager.default.fileExists(atPath: p)
    }

    private static func isExecutable(_ p: String) -> Bool {
        return FileManager.default.isExecutableFile(atPath: p)
    }

    private static func jsonContainsAuditoryLink(_ path: String) -> Bool {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let raw = try? JSONSerialization.jsonObject(with: data),
              let dict = raw as? [String: Any],
              let servers = dict["mcpServers"] as? [String: Any] else { return false }
        return servers["auditory-link"] != nil
    }

    private static func tomlContainsAuditoryLink(_ path: String) -> Bool {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return false }
        return text.contains("[mcp_servers.auditory-link]")
    }

    /// Detects Claude Desktop / Cursor / Codex installation and whether auditory-link is configured.
    public static func detect(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                              commandPath: String = MCPConfigSnippets.defaultMCPPath) -> [MCPClientDescriptor] {
        var out: [MCPClientDescriptor] = []

        // Claude Desktop
        let claudeConfig = path(home, "Library/Application Support/Claude/claude_desktop_config.json")
        let claudeDir = path(home, "Library/Application Support/Claude")
        let claudeInstalled = exists("/Applications/Claude.app") || exists(home.appendingPathComponent("Applications/Claude.app").path) || exists(claudeDir) || exists(claudeConfig)
        out.append(MCPClientDescriptor(
            id: "claude_desktop",
            name: "Claude Desktop",
            configPath: claudeConfig,
            configDisplayPath: MCPConfigSnippets.claudeDesktopConfigHint,
            format: "json",
            recipient: "claude-desktop",
            installed: claudeInstalled,
            configExists: exists(claudeConfig),
            configured: jsonContainsAuditoryLink(claudeConfig),
            note: claudeInstalled ? (jsonContainsAuditoryLink(claudeConfig) ? "설정됨 — Claude 재시작 후 사용" : "설치 감지 — 자동 설정으로 auditory-link 추가") : "Claude Desktop 미설치 — 설정을 복사해 수동으로 붙여넣을 수 있습니다"
        ))

        // Cursor
        let cursorConfig = path(home, ".cursor/mcp.json")
        let cursorDir = path(home, ".cursor")
        let cursorInstalled = exists("/Applications/Cursor.app") || exists(home.appendingPathComponent("Applications/Cursor.app").path) || exists(cursorDir) || exists(cursorConfig)
        out.append(MCPClientDescriptor(
            id: "cursor",
            name: "Cursor",
            configPath: cursorConfig,
            configDisplayPath: "~/.cursor/mcp.json",
            format: "json",
            recipient: "cursor",
            installed: cursorInstalled,
            configExists: exists(cursorConfig),
            configured: jsonContainsAuditoryLink(cursorConfig),
            note: cursorInstalled ? (jsonContainsAuditoryLink(cursorConfig) ? "설정됨 — Cursor MCP 재로드 후 사용" : "설치 감지 — 자동 설정으로 auditory-link 추가") : "Cursor 미설치 — 설정을 복사해 수동으로 붙여넣을 수 있습니다"
        ))

        // Codex
        let codexConfig = path(home, ".codex/config.toml")
        let codexDir = path(home, ".codex")
        let codexBin = isExecutable("/opt/homebrew/bin/codex") || isExecutable("/usr/local/bin/codex") || isExecutable(path(home, ".local/bin/codex"))
        let codexInstalled = exists(codexDir) || exists(codexConfig) || codexBin
        out.append(MCPClientDescriptor(
            id: "codex",
            name: "Codex",
            configPath: codexConfig,
            configDisplayPath: MCPConfigSnippets.codexConfigHint,
            format: "toml",
            recipient: "codex",
            installed: codexInstalled,
            configExists: exists(codexConfig),
            configured: tomlContainsAuditoryLink(codexConfig),
            note: codexInstalled ? (tomlContainsAuditoryLink(codexConfig) ? "설정됨 — Codex 재시작 후 사용" : "설치 감지 — 자동 설정으로 [mcp_servers.auditory-link] 추가") : "Codex 미설치 — 설정을 복사해 수동으로 붙여넣을 수 있습니다"
        ))
        _ = commandPath
        return out
    }

    public static func snippet(for clientId: String, commandPath: String = MCPConfigSnippets.defaultMCPPath) -> String? {
        switch clientId {
        case "claude_desktop": return MCPConfigSnippets.claudeDesktop(commandPath: commandPath)
        case "cursor": return MCPConfigSnippets.genericJSON(commandPath: commandPath, recipient: "cursor")
        case "codex": return MCPConfigSnippets.codexTOML(commandPath: commandPath)
        default: return nil
        }
    }

    private static func backup(_ fileURL: URL) -> String? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: fileURL.path) else { return nil }
        let backupURL = URL(fileURLWithPath: fileURL.path + ".bak")
        try? fm.removeItem(at: backupURL)
        do {
            try fm.copyItem(at: fileURL, to: backupURL)
            return backupURL.path
        } catch {
            return nil
        }
    }

    /// Applies (creates or merges) the auditory-link MCP server entry into the client's config file.
    /// Existing unrelated entries are preserved; an existing config file is backed up to `<path>.bak` first.
    @discardableResult
    public static func apply(clientId: String,
                             home: URL = FileManager.default.homeDirectoryForCurrentUser,
                             commandPath: String = MCPConfigSnippets.defaultMCPPath) throws -> MCPClientApplyResult {
        let fm = FileManager.default
        switch clientId {
        case "claude_desktop", "cursor":
            let recipient = clientId == "cursor" ? "cursor" : "claude-desktop"
            let configPath = clientId == "cursor" ? path(home, ".cursor/mcp.json") : path(home, "Library/Application Support/Claude/claude_desktop_config.json")
            let fileURL = URL(fileURLWithPath: configPath)
            var root: [String: Any] = [:]
            var existed = false
            if fm.fileExists(atPath: configPath) {
                existed = true
                let data = (try? Data(contentsOf: fileURL)) ?? Data()
                if !data.isEmpty {
                    guard let raw = try? JSONSerialization.jsonObject(with: data), let dict = raw as? [String: Any] else {
                        throw MCPClientSetupError.invalidExistingConfig(configPath)
                    }
                    root = dict
                }
            }
            var servers = root["mcpServers"] as? [String: Any] ?? [:]
            let entry: [String: Any] = [
                "command": commandPath,
                "env": ["AUDITORY_LINK_RECIPIENT": recipient]
            ]
            var changed = true
            if let existing = servers["auditory-link"] as? [String: Any],
               let existingData = try? JSONSerialization.data(withJSONObject: existing, options: [.prettyPrinted, .sortedKeys]),
               let newData = try? JSONSerialization.data(withJSONObject: entry, options: [.prettyPrinted, .sortedKeys]),
               existingData == newData {
                changed = false
            }
            let name = clientId == "cursor" ? "Cursor" : "Claude Desktop"
            if !changed {
                return MCPClientApplyResult(clientId: clientId, clientName: name, path: configPath, changed: false, backedUp: false, backupPath: nil, message: "\(name): 이미 같은 설정이 있습니다 (\(configPath))")
            }
            let parent = fileURL.deletingLastPathComponent()
            if !fm.fileExists(atPath: parent.path) {
                try fm.createDirectory(at: parent, withIntermediateDirectories: true, attributes: nil)
            }
            let backupPath = existed ? backup(fileURL) : nil
            servers["auditory-link"] = entry
            root["mcpServers"] = servers
            let outData = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
            try outData.write(to: fileURL, options: .atomic)
            return MCPClientApplyResult(clientId: clientId, clientName: name, path: configPath, changed: true, backedUp: backupPath != nil, backupPath: backupPath, message: "\(name): auditory-link 설정을 \(existed ? "병합" : "생성")했습니다 (\(configPath))")

        case "codex":
            let configPath = path(home, ".codex/config.toml")
            let fileURL = URL(fileURLWithPath: configPath)
            let snippet = MCPConfigSnippets.codexTOML(commandPath: commandPath, recipient: "codex")
            let existingText = (try? String(contentsOfFile: configPath, encoding: .utf8)) ?? ""
            let header = "[mcp_servers.auditory-link]"
            var newText: String
            if let range = existingText.range(of: header) {
                // Replace the existing section up to the next table header or EOF.
                let rest = existingText[range.lowerBound...]
                var sectionEnd = existingText.endIndex
                if let nextHeader = rest.dropFirst(header.count).range(of: "\n[") {
                    sectionEnd = nextHeader.lowerBound
                }
                newText = String(existingText[..<range.lowerBound]) + snippet + String(existingText[sectionEnd...])
                if !newText.hasSuffix("\n") { newText += "\n" }
            } else {
                var prefix = existingText
                if !prefix.isEmpty && !prefix.hasSuffix("\n") { prefix += "\n" }
                if !prefix.isEmpty { prefix += "\n" }
                newText = prefix + snippet + "\n"
            }
            if newText == existingText {
                return MCPClientApplyResult(clientId: clientId, clientName: "Codex", path: configPath, changed: false, backedUp: false, backupPath: nil, message: "Codex: 이미 같은 설정이 있습니다 (\(configPath))")
            }
            let parent = fileURL.deletingLastPathComponent()
            if !fm.fileExists(atPath: parent.path) {
                try fm.createDirectory(at: parent, withIntermediateDirectories: true, attributes: nil)
            }
            let existed = fm.fileExists(atPath: configPath)
            let backupPath = existed ? backup(fileURL) : nil
            try newText.write(to: fileURL, atomically: true, encoding: .utf8)
            return MCPClientApplyResult(clientId: clientId, clientName: "Codex", path: configPath, changed: true, backedUp: backupPath != nil, backupPath: backupPath, message: "Codex: \(existed ? "기존 config.toml에 병합" : "config.toml 생성")했습니다 (\(configPath))")

        default:
            throw MCPClientSetupError.unknownClient(clientId)
        }
    }
}
