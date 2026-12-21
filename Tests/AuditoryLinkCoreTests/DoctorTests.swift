import XCTest
@testable import AuditoryLinkCore

private final class DoctorFakeTransport: HTTPTransport {
    var status: Int
    var body: Data
    var error: String?
    private(set) var lastRequest: URLRequest?

    init(status: Int = 200, body: Data = Data(), error: String? = nil) {
        self.status = status
        self.body = body
        self.error = error
    }

    func send(_ request: URLRequest, timeout: TimeInterval) -> HTTPTransportResult {
        lastRequest = request
        return HTTPTransportResult(status: status, body: body, transportError: error)
    }
}

/// v0.7: `auditory-link-mcp --doctor` self-diagnostics.
final class MCPDoctorTests: XCTestCase {

    private func writeEndpoint(home: URL, pid: Int32 = getpid(), port: Int = 45678, token: String = "tok-0123456789") throws {
        let info = EndpointInfo(schema: 1, version: ALVersion, host: "127.0.0.1", port: port, token: token, pid: pid, createdAt: alISO8601(Date()))
        try EndpointStore.writeEndpoint(info, home: home)
    }

    private func capsJSON(state: String = "capturing", policy: String = "approval_required", adapter: [String: Any]? = nil, pending: Any = NSNull()) -> Data {
        var caps: [String: Any] = [
            "version": ALVersion,
            "state": state,
            "capture": [
                "active": state == "capturing",
                "source": ["kind": "system_output", "name": "시스템 전체 출력", "sample_rate_hz": 48000]
            ],
            "buffer": ["available_ms": 12000],
            "audio": ["policy": policy],
            "pending_approval": pending,
            "session_adapter": adapter ?? [
                "daw": "none",
                "active_adapter": NSNull(),
                "connected_adapter": NSNull(),
                "adapters": [["id": "logic", "state": "not_running"], ["id": "reaper", "state": "not_running"]]
            ] as [String: Any]
        ]
        caps["version"] = ALVersion
        return alJSONData(caps)
    }

    func testMissingEndpointIsFailureWithGuide() {
        let home = makeTempDirectory().appendingPathComponent("home", isDirectory: true)
        let report = MCPDoctor.run(endpointURL: EndpointStore.endpointURL(home: home), transport: DoctorFakeTransport(), homeDirectory: home)
        XCTAssertEqual(report.failures, 1)
        XCTAssertEqual(report.exitCode, 1)
        XCTAssertEqual(report.items.first?.key, "endpoint.json")
        XCTAssertEqual(report.items.first?.status, "FAIL")
        XCTAssertFalse(report.guides.isEmpty)
        XCTAssertTrue(report.plainText.contains("Auditory Link Doctor"))
        XCTAssertTrue(report.plainText.contains("해결 가이드"))
    }

    func testHealthyReportIsAllOk() throws {
        let home = makeTempDirectory()
        try writeEndpoint(home: home)
        let adapter: [String: Any] = [
            "active_adapter": "logic",
            "connected_adapter": ["id": "logic", "name": "Logic Pro", "project_path": "/tmp/Nacre.logicx"],
            "adapters": [["id": "logic", "state": "connected"]]
        ]
        let transport = DoctorFakeTransport(status: 200, body: capsJSON(adapter: adapter))
        let report = MCPDoctor.run(endpointURL: EndpointStore.endpointURL(home: home), transport: transport, homeDirectory: home, recipient: "doctor-test")
        XCTAssertEqual(report.failures, 0)
        XCTAssertEqual(report.warnings, 0)
        XCTAssertEqual(report.exitCode, 0)
        XCTAssertEqual(transport.lastRequest?.value(forHTTPHeaderField: "Authorization"), "Bearer tok-0123456789")
        XCTAssertEqual(transport.lastRequest?.value(forHTTPHeaderField: "X-AuditoryLink-Recipient"), "doctor-test")
        XCTAssertTrue(report.plainText.contains("capturing"))
        XCTAssertTrue(report.plainText.contains("Logic Pro"))
        XCTAssertTrue(report.plainText.contains("정상"))
    }

    func testUnauthorizedAndStoppedStatesFail() throws {
        let home = makeTempDirectory()
        try writeEndpoint(home: home)
        let unauthorized = DoctorFakeTransport(status: 401, body: Data("{}".utf8))
        let r1 = MCPDoctor.run(endpointURL: EndpointStore.endpointURL(home: home), transport: unauthorized, homeDirectory: home)
        XCTAssertTrue(r1.items.contains { $0.key == "HTTP API" && $0.status == "FAIL" })
        XCTAssertEqual(r1.exitCode, 1)

        let stopped = DoctorFakeTransport(status: 200, body: capsJSON(state: "stopped", policy: "measure_only"))
        let r2 = MCPDoctor.run(endpointURL: EndpointStore.endpointURL(home: home), transport: stopped, homeDirectory: home)
        XCTAssertTrue(r2.items.contains { $0.key == "capture" && $0.status == "FAIL" })
        XCTAssertTrue(r2.guides.contains { $0.contains("수집 재개") })
    }

    func testPendingApprovalIsWarningAndShowsRemainingSeconds() throws {
        let home = makeTempDirectory()
        try writeEndpoint(home: home)
        let pending: [String: Any] = ["recipient": "claude-desktop", "remaining_seconds": 18, "range_id": "r1", "duration_ms": 1000]
        let report = MCPDoctor.run(endpointURL: EndpointStore.endpointURL(home: home), transport: DoctorFakeTransport(status: 200, body: capsJSON(pending: pending)), homeDirectory: home)
        XCTAssertEqual(report.failures, 0)
        XCTAssertEqual(report.warnings, 1)
        XCTAssertTrue(report.items.contains { $0.key == "approval" && $0.status == "WARN" && $0.detail.contains("18초") })
        XCTAssertTrue(report.plainText.contains("경고 1개"))
    }

    func testInsecureEndpointPermissionsFail() throws {
        let home = makeTempDirectory()
        try writeEndpoint(home: home)
        let url = EndpointStore.endpointURL(home: home)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
        let report = MCPDoctor.run(endpointURL: url, transport: DoctorFakeTransport(status: 200, body: capsJSON()), homeDirectory: home)
        XCTAssertTrue(report.items.contains { $0.key == "endpoint.json" && $0.status == "FAIL" })
    }

    func testTransportErrorFailsHttpCheck() throws {
        let home = makeTempDirectory()
        try writeEndpoint(home: home)
        let report = MCPDoctor.run(endpointURL: EndpointStore.endpointURL(home: home), transport: DoctorFakeTransport(status: 0, body: Data(), error: "connection refused"), homeDirectory: home)
        XCTAssertTrue(report.items.contains { $0.key == "HTTP API" && $0.status == "FAIL" && $0.detail.contains("connection refused") })
        XCTAssertEqual(report.exitCode, 1)
    }
}
