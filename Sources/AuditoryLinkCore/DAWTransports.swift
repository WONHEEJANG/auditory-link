import Foundation
import Darwin

// MARK: - Synchronous HTTP transport for local DAW bridges (REAPER Web Remote, PTSL bridge)

public struct DAWHTTPResponse {
    public let status: Int
    public let body: Data
    public let error: String?

    public init(status: Int, body: Data, error: String? = nil) {
        self.status = status
        self.body = body
        self.error = error
    }

    public var bodyText: String {
        return String(data: body, encoding: .utf8) ?? ""
    }
}

public protocol DAWHTTPTransport {
    func get(_ url: URL, timeout: TimeInterval) -> DAWHTTPResponse
    func postJSON(_ url: URL, body: [String: Any], timeout: TimeInterval) -> DAWHTTPResponse
}

public final class URLSessionDAWHTTPTransport: DAWHTTPTransport {
    public init() {}

    public func get(_ url: URL, timeout: TimeInterval) -> DAWHTTPResponse {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = timeout
        return send(request, timeout: timeout)
    }

    public func postJSON(_ url: URL, body: [String: Any], timeout: TimeInterval) -> DAWHTTPResponse {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = alJSONData(body)
        return send(request, timeout: timeout)
    }

    private func send(_ request: URLRequest, timeout: TimeInterval) -> DAWHTTPResponse {
        let config = URLSessionConfiguration.ephemeral
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout
        config.connectionProxyDictionary = [:]
        let session = URLSession(configuration: config)
        let semaphore = DispatchSemaphore(value: 0)
        let lock = NSLock()
        var result = DAWHTTPResponse(status: 0, body: Data(), error: "no result")
        let task = session.dataTask(with: request) { data, response, error in
            lock.lock()
            if let error = error {
                result = DAWHTTPResponse(status: 0, body: Data(), error: error.localizedDescription)
            } else if let http = response as? HTTPURLResponse {
                result = DAWHTTPResponse(status: http.statusCode, body: data ?? Data(), error: nil)
            } else {
                result = DAWHTTPResponse(status: 0, body: Data(), error: "no HTTP response")
            }
            lock.unlock()
            semaphore.signal()
        }
        task.resume()
        let waited = semaphore.wait(timeout: .now() + max(0.05, timeout + 0.5))
        if waited == .timedOut {
            task.cancel()
            return DAWHTTPResponse(status: 0, body: Data(), error: "timeout")
        }
        lock.lock()
        defer { lock.unlock() }
        return result
    }
}

// MARK: - OSC 1.0 codec + UDP transport (AbletonOSC)

public enum OSCValue: Equatable {
    case int(Int32)
    case float(Float32)
    case string(String)
    case bool(Bool)
    case blob(Data)

    public var intValue: Int? {
        switch self {
        case .int(let v): return Int(v)
        case .float(let v): return Int(v.rounded())
        case .bool(let v): return v ? 1 : 0
        case .string(let s): return Int(s)
        case .blob: return nil
        }
    }

    public var doubleValue: Double? {
        switch self {
        case .int(let v): return Double(v)
        case .float(let v): return Double(v)
        case .bool(let v): return v ? 1.0 : 0.0
        case .string(let s): return Double(s)
        case .blob: return nil
        }
    }

    public var stringValue: String? {
        switch self {
        case .string(let s): return s
        case .int(let v): return String(v)
        case .float(let v): return String(v)
        case .bool(let v): return v ? "true" : "false"
        case .blob: return nil
        }
    }

    public var boolValue: Bool? {
        switch self {
        case .bool(let b): return b
        case .int(let i): return i != 0
        case .float(let f): return f != 0
        case .string(let s): return s.lowercased() == "true" || s == "1"
        case .blob: return nil
        }
    }
}

public struct OSCMessage: Equatable {
    public var address: String
    public var arguments: [OSCValue]

    public init(address: String, arguments: [OSCValue] = []) {
        self.address = address
        self.arguments = arguments
    }

