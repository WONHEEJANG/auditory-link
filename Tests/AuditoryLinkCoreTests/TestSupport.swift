import Foundation
import XCTest
@testable import AuditoryLinkCore

final class FakeClock {
    var now: Double = 0
}

/// Deterministic 1 kHz-style sine chunk in 48 kHz stereo.
func makeSineChunk(frames: Int, startFrame: Int, frequency: Double, leftAmp: Float, rightAmp: Float, sampleRate: Int = 48000) -> ([Float], [Float]) {
    var l = [Float](repeating: 0, count: frames)
    var r = [Float](repeating: 0, count: frames)
    for i in 0..<frames {
        let t = Double(startFrame + i) / Double(sampleRate)
        let v = Float(sin(2.0 * Double.pi * frequency * t))
        l[i] = v * leftAmp
        r[i] = v * rightAmp
    }
    return (l, r)
}

/// Feeds `seconds` of continuous sine (default L=1.0, R=0.5 → right is -6.02 dB) in 10 ms chunks.
@discardableResult
func feedSine(engine: SessionEngine, seconds: Double, startAt: Double, frequency: Double = 1000, leftAmp: Float = 1.0, rightAmp: Float = 0.5) -> Double {
    var t = startAt
    var frame = 0
    let chunk = 480 // 10 ms
    let totalFrames = Int(seconds * Double(ALSampleRate))
    while frame < totalFrames {
        let n = min(chunk, totalFrames - frame)
        let (l, r) = makeSineChunk(frames: n, startFrame: frame, frequency: frequency, leftAmp: leftAmp, rightAmp: rightAmp)
        engine.ingest(left: l, right: r, at: t)
        frame += n
        t += Double(n) / Double(ALSampleRate)
    }
    return t
}

/// Feeds digital silence in 10 ms chunks.
@discardableResult
func feedSilence(engine: SessionEngine, seconds: Double, startAt: Double) -> Double {
    var t = startAt
    let chunk = 480
    var frames = Int(seconds * Double(ALSampleRate))
    let zeros = [Float](repeating: 0, count: chunk)
    while frames > 0 {
        let n = min(chunk, frames)
        engine.ingest(left: Array(zeros[0..<n]), right: Array(zeros[0..<n]), at: t)
        frames -= n
        t += Double(n) / Double(ALSampleRate)
    }
    return t
}

struct TestHTTPResult {
    let status: Int
    let json: [String: Any]
    let raw: Data
}

func errorCode(_ json: [String: Any]) -> String? {
    return (json["error"] as? [String: Any])?["code"] as? String
}

func errorDetails(_ json: [String: Any]) -> [String: Any] {
    return ((json["error"] as? [String: Any])?["details"] as? [String: Any]) ?? [:]
}

func httpCall(server: AuditoryLinkServer, method: String, path: String, body: [String: Any]? = nil, token: String? = nil, includeAuth: Bool = true, recipient: String? = "tester", requestId: String? = nil, extraHeaders: [String: String] = [:]) async -> TestHTTPResult {
    let url = URL(string: "http://127.0.0.1:\(server.port)\(path)")!
    var req = URLRequest(url: url)
    req.httpMethod = method
    if includeAuth {
        let effectiveToken = token ?? server.token
        req.setValue("Bearer \(effectiveToken)", forHTTPHeaderField: "Authorization")
    }
    if let recipient = recipient { req.setValue(recipient, forHTTPHeaderField: "X-AuditoryLink-Recipient") }
    if let requestId = requestId { req.setValue(requestId, forHTTPHeaderField: "X-AuditoryLink-Request-Id") }
    for (k, v) in extraHeaders { req.setValue(v, forHTTPHeaderField: k) }
    if let body = body {
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = alJSONData(body)
    }
    let config = URLSessionConfiguration.ephemeral
    config.timeoutIntervalForRequest = 20
    let session = URLSession(configuration: config)
    do {
        let (data, response) = try await session.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? -1
        let json = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any]) ?? [:]
        return TestHTTPResult(status: status, json: json, raw: data)
    } catch {
        return TestHTTPResult(status: -1, json: ["transport_error": "\(error)"], raw: Data())
    }
}

