import Foundation
import Darwin

public struct CommandResult: Sendable {
    public let exitCode: Int32
    public let output: String
    public let isSuccess: Bool
    public let timedOut: Bool
    public let cancelled: Bool

    public init(exitCode: Int32, output: String, timedOut: Bool = false, cancelled: Bool = false) {
        self.exitCode = exitCode
        self.output = output
        self.isSuccess = (exitCode == 0 && !timedOut && !cancelled)
        self.timedOut = timedOut
        self.cancelled = cancelled
    }
}

/// 可中止的子进程控制句柄（支持优雅 SIGTERM + 子进程树清理 + SIGKILL 兜底）
public final class ManagedProcessHandle: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var isCancelledFlag = false

    public init() {}

    public var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return isCancelledFlag
    }

    func attach(_ process: Process) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if isCancelledFlag {
            return false
        }
        self.process = process
        return true
    }

    func detach() {
        lock.lock()
        defer { lock.unlock() }
        self.process = nil
    }

    public func cancel() {
        let target: Process?
        lock.lock()
        isCancelledFlag = true
        target = process
        lock.unlock()

        if let target, target.isRunning {
            ProcessRunner.terminateProcessTree(rootPid: target.processIdentifier)
        }
    }
}

public final class ProcessRunner {
    private static let maxCapturedOutputBytes = 256 * 1024