    public func encoded() -> Data {
        var out = Data()
        OSCMessage.appendString(&out, address)
        var tags = ","
        for arg in arguments {
            switch arg {
            case .int: tags += "i"
            case .float: tags += "f"
            case .string: tags += "s"
            case .bool: tags += "i"
            case .blob: tags += "b"
            }
        }
        OSCMessage.appendString(&out, tags)
        for arg in arguments {
            switch arg {
            case .int(let v):
                var be = v.bigEndian
                withUnsafeBytes(of: &be) { out.append(contentsOf: $0) }
            case .float(let v):
                var be = v.bitPattern.bigEndian
                withUnsafeBytes(of: &be) { out.append(contentsOf: $0) }
            case .bool(let b):
                var be = Int32(b ? 1 : 0).bigEndian
                withUnsafeBytes(of: &be) { out.append(contentsOf: $0) }
            case .string(let s):
                OSCMessage.appendString(&out, s)
            case .blob(let data):
                var be = Int32(data.count).bigEndian
                withUnsafeBytes(of: &be) { out.append(contentsOf: $0) }
                out.append(data)
                OSCMessage.pad(&out)
            }
        }
        return out
    }

    static func appendString(_ out: inout Data, _ s: String) {
        out.append(contentsOf: Array(s.utf8))
        out.append(0)
        pad(&out)
    }

    static func pad(_ out: inout Data) {
        let rem = out.count % 4
        if rem != 0 {
            out.append(contentsOf: [UInt8](repeating: 0, count: 4 - rem))
        }
    }

    public static func decode(_ data: Data) -> OSCMessage? {
        let bytes = [UInt8](data)
        var offset = 0
        guard let address = readString(bytes, &offset) else { return nil }
        guard let typeTags = readString(bytes, &offset) else { return nil }
        guard typeTags.hasPrefix(",") else { return nil }
        var args: [OSCValue] = []
        for ch in typeTags.dropFirst() {
            switch ch {
            case "i":
                guard offset + 4 <= bytes.count else { return OSCMessage(address: address, arguments: args) }
                let v = OSCMessage.readInt32(bytes, offset); offset += 4
                args.append(.int(Int32(bitPattern: v)))
            case "f":
                guard offset + 4 <= bytes.count else { return OSCMessage(address: address, arguments: args) }
                let bits = OSCMessage.readUInt32(bytes, offset); offset += 4
                args.append(.float(Float(bitPattern: bits)))
            case "s":
                guard let s = readString(bytes, &offset) else { return OSCMessage(address: address, arguments: args) }
                args.append(.string(s))
            case "b":
                guard offset + 4 <= bytes.count else { return OSCMessage(address: address, arguments: args) }
                let len = Int(OSCMessage.readInt32(bytes, offset)); offset += 4
                let n = max(0, len)
                guard offset + n <= bytes.count else { return OSCMessage(address: address, arguments: args) }
                args.append(.blob(Data(bytes[offset..<(offset + n)])))
                offset += n
                let rem = offset % 4
                if rem != 0 { offset += 4 - rem }
            case "T":
                args.append(.bool(true))
            case "F":
                args.append(.bool(false))
            case "h":
                offset += 8
            case "d":
                offset += 8
            default:
                return OSCMessage(address: address, arguments: args)
            }
        }
        return OSCMessage(address: address, arguments: args)
    }

    private static func readString(_ bytes: [UInt8], _ offset: inout Int) -> String? {
        guard offset < bytes.count else { return nil }
        guard let zero = bytes[offset...].firstIndex(of: 0) else { return nil }
        let s = String(bytes: bytes[offset..<zero], encoding: .utf8) ?? ""
        offset = zero + 1
        let rem = offset % 4
        if rem != 0 { offset += 4 - rem }
        return s
    }

    private static func readUInt32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        return (UInt32(bytes[offset]) << 24) | (UInt32(bytes[offset + 1]) << 16) | (UInt32(bytes[offset + 2]) << 8) | UInt32(bytes[offset + 3])
    }

    private static func readInt32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        return readUInt32(bytes, offset)
    }
}

