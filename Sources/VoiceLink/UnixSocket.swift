import Darwin
import Foundation

/// One end of a link connection: lines in, lines out, over a connected unix socket.
/// Why no library: Network.framework's NWListener cannot set a socket file's mode, and the mode is the whole
/// access rule here; the POSIX calls are the few below.
public final class LinkConnection: @unchecked Sendable {
    let fd: Int32
    /// Writes go out in order on this queue, never on the caller's thread: Voice sends from its main thread, and a
    /// client that stops reading must not stop Voice.
    let writer = DispatchQueue(label: "voice-link-write")
    private let lock = NSLock()
    /// No more lines are taken: set by close() and abort().
    private var shut = false
    /// Lines queued and not yet written are dropped: set by abort().
    private var aborted = false
    /// Bytes handed to `send` and not yet written.
    private var pending = 0
    private var endReason: End?

    /// The longest line Voice reads from a client: no request is near it, so a longer one is a client gone wrong.
    public static let requestLimit = 64 * 1024
    /// The longest line a client reads from Voice: a long take's final line, every word timed, stays well under it.
    public static let responseLimit = 16 * 1024 * 1024
    /// Bytes waiting to be written past which the other end is taken to have stopped reading, and is cut off.
    public static let pendingLimit = 1024 * 1024
    /// A single write that cannot finish in this time is a stalled reader: the connection is cut off.
    public static let writeTimeout = 5
    /// The most request lines Voice keeps waiting while it is busy with an earlier one (a permission prompt, a take
    /// being written): a client sending more is gone wrong, and is cut off.
    public static let requestBacklog = 64

    /// How the lines from the other end stopped.
    public enum End: Equatable, Sendable {
        /// The other end closed, or this end did.
        case closed
        /// A line passed the reader's limit, in bytes, and the connection was cut off.
        case tooLong(Int)
        /// More lines than the reader's backlog waited unread, and the connection was cut off.
        case backlog(Int)
    }

    init(fd: Int32) {
        self.fd = fd
        var timeout = timeval(tv_sec: Self.writeTimeout, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    }

    /// The descriptor is released only here, once no reader thread or queued write holds the connection: a number
    /// closed while a reader may still call read on it could be reused by another socket, and the reader would
    /// take that socket's lines.
    deinit {
        shutdown(fd, SHUT_RDWR)
        Darwin.close(fd)
    }

    /// Connects to the socket at `path`. Nothing there, or nothing listening, throws `VoiceLink.notRunning`.
    public static func connect(path: String) throws -> LinkConnection {
        var addr = try LinkServer.address(path)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw LinkError("cannot open a socket: \(String(cString: strerror(errno)))") }
        let r = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard r == 0 else {
            let e = errno
            Darwin.close(fd)
            if e == ENOENT || e == ECONNREFUSED || e == ENOTSOCK { throw LinkError(VoiceLink.notRunning(path: path)) }
            throw LinkError("cannot reach Voice at \(path): \(String(cString: strerror(e)))")
        }
        return LinkConnection(fd: fd)
    }

    /// Queues one line; a newline is added. Lines go out in the order sent. After close or abort, or once the other
    /// end has stopped reading (a write stalled or too much is waiting), lines are dropped and the connection is cut.
    public func send(_ line: String) {
        let data = Array((line + "\n").utf8)
        let overflow: Bool? = lock.withLock {
            guard !shut else { return nil }
            pending += data.count
            return pending > Self.pendingLimit
        }
        guard let overflow else { return }
        if overflow { return abort() }
        writer.async { [self] in
            defer { lock.withLock { pending -= data.count } }
            if lock.withLock({ aborted }) { return }
            var sent = 0
            while sent < data.count {
                let n = data[sent...].withUnsafeBytes { Self.write(fd, $0) }
                if n < 0, errno == EINTR { continue }
                guard n > 0 else { return abort() }
                sent += n
            }
        }
    }

    /// Writes to the socket; once the other end has closed it fails with EPIPE instead of killing the process with
    /// SIGPIPE. MSG_NOSIGNAL on each write, not SO_NOSIGPIPE once on the socket: macOS refuses that option (EINVAL)
    /// when the other end closed before it is set, and the next write then kills the process.
    static func write(_ fd: Int32, _ bytes: UnsafeRawBufferPointer) -> Int {
        Darwin.send(fd, bytes.baseAddress, bytes.count, MSG_NOSIGNAL)
    }

    /// Ends the connection once every line sent before it is written; the reader on both ends then sees the end.
    public func close() {
        let first: Bool = lock.withLock {
            guard !shut else { return false }
            shut = true
            return true
        }
        guard first else { return }
        writer.async { [self] in shutdown(fd, SHUT_RDWR) }
    }

