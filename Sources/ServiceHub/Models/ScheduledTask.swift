import Foundation
import SwiftUI

public enum ScheduledTaskType: String, Codable, CaseIterable, Sendable {
    case script = "script"
    case openApp = "open_app"
    case closeApp = "close_app"
    case serviceControl = "service_control"

    public var displayName: String {
        switch self {
        case .script: return isEnglishUI() ? "Script / Command" : "自定义脚本"
        case .openApp: return isEnglishUI() ? "Open App" : "打开应用"
        case .closeApp: return isEnglishUI() ? "Close App" : "关闭应用"
        case .serviceControl: return isEnglishUI() ? "Control Service" : "控制服务"
        }
    }

    public var shortName: String {
        switch self {
        case .script: return isEnglishUI() ? "Script" : "脚本"
        case .openApp: return isEnglishUI() ? "Open App" : "打开应用"
        case .closeApp: return isEnglishUI() ? "Close App" : "关闭应用"
        case .serviceControl: return isEnglishUI() ? "Service" : "服务控制"
        }
    }

    public var color: Color {
        switch self {
        case .script: return .blue
        case .openApp: return .green
        case .closeApp: return .orange
        case .serviceControl: return .purple
        }
    }

    public var systemIcon: String {
        switch self {
        case .script: return "terminal.fill"
        case .openApp: return "app.badge.checkmark"
        case .closeApp: return "xmark.app.fill"
        case .serviceControl: return "server.rack"
        }
    }
}

public enum ScheduledServiceAction: String, Codable, CaseIterable, Sendable {
    case start = "start"
    case stop = "stop"
    case restart = "restart"

    public var displayName: String {
        switch self {
        case .start: return isEnglishUI() ? "Start Service" : "启动服务"
        case .stop: return isEnglishUI() ? "Stop Service" : "停止服务"
        case .restart: return isEnglishUI() ? "Restart Service" : "重启服务"
        }
    }

    public var shortName: String {
        switch self {
        case .start: return isEnglishUI() ? "Start" : "启动"
        case .stop: return isEnglishUI() ? "Stop" : "停止"
        case .restart: return isEnglishUI() ? "Restart" : "重启"
        }
    }
}

public enum ScheduleMode: String, Codable, CaseIterable, Sendable {
    case interval = "interval"
    case daily = "daily"
    case weekly = "weekly"
    case monthly = "monthly"
    case once = "once"
    case cron = "cron"

    public var displayName: String {
        switch self {
        case .interval: return isEnglishUI() ? "Interval" : "间隔"
        case .daily: return isEnglishUI() ? "Daily" : "每天"
        case .weekly: return isEnglishUI() ? "Weekly" : "每周"
        case .monthly: return isEnglishUI() ? "Monthly" : "每月"
        case .once: return isEnglishUI() ? "Once" : "单次"
        case .cron: return "Cron"
        }
    }
}

public struct TaskSchedule: Codable, Equatable, Hashable, Sendable {
    public var mode: ScheduleMode
    public var intervalSeconds: Int
    public var hour: Int
    public var minute: Int
    /// Foundation Calendar weekday: 1 = Sunday, 2 = Monday ... 7 = Saturday
    public var weekdays: [Int]
    public var dayOfMonth: Int
    public var onceDate: Date?
    public var cronExpression: String

    public init(
        mode: ScheduleMode = .daily,
        intervalSeconds: Int = 3600,
        hour: Int = 9,
        minute: Int = 0,
        weekdays: [Int] = [2, 3, 4, 5, 6],
        dayOfMonth: Int = 1,
        onceDate: Date? = nil,
        cronExpression: String = "0 9 * * *"
    ) {
        self.mode = mode
        self.intervalSeconds = intervalSeconds
        self.hour = hour
        self.minute = minute
        self.weekdays = weekdays
        self.dayOfMonth = dayOfMonth
        self.onceDate = onceDate
        self.cronExpression = cronExpression
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.mode = try container.decodeIfPresent(ScheduleMode.self, forKey: .mode) ?? .daily
        self.intervalSeconds = try container.decodeIfPresent(Int.self, forKey: .intervalSeconds) ?? 3600
        self.hour = try container.decodeIfPresent(Int.self, forKey: .hour) ?? 9
        self.minute = try container.decodeIfPresent(Int.self, forKey: .minute) ?? 0
        self.weekdays = try container.decodeIfPresent([Int].self, forKey: .weekdays) ?? [2, 3, 4, 5, 6]
        self.dayOfMonth = try container.decodeIfPresent(Int.self, forKey: .dayOfMonth) ?? 1
        self.onceDate = try container.decodeIfPresent(Date.self, forKey: .onceDate)
        self.cronExpression = try container.decodeIfPresent(String.self, forKey: .cronExpression) ?? "0 9 * * *"
    }

