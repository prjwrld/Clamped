import Foundation
import Darwin

public enum SocketError: Error, CustomStringConvertible {
    case path(String), syscall(String, Int32), closed, timeout
    public var description: String {
        switch self {
        case .path(let p): return "socket path too long: \(p)"
        case .syscall(let name, let e): return "\(name) failed: \(String(cString: strerror(e)))"
        case .closed: return "connection closed"
        case .timeout: return "timed out"
        }
    }
}

private func withSockaddr<T>(_ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) throws -> T) throws -> T {
    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    let bytes = Array(path.utf8)
    let cap = MemoryLayout.size(ofValue: addr.sun_path)
    guard bytes.count < cap else { throw SocketError.path(path) }
    withUnsafeMutableBytes(of: &addr.sun_path) { raw in
        for (i, b) in bytes.enumerated() { raw[i] = b }
        raw[bytes.count] = 0
    }
    return try withUnsafePointer(to: &addr) {
        try $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            try body($0, socklen_t(MemoryLayout<sockaddr_un>.size))
        }
    }
}

/// Reads bytes until a newline. Lines are JSON, one request or reply each.
func readLine(fd: Int32, limit: Int = 4 << 20) throws -> Data {
    var data = Data()
    var buf = [UInt8](repeating: 0, count: 4096)
    while true {
        let n = Darwin.read(fd, &buf, buf.count)
        if n < 0 {
            if errno == EINTR { continue }
            if errno == EAGAIN || errno == EWOULDBLOCK { throw SocketError.timeout }
            throw SocketError.syscall("read", errno)
        }
        if n == 0 { if data.isEmpty { throw SocketError.closed } else { return data } }
        if let nl = buf[0..<n].firstIndex(of: 10) {
            data.append(contentsOf: buf[0..<nl]); return data
        }
        data.append(contentsOf: buf[0..<n])
        if data.count > limit { throw SocketError.syscall("read (too large)", EMSGSIZE) }
    }
}

func writeAll(fd: Int32, _ data: Data) throws {
    var payload = data; payload.append(10)
    try payload.withUnsafeBytes { raw in
        var off = 0
        while off < raw.count {
            let n = Darwin.write(fd, raw.baseAddress!.advanced(by: off), raw.count - off)
            if n < 0 { if errno == EINTR { continue }; throw SocketError.syscall("write", errno) }
            off += n
        }
    }
}

/// One-request-per-connection server. Each connection gets its own thread, so a handler
/// may block (for example while waiting for a phone answer) without stalling others.
public final class UnixSocketServer {
    public typealias Handler = (_ request: Data, _ peerUID: uid_t) -> Data
    private let path: String
    private let mode: mode_t
    private var fd: Int32 = -1

    public init(path: String, mode: mode_t = 0o600) { self.path = path; self.mode = mode }

    public func start(handler: @escaping Handler) throws {
        unlink(path)
        fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw SocketError.syscall("socket", errno) }
        try withSockaddr(path) { addr, len in
            guard bind(fd, addr, len) == 0 else { throw SocketError.syscall("bind", errno) }
        }
        chmod(path, mode)
        guard listen(fd, 16) == 0 else { throw SocketError.syscall("listen", errno) }
        let listenFD = fd
        Thread.detachNewThread {
            while true {
                let client = accept(listenFD, nil, nil)
                if client < 0 { if errno == EINTR { continue }; break }
                var one: Int32 = 1
                setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
                // A client that connects and never sends must not hold a thread forever.
                var tv = timeval(tv_sec: 5, tv_usec: 0)
                setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
                Thread.detachNewThread {
                    defer { close(client) }
                    var uid: uid_t = 0, gid: gid_t = 0
                    guard getpeereid(client, &uid, &gid) == 0 else { return }
                    guard let req = try? readLine(fd: client) else { return }
                    let reply = handler(req, uid)
                    try? writeAll(fd: client, reply)
                }
            }
        }
    }

    public func stop() { if fd >= 0 { close(fd); fd = -1 }; unlink(path) }
}

public enum UnixSocketClient {
    /// Sends one line and waits for one line back. `timeout` covers the whole reply wait.
    public static func send(_ data: Data, to path: String, timeout: TimeInterval) throws -> Data {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw SocketError.syscall("socket", errno) }
        defer { close(fd) }
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        var tv = timeval(tv_sec: Int(timeout), tv_usec: Int32((timeout - floor(timeout)) * 1_000_000))
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        try withSockaddr(path) { addr, len in
            guard connect(fd, addr, len) == 0 else { throw SocketError.syscall("connect", errno) }
        }
        try writeAll(fd: fd, data)
        return try readLine(fd: fd)
    }
}
