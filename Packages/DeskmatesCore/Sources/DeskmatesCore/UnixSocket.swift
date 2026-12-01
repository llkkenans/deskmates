import Darwin
import Foundation

/// Minimal BSD-socket helpers shared by the hook helper (client) and the app (server).
public enum UnixSocket {
    /// Builds a `sockaddr_un`. Returns nil if the path does not fit `sun_path` (104 bytes on macOS).
    public static func address(for path: String) -> sockaddr_un? {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        let capacity = MemoryLayout.size(ofValue: addr.sun_path)
        guard bytes.count < capacity else { return nil }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            raw.copyBytes(from: bytes)
            raw[bytes.count] = 0
        }
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        return addr
    }

    public static func setNonBlocking(_ fd: Int32, _ on: Bool) {
        let flags = fcntl(fd, F_GETFL)
        guard flags >= 0 else { return }
        _ = fcntl(fd, F_SETFL, on ? (flags | O_NONBLOCK) : (flags & ~O_NONBLOCK))
    }

    public static func disableSigpipe(_ fd: Int32) {
        var one: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
    }

    /// Connects with a timeout. Returns a blocking fd, or nil on any failure.
    public static func connect(path: String, timeoutMs: Int32) -> Int32? {
        guard var addr = address(for: path) else { return nil }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        disableSigpipe(fd)
        setNonBlocking(fd, true)

        let result = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        if result != 0 {
            guard errno == EINPROGRESS || errno == EAGAIN else { close(fd); return nil }
            var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
            guard poll(&pfd, 1, timeoutMs) == 1 else { close(fd); return nil }
            var err: Int32 = 0
            var len = socklen_t(MemoryLayout<Int32>.size)
            guard getsockopt(fd, SOL_SOCKET, SO_ERROR, &err, &len) == 0, err == 0 else { close(fd); return nil }
        }
        setNonBlocking(fd, false)
        return fd
    }

    /// Writes everything, waiting on EAGAIN for non-blocking fds. Returns false on error.
    @discardableResult
    public static func writeAll(_ fd: Int32, _ data: Data, timeoutMs: Int32 = 1000) -> Bool {
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Bool in
            guard let base = raw.baseAddress else { return true }
            var offset = 0
            while offset < raw.count {
                let n = write(fd, base + offset, raw.count - offset)
                if n > 0 { offset += n; continue }
                if n < 0 && (errno == EAGAIN || errno == EINTR) {
                    var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                    if poll(&pfd, 1, timeoutMs) <= 0 { return false }
                    continue
                }
                return false
            }
            return true
        }
    }

    /// Reads one `\n`-terminated line within `timeoutMs`. Returns nil on timeout, EOF or error.
    public static func readLine(_ fd: Int32, timeoutMs: Int, maxLength: Int = 1 << 20) -> Data? {
        let deadline = DispatchTime.now().uptimeNanoseconds + UInt64(max(0, timeoutMs)) * 1_000_000
        var line = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        while true {
            let now = DispatchTime.now().uptimeNanoseconds
            guard now < deadline else { return nil }
            let remaining = Int32(clamping: (deadline - now) / 1_000_000 + 1)
            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let ready = poll(&pfd, 1, remaining)
            if ready < 0 { if errno == EINTR { continue } else { return nil } }
            if ready == 0 { return nil }
            let n = read(fd, &chunk, chunk.count)
            if n < 0 { if errno == EINTR || errno == EAGAIN { continue } else { return nil } }
            if n == 0 { return nil } // peer closed
            if let nl = chunk[0..<n].firstIndex(of: 0x0A) {
                line.append(contentsOf: chunk[0..<nl])
                return line
            }
            line.append(contentsOf: chunk[0..<n])
            if line.count > maxLength { return nil }
        }
    }
}
