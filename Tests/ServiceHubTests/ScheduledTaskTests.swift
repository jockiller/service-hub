import XCTest
import Yams
@testable import ServiceHub

final class ScheduledTaskTests: XCTestCase {
    private var utcCalendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }

    private func makeUTCDate(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int, _ sec: Int = 0) -> Date {
        let comps = DateComponents(timeZone: TimeZone(secondsFromGMT: 0), year: y, month: m, day: d, hour: h, minute: min, second: sec)
        return utcCalendar.date(from: comps)!
    }

    // MARK: - CronExpression

    func testCronParsingAndMatching() throws {
        let expr = try CronExpression("*/15 9-17 * * MON-FRI")
        XCTAssertEqual(expr.minutes, [0, 15, 30, 45])
        XCTAssertEqual(expr.hours, Set(9...17))
        XCTAssertEqual(expr.daysOfWeek, [1, 2, 3, 4, 5])

        // 2026-12-28 is Monday
        let mon0900 = makeUTCDate(2026, 12, 28, 9, 0)
        let mon0914 = makeUTCDate(2026, 12, 28, 9, 14)
        let sun0900 = makeUTCDate(2026, 12, 27, 9, 0)

        XCTAssertTrue(expr.matches(mon0900, calendar: utcCalendar))
        XCTAssertFalse(expr.matches(mon0914, calendar: utcCalendar))
        XCTAssertFalse(expr.matches(sun0900, calendar: utcCalendar))

        let next = expr.nextDate(after: mon0914, calendar: utcCalendar)
        XCTAssertEqual(next, makeUTCDate(2026, 12, 28, 9, 15))

        // From Sunday 09:00 -> jumps directly to Monday 09:00
        let nextFromSunday = expr.nextDate(after: sun0900, calendar: utcCalendar)
        XCTAssertEqual(nextFromSunday, mon0900)
    }

    func testCronMacrosAndSundaySeven() throws {
        let daily = try CronExpression("@daily")
        XCTAssertEqual(daily.minutes, [0])
        XCTAssertEqual(daily.hours, [0])

        let sundaySeven = try CronExpression("30 8 * * 7")
        XCTAssertEqual(sundaySeven.daysOfWeek, [0])
    }

    func testCronLeapYearJump() throws {
        let leap = try CronExpression("0 0 29 2 *")
        let from2025 = makeUTCDate(2025, 3, 1, 0, 0)
        let next = leap.nextDate(after: from2025, calendar: utcCalendar)
        XCTAssertEqual(next, makeUTCDate(2028, 2, 29, 0, 0))
    }

    func testCronDomAndDowUnionSemantics() throws {
        // 15th of month OR Monday (1)
        let expr = try CronExpression("0 10 15 * 1")
        // 2026-12-28 is Monday (not 15th) -> matches
        XCTAssertTrue(expr.matches(makeUTCDate(2026, 12, 28, 10, 0), calendar: utcCalendar))
        // 2026-12-15 is Tuesday (15th) -> matches
        XCTAssertTrue(expr.matches(makeUTCDate(2026, 12, 15, 10, 0), calendar: utcCalendar))
        // 2026-12-16 is Wednesday (not 15th) -> does not match
        XCTAssertFalse(expr.matches(makeUTCDate(2026, 12, 16, 10, 0), calendar: utcCalendar))
    }

    func testCronInvalidExpressions() {
        XCTAssertThrowsError(try CronExpression("* * *"))
        XCTAssertThrowsError(try CronExpression("60 * * * *"))
        XCTAssertThrowsError(try CronExpression("*/0 * * * *"))
        XCTAssertThrowsError(try CronExpression("10-5 * * * *"))
        XCTAssertThrowsError(try CronExpression("abc * * * *"))
    }

    // MARK: - TaskSchedule

    func testDailyWeeklyMonthlyOnceSchedules() {
        // Daily
        let daily = TaskSchedule(mode: .daily, hour: 9, minute: 30)
        XCTAssertEqual(
            daily.nextRunDate(after: makeUTCDate(2026, 12, 29, 9, 0), calendar: utcCalendar),
            makeUTCDate(2026, 12, 29, 9, 30)
        )
        XCTAssertEqual(
            daily.nextRunDate(after: makeUTCDate(2026, 12, 29, 9, 30), calendar: utcCalendar),
            makeUTCDate(2026, 12, 30, 9, 30)
        )

        // Weekly (Mon=2, Fri=6); 2026-12-29 is Tuesday
        let weekly = TaskSchedule(mode: .weekly, hour: 8, minute: 0, weekdays: [2, 6])
        XCTAssertEqual(
            weekly.nextRunDate(after: makeUTCDate(2026, 12, 29, 10, 0), calendar: utcCalendar),
            makeUTCDate(2027, 1, 1, 8, 0) // Friday
        )

        // Monthly day 31 clamps to Feb 28 in non-leap year 2026
        let monthly = TaskSchedule(mode: .monthly, hour: 23, minute: 0, dayOfMonth: 31)
        XCTAssertEqual(
            monthly.nextRunDate(after: makeUTCDate(2026, 2, 1, 0, 0), calendar: utcCalendar),
            makeUTCDate(2026, 2, 28, 23, 0)
        )

        // Once
        let target = makeUTCDate(2026, 12, 31, 22, 0)
        let once = TaskSchedule(mode: .once, onceDate: target)
        XCTAssertEqual(once.nextRunDate(after: makeUTCDate(2026, 12, 29, 0, 0), calendar: utcCalendar), target)
        XCTAssertNil(once.nextRunDate(after: makeUTCDate(2026, 12, 31, 22, 0), calendar: utcCalendar))

        // Interval validation
        XCTAssertNotNil(TaskSchedule(mode: .interval, intervalSeconds: 5).validationError)
        XCTAssertNil(TaskSchedule(mode: .interval, intervalSeconds: 10).validationError)
    }

    // MARK: - YAML Compatibility & Round-trip

    func testLegacyV2YamlDecodesWithEmptyScheduledTasks() throws {
        let legacyYAML = """
        version: 2
        groups: []
        services:
          - id: demo
            name: Demo Service
            startCommand: echo ok
        """
        let decoded = try YAMLDecoder().decode(ServiceConfigFile.self, from: legacyYAML)
        XCTAssertEqual(decoded.services.count, 1)
        XCTAssertEqual(decoded.services.first?.id, "demo")
        XCTAssertTrue(decoded.scheduledTasks.isEmpty)
    }

    func testScheduledTaskYamlRoundTrip() throws {
        let task = ScheduledTask(
            id: "close-wechat",
            name: "关闭微信",
            icon: "xmark.app.fill",
            appPath: "/Applications/WeChat.app",
            enabled: true,
            taskType: .closeApp,
            command: "osascript -e 'tell application id \"com.tencent.xinWeChat\" to quit'",
            timeoutSeconds: 30,
            schedule: TaskSchedule(mode: .weekly, hour: 22, minute: 30, weekdays: [2, 3, 4, 5, 6]),
            precondition: .acPower,
            allowOverlap: false,
            runOnMissedSchedule: true
        )
        let config = ServiceConfigFile(version: 3, groups: [], services: [], scheduledTasks: [task])
        let yaml = try YAMLEncoder().encode(config)
        let decoded = try YAMLDecoder().decode(ServiceConfigFile.self, from: yaml)

        XCTAssertEqual(decoded.version, 3)
        XCTAssertEqual(decoded.scheduledTasks.count, 1)
        XCTAssertEqual(decoded.scheduledTasks.first, task)
    }

    // MARK: - ProcessRunner Cancellable & Timeout

    func testProcessRunnerSuccessAndWorkingDirectory() async {
        let res = await ProcessRunner.runCancellable(command: "pwd && echo hello", workingDirectory: "/tmp", timeout: 5)
        XCTAssertTrue(res.isSuccess)
        XCTAssertEqual(res.exitCode, 0)
        XCTAssertTrue(res.output.contains("hello"))
        XCTAssertTrue(res.output.contains("tmp"))
    }

    func testProcessRunnerTimeout() async {
        let start = Date()
        let res = await ProcessRunner.runCancellable(command: "sleep 10", timeout: 1.0)
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertTrue(res.timedOut)
        XCTAssertFalse(res.isSuccess)
        XCTAssertLessThan(elapsed, 5.0)
    }

    func testProcessRunnerManualCancellation() async {
        let handle = ManagedProcessHandle()
        let start = Date()
        let task = Task {
            await ProcessRunner.runCancellable(command: "sleep 30", timeout: 30, handle: handle)
        }
        try? await Task.sleep(nanoseconds: 250_000_000)
        handle.cancel()
        let res = await task.value
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertTrue(res.cancelled)
        XCTAssertFalse(res.isSuccess)
        XCTAssertLessThan(elapsed, 4.0)
    }

    // MARK: - TaskScheduler Sync

    @MainActor
    func testSchedulerSyncPreservesIntervalCountdown() {
        let scheduler = TaskScheduler()
        let t0 = makeUTCDate(2026, 12, 29, 10, 0, 0)
        let t1 = makeUTCDate(2026, 12, 29, 10, 5, 0)

        let taskA = ScheduledTask(
            id: "task-a",
            name: "Task A",
            enabled: true,
            command: "echo a",
            schedule: TaskSchedule(mode: .interval, intervalSeconds: 1800)
        )
        let taskB = ScheduledTask(
            id: "task-b",
            name: "Task B",
            enabled: true,
            command: "echo b",
            schedule: TaskSchedule(mode: .daily, hour: 12, minute: 0)
        )

        scheduler.syncSchedules(for: [taskA], now: t0)
        let initialNextA = scheduler.nextRunDates["task-a"]
        XCTAssertEqual(initialNextA, t0.addingTimeInterval(1800))

        // Adding taskB at t1 must not reset taskA's countdown
        scheduler.syncSchedules(for: [taskA, taskB], now: t1)
        XCTAssertEqual(scheduler.nextRunDates["task-a"], initialNextA)
        XCTAssertNotNil(scheduler.nextRunDates["task-b"])
    }
}
