import Darwin
import Foundation
import TandemControl

/// The control socket (ADR-0015). A Unix domain socket in a 0700 directory, mode 0600, and every
/// connection is checked with `getpeereid` against the current user. Event driven: dispatch
/// sources on a private serial queue, no polling, nothing runs while idle.
public final class ControlSocketServer: @unchecked Sendable {
    public typealias Handler = @Sendable (ControlProtocol.Request) async -> ControlProtocol.Response

    private let url: URL
    private let handler: Handler
    private let queue = DispatchQueue(label: "TandemTabs.control")
    private var listenFD: Int32 = -1
    private var acceptSource: DispatchSourceRead?
    private var clients: [Int32: Client] = [:]
    /// Called (on the main actor) when a client connects; the argument is the number of clients.
    public var onConnect: (@MainActor @Sendable (Int) -> Void)?

    private final class Client {
        let fd: Int32
        var source: DispatchSourceRead?
        var buffer = Data()
        init(fd: Int32) { self.fd = fd }
    }

    public init(url: URL = ControlProtocol.socketURL, handler: @escaping Handler) {
        self.url = url
        self.handler = handler
    }

    deinit { stopNow() }

    public enum StartError: Error, CustomStringConvertible {
        case failed(String)
        public var description: String { if case let .failed(m) = self { m } else { "" } }
    }

    /// Creates the socket and starts accepting. Replaces a stale socket file.
    public func start() throws {
        try queue.sync {
            guard listenFD < 0 else { return }
            let dir = url.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            chmod(dir.path, 0o700)
            unlink(url.path)

            let fd = socket(AF_UNIX, SOCK_STREAM, 0)
            guard fd >= 0 else { throw StartError.failed("socket() failed: \(errno)") }
            var address = sockaddr_un()
            address.sun_family = sa_family_t(AF_UNIX)
            let bytes = Array(url.path.utf8)
            guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else {
                close(fd)
                throw StartError.failed("socket path too long")
            }
            withUnsafeMutableBytes(of: &address.sun_path) { buffer in
                buffer.copyBytes(from: bytes)
                buffer[bytes.count] = 0
            }
            // No umask change: it is process-wide and races with other threads creating files.
            // The socket sits in a 0700 directory, so tightening its mode right after bind is safe.
            let bound = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
            }
            guard bound == 0, listen(fd, 8) == 0 else {
                close(fd)
                throw StartError.failed("bind/listen failed: \(errno)")
            }
            chmod(url.path, 0o600)
            _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
            listenFD = fd
            let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
            source.setEventHandler { [weak self] in self?.acceptClients() }
            source.resume()
            acceptSource = source
        }
    }

    /// Closes every connection and removes the socket file.
    public func stop() {
        queue.sync { stopNow() }
    }

    private func stopNow() {
        acceptSource?.cancel()
        acceptSource = nil
        for client in clients.values { client.source?.cancel(); close(client.fd) }
        clients.removeAll()
        if listenFD >= 0 {
            close(listenFD)
            listenFD = -1
            unlink(url.path)
        }
    }

    private func acceptClients() {
        while true {
            let fd = accept(listenFD, nil, nil)
            guard fd >= 0 else { return }
            var uid: uid_t = 0, gid: gid_t = 0
            guard getpeereid(fd, &uid, &gid) == 0, uid == getuid() else {
                close(fd)
                continue
            }
            var noSigPipe: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
            _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
            let client = Client(fd: fd)
            let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
            source.setEventHandler { [weak self, weak client] in
                guard let self, let client else { return }
                self.read(client)
            }
            source.resume()
            client.source = source
            clients[fd] = client
            let count = clients.count
            if let onConnect { Task { @MainActor in onConnect(count) } }
        }
    }

    private func read(_ client: Client) {
        var chunk = [UInt8](repeating: 0, count: 65536)
        while true {
            let count = Darwin.read(client.fd, &chunk, chunk.count)
            if count > 0 {
                client.buffer.append(contentsOf: chunk[0..<count])
                if client.buffer.count > 1_048_576 { drop(client); return } // no 1 MB requests
                continue
            }
            if count == 0 || (errno != EAGAIN && errno != EWOULDBLOCK) { drop(client); return }
            break
        }
        while let newline = client.buffer.firstIndex(of: 0x0A) {
            let line = Data(client.buffer[client.buffer.startIndex..<newline])
            client.buffer.removeSubrange(client.buffer.startIndex...newline)
            guard !line.isEmpty else { continue }
            let fd = client.fd
            let handler = handler
            Task { [weak self] in
                let response: ControlProtocol.Response
                if let request = try? JSONDecoder().decode(ControlProtocol.Request.self, from: line) {
                    response = await handler(request)
                } else {
                    response = .init(id: 0, error: .badParams("each line must be a JSON request {id, method, params}"))
                }
                self?.send(response, to: fd)
            }
        }
    }

    private func send(_ response: ControlProtocol.Response, to fd: Int32) {
        guard var data = try? JSONEncoder().encode(response) else { return }
        data.append(0x0A)
        queue.async { [weak self] in
            guard let self, self.clients[fd] != nil else { return }
            var offset = 0
            data.withUnsafeBytes { raw in
                while offset < raw.count {
                    let written = write(fd, raw.baseAddress! + offset, raw.count - offset)
                    if written > 0 { offset += written; continue }
                    if written < 0, errno == EAGAIN || errno == EWOULDBLOCK { usleep(1000); continue }
                    break
                }
            }
        }
    }

    private func drop(_ client: Client) {
        client.source?.cancel()
        close(client.fd)
        clients[client.fd] = nil
    }
}
