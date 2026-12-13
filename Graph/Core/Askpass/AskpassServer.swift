import Darwin
import Foundation

/// Listens for the `graph-askpass` helper on a socket only this user can reach, and relays each question to
/// `AskpassCenter`. A random token, new on every launch, keeps out anything git wasn't started with.
final class AskpassServer: @unchecked Sendable {
    static let shared = AskpassServer()

    private static let registerAtExit: Void = {
        atexit {
            AskpassServer.shared.cleanupSocketFiles()
        }
    }()

    private final class TaskBox: @unchecked Sendable {
        private let lock = NSLock()
        private var task: Task<Void, Never>?
        private var cancelledEarly = false

        func set(_ newTask: Task<Void, Never>) {
            lock.lock()
            task = newTask
            let shouldCancel = cancelledEarly
            lock.unlock()
            if shouldCancel { newTask.cancel() }
        }

        func cancel() {
            lock.lock()
            cancelledEarly = true
            let current = task
            lock.unlock()
            current?.cancel()
        }

        func current() -> Task<Void, Never>? {
            lock.lock()
            defer { lock.unlock() }
            return task
        }
    }

    private let token = (0..<32).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
    private let lock = NSLock()
    private var socketPath: String?
    private var tempDirectoryPath: String?

    /// Variables that make git and ssh ask through the bridge. Nil when it can't be set up.
    func environment(for session: AskpassSession) -> [String: String]? {
        guard let helper = Bundle.main.url(forAuxiliaryExecutable: AskpassWire.helperName),
              let path = start() else { return nil }
        return ["GIT_ASKPASS": helper.path,
                "SSH_ASKPASS": helper.path,
                "SSH_ASKPASS_REQUIRE": "force",
                AskpassWire.socketVariable: path,
                AskpassWire.tokenVariable: token,
                AskpassWire.operationVariable: session.id]
    }

    func cleanupSocketFiles() {
        lock.lock()
        let sock = socketPath
        let dir = tempDirectoryPath
        socketPath = nil
        tempDirectoryPath = nil
        lock.unlock()
        if let sock { _ = unlink(sock) }
        if let dir { _ = rmdir(dir) }
    }

    private func start() -> String? {
        _ = Self.registerAtExit
        lock.lock(); defer { lock.unlock() }
        if let socketPath, FileManager.default.fileExists(atPath: socketPath) { return socketPath }
        // mkdtemp creates the folder 0700.
        var template = Array((NSTemporaryDirectory() as NSString).appendingPathComponent("graph-XXXXXX").utf8CString)
        guard let created = template.withUnsafeMutableBufferPointer({ mkdtemp($0.baseAddress!) }) else { return nil }
        let dirPath = String(cString: created)
        let path = (dirPath as NSString).appendingPathComponent("askpass")
        let fd = AskpassWire.makeSocket()
        guard fd >= 0 else {
            _ = rmdir(dirPath)
            return nil
        }
        guard AskpassWire.withAddress(path, { bind(fd, $0, $1) }) == 0, chmod(path, 0o600) == 0, listen(fd, 8) == 0 else {
            close(fd)
            _ = unlink(path)
            _ = rmdir(dirPath)
            return nil
        }
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        Thread.detachNewThread { [weak self] in
            while true {
                let client = accept(fd, nil, nil)
                if client < 0 {
                    if errno == EINTR || errno == ECONNABORTED { continue }
                    break
                }
                _ = fcntl(client, F_SETFD, FD_CLOEXEC)
                DispatchQueue.global(qos: .userInitiated).async { self?.serve(client) }
            }
            close(fd)
        }
        tempDirectoryPath = dirPath
        socketPath = path
        return path
    }

    private func serve(_ fd: Int32) {
        var uid: uid_t = 0, gid: gid_t = 0
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        guard getpeereid(fd, &uid, &gid) == 0, uid == getuid(),
              let line = AskpassWire.readLine(from: fd),
              let request = try? JSONDecoder().decode(AskpassWire.Request.self, from: line),
              request.token == token else {
            close(fd)
            return
        }
        let prompt = AskpassPrompt(text: request.prompt, sshKind: request.kind)
        // Configure and resume the hang-up source BEFORE spawning the MainActor Task so a synchronous
        // responder never cancels an unresumed DispatchSource or leaks the descriptor.
        let hangUp = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .global())
        let taskBox = TaskBox()
        hangUp.setEventHandler {
            taskBox.cancel()
            hangUp.cancel()
        }
        // Closing only from here keeps the descriptor valid for as long as the source watches it.
        hangUp.setCancelHandler {
            Task {
                if let running = taskBox.current() {
                    _ = await running.value
                }
                close(fd)
            }
        }
        hangUp.resume()

        let task = Task { @MainActor in
            let answer = await AskpassCenter.shared.answer(operation: request.operation, prompt: prompt,
                                                           directory: request.directory)
            AskpassWire.writeLine(AskpassWire.Reply(answer: answer), to: fd)
            hangUp.cancel()
        }
        taskBox.set(task)
    }
}