    public var validationError: String? {
        switch mode {
        case .interval:
            if intervalSeconds < 10 {
                return isEnglishUI() ? "Interval must be at least 10 seconds" : "间隔时间不能少于 10 秒"
            }
            return nil
        case .daily, .monthly:
            if !(0...23).contains(hour) || !(0...59).contains(minute) {
                return isEnglishUI() ? "Invalid time" : "时间配置无效"
            }
            return nil
        case .weekly:
            let valid = weekdays.filter { (1...7).contains($0) }
            if valid.isEmpty {
                return isEnglishUI() ? "Select at least one weekday" : "请至少选择一个星期"
            }
            return nil
        case .once:
            if onceDate == nil {
                return isEnglishUI() ? "Please select a date and time" : "请选择执行时间"
            }
            return nil
        case .cron:
            do {
                _ = try CronExpression(cronExpression)
                return nil
            } catch let err as CronParseError {
                return err.localizedMessage
            } catch {
                return error.localizedDescription
            }
        }
    }

    public func nextRunDate(after date: Date, calendar: Calendar = .current) -> Date? {
        switch mode {
        case .interval:
            let step = max(10, intervalSeconds)
            return date.addingTimeInterval(TimeInterval(step))

        case .daily:
            var comps = calendar.dateComponents([.year, .month, .day], from: date)
            comps.hour = hour
            comps.minute = minute
            comps.second = 0
            comps.nanosecond = 0
            guard let todayCandidate = calendar.date(from: comps) else { return nil }
            if todayCandidate > date {
                return todayCandidate
            }
            return calendar.date(byAdding: .day, value: 1, to: todayCandidate)

        case .weekly:
            let validWeekdays = Set(weekdays.filter { (1...7).contains($0) })
            guard !validWeekdays.isEmpty else { return nil }
            let startOfDay = calendar.startOfDay(for: date)
            for offset in 0...7 {
                guard let dayDate = calendar.date(byAdding: .day, value: offset, to: startOfDay) else { continue }
                let weekday = calendar.component(.weekday, from: dayDate)
                guard validWeekdays.contains(weekday) else { continue }
                var comps = calendar.dateComponents([.year, .month, .day], from: dayDate)
                comps.hour = hour
                comps.minute = minute
                comps.second = 0
                comps.nanosecond = 0
                if let candidate = calendar.date(from: comps), candidate > date {
                    return candidate
                }
            }
            return nil

        case .monthly:
            let clampedTargetDay = min(max(1, dayOfMonth), 31)
            let baseComps = calendar.dateComponents([.year, .month], from: date)
            guard let baseYear = baseComps.year, let baseMonth = baseComps.month else { return nil }

            for monthOffset in 0...24 {
                let totalMonths = (baseYear * 12 + (baseMonth - 1)) + monthOffset
                let year = totalMonths / 12
                let month = (totalMonths % 12) + 1
                var firstDayComps = DateComponents(year: year, month: month, day: 1)
                firstDayComps.hour = 0
                firstDayComps.minute = 0
                firstDayComps.second = 0
                guard let firstDayDate = calendar.date(from: firstDayComps),
                      let dayRange = calendar.range(of: .day, in: .month, for: firstDayDate) else {
                    continue
                }
                let actualDay = min(clampedTargetDay, dayRange.count)
                var candidateComps = DateComponents(
                    year: year,
                    month: month,
                    day: actualDay,
                    hour: hour,
                    minute: minute,
                    second: 0
                )
                candidateComps.nanosecond = 0
                if let candidate = calendar.date(from: candidateComps), candidate > date {
                    return candidate
                }
            }
            return nil

        case .once:
            guard let target = onceDate, target > date else { return nil }
            return target

        case .cron:
            guard let expr = try? CronExpression(cronExpression) else { return nil }
            return expr.nextDate(after: date, calendar: calendar)
        }
    }

    public func nextRunDates(after date: Date, count: Int, calendar: Calendar = .current) -> [Date] {
        guard count > 0 else { return [] }
        if mode == .once {
            if let next = nextRunDate(after: date, calendar: calendar) {
                return [next]
            }
            return []
        }
        var results: [Date] = []
        var cursor = date
        for _ in 0..<count {
            guard let next = nextRunDate(after: cursor, calendar: calendar) else { break }
            results.append(next)
            cursor = next
        }
        return results
    }

