import Foundation
import Network

public struct HTTPRequest {
    public let method: String
    public let path: String
    public let headers: [String: String]   // lower-cased names
    public let body: Data
}

public struct HTTPResponse {
    public let status: Int
    public let contentType: String
    public let body: Data

    public init(status: Int, contentType: String = "application/json; charset=utf-8", body: Data) {
        self.status = status
        self.contentType = contentType
        self.body = body
    }
}

enum HTTPRequestParser {
    static func headerSeparator(in data: Data) -> Range<Data.Index>? {
        return data.range(of: Data("\r\n\r\n".utf8))
    }

    static func parse(_ data: Data) -> (request: HTTPRequest, consumed: Int)? {
        guard let sep = headerSeparator(in: data) else { return nil }
        let headerData = data.subdata(in: data.startIndex..<sep.lowerBound)
        guard let headerText = String(data: headerData, encoding: .utf8) else { return nil }
        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return nil }
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else { return nil }
        let method = String(parts[0]).uppercased()
        var path = String(parts[1])
        if let q = path.firstIndex(of: "?") { path = String(path[..<q]) }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[key] = value
        }
        let contentLength = Int(headers["content-length"] ?? "0") ?? 0
        if headers["transfer-encoding"]?.lowercased().contains("chunked") == true {
            return nil
        }
        if contentLength < 0 || contentLength > 16 * 1024 * 1024 { return nil }
        let bodyStart = sep.upperBound
        let available = data.distance(from: bodyStart, to: data.endIndex)
        guard available >= contentLength else { return nil }
        let bodyEnd = data.index(bodyStart, offsetBy: contentLength)
        let body = data.subdata(in: bodyStart..<bodyEnd)
        let consumed = data.distance(from: data.startIndex, to: bodyEnd)
        return (HTTPRequest(method: method, path: path, headers: headers, body: body), consumed)
    }
}

/// Loopback-only HTTP/1.1 server (127.0.0.1, ephemeral port) built on Network.framework.
public final class LocalHTTPServer {
    public typealias Handler = (HTTPRequest) -> HTTPResponse

    private let handler: Handler
    private let queue = DispatchQueue(label: "com.wonheejang.auditorylink.http")
    private var listener: NWListener?
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private let stateLock = NSLock()

    public private(set) var port: UInt16 = 0

    public init(handler: @escaping Handler) {
        self.handler = handler
    }

    /// Starts listening on 127.0.0.1 and blocks until ready (or throws on failure).
    public func start(timeout: TimeInterval = 5.0) throws -> UInt16 {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: NWEndpoint.Host("127.0.0.1"), port: .any)
        let newListener = try NWListener(using: params)

        let semaphore = DispatchSemaphore(value: 0)
        var startError: Error? = nil
        var boundPort: UInt16 = 0

        newListener.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                boundPort = newListener.port?.rawValue ?? 0
                self?.port = boundPort
                semaphore.signal()
            case .failed(let error):
                startError = error
                semaphore.signal()
            default:
                break
            }
        }
        newListener.newConnectionHandler = { [weak self] connection in
            self?.accept(connection)
        }
        newListener.start(queue: queue)
        listener = newListener

        if semaphore.wait(timeout: .now() + timeout) == .timedOut {
            newListener.cancel()
            self.listener = nil
            throw NSError(domain: "AuditoryLink.LocalHTTPServer", code: 1, userInfo: [NSLocalizedDescriptionKey: "listener start timed out"])
        }
        if let error = startError {
            newListener.cancel()
            self.listener = nil
            throw error
        }
        if boundPort == 0 { throw NSError(domain: "AuditoryLink.LocalHTTPServer", code: 2, userInfo: [NSLocalizedDescriptionKey: "listener bound no port"]) }
        return boundPort
    }

    public func stop() {
        stateLock.lock()
        let currentListener = listener
        let conns = Array(connections.values)
        connections.removeAll()
        listener = nil
        stateLock.unlock()
        currentListener?.cancel()
        for c in conns { c.cancel() }
    }

    private func debugLog(_ message: String) {
        if ProcessInfo.processInfo.environment["AUDITORY_LINK_HTTP_LOG"] == "1" {
            FileHandle.standardError.write(Data("[http] \(message)\n".utf8))
        }
    }

    private func accept(_ connection: NWConnection) {
        debugLog("accept \(ObjectIdentifier(connection))")
        stateLock.lock()
        connections[ObjectIdentifier(connection)] = connection
        stateLock.unlock()
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled:
                self?.remove(connection)
            default:
                break
            }
        }
        connection.start(queue: queue)
        receive(connection, buffer: Data())
    }

    private func remove(_ connection: NWConnection) {
        stateLock.lock()
        connections.removeValue(forKey: ObjectIdentifier(connection))
        stateLock.unlock()
    }

    private func receive(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, isComplete, error in
            guard let self = self else { return }
            var combined = buffer
            if let data = data { combined.append(data) }

            if let parsed = HTTPRequestParser.parse(combined) {
                self.debugLog("request \(parsed.request.method) \(parsed.request.path) bytes=\(combined.count)")
                let response = self.handler(parsed.request)
                self.debugLog("response \(response.status) bytes=\(response.body.count)")
                self.send(response, on: connection)
                return
            }
            if error != nil || combined.count > 16 * 1024 * 1024 {
                self.debugLog("receive error: \(String(describing: error))")
                connection.cancel()
                self.remove(connection)
                return
            }
            if isComplete {
                connection.cancel()
                self.remove(connection)
                return
            }
            self.receive(connection, buffer: combined)
        }
    }

    private func send(_ response: HTTPResponse, on connection: NWConnection) {
        let reason = LocalHTTPServer.reasonPhrase(response.status)
        var header = "HTTP/1.1 \(response.status) \(reason)\r\n"
        header += "Content-Type: \(response.contentType)\r\n"
        header += "Content-Length: \(response.body.count)\r\n"
        header += "Cache-Control: no-store\r\n"
        header += "Connection: close\r\n"
        header += "\r\n"
        var out = Data(header.utf8)
        out.append(response.body)
        connection.send(content: out, completion: .contentProcessed { [weak self] _ in
            connection.cancel()
            if let self = self { self.remove(connection) }
        })
    }

    static func reasonPhrase(_ status: Int) -> String {
        switch status {
        case 200: return "OK"
        case 400: return "Bad Request"
        case 401: return "Unauthorized"
        case 403: return "Forbidden"
        case 404: return "Not Found"
        case 405: return "Method Not Allowed"
        case 409: return "Conflict"
        case 410: return "Gone"
        case 413: return "Payload Too Large"
        case 422: return "Unprocessable Entity"
        case 500: return "Internal Server Error"
        default: return "OK"
        }
    }
}
