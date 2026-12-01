import Darwin
import DeskmatesCore
import Foundation
import os

/// Unix-socket server for deskmates-hook. All socket work happens on a private serial
/// queue; requests are delivered to the main actor in arrival order.
///
/// Event-driven (DispatchSource), no polling: idle cost is zero.
final class BridgeServer: @unchecked Sendable {
    typealias ConnectionID = Int

    struct Handlers {
        var onRequest: @MainActor (BridgeRequest, ConnectionID) -> Void
        /// Called when a helper disconnects. For blocking requests this usually means the
        /// agent stopped waiting (answered in the terminal, timed out, or was killed).
        var onClose: @MainActor (ConnectionID) -> Void
    }

    enum StartError: Error, CustomStringConvertible {
        case pathTooLong, socket(Int32), bind(Int32), listen(Int32)
        var description: String {
            switch self {
            case .pathTooLong: "socket path too long"
            case .socket(let e): "socket() failed: \(String(cString: strerror(e)))"
            case .bind(let e): "bind() failed: \(String(cString: strerror(e)))"
            case .listen(let e): "listen() failed: \(String(cString: strerror(e)))"
            }
        }
    }

    private final class Connection {
        let id: ConnectionID
        let fd: Int32
        var buffer = LineBuffer()
        var source: DispatchSourceRead?
        init(id: ConnectionID, fd: Int32) { self.id = id; self.fd = fd }
    }

    private let log = Logger(subsystem: Deskmates.logSubsystem, category: "bridge")
    private let queue = DispatchQueue(label: "app.deskmates.bridge", qos: .userInitiated)
    private let paths: DeskmatesPaths
    private let handlers: Handlers

    // Guarded by `queue`.
    private var listenFD: Int32 = -1
    private var listenSource: DispatchSourceRead?
    private var connections: [ConnectionID: Connection] = [:]
    private var nextID: ConnectionID = 1

    init(paths: DeskmatesPaths = DeskmatesPaths(), handlers: Handlers) {
        self.paths = paths
        self.handlers = handlers
    }

    var socketPath: String { paths.socketURL.path }

    func start() throws {
        try queue.sync { try startOnQueue() }
    }

    func stop() {
        queue.sync {
            for connection in connections.values { connection.source?.cancel() }
            connections.removeAll()
            listenSource?.cancel()
            listenSource = nil
            listenFD = -1
            unlink(socketPath)
        }
    }

    /// Sends a decision for a blocking request and closes that helper connection.
    func reply(_ reply: BridgeReply, to connectionID: ConnectionID) {
        queue.async { [self] in
            guard let connection = connections[connectionID],
                  let line = try? BridgeCodec.encodeLine(reply) else { return }
            if !UnixSocket.writeAll(connection.fd, line, timeoutMs: 500) {
                log.error("reply write failed for connection \(connectionID)")
            }
            closeConnection(connection, notify: false)
        }
    }

    // MARK: - Queue-confined

    private func startOnQueue() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: paths.runDirectory, withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
        chmod(paths.runDirectory.path, 0o700)

        guard var addr = UnixSocket.address(for: socketPath) else { throw StartError.pathTooLong }
        unlink(socketPath) // stale socket from a previous run

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw StartError.socket(errno) }
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0 else { let e = errno; close(fd); throw StartError.bind(e) }
        chmod(socketPath, 0o600)
        guard listen(fd, 64) == 0 else { let e = errno; close(fd); throw StartError.listen(e) }
        UnixSocket.setNonBlocking(fd, true)

        listenFD = fd
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in self?.acceptPending() }
        source.setCancelHandler { close(fd) }
        source.resume()
        listenSource = source
        log.info("bridge listening at \(self.socketPath, privacy: .public)")
    }

    private func acceptPending() {
        while true {
            let clientFD = accept(listenFD, nil, nil)
            if clientFD < 0 { return } // EAGAIN: drained

            // Only talk to processes of the same user.
            var uid: uid_t = 0, gid: gid_t = 0
            guard getpeereid(clientFD, &uid, &gid) == 0, uid == getuid() else {
                close(clientFD)
                continue
            }
            UnixSocket.disableSigpipe(clientFD)
            UnixSocket.setNonBlocking(clientFD, true)

            let connection = Connection(id: nextID, fd: clientFD)
            nextID += 1
            connections[connection.id] = connection

            let source = DispatchSource.makeReadSource(fileDescriptor: clientFD, queue: queue)
            source.setEventHandler { [weak self, weak connection] in
                guard let self, let connection else { return }
                self.readAvailable(connection)
            }
            source.setCancelHandler { close(clientFD) }
            connection.source = source
            source.resume()
        }
    }

    private func readAvailable(_ connection: Connection) {
        var chunk = [UInt8](repeating: 0, count: 65_536)
        while true {
            let n = read(connection.fd, &chunk, chunk.count)
            if n > 0 {
                for line in connection.buffer.append(Data(chunk[0..<n])) { deliver(line, from: connection) }
                continue
            }
            if n < 0 && (errno == EAGAIN || errno == EINTR) { return }
            closeConnection(connection, notify: true) // EOF or error
            return
        }
    }

    private func deliver(_ line: Data, from connection: Connection) {
        guard let request = try? BridgeCodec.decode(BridgeRequest.self, from: line) else {
            log.error("dropping undecodable line (\(line.count) bytes)")
            return
        }
        log.debug("received \(request.agent, privacy: .public)/\(request.event, privacy: .public) id=\(request.id, privacy: .public)")
        let id = connection.id
        let onRequest = handlers.onRequest
        DispatchQueue.main.async { MainActor.assumeIsolated { onRequest(request, id) } }
    }

    private func closeConnection(_ connection: Connection, notify: Bool) {
        guard connections.removeValue(forKey: connection.id) != nil else { return }
        connection.source?.cancel()
        guard notify else { return }
        let id = connection.id
        let onClose = handlers.onClose
        DispatchQueue.main.async { MainActor.assumeIsolated { onClose(id) } }
    }
}
