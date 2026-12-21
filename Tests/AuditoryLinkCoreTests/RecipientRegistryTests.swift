import XCTest
@testable import AuditoryLinkCore

/// v0.2 SEC-01/02/05: recipient alias registry + optional default-deny for unregistered aliases.
final class RecipientRegistryTests: XCTestCase {
    func testSanitizeDedupeAndDefaultOpen() {
        let reg = RecipientRegistry(registered: ["claude-desktop", " codex ", "claude-desktop", "", "bad alias!"], requireRegistered: false)
        XCTAssertEqual(reg.registered, ["claude-desktop", "codex", "bad alias"])
        XCTAssertFalse(reg.requireRegistered)
        XCTAssertTrue(reg.isRegistered("codex"))
        XCTAssertFalse(reg.isRegistered("stranger"))
        XCTAssertTrue(reg.isAllowed("anybody"), "default is open when require_registered is off")
    }

    func testAliasMatchingIsCaseInsensitive() {
        let reg = RecipientRegistry(registered: ["Claude-Desktop", "CODEX", "codex"], requireRegistered: true)
        XCTAssertEqual(reg.registered, ["claude-desktop", "codex"], "stored lowercased and deduped")
        XCTAssertTrue(reg.isRegistered("CLAUDE-DESKTOP"))
        XCTAssertTrue(reg.isRegistered("Codex"))
        XCTAssertTrue(reg.isAllowed("cOdEx"))
        XCTAssertFalse(reg.isAllowed("stranger"))
        XCTAssertNil(reg.configError)
    }

    func testBrokenConfigFileFailsClosed() throws {
        for bad in ["{not json", "[\"codex\"]", "{\"recipients\": \"codex\"}", "{\"require_registered\": \"yes\"}", ""] {
            let home = makeTempHome()
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            try bad.data(using: .utf8)!.write(to: home.appendingPathComponent("recipients.json"))
            let reg = RecipientRegistry.load(home: home, environment: [:])
            XCTAssertTrue(reg.requireRegistered, "broken config must fail closed: \(bad)")
            XCTAssertEqual(reg.registered, [])
            XCTAssertEqual(reg.configError, "recipients_config_invalid")
            XCTAssertFalse(reg.isAllowed("codex"))
            XCTAssertEqual(reg.summaryJSON["config_error"] as? String, "recipients_config_invalid")
        }
        // Missing file keeps the open default and reports no error.
        let missing = RecipientRegistry.load(home: makeTempHome(), environment: [:])
        XCTAssertFalse(missing.requireRegistered)
        XCTAssertNil(missing.configError)
        XCTAssertTrue(missing.summaryJSON["config_error"] is NSNull)
    }

    func testServerCapabilitiesExposeConfigErrorAndCaseInsensitiveAlias() async throws {
        let home = makeTempHome()
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try "{broken".data(using: .utf8)!.write(to: home.appendingPathComponent("recipients.json"))
        let broken = try AuditoryLinkServer(homeDirectory: home)
        _ = try broken.start()
        defer { broken.stop() }
        let rejected = await httpCall(server: broken, method: "GET", path: "/v1/capabilities", recipient: "codex")
        XCTAssertEqual(rejected.status, 403, "fail-closed registry rejects everyone")
        XCTAssertEqual(errorCode(rejected.json), "RECIPIENT_NOT_REGISTERED")

        let registry = RecipientRegistry(registered: ["Claude-Desktop"], requireRegistered: true)
        let server = try AuditoryLinkServer(homeDirectory: makeTempHome(), recipientRegistry: registry)
        _ = try server.start()
        defer { server.stop() }
        let allowed = await httpCall(server: server, method: "GET", path: "/v1/capabilities", recipient: "CLAUDE-DESKTOP")
        XCTAssertEqual(allowed.status, 200)
        let client = allowed.json["client"] as? [String: Any] ?? [:]
        XCTAssertEqual(client["registered"] as? Bool, true)
        XCTAssertTrue(client["config_error"] is NSNull)
        XCTAssertEqual(client["registered_aliases"] as? [String], ["claude-desktop"])
    }

    func testRequireRegisteredRejectsUnknownAlias() {
        let reg = RecipientRegistry(registered: ["codex"], requireRegistered: true)
        XCTAssertTrue(reg.isAllowed("codex"))
        XCTAssertFalse(reg.isAllowed("stranger"))
        XCTAssertFalse(reg.isAllowed("unknown-client"))
    }

    func testLoadFromFileAndEnvOverride() throws {
        let home = makeTempHome()
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let json = "{\"require_registered\": true, \"recipients\": [\"claude-desktop\", \"codex\"]}"
        try json.data(using: .utf8)!.write(to: home.appendingPathComponent("recipients.json"))
        let fromFile = RecipientRegistry.load(home: home, environment: [:])
        XCTAssertTrue(fromFile.requireRegistered)
        XCTAssertEqual(fromFile.registered, ["claude-desktop", "codex"])

        let fromEnv = RecipientRegistry.load(home: home, environment: ["AUDITORY_LINK_RECIPIENTS": "muse, claude", "AUDITORY_LINK_REQUIRE_REGISTERED": "0"])
        XCTAssertFalse(fromEnv.requireRegistered)
        XCTAssertEqual(fromEnv.registered, ["muse", "claude"])

        let empty = RecipientRegistry.load(home: makeTempHome(), environment: [:])
        XCTAssertEqual(empty.registered, [])
        XCTAssertFalse(empty.requireRegistered)
    }