/// Synchronous HTTP POST for non-async tests (MCP integration).
func httpCallSync(port: UInt16, path: String, method: String = "POST", body: [String: Any]? = nil, headers: [String: String]) -> TestHTTPResult {
    let url = URL(string: "http://127.0.0.1:\(port)\(path)")!
    var req = URLRequest(url: url)
    req.httpMethod = method
    for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
    if let body = body {
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = alJSONData(body)
    }
    let semaphore = DispatchSemaphore(value: 0)
    var out = TestHTTPResult(status: -1, json: [:], raw: Data())
    let task = URLSession.shared.dataTask(with: req) { data, response, _ in
        let status = (response as? HTTPURLResponse)?.statusCode ?? -1
        let raw = data ?? Data()
        let json = ((try? JSONSerialization.jsonObject(with: raw)) as? [String: Any]) ?? [:]
        out = TestHTTPResult(status: status, json: json, raw: raw)
        semaphore.signal()
    }
    task.resume()
    _ = semaphore.wait(timeout: .now() + 20)
    return out
}

func makeTempHome() -> URL {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("al-test-\(UUID().uuidString)", isDirectory: true)
    return home
}

func makeTempDirectory() -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("al-daw-test-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

func writeTempFileData(_ data: Data, name: String) -> URL {
    let dir = makeTempDirectory()
    let url = dir.appendingPathComponent(name)
    try? data.write(to: url)
    return url
}

func writeTempFileText(_ text: String, name: String) -> URL {
    return writeTempFileData(Data(text.utf8), name: name)
}

/// Compresses data with /usr/bin/gzip -c so tests can build real gzip .als fixtures.
func testGzip(_ data: Data) -> Data {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/gzip")
    process.arguments = ["-c"]
    let inPipe = Pipe()
    let outPipe = Pipe()
    process.standardInput = inPipe
    process.standardOutput = outPipe
    process.standardError = FileHandle.nullDevice
    do {
        try process.run()
    } catch {
        return data
    }
    inPipe.fileHandleForWriting.write(data)
    try? inPipe.fileHandleForWriting.close()
    let out = outPipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return process.terminationStatus == 0 ? out : data
}

func testXMLPlist(_ object: Any) -> Data {
    return (try? PropertyListSerialization.data(fromPropertyList: object, format: .xml, options: 0)) ?? Data()
}

final class FakeDAWHTTPTransport: DAWHTTPTransport {
    var getHandler: (URL) -> DAWHTTPResponse = { _ in DAWHTTPResponse(status: 0, body: Data(), error: "no handler") }
    var postHandler: (URL, [String: Any]) -> DAWHTTPResponse = { _, _ in DAWHTTPResponse(status: 0, body: Data(), error: "no handler") }
    var requestedURLs: [String] = []

    func get(_ url: URL, timeout: TimeInterval) -> DAWHTTPResponse {
        requestedURLs.append(url.absoluteString)
        return getHandler(url)
    }

    func postJSON(_ url: URL, body: [String: Any], timeout: TimeInterval) -> DAWHTTPResponse {
        requestedURLs.append(url.absoluteString)
        return postHandler(url, body)
    }
}

final class FakeOSCTransport: OSCDatagramTransport {
    var handler: (OSCMessage) -> OSCMessage? = { _ in nil }
    var sent: [OSCMessage] = []

    func exchange(_ data: Data, host: String, port: UInt16, timeout: TimeInterval) -> Data? {
        guard let msg = OSCMessage.decode(data) else { return nil }
        sent.append(msg)
        guard let reply = handler(msg) else { return nil }
        return reply.encoded()
    }
}

final class FakeLogicDetector: LogicProcessDetecting {
    var info: LogicProcessInfo
    init(_ info: LogicProcessInfo = LogicProcessInfo()) { self.info = info }
    func detect() -> LogicProcessInfo { return info }
}

final class FakeProToolsDetector: ProToolsProcessDetecting {
    var info: ProToolsProcessInfo
    init(_ info: ProToolsProcessInfo = ProToolsProcessInfo()) { self.info = info }
    func detect() -> ProToolsProcessInfo { return info }
}

final class FakePTSLTransport: PTSLTransport {
    var handler: (String, [String: Any]) -> PTSLResponse = { _, _ in PTSLResponse(ok: false, error: "not configured") }
    var commands: [String] = []
    func send(command: String, request: [String: Any], timeout: TimeInterval) -> PTSLResponse {
        commands.append(command)
        return handler(command, request)
    }
}

func pngDimensions(_ data: Data) -> (width: Int, height: Int)? {
    let bytes = [UInt8](data)
    guard bytes.count >= 24 else { return nil }
    let sig: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
    guard Array(bytes[0..<8]) == sig else { return nil }
    func be32(_ offset: Int) -> Int {
        return (Int(bytes[offset]) << 24) | (Int(bytes[offset + 1]) << 16) | (Int(bytes[offset + 2]) << 8) | Int(bytes[offset + 3])
    }
    return (be32(16), be32(20))
}
