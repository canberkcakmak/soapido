import Darwin
import Foundation

public struct DockerResponse: Sendable, Equatable {
    public let status: Int
    public let headers: [String: String]
    public let body: Data

    public init(status: Int, headers: [String: String], body: Data) {
        self.status = status
        self.headers = headers
        self.body = body
    }

    public var isSuccessful: Bool { (200..<300).contains(status) }

    public func header(_ name: String) -> String? { headers[name.lowercased()] }
}

public enum DockerTransportError: Error, Equatable {
    public enum Malformation: String, Sendable, Equatable {
        case noHeaderEnd
        case noStatusLine
        case chunkLength
        case chunkTruncated

        var detail: String {
            switch self {
            case .noHeaderEnd: return L("docker.error.no_header_end")
            case .noStatusLine: return L("docker.error.no_status_line")
            case .chunkLength: return L("docker.error.chunk_size")
            case .chunkTruncated: return L("docker.error.chunk_truncated")
            }
        }
    }

    case socketPathTooLong(String)
    case connectionFailed(path: String, errnoValue: Int32)
    case transferFailed(errnoValue: Int32)
    case malformedResponse(Malformation)
    case refused(status: Int, message: String)
}

extension DockerTransportError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .socketPathTooLong(let path):
            return L("docker.error.socket_path_too_long", path)
        case .connectionFailed(let path, let code):
            return L("docker.error.connection_failed", path, String(cString: strerror(code)))
        case .transferFailed(let code):
            return L("docker.error.transfer_failed", String(cString: strerror(code)))
        case .malformedResponse(let malformation):
            return L("docker.error.malformed_response", malformation.detail)
        case .refused(let status, let message):
            return L("docker.error.refused", status, message)
        }
    }
}

public protocol DockerTransport: Sendable {
    func get(_ path: String) throws -> DockerResponse
    func send(_ verb: DockerCall.Verb, _ path: String) throws -> DockerResponse
}

/// HTTP over a unix socket, which `URLSession` cannot open.
public struct DockerSocketTransport: DockerTransport {
    private static let usagePath = "/system/df"
    private static let usageTimeout: TimeInterval = 60

    private let socketPath: String
    private let timeout: TimeInterval

    public init(socketPath: String, timeout: TimeInterval = 10) {
        self.socketPath = socketPath
        self.timeout = timeout
    }

    public func get(_ path: String) throws -> DockerResponse {
        try request("GET", path)
    }

    public func send(_ verb: DockerCall.Verb, _ path: String) throws -> DockerResponse {
        try request(verb.rawValue, path)
    }

    /// Without `Content-Length: 0` the daemon may wait for a body until the socket times out.
    private func request(_ verb: String, _ path: String) throws -> DockerResponse {
        let request = """
        \(verb) \(path) HTTP/1.1\r
        Host: docker\r
        Accept: application/json\r
        User-Agent: Soapido\r
        Content-Length: 0\r
        Connection: close\r
        \r

        """
        let data = try exchange(
            Data(request.utf8), timeout: path.hasSuffix(Self.usagePath) ? max(timeout, Self.usageTimeout) : timeout
        )
        return try DockerHTTPResponseParser.parse(data)
    }

    private func exchange(_ request: Data, timeout: TimeInterval) throws -> Data {
        let descriptor = try connect(timeout: timeout)
        defer { close(descriptor) }

        try write(request, to: descriptor)
        return try readToEnd(from: descriptor)
    }

    private func connect(timeout: TimeInterval) throws -> Int32 {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)