    func testServerRejectsUnregisteredRecipientWhenRequired() async throws {
        let home = makeTempHome()
        let registry = RecipientRegistry(registered: ["claude-desktop"], requireRegistered: true)
        let server = try AuditoryLinkServer(homeDirectory: home, recipientRegistry: registry)
        _ = try server.start()
        defer { server.stop() }

        let rejected = await httpCall(server: server, method: "GET", path: "/v1/capabilities", recipient: "stranger")
        XCTAssertEqual(rejected.status, 403)
        XCTAssertEqual(errorCode(rejected.json), "RECIPIENT_NOT_REGISTERED")
        let details = errorDetails(rejected.json)
        XCTAssertEqual(details["recipient"] as? String, "stranger")

        let missingHeader = await httpCall(server: server, method: "GET", path: "/v1/capabilities", recipient: nil)
        XCTAssertEqual(missingHeader.status, 403)
        XCTAssertEqual(errorCode(missingHeader.json), "RECIPIENT_NOT_REGISTERED")

        let allowed = await httpCall(server: server, method: "GET", path: "/v1/capabilities", recipient: "claude-desktop")
        XCTAssertEqual(allowed.status, 200)
        let client = allowed.json["client"] as? [String: Any] ?? [:]
        XCTAssertEqual(client["recipient"] as? String, "claude-desktop")
        XCTAssertEqual(client["registered"] as? Bool, true)
        XCTAssertEqual(client["require_registered"] as? Bool, true)
        XCTAssertEqual(client["registered_aliases"] as? [String], ["claude-desktop"])

        // Audit log records the rejected recipient alias, never an audio payload.
        let entries = server.audit.readEntries()
        let denied = entries.filter { ($0["error_code"] as? String) == "RECIPIENT_NOT_REGISTERED" }
        XCTAssertGreaterThanOrEqual(denied.count, 2)
        XCTAssertEqual(denied.first?["recipient"] as? String, "stranger")
    }

    // MARK: - v0.5: recipients.json editor support

    func testSaveRoundTripAndPermissions() throws {
        let home = makeTempHome()
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try RecipientRegistry.save(home: home, registered: ["Claude-Desktop", " codex ", "claude-desktop", "unknown-client"], requireRegistered: true)
        let url = home.appendingPathComponent("recipients.json")
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0
        XCTAssertEqual(perms & 0o077, 0, "recipients.json must be 0600")
        let loaded = RecipientRegistry.load(home: home, environment: [:])
        XCTAssertEqual(loaded.registered, ["claude-desktop", "codex"])
        XCTAssertTrue(loaded.requireRegistered)
        XCTAssertNil(loaded.configError)
        XCTAssertEqual(loaded.source, .file)
        XCTAssertEqual(loaded.summaryJSON["source"] as? String, "file")
        // Saving again replaces the file atomically with the new alias list.
        try RecipientRegistry.save(home: home, registered: ["muse"], requireRegistered: false)
        let reloaded = RecipientRegistry.load(home: home, environment: [:])
        XCTAssertEqual(reloaded.registered, ["muse"])
        XCTAssertFalse(reloaded.requireRegistered)
    }

    func testSourceReflectsOriginAndEnvOverride() throws {
        let home = makeTempHome()
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let none = RecipientRegistry.load(home: home, environment: [:])
        XCTAssertEqual(none.source, .none)
        XCTAssertFalse(none.environmentOverridden)
        try RecipientRegistry.save(home: home, registered: ["codex"], requireRegistered: false)
        let file = RecipientRegistry.load(home: home, environment: [:])
        XCTAssertEqual(file.source, .file)
        let env = RecipientRegistry.load(home: home, environment: ["AUDITORY_LINK_REQUIRE_REGISTERED": "1"])
        XCTAssertEqual(env.source, .environment)
        XCTAssertTrue(env.environmentOverridden)
        XCTAssertTrue(env.requireRegistered)
        let envList = RecipientRegistry.load(home: home, environment: ["AUDITORY_LINK_RECIPIENTS": "muse, claude"])
        XCTAssertEqual(envList.source, .environment)
        XCTAssertEqual(envList.registered, ["muse", "claude"])
    }

    func testServerRegistryCanBeUpdatedAtRuntime() async throws {
        let home = makeTempHome()
        let server = try AuditoryLinkServer(homeDirectory: home)
        _ = try server.start()
        defer { server.stop() }
        let before = await httpCall(server: server, method: "GET", path: "/v1/capabilities", recipient: "stranger")
        XCTAssertEqual(before.status, 200)
        server.updateRecipients(RecipientRegistry(registered: ["claude-desktop"], requireRegistered: true))
        let after = await httpCall(server: server, method: "GET", path: "/v1/capabilities", recipient: "stranger")
        XCTAssertEqual(after.status, 403)
        XCTAssertEqual(errorCode(after.json), "RECIPIENT_NOT_REGISTERED")
        let ok = await httpCall(server: server, method: "GET", path: "/v1/capabilities", recipient: "CLAUDE-DESKTOP")
        XCTAssertEqual(ok.status, 200)
        let client = ok.json["client"] as? [String: Any] ?? [:]
        XCTAssertEqual(client["source"] as? String, "default")
        XCTAssertEqual(client["environment_overridden"] as? Bool, false)
        XCTAssertEqual(client["registered_aliases"] as? [String], ["claude-desktop"])
    }

    func testServerAllowsAnyRecipientByDefault() async throws {
        let home = makeTempHome()
        let server = try AuditoryLinkServer(homeDirectory: home)
        _ = try server.start()
        defer { server.stop() }

        let ok = await httpCall(server: server, method: "GET", path: "/v1/capabilities", recipient: "some-agent")
        XCTAssertEqual(ok.status, 200)
        let client = ok.json["client"] as? [String: Any] ?? [:]
        XCTAssertEqual(client["recipient"] as? String, "some-agent")
        XCTAssertEqual(client["registered"] as? Bool, false)
        XCTAssertEqual(client["require_registered"] as? Bool, false)
    }
}
