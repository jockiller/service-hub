import SwiftUI

@MainActor
struct TaskCardView: View {
    let task: ScheduledTask
    let isSelected: Bool
    var isDraggable: Bool = true
    let onSelect: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    @ObservedObject var scheduler = TaskScheduler.shared
    @ObservedObject var store = ServiceStore.shared
    @ObservedObject var localization = Localization.shared
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let isRunning = scheduler.runningTaskIds.contains(task.id)
        let lastRun = scheduler.lastRuns[task.id]
        let nextDate = scheduler.nextRunDates[task.id]

        VStack(alignment: .leading, spacing: 9) {
            // 头部：图标 + 名称/类别 + 启用开关与状态
            HStack(alignment: .center, spacing: 9) {
                TaskIconView(task: task, size: 32)

                VStack(alignment: .leading, spacing: 2.5) {
                    Text(task.name)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(task.enabled ? .primary : .secondary)
                        .lineLimit(1)

                    HStack(spacing: 5) {
                        Text(task.taskType.shortName)
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundColor(task.taskType.color)
                            .lineLimit(1)
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 1.5)
                            .background(task.taskType.color.opacity(0.14), in: RoundedRectangle(cornerRadius: 4.5, style: .continuous))
                            .fixedSize()

                        Text(task.schedule.summary)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 4)

                HStack(spacing: 6) {
                    if isRunning {
                        HStack(spacing: 3) {
                            ProgressView().controlSize(.mini)
                            Text(L("执行中", "Running"))
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundColor(.blue)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(Color.blue.opacity(0.14), in: Capsule(style: .continuous))
                        .fixedSize()
                    } else if let last = lastRun {
                        HStack(spacing: 3.5) {
                            Circle()
                                .fill(last.status.color)
                                .frame(width: 5.5, height: 5.5)
                            Text(last.status.displayName)
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundColor(last.status.color)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(last.status.color.opacity(0.14), in: Capsule(style: .continuous))
                        .fixedSize()
                    }

                    Toggle("", isOn: Binding(
                        get: { task.enabled },
                        set: { store.setTaskEnabled(id: task.id, enabled: $0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .help(task.enabled ? L("停用此定时任务", "Disable this task") : L("启用此定时任务", "Enable this task"))
                }
                .fixedSize(horizontal: true, vertical: false)
            }

            // 中部：下次触发时间 + 上次运行/前置条件
            TimelineView(.periodic(from: .now, by: 15)) { context in
                HStack(spacing: 6) {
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

                    if let last = lastRun, last.status != .running {
                        ProBadgeView(
                            "\(TaskTimeFormatter.formatTimestamp(last.startedAt)) · \(last.formattedDuration)",
                            tint: .secondary
                        )
                    }

                    Spacer()

                    if task.precondition != .none {
                        ProBadgeView(task.precondition.shortName, icon: task.precondition.systemIcon, tint: .secondary)
                    }
                }
            }
            .frame(height: 20)

            // 命令/动作预览槽位（保持等高对齐）
            HStack(spacing: 5) {
                Image(systemName: task.taskType == .serviceControl ? "server.rack" : "terminal")
                    .font(.system(size: 9.5))
                    .foregroundColor(.secondary)
                Text(task.actionPreview.isEmpty ? L("(未配置命令)", "(No command)") : task.actionPreview)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer()
            }
            .padding(.horizontal, 7)
            .frame(height: 22)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(ProTheme.innerContainerFill(colorScheme: colorScheme))
            )

            Divider().opacity(0.35)

            // 底部快捷操作栏
            HStack(spacing: 6) {
                if isRunning {
                    if task.taskType == .serviceControl {
                        HStack(spacing: 4) {
                            ProgressView().controlSize(.small)
                            Text(L("执行中", "Running"))
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(.secondary)
                        }
                    } else {
                        Button(action: { scheduler.cancelTask(id: task.id) }) {
                            HStack(spacing: 3.5) {
                                Image(systemName: "stop.fill").font(.system(size: 9))
                                Text(L("中止", "Cancel"))
                            }
                        }
                        .proButton(tint: .red)
                        .controlSize(.small)
                    }
                } else {
                    Button(action: { scheduler.runNow(task) }) {
                        HStack(spacing: 3.5) {
                            Image(systemName: "play.fill").font(.system(size: 9))
                            Text(L("立即执行", "Run Now"))
                        }
                    }
                    .proButton(tint: .accentColor, isProminent: true)
                    .controlSize(.small)
                }

                Button(action: onEdit) {
                    Text(L("编辑", "Edit"))
                }
                .proButton(tint: .secondary)
                .controlSize(.small)

                Spacer()

                Menu {
                    Button(L("立即执行一次", "Run Now")) { scheduler.runNow(task) }
                        .disabled(isRunning && !task.allowOverlap)
                    if isRunning && task.taskType != .serviceControl {
                        Button(L("中止当前执行", "Cancel Execution"), role: .destructive) {
                            scheduler.cancelTask(id: task.id)
                        }
                    }
                    Button(L("编辑任务...", "Edit Task...")) { onEdit() }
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
                    Button(L("删除任务", "Delete Task"), role: .destructive) { onDelete() }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(width: 20, height: 20)
            }
        }
        .padding(14)
        .opacity(task.enabled || isRunning ? 1.0 : 0.78)
        .proCard(statusColor: lastRun?.status.color, isSelected: isSelected, cornerRadius: ProTheme.cornerRadiusCard)
        .contentShape(RoundedRectangle(cornerRadius: ProTheme.cornerRadiusCard))
        .modifier(OptionalTaskDraggable(id: task.id, enabled: isDraggable, task: task))
        .onTapGesture { onSelect() }
        .contextMenu {
            Button(L("立即执行一次", "Run Now")) { scheduler.runNow(task) }
                .disabled(isRunning && !task.allowOverlap)
            if isRunning && task.taskType != .serviceControl {
                Button(L("中止当前执行", "Cancel Execution"), role: .destructive) {
                    scheduler.cancelTask(id: task.id)
                }
            }
            Divider()
            Button(task.enabled ? L("停用任务", "Disable Task") : L("启用任务", "Enable Task")) {
                store.setTaskEnabled(id: task.id, enabled: !task.enabled)
            }
            Button(L("编辑任务...", "Edit Task...")) { onEdit() }
            Divider()
            Button(L("删除任务", "Delete Task"), role: .destructive) { onDelete() }
        }
    }
}

private struct OptionalTaskDraggable: ViewModifier {
    let id: String
    let enabled: Bool
    let task: ScheduledTask

    func body(content: Content) -> some View {
        if enabled {
            content.draggable(id) {
                HStack(spacing: 8) {
                    TaskIconView(task: task, size: 24)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(task.name).font(.system(size: 13, weight: .semibold))
                        Text(task.schedule.summary).font(.system(size: 10)).foregroundColor(.secondary)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color(NSColor.windowBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor.opacity(0.5), lineWidth: 1))
                .shadow(color: Color.black.opacity(0.2), radius: 6, x: 0, y: 3)
            }
        } else {
            content
        }
    }
}
