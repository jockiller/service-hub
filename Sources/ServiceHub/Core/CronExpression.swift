import Foundation

public enum CronParseError: Error, Equatable, Sendable {
    case invalidFieldCount(Int)
    case invalidToken(field: String, token: String)
    case outOfRange(field: String, value: Int, min: Int, max: Int)
    case invalidStep(field: String, step: String)
    case emptyField(field: String)

    public var localizedMessage: String {
        switch self {
        case .invalidFieldCount(let count):
            return isEnglishUI()
                ? "Cron expression must have 5 fields (minute hour day month weekday), got \(count)"
                : "Cron 表达式必须包含 5 段（分 时 日 月 周），当前为 \(count) 段"
        case .invalidToken(let field, let token):
            return isEnglishUI()
                ? "Invalid token '\(token)' in \(field) field"
                : "\(field) 字段包含无效语法「\(token)」"
        case .outOfRange(let field, let value, let min, let max):
            return isEnglishUI()
                ? "Value \(value) in \(field) field is out of range (\(min)-\(max))"
                : "\(field) 字段值 \(value) 超出允许范围 (\(min)-\(max))"
        case .invalidStep(let field, let step):
            return isEnglishUI()
                ? "Invalid step '\(step)' in \(field) field"
                : "\(field) 字段步长无效「\(step)」"
        case .emptyField(let field):
            return isEnglishUI()
                ? "\(field) field cannot be empty"
                : "\(field) 字段不能为空"
        }
    }
}

/// 标准 5 段 Cron 表达式解析与下次触发时间计算器
/// 格式：分(0-59) 时(0-23) 日(1-31) 月(1-12) 周(0-7, 0和7均为周日)
public struct CronExpression: Equatable, Hashable, Sendable {
    public let rawExpression: String
    public let minutes: Set<Int>
    public let hours: Set<Int>
    public let daysOfMonth: Set<Int>
    public let months: Set<Int>
    /// 标准化为 0...6（0 = 周日, 1 = 周一 ... 6 = 周六）
    public let daysOfWeek: Set<Int>
    public let isDayOfMonthWildcard: Bool
    public let isDayOfWeekWildcard: Bool

    private static let monthAliases: [String: Int] = [
        "JAN": 1, "FEB": 2, "MAR": 3, "APR": 4, "MAY": 5, "JUN": 6,
        "JUL": 7, "AUG": 8, "SEP": 9, "OCT": 10, "NOV": 11, "DEC": 12
    ]

    private static let weekdayAliases: [String: Int] = [
        "SUN": 0, "MON": 1, "TUE": 2, "WED": 3, "THU": 4, "FRI": 5, "SAT": 6
    ]

    public init(_ expression: String) throws {
        let trimmed = expression.trimmingCharacters(in: .whitespacesAndNewlines)
        self.rawExpression = trimmed

        let normalized: String
        switch trimmed.lowercased() {
        case "@yearly", "@annually": normalized = "0 0 1 1 *"
        case "@monthly": normalized = "0 0 1 * *"
        case "@weekly": normalized = "0 0 * * 0"
        case "@daily", "@midnight": normalized = "0 0 * * *"
        case "@hourly": normalized = "0 * * * *"
        default: normalized = trimmed
        }

        let parts = normalized.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard parts.count == 5 else {
            throw CronParseError.invalidFieldCount(parts.count)
        }

        self.minutes = try Self.parseField(parts[0], min: 0, max: 59, name: "minute")
        self.hours = try Self.parseField(parts[1], min: 0, max: 23, name: "hour")
        self.isDayOfMonthWildcard = (parts[2] == "*")
        self.daysOfMonth = try Self.parseField(parts[2], min: 1, max: 31, name: "day")
        self.months = try Self.parseField(parts[3], min: 1, max: 12, name: "month", aliases: Self.monthAliases)
        self.isDayOfWeekWildcard = (parts[4] == "*")
        let rawWeekdays = try Self.parseField(parts[4], min: 0, max: 7, name: "weekday", aliases: Self.weekdayAliases)
        self.daysOfWeek = Set(rawWeekdays.map { $0 == 7 ? 0 : $0 })
    }

    private static func parseField(
        _ field: String,
        min: Int,
        max: Int,
        name: String,
        aliases: [String: Int] = [:]
    ) throws -> Set<Int> {
        guard !field.isEmpty else { throw CronParseError.emptyField(field: name) }
        var result = Set<Int>()

        for rawPart in field.split(separator: ",", omittingEmptySubsequences: false) {
            let part = String(rawPart)
            guard !part.isEmpty else {
                throw CronParseError.invalidToken(field: name, token: field)
            }

            let stepSplit = part.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            guard stepSplit.count <= 2 else {
                throw CronParseError.invalidToken(field: name, token: part)
            }

            let step: Int
            if stepSplit.count == 2 {
                guard let parsedStep = Int(stepSplit[1]), parsedStep > 0 else {
                    throw CronParseError.invalidStep(field: name, step: stepSplit[1])
                }
                step = parsedStep
            } else {
                step = 1
            }

            let rangeExpr = stepSplit[0]
            let start: Int
            let end: Int

            if rangeExpr == "*" {
                start = min
                end = max
            } else if rangeExpr.contains("-") {
                let bounds = rangeExpr.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
                guard bounds.count == 2,
                      let s = parseValue(bounds[0], aliases: aliases),
                      let e = parseValue(bounds[1], aliases: aliases),
                      s <= e else {
                    throw CronParseError.invalidToken(field: name, token: part)
                }
                try validateRange(s, min: min, max: max, name: name)
                try validateRange(e, min: min, max: max, name: name)
                start = s
                end = e
            } else {
                guard let val = parseValue(rangeExpr, aliases: aliases) else {
                    throw CronParseError.invalidToken(field: name, token: part)
                }
                try validateRange(val, min: min, max: max, name: name)
                start = val
                end = stepSplit.count == 2 ? max : val
            }

            var current = start
            while current <= end {
                result.insert(current)
                current += step
            }
        }

        guard !result.isEmpty else {
            throw CronParseError.invalidToken(field: name, token: field)
        }
        return result
    }

