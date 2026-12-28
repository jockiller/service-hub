import SwiftUI

@MainActor
struct MenuBarView: View {
    @ObservedObject var store = ServiceStore.shared
    @ObservedObject var supervisor = Supervisor.shared
    @ObservedObject var scheduler = TaskScheduler.shared
    @ObservedObject var localization = Localization.shared
    @Environment(\.colorScheme) private var colorScheme

    @State private var activeTab: MainWindowSection = .services

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // 顶栏：模块切换与状态概览
            HStack(spacing: 8) {
                HStack(spacing: 2) {
                    menuTabButton(
                        section: .services,
                        title: L("服务", "Services"),
                        icon: "server.rack",
                        count: store.services.count
                    )
                    menuTabButton(
                        section: .tasks,
                        title: L("任务", "Tasks"),
                        icon: "clock.badge.checkmark",
                        count: store.scheduledTasks.count
                    )
                }
                .padding(2.5)
                .background(ProTheme.innerContainerFill(colorScheme: colorScheme), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                Spacer()

                if activeTab == .services {
                    let runningCount = store.services.filter { supervisor.statuses[$0.id] == .running }.count
                    Text(L("\(runningCount)/\(store.services.count) 运行中", "\(runningCount)/\(store.services.count) running"))
                        .font(.caption2.weight(.semibold))
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2.5)
                        .background(Color.secondary.opacity(0.14), in: Capsule(style: .continuous))

                    Button(action: { Task { await supervisor.probeAllServices() } }) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.caption)
                    }
                    .buttonStyle(.plain)
                    .help(L("重新检测状态", "Refresh Status"))
                } else {
                    let enabledCount = store.scheduledTasks.filter(\.enabled).count
                    Text(L("\(enabledCount)/\(store.scheduledTasks.count) 已启用", "\(enabledCount)/\(store.scheduledTasks.count) enabled"))
                        .font(.caption2.weight(.semibold))
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2.5)
                        .background(Color.secondary.opacity(0.14), in: Capsule(style: .continuous))
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .proBar()

            Divider()

            // 中间列表区：两页共享稳定的高度上限并用 ScrollView 顶部对齐，
            // 避免 macOS MenuBarExtra(.window) 切换标签时因窗口拒绝收缩而导致内容悬空或裁切
            ScrollView {
                Group {
                    if activeTab == .services {
                        servicesListView
                    } else {
                        scheduledTasksListView
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .frame(height: listAreaHeight)

            Divider()

            // 底部操作栏
            HStack {
                Button(action: openMainWindow) {
                    Label(L("打开主控制面板", "Open Main Panel"), systemImage: "macwindow")
                        .font(.system(size: 11))
                }
                .buttonStyle(.plain)

                Spacer()

                Button(action: { AppDelegate.quitImmediately() }) {
                    Text(L("退出", "Quit"))
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .proBar()
        }
        .frame(width: 385)
        .fixedSize(horizontal: false, vertical: true)
        .background(ProTheme.surfaceBase(colorScheme: colorScheme).ignoresSafeArea())
    }

    private var listAreaHeight: CGFloat {
        let maxHeight: CGFloat = 380
        let serviceRowHeight: CGFloat = 64
        let taskRowHeight: CGFloat = 64

        let serviceGroupHeaders: Int = {
            guard !store.groups.isEmpty else { return 0 }
            let knownGroupIds = Set(store.groups.map(\.id))
            let nonEmptyGroups = store.groups.filter { g in
                store.services.contains(where: { $0.groupId == g.id })
            }.count
            let hasUngrouped = store.services.contains { $0.groupId == nil || !knownGroupIds.contains($0.groupId!) }
            return nonEmptyGroups + (hasUngrouped ? 1 : 0)
        }()

        let servicesHeight: CGFloat = store.services.isEmpty
            ? 84
            : min(maxHeight, CGFloat(store.services.count) * serviceRowHeight + CGFloat(serviceGroupHeaders) * 26 + 24)

        let tasksHeight: CGFloat = store.scheduledTasks.isEmpty
            ? 96
            : min(maxHeight, CGFloat(store.scheduledTasks.count) * taskRowHeight + 24)

        return max(servicesHeight, tasksHeight)
    }

    @ViewBuilder
    private var servicesListView: some View {
        if store.services.isEmpty {
            VStack(spacing: 6) {
                Text(L("尚未配置任何服务", "No services configured"))
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 24)
        } else {
            servicesListContent
                .padding(12)
        }
    }

    @ViewBuilder
    private var servicesListContent: some View {
        VStack(spacing: 8) {
            if store.groups.isEmpty {
                ForEach(store.services) { s in
                    serviceItemView(s)
                }
            } else {
                ForEach(store.groups) { group in
                    let groupServices = store.services.filter { $0.groupId == group.id }
                    if !groupServices.isEmpty {
                        HStack(spacing: 5) {
                            Image(systemName: group.icon.isEmpty ? "folder" : group.icon)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundColor(.accentColor)
                            Text(group.name)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(.secondary)
                            Spacer()
                            let running = groupServices.filter { supervisor.statuses[$0.id] == .running }.count
                            Text("\(running)/\(groupServices.count)")
                                .font(.system(size: 9, weight: .medium, design: .monospaced))
                                .foregroundColor(.secondary)
                        }
                        .padding(.top, 4)
                        .padding(.horizontal, 4)

                        ForEach(groupServices) { s in
                            serviceItemView(s)
                        }
                    }
                }

                let knownGroupIds = Set(store.groups.map(\.id))
                let ungrouped = store.services.filter { $0.groupId == nil || !knownGroupIds.contains($0.groupId!) }
                if !ungrouped.isEmpty {
                    HStack(spacing: 5) {
                        Image(systemName: "tray")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(.secondary)
                        Text(L("未分组", "Ungrouped"))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(.secondary)
                        Spacer()
                    }
                    .padding(.top, 4)
                    .padding(.horizontal, 4)

                    ForEach(ungrouped) { s in
                        serviceItemView(s)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func serviceItemView(_ s: Service) -> some View {
        let st = supervisor.statuses[s.id] ?? .unknown
        let rt = supervisor.runtimes[s.id]
        let isBusy = supervisor.isBusy[s.id] == true

        HStack(spacing: 10) {
            ServiceIconView(service: s, size: 26)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(s.name)
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)

                    if let webStr = s.webURL?.trimmingCharacters(in: .whitespacesAndNewlines),
                       !webStr.isEmpty,
                       let url = URL(string: webStr) {
                        Button(action: { NSWorkspace.shared.open(url) }) {
                            Image(systemName: "safari")
                                .font(.system(size: 11))
                                .foregroundColor(.accentColor)
                        }
                        .buttonStyle(.plain)
                        .help(L("打开服务主页: \(webStr)", "Open homepage: \(webStr)"))
                    }

                    if supervisor.updatesAvailable[s.id] == true {
                        Text(L("可更新", "Update"))
                            .font(.system(size: 8, weight: .bold))
                            .padding(.horizontal, 3.5)
                            .padding(.vertical, 1)
                            .background(Color.blue.opacity(0.15), in: RoundedRectangle(cornerRadius: 2.5))
                            .foregroundColor(.blue)
                    }
                }

                HStack(spacing: 5) {
                    Text(s.category.shortName)
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundColor(s.category.color)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(s.category.color.opacity(0.12), in: RoundedRectangle(cornerRadius: 3))

                    HStack(spacing: 4) {
                        StatusDotView(color: st.color, size: 6)
                        Text(st.displayName)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(st.color)
                    }

                    if let uptime = rt?.uptime, st == .running {
                        Text("⏱ \(uptime)")
                            .font(.system(size: 9))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                }
            }

            Spacer(minLength: 4)

            // 每一个服务独立的控制按钮组：启动 / 关闭 / 重启
            if isBusy {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 60)
            } else if st == .running {
                HStack(spacing: 6) {
                    Button(L("关闭", "Stop")) {
                        Task { await supervisor.stopService(s) }
                    }
                    .proButton(tint: .red)
                    .controlSize(.small)

                    Button(L("重启", "Restart")) {
                        Task { await supervisor.restartService(s) }
                    }
                    .proButton(tint: .blue)
                    .controlSize(.small)
                }
            } else {
                Button(L("启动", "Start")) {
                    Task { await supervisor.startService(s) }
                }
                .proButton(tint: .green)
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .proCard(statusColor: st.color, cornerRadius: 12)
    }

    private func openMainWindow() {
        WindowManager.shared.openMainWindow(section: activeTab)
    }

    @ViewBuilder
    private func menuTabButton(section: MainWindowSection, title: String, icon: String, count: Int) -> some View {
        let selected = activeTab == section
        Button(action: {
            activeTab = section
        }) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                Text(title)
                    .font(.system(size: 11, weight: selected ? .semibold : .medium))
                Text("\(count)")
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .opacity(selected ? 0.9 : 0.65)
            }
            .foregroundColor(selected ? .white : .secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                Group {
                    if selected {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.accentColor)
                    }
                }
            )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var scheduledTasksListView: some View {
        if store.scheduledTasks.isEmpty {
            VStack(spacing: 8) {
                Text(L("尚未配置任何定时任务", "No scheduled tasks configured"))
                    .font(.caption)
                    .foregroundColor(.secondary)
                Button(L("前往主面板新建任务", "Open Panel to Add Task")) {
                    WindowManager.shared.openMainWindow(section: .tasks)
                }
                .proButton(tint: .accentColor, size: .mini)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 24)
        } else {
            VStack(spacing: 8) {
                ForEach(store.scheduledTasks) { task in
                    taskItemView(task)
                }
            }
            .padding(12)
        }
    }

    @ViewBuilder
    private func taskItemView(_ task: ScheduledTask) -> some View {
        let isRunning = scheduler.runningTaskIds.contains(task.id)
        let lastRun = scheduler.lastRuns[task.id]
        let nextDate = scheduler.nextRunDates[task.id]

        HStack(spacing: 10) {
            TaskIconView(task: task, size: 26)

            VStack(alignment: .leading, spacing: 3) {
                Text(task.name)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(task.enabled ? .primary : .secondary)
                    .lineLimit(1)

                HStack(spacing: 5) {
                    Text(task.schedule.summary)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundColor(.secondary)
                        .lineLimit(1)

                    if isRunning {
                        Text(L("执行中", "Running"))
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundColor(.blue)
                    } else if task.enabled {
                        Text("· \(TaskTimeFormatter.formatNextRun(nextDate, enabled: true, isOnce: task.schedule.mode == .once))")
                            .font(.system(size: 9.5))
                            .foregroundColor(.accentColor)
                            .lineLimit(1)
                    } else if let last = lastRun {
                        StatusDotView(color: last.status.color, size: 5.5)
                        Text(last.status.displayName)
                            .font(.system(size: 9.5))
                            .foregroundColor(last.status.color)
                    }
                }
            }

            Spacer(minLength: 4)

            Toggle("", isOn: Binding(
                get: { task.enabled },
                set: { store.setTaskEnabled(id: task.id, enabled: $0) }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.mini)

            if isRunning {
                if task.taskType == .serviceControl {
                    ProgressView().controlSize(.small)
                        .frame(width: 44)
                } else {
                    Button(L("中止", "Stop")) {
                        scheduler.cancelTask(id: task.id)
                    }
                    .proButton(tint: .red)
                    .controlSize(.small)
                }
            } else {
                Button(L("执行", "Run")) {
                    scheduler.runNow(task)
                }
                .proButton(tint: .accentColor)
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .proCard(statusColor: lastRun?.status.color, cornerRadius: 12)
    }
}