    static func enrichedEnvironment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let extraPaths = [
            "/opt/homebrew/bin",
            "/opt/homebrew/sbin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin",
            "/usr/sbin",
            "/sbin"
        ]
        let currentPath = env["PATH"] ?? ""
        env["PATH"] = (extraPaths + [currentPath]).joined(separator: ":")
        return env
    }

    /// 递归收集指定父 PID 的所有后代进程，先发 SIGTERM，短延迟后对仍存活的发 SIGKILL
    public static func terminateProcessTree(rootPid: pid_t, graceSeconds: TimeInterval = 1.5) {
        guard rootPid > 0 else { return }
        let allPids = collectDescendantPids(of: rootPid) + [rootPid]
        for pid in allPids {
            _ = Darwin.kill(pid, SIGTERM)
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + graceSeconds) {
            let remaining = collectDescendantPids(of: rootPid) + [rootPid]
            for pid in remaining where Darwin.kill(pid, 0) == 0 {
                _ = Darwin.kill(pid, SIGKILL)
            }
        }
    }

    private static func collectDescendantPids(of parentPid: pid_t) -> [pid_t] {
        var result: [pid_t] = []
        var stack: [pid_t] = [parentPid]
        var visited: Set<pid_t> = [parentPid]

        while let current = stack.popLast() {
            let children = directChildPids(of: current)
            for child in children where !visited.contains(child) {
                visited.insert(child)
                result.append(child)
                stack.append(child)
            }
        }
        return result
    }

    private static func directChildPids(of parentPid: pid_t) -> [pid_t] {
        let initialBytes = proc_listchildpids(parentPid, nil, 0)
        guard initialBytes > 0 else { return [] }
        let count = Int(initialBytes) / MemoryLayout<pid_t>.size + 8
        var pids = Array<pid_t>(repeating: 0, count: count)
        let actualBytes = proc_listchildpids(parentPid, &pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        guard actualBytes > 0 else { return [] }
        let actualCount = Int(actualBytes) / MemoryLayout<pid_t>.size
        return Array(pids.prefix(actualCount)).filter { $0 > 0 }
    }

    private static func drainNonBlocking(fileDescriptor: Int32, limit: Int) -> Data {
        guard fileDescriptor >= 0, limit > 0 else { return Data() }
        let flags = fcntl(fileDescriptor, F_GETFL)
        if flags >= 0 {
            _ = fcntl(fileDescriptor, F_SETFL, flags | O_NONBLOCK)
        }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while data.count < limit {
            let maxRead = min(buffer.count, limit - data.count)
            let n = Darwin.read(fileDescriptor, &buffer, maxRead)
            if n > 0 {
                data.append(buffer, count: n)
            } else {
                break
            }
        }
        return data
    }

    /// 执行 Shell 命令（带超时保护与完整的输出收集）
    public static func run(command: String, timeout: TimeInterval = 30) async -> CommandResult {
        await runCancellable(command: command, workingDirectory: nil, timeout: timeout, handle: nil)
    }

    /// 执行可取消的 Shell 命令（支持工作目录、超时、子进程树终止与管道句柄安全清理）
    public static func runCancellable(
        command: String,
        workingDirectory: String? = nil,
        timeout: TimeInterval = 60,
        handle: ManagedProcessHandle? = nil
    ) async -> CommandResult {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                if handle?.isCancelled == true {
                    continuation.resume(returning: CommandResult(exitCode: -2, output: "[!] \(cancelledSuffix())", cancelled: true))
                    return
                }

                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/bin/bash")
                process.arguments = ["-c", command]
                process.environment = enrichedEnvironment()

                if let wd = workingDirectory?.trimmingCharacters(in: .whitespacesAndNewlines), !wd.isEmpty {
                    var isDir: ObjCBool = false
                    guard FileManager.default.fileExists(atPath: wd, isDirectory: &isDir), isDir.boolValue else {
                        let msg = isEnglishUI()
                            ? "Working directory does not exist: \(wd)"
                            : "工作目录不存在: \(wd)"
                        continuation.resume(returning: CommandResult(exitCode: -1, output: msg))
                        return
                    }
                    process.currentDirectoryURL = URL(fileURLWithPath: wd, isDirectory: true)
                }

                let pipe = Pipe()
                process.standardOutput = pipe
                process.standardError = pipe

                let stateLock = NSLock()
                var outputData = Data()
                var outputTruncated = false
                var timedOut = false
                var finished = false

                let readHandle = pipe.fileHandleForReading
                let writeHandle = pipe.fileHandleForWriting
                let readFd = readHandle.fileDescriptor
                let initFlags = fcntl(readFd, F_GETFL)
                if initFlags >= 0 {
                    _ = fcntl(readFd, F_SETFL, initFlags | O_NONBLOCK)
                }
                var handleClosed = false

                let appendChunkLocked: (Data) -> Void = { chunk in
                    guard !chunk.isEmpty else { return }
                    if outputData.count < maxCapturedOutputBytes {
                        let remain = maxCapturedOutputBytes - outputData.count
                        if chunk.count <= remain {
                            outputData.append(chunk)
                        } else {
                            outputData.append(chunk.prefix(remain))
                            outputTruncated = true
                        }
                    } else {
                        outputTruncated = true
                    }
                }

                readHandle.readabilityHandler = { fh in
                    stateLock.lock()
                    defer { stateLock.unlock() }
                    guard !handleClosed else {
                        fh.readabilityHandler = nil
                        return
                    }
                    let chunk = drainNonBlocking(fileDescriptor: fh.fileDescriptor, limit: 65536)
                    appendChunkLocked(chunk)
                }

                var timer: DispatchSourceTimer?

                process.terminationHandler = { proc in
                    readHandle.readabilityHandler = nil
                    handle?.detach()

                    stateLock.lock()
                    timer?.cancel()
                    timer = nil
                    if finished {
                        stateLock.unlock()
                        return
                    }
                    finished = true
                    if !handleClosed {
                        let tail = drainNonBlocking(fileDescriptor: readHandle.fileDescriptor, limit: maxCapturedOutputBytes)
                        appendChunkLocked(tail)
                        handleClosed = true
                        try? readHandle.close()
                    }
                    let didTimeout = timedOut
                    let didTruncate = outputTruncated
                    let captured = outputData
                    stateLock.unlock()

                    let didCancel = handle?.isCancelled == true && !didTimeout
                    var outputStr = String(data: captured, encoding: .utf8) ?? String(decoding: captured, as: UTF8.self)
                    if didTruncate {
                        let truncNote = isEnglishUI()
                            ? "\n[Output truncated at 256 KB]"
                            : "\n[输出超过 256 KB，已截断显示]"
                        outputStr += truncNote
                    }
                    if didTimeout {
                        outputStr += "\n[!] \(timeoutSuffix())"
                    } else if didCancel {
                        outputStr += "\n[!] \(cancelledSuffix())"
                    }

                    let exitCode: Int32 = didTimeout ? -999 : (didCancel ? -2 : proc.terminationStatus)
                    continuation.resume(returning: CommandResult(
                        exitCode: exitCode,
                        output: outputStr.trimmingCharacters(in: .whitespacesAndNewlines),
                        timedOut: didTimeout,
                        cancelled: didCancel
                    ))
                }

                if let handle, !handle.attach(process) {
                    readHandle.readabilityHandler = nil
                    stateLock.lock()
                    handleClosed = true
                    try? readHandle.close()
                    stateLock.unlock()
                    try? writeHandle.close()
                    continuation.resume(returning: CommandResult(exitCode: -2, output: "[!] \(cancelledSuffix())", cancelled: true))
                    return
                }

                do {
                    try process.run()
                    // 父进程关闭写端，确保子进程结束后读端立即收到 EOF
                    try? writeHandle.close()

                    let t = DispatchSource.makeTimerSource(queue: .global())
                    t.schedule(deadline: .now() + max(1.0, timeout))
                    t.setEventHandler {
                        stateLock.lock()
                        let alreadyDone = finished
                        if !alreadyDone { timedOut = true }
                        stateLock.unlock()
                        if !alreadyDone && process.isRunning {
                            terminateProcessTree(rootPid: process.processIdentifier)
                        }
                    }
                    stateLock.lock()
                    if !finished {
                        timer = t
                        t.resume()
                    } else {
                        t.resume()
                        t.cancel()
                    }
                    stateLock.unlock()
                } catch {
                    readHandle.readabilityHandler = nil
                    stateLock.lock()
                    timer?.cancel()
                    timer = nil
                    handleClosed = true
                    try? readHandle.close()
                    stateLock.unlock()
                    try? writeHandle.close()
                    handle?.detach()
                    continuation.resume(returning: CommandResult(exitCode: -1, output: "\(startFailedPrefix())\(error.localizedDescription)"))
                }
            }
        }
    }
}