        let pathBytes = Array(socketPath.utf8)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard pathBytes.count < capacity else {
            throw DockerTransportError.socketPathTooLong(socketPath)
        }
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            buffer.copyBytes(from: pathBytes)
            buffer[pathBytes.count] = 0
        }
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)

        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else {
            throw DockerTransportError.connectionFailed(path: socketPath, errnoValue: errno)
        }

        // Both directions time out, so a silent daemon cannot hold the scan.
        var limit = timeval(
            tv_sec: Int(timeout),
            tv_usec: Int32((timeout - timeout.rounded(.down)) * 1_000_000)
        )
        setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(descriptor, SOL_SOCKET, SO_SNDTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))

        let result = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0 else {
            let code = errno
            close(descriptor)
            throw DockerTransportError.connectionFailed(path: socketPath, errnoValue: code)
        }
        return descriptor
    }

    private func write(_ data: Data, to descriptor: Int32) throws {
        var sent = 0
        while sent < data.count {
            let written = data.withUnsafeBytes { buffer -> Int in
                guard let base = buffer.baseAddress else { return 0 }
                return Darwin.write(descriptor, base + sent, data.count - sent)
            }
            if written > 0 { sent += written; continue }
            // A signal interrupting the call is not a failure; anything else is.
            if written < 0 && errno == EINTR { continue }
            throw DockerTransportError.transferFailed(errnoValue: written < 0 ? errno : EIO)
        }
    }

    private func readToEnd(from descriptor: Int32) throws -> Data {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let count = buffer.withUnsafeMutableBytes { pointer -> Int in
                guard let base = pointer.baseAddress else { return 0 }
                return Darwin.read(descriptor, base, pointer.count)
            }
            if count == 0 { break }
            if count > 0 { data.append(contentsOf: buffer[0..<count]); continue }
            if errno == EINTR { continue }
            throw DockerTransportError.transferFailed(errnoValue: errno)
        }
        return data
    }
}

enum DockerHTTPResponseParser {
    private static let terminator = Data("\r\n\r\n".utf8)

    static func parse(_ data: Data) throws -> DockerResponse {
        guard let separator = data.range(of: terminator) else {
            throw DockerTransportError.malformedResponse(.noHeaderEnd)
        }
        let head = String(decoding: data[data.startIndex..<separator.lowerBound], as: UTF8.self)
        var lines = head.components(separatedBy: "\r\n")
        guard !lines.isEmpty else {
            throw DockerTransportError.malformedResponse(.noStatusLine)
        }

        let statusLine = lines.removeFirst().split(separator: " ", maxSplits: 2)
        guard statusLine.count >= 2, let status = Int(statusLine[1]) else {
            throw DockerTransportError.malformedResponse(.noStatusLine)
        }

        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[line.startIndex..<colon].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[name.lowercased()] = value
        }

        let rest = data[separator.upperBound...]
        let body: Data
        if headers["transfer-encoding"]?.lowercased().contains("chunked") == true {
            body = try dechunk(rest)
        } else if let length = headers["content-length"].flatMap(Int.init) {
            body = Data(rest.prefix(length))
        } else {
            body = Data(rest)
        }
        return DockerResponse(status: status, headers: headers, body: body)
    }

    /// The daemon sends `system/df` chunked.
    private static func dechunk(_ data: Data) throws -> Data {
        var body = Data()
        var cursor = data.startIndex
        while cursor < data.endIndex {
            guard let lineEnd = data[cursor...].range(of: Data("\r\n".utf8)) else {
                throw DockerTransportError.malformedResponse(.chunkTruncated)
            }
            let header = String(decoding: data[cursor..<lineEnd.lowerBound], as: UTF8.self)
            let digits = header.split(separator: ";", maxSplits: 1).first.map(String.init) ?? header
            guard let size = Int(digits.trimmingCharacters(in: .whitespaces), radix: 16) else {
                throw DockerTransportError.malformedResponse(.chunkLength)
            }
            if size == 0 { break }

            let start = lineEnd.upperBound
            let end = data.index(start, offsetBy: size, limitedBy: data.endIndex) ?? data.endIndex
            guard data.distance(from: start, to: end) == size else {
                throw DockerTransportError.malformedResponse(.chunkTruncated)
            }
            body.append(contentsOf: data[start..<end])
            cursor = data.index(end, offsetBy: 2, limitedBy: data.endIndex) ?? data.endIndex
        }
        return body
    }
}
