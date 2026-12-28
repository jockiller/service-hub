import Foundation
import AppKit
import Combine

@MainActor
public final class TaskScheduler: ObservableObject {
    public static let shared = TaskScheduler()

    @Published public var nextRunDates: [String: Date] = [:]
    @Published public var runningTaskIds: Set<String> = []
    @Published public var lastRuns: [String: TaskRunRecord] = [:]
    @Published public var historyByTask: [String: [TaskRunRecord]] = [:]

    private var tickTimer: Timer?
    private var wakeObserver: NSObjectProtocol?
    private var tasksCancellable: AnyCancellable?
    private var activeHandles: [String: [ManagedProcessHandle]] = [:]
    private var activeRunCounts: [String: Int] = [:]
    private var lastKnownSchedules: [String: TaskSchedule] = [:]
    private var lastKnownEnabled: [String: Bool] = [:]
    private var started = false

    private let logWriteQueue = DispatchQueue(label: "com.jockiller.servicehub.tasklogger", qos: .utility)

    public static let maxHistoryPerTask = 30
    private static let maxStoredOutputChars = 32_768
    private static let maxTaskLogBytes: Int64 = 2 * 1024 * 1024
    /// 超过计划触发时间 120 秒视为休眠/关闭期间错过触发
    public static let misfireGraceSeconds: TimeInterval = 120

