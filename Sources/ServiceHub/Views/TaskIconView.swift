import SwiftUI
import AppKit

struct TaskIconView: View {
    let task: ScheduledTask
    let size: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let radius = max(7, size * 0.28)
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)

        Group {
            if let path = task.appPath,
               !path.isEmpty,
               FileManager.default.fileExists(atPath: path) {
                let nsImg = NSWorkspace.shared.icon(forFile: path)
                ZStack(alignment: .bottomTrailing) {
                    Image(nsImage: nsImg)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: size, height: size)

                    if task.taskType == .closeApp {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: max(9, size * 0.34), weight: .bold))
                            .foregroundColor(.orange)
                            .background(Circle().fill(Color(NSColor.windowBackgroundColor)).padding(-1))
                    }
                }
            } else {
                ZStack {
                    shape.fill(ProTheme.innerContainerFill(colorScheme: colorScheme))
                    Image(systemName: task.icon.isEmpty ? task.taskType.systemIcon : task.icon)
                        .font(.system(size: size * 0.46, weight: .semibold))
                        .foregroundColor(task.enabled ? task.taskType.color : .secondary)
                }
                .frame(width: size, height: size)
            }
        }
    }
}

/// 时间格式化辅助（定时任务下次/上次执行显示）
enum TaskTimeFormatter {
    static func formatNextRun(_ date: Date?, now: Date = Date(), enabled: Bool, isOnce: Bool) -> String {
        guard enabled else {
            return isEnglishUI() ? "Disabled" : "已停用"
        }
        guard let date else {
            return isOnce
                ? (isEnglishUI() ? "Completed / Expired" : "已过期/完成")
                : (isEnglishUI() ? "Not scheduled" : "未调度")
        }
        let diff = date.timeIntervalSince(now)
        if diff <= 0 {
            return isEnglishUI() ? "Due now" : "即将执行"
        }
        if diff < 60 {
            let secs = max(1, Int(diff))
            return isEnglishUI() ? "In \(secs)s" : "\(secs)秒后"
        }
        if diff < 3600 {
            let mins = Int(diff / 60)
            return isEnglishUI() ? "In \(mins)m" : "\(mins)分钟后"
        }
        let cal = Calendar.current
        let df = DateFormatter()
        if cal.isDateInToday(date) {
            df.dateFormat = "HH:mm"
            return isEnglishUI() ? "Today \(df.string(from: date))" : "今天 \(df.string(from: date))"
        } else if cal.isDateInTomorrow(date) {
            df.dateFormat = "HH:mm"
            return isEnglishUI() ? "Tomorrow \(df.string(from: date))" : "明天 \(df.string(from: date))"
        } else {
            df.dateFormat = "MM-dd HH:mm"
            return df.string(from: date)
        }
    }

    static func formatTimestamp(_ date: Date) -> String {
        let cal = Calendar.current
        let df = DateFormatter()
        if cal.isDateInToday(date) {
            df.dateFormat = "HH:mm:ss"
            return df.string(from: date)
        } else {
            df.dateFormat = "MM-dd HH:mm"
            return df.string(from: date)
        }
    }

    static func formatPreview(_ date: Date) -> String {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm"
        return df.string(from: date)
    }
}