public protocol OSCDatagramTransport {
    func exchange(_ data: Data, host: String, port: UInt16, timeout: TimeInterval) -> Data?
}

/// Loopback UDP socket transport. AbletonOSC listens on 127.0.0.1:11000 and replies to
/// the querying socket's source port; a connected UDP socket receives that reply.
public final class UDPOSCTransport: OSCDatagramTransport {
    public init() {}

    public func exchange(_ data: Data, host: String, port: UInt16, timeout: TimeInterval) -> Data? {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        let whole = max(0, Int(timeout))
        let micros = Int32(max(0, timeout - floor(timeout)) * 1_000_000)
        var tv = timeval(tv_sec: whole, tv_usec: micros)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var addr = sockaddr_in()
        #if canImport(Darwin)
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        #endif
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        if inet_pton(AF_INET, host, &addr.sin_addr) != 1 { return nil }
        let connected = withUnsafePointer(to: &addr) { ptr -> Int32 in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sp in
                Darwin.connect(fd, sp, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard connected == 0 else { return nil }
        let sentCount: Int = data.withUnsafeBytes { raw -> Int in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return -1 }
            return Darwin.send(fd, base, data.count, 0)
        }
        guard sentCount >= 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: 65536)
        let capacity = buffer.count
        let received: Int = buffer.withUnsafeMutableBytes { raw -> Int in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return -1 }
            return Darwin.recv(fd, base, capacity, 0)
        }
        guard received > 0 else { return nil }
        return Data(buffer[0..<received])
    }
}

// MARK: - Pro Tools PTSL bridge transport
//
// PTSL (Pro Tools Scripting Library, Pro Tools 2022.12+) uses gRPC/protobuf. Auditory Link does
// not bundle a gRPC runtime; instead the adapter maps PTSL command names + JSON request/response
// fields and talks to a user-supplied local PTSL JSON bridge (AUDITORY_LINK_PTSL_BRIDGE or
// daw.json ptslBridgeURL). When the bridge is absent the adapter returns explicit diagnostics.

public struct PTSLResponse {
    public let ok: Bool
    public let body: [String: Any]
    public let error: String?

    public init(ok: Bool, body: [String: Any] = [:], error: String? = nil) {
        self.ok = ok
        self.body = body
        self.error = error
    }
}

public protocol PTSLTransport {
    func send(command: String, request: [String: Any], timeout: TimeInterval) -> PTSLResponse
}

public final class PTSLHTTPBridgeTransport: PTSLTransport {
    public let bridgeURL: URL
    private let http: DAWHTTPTransport

    public init(bridgeURL: URL, http: DAWHTTPTransport = URLSessionDAWHTTPTransport()) {
        self.bridgeURL = bridgeURL
        self.http = http
    }

    public func send(command: String, request: [String: Any], timeout: TimeInterval) -> PTSLResponse {
        let response = http.postJSON(bridgeURL, body: ["command": command, "request": request], timeout: timeout)
        if let error = response.error {
            return PTSLResponse(ok: false, error: error)
        }
        guard response.status == 200 else {
            return PTSLResponse(ok: false, error: "HTTP \(response.status): \(response.bodyText.prefix(200))")
        }
        guard let obj = try? JSONSerialization.jsonObject(with: response.body) as? [String: Any] else {
            return PTSLResponse(ok: false, error: "bridge response is not a JSON object")
        }
        if let err = obj["error"] {
            if let s = err as? String {
                return PTSLResponse(ok: false, error: s)
            }
            if let d = err as? [String: Any], let m = d["message"] as? String {
                return PTSLResponse(ok: false, error: m)
            }
            return PTSLResponse(ok: false, error: "bridge returned an error")
        }
        if let nested = obj["response"] as? [String: Any] {
            return PTSLResponse(ok: true, body: nested)
        }
        if let nested = obj["result"] as? [String: Any] {
            return PTSLResponse(ok: true, body: nested)
        }
        return PTSLResponse(ok: true, body: obj)
    }
}
