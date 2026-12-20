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