    public var summary: String {
        let isEn = isEnglishUI()
        let timeStr = String(format: "%02d:%02d", hour, minute)

        switch mode {
        case .interval:
            let secs = max(10, intervalSeconds)
            if secs % 3600 == 0 {
                let h = secs / 3600
                return isEn ? "Every \(h)h" : "每 \(h) 小时"
            } else if secs % 60 == 0 {
                let m = secs / 60
                return isEn ? "Every \(m)m" : "每 \(m) 分钟"
            } else {
                return isEn ? "Every \(secs)s" : "每 \(secs) 秒"
            }

        case .daily:
            return isEn ? "Daily \(timeStr)" : "每天 \(timeStr)"

        case .weekly:
            let set = Set(weekdays.filter { (1...7).contains($0) })
            if set.count == 7 {
                return isEn ? "Daily \(timeStr)" : "每天 \(timeStr)"
            } else if set == Set([2, 3, 4, 5, 6]) {
                return isEn ? "Weekdays \(timeStr)" : "工作日 \(timeStr)"
            } else if set == Set([1, 7]) {
                return isEn ? "Weekends \(timeStr)" : "周末 \(timeStr)"
            } else {
                // 周一到周日排序显示
                let order = [2, 3, 4, 5, 6, 7, 1]
                let labelsZh = [1: "日", 2: "一", 3: "二", 4: "三", 5: "四", 6: "五", 7: "六"]
                let labelsEn = [1: "Sun", 2: "Mon", 3: "Tue", 4: "Wed", 5: "Thu", 6: "Fri", 7: "Sat"]
                let joined = order.filter { set.contains($0) }.compactMap { isEn ? labelsEn[$0] : labelsZh[$0] }.joined(separator: isEn ? "," : "、")
                return isEn ? "\(joined) \(timeStr)" : "周\(joined) \(timeStr)"
            }

        case .monthly:
            return isEn ? "Monthly Day \(dayOfMonth) \(timeStr)" : "每月 \(dayOfMonth) 日 \(timeStr)"

        case .once:
            if let d = onceDate {
                let df = DateFormatter()
                df.dateFormat = "MM-dd HH:mm"
                return isEn ? "Once \(df.string(from: d))" : "单次 \(df.string(from: d))"
            }
            return isEn ? "Once" : "单次"

        case .cron:
            return "Cron: \(cronExpression)"
        }
    }
}