    private static func parseValue(_ token: String, aliases: [String: Int]) -> Int? {
        if let n = Int(token) { return n }
        return aliases[token.uppercased()]
    }

    private static func validateRange(_ value: Int, min: Int, max: Int, name: String) throws {
        if value < min || value > max {
            throw CronParseError.outOfRange(field: name, value: value, min: min, max: max)
        }
    }

    public func matches(_ date: Date, calendar: Calendar = .current) -> Bool {
        let comps = calendar.dateComponents([.month, .day, .hour, .minute, .weekday], from: date)
        guard let month = comps.month,
              let day = comps.day,
              let hour = comps.hour,
              let minute = comps.minute,
              let weekday = comps.weekday else {
            return false
        }
        guard months.contains(month),
              hours.contains(hour),
              minutes.contains(minute) else {
            return false
        }
        return matchesDay(day: day, calendarWeekday: weekday)
    }

    private func matchesDay(day: Int, calendarWeekday: Int) -> Bool {
        // Foundation Calendar: 1 = Sunday ... 7 = Saturday -> Cron: 0 = Sunday ... 6 = Saturday
        let cronWeekday = (calendarWeekday - 1 + 7) % 7
        let domMatch = daysOfMonth.contains(day)
        let dowMatch = daysOfWeek.contains(cronWeekday)

        if !isDayOfMonthWildcard && !isDayOfWeekWildcard {
            return domMatch || dowMatch
        } else if !isDayOfMonthWildcard {
            return domMatch
        } else if !isDayOfWeekWildcard {
            return dowMatch
        }
        return true
    }

    /// 计算严格晚于 `date` 的下一次触发时间（精度到分钟，秒为 0）
    public func nextDate(after date: Date, calendar: Calendar = .current) -> Date? {
        var baseComps = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        baseComps.second = 0
        baseComps.nanosecond = 0
        guard let floored = calendar.date(from: baseComps),
              var candidate = calendar.date(byAdding: .minute, value: 1, to: floored) else {
            return nil
        }

        let startYear = calendar.component(.year, from: candidate)
        let maxYear = startYear + 8
        var iterations = 0

        while iterations < 10_000 {
            iterations += 1
            let comps = calendar.dateComponents([.year, .month, .day, .hour, .minute, .weekday], from: candidate)
            guard let year = comps.year,
                  let month = comps.month,
                  let day = comps.day,
                  let hour = comps.hour,
                  let minute = comps.minute,
                  let weekday = comps.weekday else {
                return nil
            }
            if year > maxYear {
                return nil
            }

            if !months.contains(month) {
                var nextMonthComps = DateComponents()
                nextMonthComps.year = (month == 12) ? (year + 1) : year
                nextMonthComps.month = (month == 12) ? 1 : (month + 1)
                nextMonthComps.day = 1
                nextMonthComps.hour = 0
                nextMonthComps.minute = 0
                nextMonthComps.second = 0
                guard let next = calendar.date(from: nextMonthComps), next > candidate else {
                    return nil
                }
                candidate = next
                continue
            }

            if !matchesDay(day: day, calendarWeekday: weekday) {
                let startOfDay = calendar.startOfDay(for: candidate)
                guard let nextDay = calendar.date(byAdding: .day, value: 1, to: startOfDay),
                      nextDay > candidate else {
                    return nil
                }
                candidate = nextDay
                continue
            }

            if !hours.contains(hour) {
                var curHourComps = DateComponents()
                curHourComps.year = year
                curHourComps.month = month
                curHourComps.day = day
                curHourComps.hour = hour
                curHourComps.minute = 0
                curHourComps.second = 0
                let baseHour = calendar.date(from: curHourComps) ?? candidate
                guard let nextHour = calendar.date(byAdding: .hour, value: 1, to: baseHour),
                      nextHour > candidate else {
                    return nil
                }
                candidate = nextHour
                continue
            }

            if !minutes.contains(minute) {
                guard let nextMinute = calendar.date(byAdding: .minute, value: 1, to: candidate),
                      nextMinute > candidate else {
                    return nil
                }
                candidate = nextMinute
                continue
            }

            return candidate
        }

        return nil
    }

    public func nextDates(after date: Date, count: Int, calendar: Calendar = .current) -> [Date] {
        guard count > 0 else { return [] }
        var results: [Date] = []
        var cursor = date
        for _ in 0..<count {
            guard let next = nextDate(after: cursor, calendar: calendar) else { break }
            results.append(next)
            cursor = next
        }
        return results
    }
}
