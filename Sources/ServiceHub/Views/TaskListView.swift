import SwiftUI

@MainActor
struct TaskListView: View {
    let tasks: [ScheduledTask]
    let selectedId: String?
    let onSelect: (ScheduledTask) -> Void
    let onEdit: (ScheduledTask) -> Void
    let onDelete: (ScheduledTask) -> Void

    @ObservedObject var scheduler = TaskScheduler.shared
    @ObservedObject var store = ServiceStore.shared
    @ObservedObject var localization = Localization.shared

    var body: some View {
        List(selection: Binding(
            get: { selectedId },
            set: { if let id = $0, let t = tasks.first(where: { $0.id == id }) { onSelect(t) } }
        )) {
            ForEach(tasks) { task in
                let isRunning = scheduler.runningTaskIds.contains(task.id)
                let lastRun = scheduler.lastRuns[task.id]
                let nextDate = scheduler.nextRunDates[task.id]

                HStack(spacing: 12) {
                    TaskIconView(task: task, size: 28)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(task.name)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(task.enabled ? .primary : .secondary)
                            .lineLimit(1)

                        HStack(spacing: 5) {
                            Text(task.taskType.shortName)
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundColor(task.taskType.color)
                                .padding(.horizontal, 4.5)
                                .padding(.vertical, 1)
                                .background(task.taskType.color.opacity(0.12), in: RoundedRectangle(cornerRadius: 3.5))

                            Text(task.actionPreview)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                    }
                    .frame(minWidth: 180, alignment: .leading)

                    // 计划规则
                    ProBadgeView(task.schedule.summary, icon: "calendar", tint: .secondary)
                        .frame(width: 145, alignment: .leading)

                    // 下次执行
                    TimelineView(.periodic(from: .now, by: 15)) { context in
                        let nextText = TaskTimeFormatter.formatNextRun(
                            nextDate,
                            now: context.date,
                            enabled: task.enabled,
                            isOnce: task.schedule.mode == .once
                        )
                        ProBadgeView(
                            nextText,
                            icon: task.enabled ? "clock" : "pause.circle",
                            tint: task.enabled ? .accentColor : .secondary
                        )
                    }
                    .frame(width: 125, alignment: .leading)

                    // 最近状态
                    Group {
                        if isRunning {
                            HStack(spacing: 4) {
                                ProgressView().controlSize(.mini)
                                Text(L("执行中", "Running"))
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundColor(.blue)
                            }
                        } else if let last = lastRun {
                            HStack(spacing: 5) {
                                StatusDotView(color: last.status.color, size: 6.5)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(last.status.displayName)
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundColor(last.status.color)
                                    Text(TaskTimeFormatter.formatTimestamp(last.startedAt))
                                        .font(.system(size: 9.5))
                                        .foregroundColor(.secondary)
                                }
                            }
                        } else {
                            Text(L("未执行", "Never run"))
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }
                    }
                    .frame(width: 105, alignment: .leading)

                    Spacer()

                    // 启用开关
                    Toggle("", isOn: Binding(
                        get: { task.enabled },
                        set: { store.setTaskEnabled(id: task.id, enabled: $0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)

                    // 执行 / 中止按钮
                    if isRunning {
                        if task.taskType == .serviceControl {
                            ProgressView().controlSize(.small)
                                .frame(width: 48)
                        } else {
                            Button(L("中止", "Cancel")) {
                                scheduler.cancelTask(id: task.id)
                            }
                            .proButton(tint: .red)
                            .controlSize(.small)
                        }
                    } else {
                        Button(L("执行", "Run")) {
                            scheduler.runNow(task)
                        }
                        .proButton(tint: .accentColor, isProminent: true)
                        .controlSize(.small)
                    }

                    Menu {
                        Button(L("立即执行一次", "Run Now")) { scheduler.runNow(task) }
                            .disabled(isRunning && !task.allowOverlap)
                        Button(L("编辑任务...", "Edit Task...")) { onEdit(task) }
                        Button(task.enabled ? L("停用任务", "Disable Task") : L("启用任务", "Enable Task")) {
                            store.setTaskEnabled(id: task.id, enabled: !task.enabled)
                        }
                        Divider()
                        Button(L("在访达中查看日志文件", "Reveal Log File in Finder")) {
                            let url = scheduler.logFileURL(for: task.id)
                            if FileManager.default.fileExists(atPath: url.path) {
                                NSWorkspace.shared.activateFileViewerSelecting([url])
                            } else {
                                NSWorkspace.shared.open(scheduler.taskLogsDirectoryURL)
                            }
                        }
                        Button(L("清空执行历史", "Clear Run History")) {
                            scheduler.clearHistory(for: task.id)
                        }
                        Divider()
                        Button(L("删除任务", "Delete Task"), role: .destructive) { onDelete(task) }
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .frame(width: 20)
                }
                .padding(.vertical, 4)
                .tag(task.id)
            }
        }
        .listStyle(.inset)
    }
}