    public var historyFileURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let appDir = appSupport.appendingPathComponent("ServiceHub", isDirectory: true)
        if !FileManager.default.fileExists(atPath: appDir.path) {
            try? FileManager.default.createDirectory(at: appDir, withIntermediateDirectories: true)
        }
        return appDir.appendingPathComponent("task_history.json")
    }

    public var taskLogsDirectoryURL: URL {
        let libraryDir = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first!
        let logsDir = libraryDir.appendingPathComponent("Logs/ServiceHub/tasks", isDirectory: true)
        if !FileManager.default.fileExists(atPath: logsDir.path) {
            try? FileManager.default.createDirectory(at: logsDir, withIntermediateDirectories: true)
        }
        return logsDir
    }

    public func logFileURL(for taskId: String) -> URL {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let sanitized = taskId.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
        let filename = sanitized.isEmpty ? "task" : String(sanitized)
        return taskLogsDirectoryURL.appendingPathComponent("\(filename).log")
    }

    public init() {}

    /// 启动定时任务调度循环（幂等）
    public func start() {
        guard !started else { return }
        started = true

        loadHistory()
        syncSchedules(for: ServiceStore.shared.scheduledTasks)

        tasksCancellable = ServiceStore.shared.$scheduledTasks
            .dropFirst()
            .sink { [weak self] tasks in
                self?.syncSchedules(for: tasks)
            }

        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.tick()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.tickTimer = timer

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                AppLogger.log("[TaskScheduler] 检测到系统从休眠唤醒，复查待执行定时任务")
                self?.tick()
            }
        }

        let enabledCount = ServiceStore.shared.scheduledTasks.filter(\.enabled).count
        AppLogger.log("[TaskScheduler] 定时任务调度引擎已启动（共 \(ServiceStore.shared.scheduledTasks.count) 个任务，\(enabledCount) 个已启用）")
    }

    /// 停止调度并中止所有运行中的定时任务子进程
    public func stop() {
        tickTimer?.invalidate()
        tickTimer = nil
        if let obs = wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
            wakeObserver = nil
        }
        tasksCancellable?.cancel()
        tasksCancellable = nil
        started = false
        cancelAllRunningTasks()
    }

    /// 同步任务列表与下次触发时间（保持未变动的间隔任务倒计时不被重置）
    public func syncSchedules(for tasks: [ScheduledTask], now: Date = Date()) {
        let currentIds = Set(tasks.map(\.id))

        for staleId in nextRunDates.keys where !currentIds.contains(staleId) {
            nextRunDates.removeValue(forKey: staleId)
            lastKnownSchedules.removeValue(forKey: staleId)
            lastKnownEnabled.removeValue(forKey: staleId)
        }

        for task in tasks {
            let prevEnabled = lastKnownEnabled[task.id]
            let prevSchedule = lastKnownSchedules[task.id]

            lastKnownEnabled[task.id] = task.enabled
            lastKnownSchedules[task.id] = task.schedule

            guard task.enabled else {
                nextRunDates.removeValue(forKey: task.id)
                continue
            }

            let needsRecalc = (prevEnabled != true)
                || (prevSchedule != task.schedule)
                || (nextRunDates[task.id] == nil)

            if needsRecalc {
                if task.schedule.mode == .once,
                   let target = task.schedule.onceDate,
                   target <= now,
                   task.runOnMissedSchedule {
                    nextRunDates[task.id] = target
                } else {
                    nextRunDates[task.id] = task.schedule.nextRunDate(after: now)
                }
            }
        }
    }

    /// 获取最近即将触发的一个定时任务
    public var nextUpcomingTask: (task: ScheduledTask, date: Date)? {
        var best: (ScheduledTask, Date)? = nil
        for task in ServiceStore.shared.scheduledTasks where task.enabled {
            guard let nextDate = nextRunDates[task.id] else { continue }
            if let currentBest = best {
                if nextDate < currentBest.1 {
                    best = (task, nextDate)
                }
            } else {
                best = (task, nextDate)
            }
        }
        return best
    }

    // MARK: - Scheduling Loop & Execution

    public func tick(now: Date = Date()) {
        let tasks = ServiceStore.shared.scheduledTasks
        for task in tasks where task.enabled {
            guard let dueDate = nextRunDates[task.id], dueDate <= now else { continue }
            let delay = now.timeIntervalSince(dueDate)

            // 先推进下一次触发时间，防止下一秒重复触发
            if task.schedule.mode == .once {
                nextRunDates.removeValue(forKey: task.id)
                ServiceStore.shared.setTaskEnabled(id: task.id, enabled: false)
            } else {
                nextRunDates[task.id] = task.schedule.nextRunDate(after: now)
            }

            if delay > Self.misfireGraceSeconds {
                if task.runOnMissedSchedule {
                    AppLogger.log("[TaskScheduler] 任务「\(task.name)」错过计划时间 \(Int(delay))s，按配置补执行")
                    Task { await self.execute(task: task, trigger: .catchUp) }
                } else {
                    let msg = isEnglishUI()
                        ? "Missed scheduled time by \(Int(delay))s (device asleep or app closed); skipped."
                        : "已错过计划触发时间 \(Int(delay)) 秒（设备休眠或应用未运行），本次已跳过。"
                    recordSkippedRun(task: task, trigger: .scheduled, reason: msg, at: now)
                    AppLogger.log("[TaskScheduler] 任务「\(task.name)」错过计划时间 \(Int(delay))s，已跳过")
                }
            } else {
                Task { await self.execute(task: task, trigger: .scheduled) }
            }
        }
    }

    /// 手动立即执行一次任务（不修改原有定时节奏，且绕过前置条件限制以便随时测试/触发）
    public func runNow(_ task: ScheduledTask) {
        Task { await self.execute(task: task, trigger: .manual) }
    }

    /// 取消某个正在执行的定时任务
    public func cancelTask(id: String) {
        let handles = activeHandles[id] ?? []
        for h in handles {
            h.cancel()
        }
        if !handles.isEmpty {
            AppLogger.log("[TaskScheduler] 已请求中止定时任务 (ID: \(id))")
        }
    }

    /// 中止所有正在执行的定时任务（应用退出时调用）
    public func cancelAllRunningTasks() {
        for (id, handles) in activeHandles {
            for h in handles {
                h.cancel()
            }
            if !handles.isEmpty {
                AppLogger.log("[TaskScheduler] 应用退出，正在中止定时任务 (ID: \(id))")
            }
        }
        activeHandles.removeAll()
    }

    public func execute(task: ScheduledTask, trigger: TaskTriggerSource) async {
        // 1. 并发重叠保护
        if !task.allowOverlap && activeRunCounts[task.id, default: 0] > 0 {
            let reason = isEnglishUI()
                ? "Previous execution is still running; skipped overlapping trigger."
                : "上一次执行尚未结束，已跳过本次重叠触发。"
            recordSkippedRun(task: task, trigger: trigger, reason: reason)
            AppLogger.log("[TaskScheduler] 任务「\(task.name)」并发跳过")
            return
        }

        // 2. 前置条件检查（定时触发与补执行均检查；手动执行允许直接触发）
        if trigger != .manual && task.precondition != .none {
            let preCheck = await PreconditionChecker.check(
                precondition: task.precondition,
                param: task.preconditionParam,
                label: task.name
            )
            if !preCheck.isSatisfied {
                let reason = isEnglishUI()
                    ? "Precondition not met: \(preCheck.reason)"
                    : "前置条件未满足: \(preCheck.reason)"
                recordSkippedRun(task: task, trigger: trigger, reason: reason)
                AppLogger.log("[TaskScheduler] 任务「\(task.name)」前置条件未满足，已跳过: \(preCheck.reason)")
                return
            }
        }

        let startDate = Date()
        let record = TaskRunRecord(
            taskId: task.id,
            trigger: trigger,
            startedAt: startDate,
            status: .running,
            output: ""
        )
        insertRunRecord(record)

        activeRunCounts[task.id, default: 0] += 1
        runningTaskIds.insert(task.id)
        AppLogger.log("[TaskScheduler] 开始执行任务「\(task.name)」(ID: \(task.id), 触发: \(trigger.rawValue))")

        let finalStatus: TaskRunStatus
        let finalExitCode: Int32?
        let finalOutput: String

        if task.taskType == .serviceControl {
            let result = await executeServiceControl(task: task)
            finalStatus = result.status
            finalExitCode = result.exitCode
            finalOutput = result.output
        } else {
            let trimmedCmd = task.command.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmedCmd.isEmpty {
                finalStatus = .failed
                finalExitCode = -1
                finalOutput = isEnglishUI() ? "Command is empty." : "未配置执行命令。"
            } else {
                let handle = ManagedProcessHandle()
                activeHandles[task.id, default: []].append(handle)
                let timeout = TimeInterval(max(5, task.timeoutSeconds))
                let res = await ProcessRunner.runCancellable(
                    command: trimmedCmd,
                    workingDirectory: task.workingDirectory,
                    timeout: timeout,
                    handle: handle
                )
                activeHandles[task.id]?.removeAll(where: { $0 === handle })
                if activeHandles[task.id]?.isEmpty == true {
                    activeHandles.removeValue(forKey: task.id)
                }

                if res.timedOut {
                    finalStatus = .timedOut
                } else if res.cancelled {
                    finalStatus = .cancelled
                } else if res.isSuccess {
                    finalStatus = .succeeded
                } else {
                    finalStatus = .failed
                }
                finalExitCode = res.exitCode
                finalOutput = res.output
            }
        }

        let endDate = Date()
        var finishedRecord = record
        finishedRecord.finishedAt = endDate
        finishedRecord.status = finalStatus
        finishedRecord.exitCode = finalExitCode
        finishedRecord.output = truncateStoredOutput(finalOutput)

        updateRunRecord(finishedRecord)
        appendTaskLog(task: task, record: finishedRecord, fullOutput: finalOutput)
        saveHistory()

        let nextCount = max(0, activeRunCounts[task.id, default: 1] - 1)
        if nextCount == 0 {
            activeRunCounts.removeValue(forKey: task.id)
            runningTaskIds.remove(task.id)
        } else {
            activeRunCounts[task.id] = nextCount
        }

        AppLogger.log("[TaskScheduler] 任务「\(task.name)」执行结束: \(finalStatus.rawValue) (退出码: \(finalExitCode.map(String.init) ?? "nil"), 耗时: \(finishedRecord.formattedDuration))")
    }

    private func executeServiceControl(task: ScheduledTask) async -> (status: TaskRunStatus, exitCode: Int32, output: String) {
        guard let targetId = task.targetServiceId,
              let service = ServiceStore.shared.services.first(where: { $0.id == targetId }) else {
            let msg = isEnglishUI()
                ? "Target service '\(task.targetServiceId ?? "")' not found."
                : "未找到目标服务「\(task.targetServiceId ?? "")」。"
            return (.failed, 1, msg)
        }

        let action = task.serviceAction ?? .restart
        switch action {
        case .start:
            await Supervisor.shared.startService(service)
            let st = Supervisor.shared.statuses[service.id] ?? .unknown
            let out = Supervisor.shared.lastOutputs[service.id] ?? ""
            let ok = (st == .running || st == .waitingPrecondition)
            let summary = isEnglishUI()
                ? "Start service '\(service.name)' -> \(st.rawValue)"
                : "启动服务「\(service.name)」-> \(st.displayName)"
            return (ok ? .succeeded : .failed, ok ? 0 : 1, out.isEmpty ? summary : "\(summary)\n\(out)")

        case .stop:
            guard let stopCmd = service.stopCommand,
                  !stopCmd.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                let msg = isEnglishUI()
                    ? "Target service '\(service.name)' has no stop command configured."
                    : "目标服务「\(service.name)」未配置停止命令，无法停止。"
                return (.failed, 1, msg)
            }
            await Supervisor.shared.stopService(service)
            let st = Supervisor.shared.statuses[service.id] ?? .unknown
            let out = Supervisor.shared.lastOutputs[service.id] ?? ""
            let ok = (st == .stopped)
            let summary = isEnglishUI()
                ? "Stop service '\(service.name)' -> \(st.rawValue)"
                : "停止服务「\(service.name)」-> \(st.displayName)"
            return (ok ? .succeeded : .failed, ok ? 0 : 1, out.isEmpty ? summary : "\(summary)\n\(out)")

        case .restart:
            await Supervisor.shared.restartService(service)
            let st = Supervisor.shared.statuses[service.id] ?? .unknown
            let out = Supervisor.shared.lastOutputs[service.id] ?? ""
            let ok = (st == .running)
            let summary = isEnglishUI()
                ? "Restart service '\(service.name)' -> \(st.rawValue)"
                : "重启服务「\(service.name)」-> \(st.displayName)"
            return (ok ? .succeeded : .failed, ok ? 0 : 1, out.isEmpty ? summary : "\(summary)\n\(out)")
        }
    }

    // MARK: - History & Per-Task Log Storage

    private func recordSkippedRun(task: ScheduledTask, trigger: TaskTriggerSource, reason: String, at date: Date = Date()) {
        let record = TaskRunRecord(
            taskId: task.id,
            trigger: trigger,
            startedAt: date,
            finishedAt: date,
            status: .skipped,
            exitCode: nil,
            output: reason
        )
        insertRunRecord(record)
        appendTaskLog(task: task, record: record, fullOutput: reason)
        saveHistory()
    }

    private func insertRunRecord(_ record: TaskRunRecord) {
        var list = historyByTask[record.taskId] ?? []
        list.insert(record, at: 0)
        if list.count > Self.maxHistoryPerTask {
            list = Array(list.prefix(Self.maxHistoryPerTask))
        }
        historyByTask[record.taskId] = list
        lastRuns[record.taskId] = record
    }

    private func updateRunRecord(_ record: TaskRunRecord) {
        var list = historyByTask[record.taskId] ?? []
        if let idx = list.firstIndex(where: { $0.id == record.id }) {
            list[idx] = record
        } else {
            list.insert(record, at: 0)
        }
        historyByTask[record.taskId] = list
        if lastRuns[record.taskId]?.id == record.id || lastRuns[record.taskId] == nil {
            lastRuns[record.taskId] = record
        }
    }

    public func clearHistory(for taskId: String) {
        historyByTask[taskId] = []
        lastRuns.removeValue(forKey: taskId)
        saveHistory()
    }

    public func cleanupTaskState(id: String) {
        cancelTask(id: id)
        nextRunDates.removeValue(forKey: id)
        runningTaskIds.remove(id)
        lastRuns.removeValue(forKey: id)
        historyByTask.removeValue(forKey: id)
        activeRunCounts.removeValue(forKey: id)
        activeHandles.removeValue(forKey: id)
        lastKnownSchedules.removeValue(forKey: id)
        lastKnownEnabled.removeValue(forKey: id)
        saveHistory()
    }

    private func truncateStoredOutput(_ text: String) -> String {
        guard text.count > Self.maxStoredOutputChars else { return text }
        let suffix = isEnglishUI()
            ? "\n[Truncated in history cache; see full log file]"
            : "\n[历史缓存已截断，完整输出请查看日志文件]"
        return String(text.prefix(Self.maxStoredOutputChars)) + suffix
    }

    private func loadHistory() {
        let url = historyFileURL
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            let data = try Data(contentsOf: url)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            var decoded = try decoder.decode([String: [TaskRunRecord]].self, from: data)
            // 将上次异常退出残留的 running 记录修正为 cancelled
            var mutated = false
            for (taskId, records) in decoded {
                var fixed = records
                for i in fixed.indices where fixed[i].status == .running {
                    fixed[i].status = .cancelled
                    fixed[i].finishedAt = fixed[i].finishedAt ?? fixed[i].startedAt
                    mutated = true
                }
                decoded[taskId] = fixed
                if let latest = fixed.first {
                    lastRuns[taskId] = latest
                }
            }
            historyByTask = decoded
            if mutated { saveHistory() }
        } catch {
            AppLogger.log("[TaskScheduler] 读取任务执行历史失败: \(error.localizedDescription)")
        }
    }

    private func saveHistory() {
        let url = historyFileURL
        let snapshot = historyByTask
        logWriteQueue.async {
            do {
                let encoder = JSONEncoder()
                encoder.dateEncodingStrategy = .iso8601
                let data = try encoder.encode(snapshot)
                try data.write(to: url, options: .atomic)
            } catch {
                AppLogger.log("[TaskScheduler] 保存任务执行历史失败: \(error.localizedDescription)")
            }
        }
    }

    private func appendTaskLog(task: ScheduledTask, record: TaskRunRecord, fullOutput: String) {
        let url = logFileURL(for: task.id)
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let header = "=== [\(df.string(from: record.startedAt))] \(task.name) | trigger=\(record.trigger.rawValue) | status=\(record.status.rawValue) | exit=\(record.exitCode.map(String.init) ?? "-") | duration=\(record.formattedDuration) ===\n"
        let body = fullOutput.isEmpty ? "(no output)\n\n" : "\(fullOutput)\n\n"
        let entry = header + body
        let maxBytes = Self.maxTaskLogBytes

        logWriteQueue.async {
            guard let data = entry.data(using: .utf8) else { return }
            let fm = FileManager.default
            if fm.fileExists(atPath: url.path) {
                if let attrs = try? fm.attributesOfItem(atPath: url.path),
                   let size = attrs[.size] as? Int64, size > maxBytes,
                   let existing = try? Data(contentsOf: url) {
                    let trimmed = existing.suffix(Int(maxBytes / 2))
                    try? trimmed.write(to: url, options: .atomic)
                }
                if let handle = try? FileHandle(forWritingTo: url) {
                    defer { try? handle.close() }
                    _ = try? handle.seekToEnd()
                    _ = try? handle.write(contentsOf: data)
                }
            } else {
                try? data.write(to: url, options: .atomic)
            }
        }
    }
}