    /// Cuts the connection at once, dropping lines not yet written; a write blocked on it fails.
    public func abort() {
        lock.withLock {
            shut = true
            aborted = true
        }
        shutdown(fd, SHUT_RDWR)
    }

    /// How the lines stopped, once the stream from `lines` has ended; nil before.
    public var end: End? { lock.withLock { endReason } }

    /// The lines that arrive, in order, without their newline, read on a thread of their own. The stream ends when
    /// the other end closes, this end closes, a line passes `limit` bytes, or more than `backlog` lines wait
    /// unread, either of which cuts the connection; `end` then says which.
    public func lines(limit: Int = LinkConnection.responseLimit, backlog: Int? = nil) -> AsyncStream<String> {
        AsyncStream(bufferingPolicy: backlog.map { .bufferingOldest($0) } ?? .unbounded) { continuation in
            let thread = Thread { [self] in
                var pending: [UInt8] = []
                var buf = [UInt8](repeating: 0, count: 65536)
                var why = End.closed
                // Bytes of `pending` already searched for a newline: rescanning a long line from its start on each
                // read made a 16 MiB line take minutes.
                var searched = 0
                reading: while true {
                    let n = buf.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
                    if n < 0, errno == EINTR { continue }
                    guard n > 0 else { break }
                    pending.append(contentsOf: buf[0..<n])
                    defer { searched = pending.count }
                    while let nl = pending[searched...].firstIndex(of: 10) {
                        searched = 0
                        guard nl <= limit else { why = .tooLong(limit); break reading }
                        let line = String(decoding: pending[..<nl], as: UTF8.self)
                        pending.removeSubrange(...nl)
                        if case .dropped = continuation.yield(line.hasSuffix("\r") ? String(line.dropLast()) : line) {
                            why = .backlog(backlog ?? 0)
                            break reading
                        }
                    }
                    if pending.count > limit { why = .tooLong(limit); break reading }
                }
                if why != .closed { abort() }
                lock.withLock { endReason = why }
                continuation.finish()
            }
            thread.name = "voice-link-read"
            thread.start()
        }
    }
}

/// Voice's end: a unix socket file only this user can reach, accepting connections on a thread of its own.
/// The access rule: the socket file is mode 0600 and its folder 0700, so only this user's programs connect, as only
/// they can press Voice's hotkey; a peer of another user is refused even so.
public final class LinkServer: @unchecked Sendable {
    public let path: String
    /// The write end of the accept thread's wake pipe; closing it ends the thread, which closes the socket.
    private var wake: Int32 = -1
    private var ownInode: ino_t?
    private let lock = NSLock()
    private var acceptThreadRuns = false
    /// Whether the accept thread still runs: from start until stop has woken it and it has closed the socket.
    var accepting: Bool { lock.withLock { acceptThreadRuns } }

    public init(path: String) { self.path = path }