public struct ScheduledTask: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var icon: String
    public var appPath: String?
    public var enabled: Bool
    public var taskType: ScheduledTaskType
    public var command: String
    public var workingDirectory: String?
    public var timeoutSeconds: Int
    public var targetServiceId: String?
    public var serviceAction: ScheduledServiceAction?
    public var schedule: TaskSchedule
    public var precondition: PreconditionType
    public var preconditionParam: String?
    public var allowOverlap: Bool
    public var runOnMissedSchedule: Bool

    public init(
        id: String,
        name: String,
        icon: String = "clock.badge.checkmark",
        appPath: String? = nil,
        enabled: Bool = true,
        taskType: ScheduledTaskType = .script,
        command: String = "",
        workingDirectory: String? = nil,
        timeoutSeconds: Int = 60,
        targetServiceId: String? = nil,
        serviceAction: ScheduledServiceAction? = nil,
        schedule: TaskSchedule = TaskSchedule(),
        precondition: PreconditionType = .none,
        preconditionParam: String? = nil,
        allowOverlap: Bool = false,
        runOnMissedSchedule: Bool = false
    ) {
        self.id = id
        self.name = name
        self.icon = icon
        self.appPath = appPath
        self.enabled = enabled
        self.taskType = taskType
        self.command = command
        self.workingDirectory = workingDirectory
        self.timeoutSeconds = timeoutSeconds
        self.targetServiceId = targetServiceId
        self.serviceAction = serviceAction
        self.schedule = schedule
        self.precondition = precondition
        self.preconditionParam = preconditionParam
        self.allowOverlap = allowOverlap
        self.runOnMissedSchedule = runOnMissedSchedule
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(String.self, forKey: .id)
        self.name = try container.decode(String.self, forKey: .name)
        self.icon = try container.decodeIfPresent(String.self, forKey: .icon) ?? "clock.badge.checkmark"
        self.appPath = try container.decodeIfPresent(String.self, forKey: .appPath)
        self.enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        self.taskType = try container.decodeIfPresent(ScheduledTaskType.self, forKey: .taskType) ?? .script
        self.command = try container.decodeIfPresent(String.self, forKey: .command) ?? ""
        self.workingDirectory = try container.decodeIfPresent(String.self, forKey: .workingDirectory)
        self.timeoutSeconds = try container.decodeIfPresent(Int.self, forKey: .timeoutSeconds) ?? 60
        self.targetServiceId = try container.decodeIfPresent(String.self, forKey: .targetServiceId)
        self.serviceAction = try container.decodeIfPresent(ScheduledServiceAction.self, forKey: .serviceAction)
        self.schedule = try container.decodeIfPresent(TaskSchedule.self, forKey: .schedule) ?? TaskSchedule()
        self.precondition = try container.decodeIfPresent(PreconditionType.self, forKey: .precondition) ?? .none
        self.preconditionParam = try container.decodeIfPresent(String.self, forKey: .preconditionParam)
        self.allowOverlap = try container.decodeIfPresent(Bool.self, forKey: .allowOverlap) ?? false
        self.runOnMissedSchedule = try container.decodeIfPresent(Bool.self, forKey: .runOnMissedSchedule) ?? false
    }

    public var actionPreview: String {
        if taskType == .serviceControl {
            let svc = targetServiceId ?? "?"
            let act = serviceAction?.displayName ?? ScheduledServiceAction.restart.displayName
            return "\(act) · \(svc)"
        }
        return command.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

public enum TaskTriggerSource: String, Codable, Sendable {
    case scheduled = "scheduled"
    case manual = "manual"
    case catchUp = "catch_up"

    public var displayName: String {
        switch self {
        case .scheduled: return isEnglishUI() ? "Scheduled" : "定时触发"
        case .manual: return isEnglishUI() ? "Manual" : "手动执行"
        case .catchUp: return isEnglishUI() ? "Catch-up" : "错过补执行"
        }
    }
}

public enum TaskRunStatus: String, Codable, Sendable {
    case running = "running"
    case succeeded = "succeeded"
    case failed = "failed"
    case timedOut = "timed_out"
    case cancelled = "cancelled"
    case skipped = "skipped"

    public var displayName: String {
        switch self {
        case .running: return isEnglishUI() ? "Running" : "执行中"
        case .succeeded: return isEnglishUI() ? "Succeeded" : "成功"
        case .failed: return isEnglishUI() ? "Failed" : "失败"
        case .timedOut: return isEnglishUI() ? "Timed Out" : "超时"
        case .cancelled: return isEnglishUI() ? "Cancelled" : "已取消"
        case .skipped: return isEnglishUI() ? "Skipped" : "已跳过"
        }
    }

    public var color: Color {
        switch self {
        case .running: return .blue
        case .succeeded: return .green
        case .failed: return .red
        case .timedOut: return .orange
        case .cancelled: return .secondary
        case .skipped: return .orange
        }
    }

    public var systemIcon: String {
        switch self {
        case .running: return "arrow.clockwise.circle.fill"
        case .succeeded: return "checkmark.circle.fill"
        case .failed: return "xmark.circle.fill"
        case .timedOut: return "clock.badge.exclamationmark.fill"
        case .cancelled: return "stop.circle.fill"
        case .skipped: return "forward.circle.fill"
        }
    }
}

public struct TaskRunRecord: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var taskId: String
    public var trigger: TaskTriggerSource
    public var startedAt: Date
    public var finishedAt: Date?
    public var status: TaskRunStatus
    public var exitCode: Int32?
    public var output: String

    public init(
        id: UUID = UUID(),
        taskId: String,
        trigger: TaskTriggerSource,
        startedAt: Date = Date(),
        finishedAt: Date? = nil,
        status: TaskRunStatus = .running,
        exitCode: Int32? = nil,
        output: String = ""
    ) {
        self.id = id
        self.taskId = taskId
        self.trigger = trigger
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.status = status
        self.exitCode = exitCode
        self.output = output
    }

    public var durationSeconds: TimeInterval? {
        guard let finishedAt else { return nil }
        return max(0, finishedAt.timeIntervalSince(startedAt))
    }

    public var formattedDuration: String {
        guard let d = durationSeconds else { return "--" }
        if d < 1.0 {
            return String(format: "%dms", Int(d * 1000))
        } else if d < 60.0 {
            return String(format: "%.1fs", d)
        } else {
            let mins = Int(d) / 60
            let secs = Int(d) % 60
            return "\(mins)m \(secs)s"
        }
    }
}
