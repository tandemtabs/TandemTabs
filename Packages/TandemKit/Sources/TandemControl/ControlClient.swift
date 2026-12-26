import Darwin
import Foundation

/// A blocking client for the control socket (CLI and MCP server). One connection, many requests.
public final class ControlClient {
    private let fd: Int32
    private var nextID = 1
    private var pending = Data()

    public enum ClientError: Error, CustomStringConvertible {
        case notRunning(String)
        case io(String)

        public var description: String {
            switch self {
            case let .notRunning(path):
                "TandemTabs is not running, or automation is off (no socket at \(path)). Turn it on in TandemTabs → Settings → Automation."
            case let .io(message): "Control connection failed: \(message)"
            }
        }
    }

    public init(socketURL: URL = ControlProtocol.socketURL) throws {
        let path = socketURL.path
        fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw ClientError.io("socket() failed") }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { throw ClientError.io("socket path too long") }
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            buffer.copyBytes(from: bytes)
            buffer[bytes.count] = 0
        }
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard result == 0 else {
            close(fd)
            throw ClientError.notRunning(path)
        }
        var timeout = timeval(tv_sec: 30, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    }

    deinit { close(fd) }

    /// Sends one request and waits for its response.
    public func call(_ method: String, _ params: JSONValue = .object([:])) throws -> ControlProtocol.Response {
        let request = ControlProtocol.Request(id: nextID, method: method, params: params)
        nextID += 1
        var line = try JSONEncoder().encode(request)
        line.append(0x0A)
        let written = line.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
        guard written == line.count else { throw ClientError.io("write failed") }
        while true {
            if let newline = pending.firstIndex(of: 0x0A) {
                let body = pending[pending.startIndex..<newline]
                pending.removeSubrange(pending.startIndex...newline)
                return try JSONDecoder().decode(ControlProtocol.Response.self, from: Data(body))
            }
            var buffer = [UInt8](repeating: 0, count: 65536)
            let count = read(fd, &buffer, buffer.count)
            guard count > 0 else { throw ClientError.io(count == 0 ? "connection closed" : "read failed (timeout?)") }
            pending.append(contentsOf: buffer[0..<count])
        }
    }
}