    /// Takes the socket's path and accepts on a thread; each connection goes to `accept`.
    /// The folder is made 0700 when missing; the default folder must be this user's and is set to 0700. Something at
    /// the path is replaced only when it is this user's socket and nothing answers on it: a live one, another user's,
    /// or anything that is not a socket is refused and left alone. Two servers starting at once take turns, holding
    /// a lock on the folder, so they cannot both find a stale socket and replace each other's.
    public func start(accept: @escaping @Sendable (LinkConnection) -> Void) throws {
        var addr = try Self.address(path)
        let folder = (path as NSString).deletingLastPathComponent
        if !FileManager.default.fileExists(atPath: folder) {
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        }
        if folder == VoiceLink.defaultFolder.path {
            var st = stat()
            guard lstat(folder, &st) == 0, st.st_mode & S_IFMT == S_IFDIR, st.st_uid == getuid(), chmod(folder, 0o700) == 0 else {
                throw LinkError("cannot serve at \(path): \(folder) must be a folder of this user's, mode 0700")
            }
        }
        let folderLock = try Self.lockFolder(folder)
        defer { Self.unlockFolder(folderLock) }

        var existing = stat()
        if lstat(path, &existing) == 0 {
            guard existing.st_mode & S_IFMT == S_IFSOCK else {
                throw LinkError("cannot serve at \(path): something that is not a socket is there; move it away")
            }
            guard existing.st_uid == getuid() else {
                throw LinkError("cannot serve at \(path): another user's socket is there")
            }
            // Only a refused connection proves the socket stale; any other failure to probe it keeps it, as it may be
            // live.
            switch Result(catching: { try LinkConnection.connect(path: path) }) {
            case .success: throw LinkError("another Voice already answers at \(path)")
            case .failure(let e as LinkError) where e == LinkError(VoiceLink.notRunning(path: path)): break
            case .failure(let e):
                throw LinkError("cannot serve at \(path): cannot tell whether Voice answers there (\(e.localizedDescription))")
            }
            var now = stat()
            if lstat(path, &now) == 0, now.st_ino == existing.st_ino, unlink(path) != 0 {
                throw LinkError("cannot serve at \(path): \(String(cString: strerror(errno)))")
            }
        }

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw LinkError("cannot open a socket: \(String(cString: strerror(errno)))") }
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        // The folder is 0700, so no other user reaches the socket in the moment before its own mode is set.
        guard bound == 0, chmod(path, 0o600) == 0, listen(fd, 16) == 0 else {
            let e = String(cString: strerror(errno))
            if bound == 0 { unlink(path) }
            Darwin.close(fd)
            throw LinkError("cannot serve at \(path): \(e)")
        }
        var st = stat()
        if stat(path, &st) == 0 { ownInode = st.st_ino }
        var pipeEnds: [Int32] = [0, 0]
        guard pipe(&pipeEnds) == 0 else {
            Darwin.close(fd)
            var now = stat()
            if let ownInode, stat(path, &now) == 0, now.st_ino == ownInode { unlink(path) }
            throw LinkError("cannot serve at \(path): \(String(cString: strerror(errno)))")
        }
        lock.withLock {
            wake = pipeEnds[1]
            acceptThreadRuns = true
        }
        // Only this thread closes the listening socket, after its last accept: closed from stop() instead, its
        // number could be reused by another socket while this thread still accepts on it.
        // The listener is non-blocking, so an accept whose connection went away before it ran returns at once and
        // the thread goes back to poll, where the wake pipe can end it; an accepted socket is set blocking again.
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        let thread = Thread {
            defer {
                Darwin.close(fd)
                Darwin.close(pipeEnds[0])
                self.lock.withLock { self.acceptThreadRuns = false }
            }
            var watched = [pollfd(fd: fd, events: Int16(POLLIN), revents: 0),
                           pollfd(fd: pipeEnds[0], events: Int16(POLLIN), revents: 0)]
            while true {
                if poll(&watched, 2, -1) < 0 {
                    if errno == EINTR { continue }
                    return
                }
                if watched[1].revents != 0 { return }
                if watched[0].revents & Int16(POLLERR | POLLHUP | POLLNVAL) != 0 { return }
                guard watched[0].revents & Int16(POLLIN) != 0 else { continue }
                let c = Darwin.accept(fd, nil, nil)
                if c < 0 {
                    if errno == EINTR || errno == ECONNABORTED || errno == EAGAIN || errno == EWOULDBLOCK { continue }
                    return
                }
                _ = fcntl(c, F_SETFL, fcntl(c, F_GETFL) & ~O_NONBLOCK)
                var uid: uid_t = 0, gid: gid_t = 0
                guard getpeereid(c, &uid, &gid) == 0, uid == getuid() else { Darwin.close(c); continue }
                accept(LinkConnection(fd: c))
            }
        }
        thread.name = "voice-link-accept"
        thread.start()
    }

    /// Stops accepting and removes the socket file, only if it is still the one this server made.
    public func stop() {
        lock.withLock {
            guard wake >= 0 else { return }
            Darwin.close(wake)
            wake = -1
        }
        let folderLock = try? Self.lockFolder((path as NSString).deletingLastPathComponent)
        defer { folderLock.map(Self.unlockFolder) }
        var st = stat()
        if let ownInode, lstat(path, &st) == 0, st.st_ino == ownInode { unlink(path) }
    }

    /// An exclusive lock on the socket's folder, held while a server checks, replaces or removes the socket file.
    private static func lockFolder(_ folder: String) throws -> Int32 {
        let fd = open(folder, O_RDONLY)
        guard fd >= 0 else { throw LinkError("cannot lock \(folder): \(String(cString: strerror(errno)))") }
        guard flock(fd, LOCK_EX) == 0 else {
            let e = String(cString: strerror(errno))
            Darwin.close(fd)
            throw LinkError("cannot lock \(folder): \(e)")
        }
        return fd
    }

    private static func unlockFolder(_ fd: Int32) {
        flock(fd, LOCK_UN)
        Darwin.close(fd)
    }

    static func address(_ path: String) throws -> sockaddr_un {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        let room = MemoryLayout.size(ofValue: addr.sun_path)
        guard bytes.count < room else { throw LinkError("the socket path is longer than \(room - 1) bytes: \(path)") }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            for (i, b) in bytes.enumerated() { raw[i] = b }
            raw[bytes.count] = 0
        }
        return addr
    }
}
