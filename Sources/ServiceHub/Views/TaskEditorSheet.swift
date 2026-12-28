import SwiftUI

@MainActor
struct TaskEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    let taskToEdit: ScheduledTask?
    let onSave: (ScheduledTask) -> Void

    @ObservedObject var store = ServiceStore.shared
    @ObservedObject var localization = Localization.shared
    @Environment(\.colorScheme) private var colorScheme

    // 基本信息
    @State private var id: String = ""
    @State private var userEditedId: Bool = false
    @State private var name: String = ""
    @State private var icon: String = "clock.badge.checkmark"
    @State private var appPath: String = ""
    @State private var enabled: Bool = true

    // 任务类型与执行动作
    @State private var taskType: ScheduledTaskType = .script
    @State private var command: String = ""
    @State private var workingDirectory: String = ""
    @State private var timeoutSeconds: Int = 60

    // App 快捷模板辅助
    @State private var openAppInBackground: Bool = false
    @State private var forceQuitApp: Bool = false
    @State private var pickedAppMetadata: AppMetadata? = nil

    // 控制服务模板
    @State private var targetServiceId: String = ""
    @State private var serviceAction: ScheduledServiceAction = .restart

    // 调度配置
    @State private var scheduleMode: ScheduleMode = .daily
    @State private var intervalValue: Int = 30
    @State private var intervalUnit: IntervalUnit = .minutes
    @State private var scheduleTime: Date = Self.defaultTime(hour: 9, minute: 0)
    @State private var weekdays: Set<Int> = [2, 3, 4, 5, 6]
    @State private var dayOfMonth: Int = 1
    @State private var onceDate: Date = Date().addingTimeInterval(600)
    @State private var cronExpression: String = "0 9 * * *"

    // 前置条件与高级选项
    @State private var precondition: PreconditionType = .none
    @State private var preconditionParam: String = ""
    @State private var allowOverlap: Bool = false
    @State private var runOnMissedSchedule: Bool = false

    // 测试执行
    @State private var isTesting: Bool = false
    @State private var testOutput: String? = nil

    enum IntervalUnit: String, CaseIterable {
        case seconds = "seconds"
        case minutes = "minutes"
        case hours = "hours"

        var multiplier: Int {
            switch self {
            case .seconds: return 1
            case .minutes: return 60
            case .hours: return 3600
            }
        }

        var title: String {
            switch self {
            case .seconds: return L("秒", "Seconds")
            case .minutes: return L("分钟", "Minutes")
            case .hours: return L("小时", "Hours")
            }
        }
    }

    private let availableIcons = [
        "clock.badge.checkmark", "terminal.fill", "app.badge.checkmark", "xmark.app.fill",
        "bolt.fill", "arrow.triangle.2.circlepath", "server.rack", "trash.fill",
        "externaldrive.fill", "network", "sun.max.fill", "moon.stars.fill",
        "bell.fill", "hammer.fill", "folder.fill", "sparkles"
    ]

    init(taskToEdit: ScheduledTask? = nil, onSave: @escaping (ScheduledTask) -> Void) {
        self.taskToEdit = taskToEdit
        self.onSave = onSave
    }

    private static func defaultTime(hour: Int, minute: Int) -> Date {
        var comps = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        comps.hour = hour
        comps.minute = minute
        comps.second = 0
        return Calendar.current.date(from: comps) ?? Date()
    }

    var body: some View {
        ZStack {
            M3AmbientBackground()

            VStack(spacing: 0) {
                HStack {
                    Text(taskToEdit == nil ? L("新建定时任务", "New Scheduled Task") : L("编辑定时任务", "Edit Scheduled Task"))
                        .font(.headline)
                    Spacer()
                    Button(L("取消", "Cancel")) { dismiss() }
                        .proButton()
                        .keyboardShortcut(.cancelAction)
                }
                .padding()
                .proBar()

                Divider()

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        actionSection
                        Divider()
                        scheduleSection
                        Divider()
                        basicsSection
                        Divider()
                        executionOptionsSection
                        testRunSection
                    }
                    .padding()
                }

                Divider()

                HStack {
                    if let err = formValidationError {
                        Label(err, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundColor(.orange)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button(L("保存", "Save")) {
                        saveAction()
                    }
                    .proButton(isProminent: true)
                    .disabled(!canSave)
                }
                .padding(12)
                .proBar()
            }
        }
        .frame(width: 580, height: 640)
        .onAppear { loadExistingTaskIfNeeded() }
    }

    private var currentSchedule: TaskSchedule {
        let timeComps = Calendar.current.dateComponents([.hour, .minute], from: scheduleTime)
        return TaskSchedule(
            mode: scheduleMode,
            intervalSeconds: intervalValue * intervalUnit.multiplier,
            hour: timeComps.hour ?? 9,
            minute: timeComps.minute ?? 0,
            weekdays: Array(weekdays).sorted(),
            dayOfMonth: min(max(1, dayOfMonth), 31),
            onceDate: scheduleMode == .once ? onceDate : nil,
            cronExpression: cronExpression.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    private var duplicateIdError: String? {
        guard taskToEdit == nil else { return nil }
        let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if store.scheduledTasks.contains(where: { $0.id == trimmed }) {
            return L("任务 ID「\(trimmed)」已存在，请更换其他 ID", "Task ID \"\(trimmed)\" already exists")
        }
        return nil
    }

    private var formValidationError: String? {
        duplicateIdError ?? currentSchedule.validationError
    }

    private var canSave: Bool {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        guard formValidationError == nil else { return false }
        if taskType == .serviceControl {
            return !targetServiceId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        } else {
            return !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    // MARK: - 1. 任务类型与执行动作

    @ViewBuilder
    private var actionSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("任务类型与执行动作", "Task Type & Action"))
                .font(.caption.bold())
                .foregroundColor(.secondary)

            Picker("", selection: $taskType) {
                ForEach(ScheduledTaskType.allCases, id: \.self) { t in
                    Text(t.displayName).tag(t)
                }
            }
            .pickerStyle(.segmented)
            .onChange(of: taskType) { _, newType in
                handleTaskTypeChange(newType)
            }

            if taskType == .openApp || taskType == .closeApp {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        if !appPath.isEmpty && FileManager.default.fileExists(atPath: appPath) {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: appPath))
                                .resizable()
                                .frame(width: 24, height: 24)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(URL(fileURLWithPath: appPath).deletingPathExtension().lastPathComponent)
                                    .font(.system(size: 12, weight: .semibold))
                                Text(appPath)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundColor(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        } else {
                            Text(taskType == .openApp
                                 ? L("从本机选取要定时打开的应用 (.app)", "Pick an application (.app) to open on schedule")
                                 : L("从本机选取要定时关闭的应用 (.app)", "Pick an application (.app) to close on schedule"))
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        Button(L("选取应用...", "Choose App...")) {
                            pickAppForTask()
                        }
                        .proButton(isProminent: true)
                        .controlSize(.small)
                    }

                    if taskType == .openApp {
                        Toggle(L("在后台静默打开（不抢占当前前台窗口焦点，使用 open -g）", "Open in background without stealing focus (open -g)"), isOn: $openAppInBackground)
                            .font(.system(size: 11))
                            .onChange(of: openAppInBackground) { _, _ in
                                rebuildAppCommandIfPicked()
                            }
                    } else if taskType == .closeApp {
                        Toggle(L("强制结束进程（killall；关闭时默认使用 AppleScript 温和退出）", "Force quit (killall; defaults to graceful AppleScript quit)"), isOn: $forceQuitApp)
                            .font(.system(size: 11))
                            .onChange(of: forceQuitApp) { _, _ in
                                rebuildAppCommandIfPicked()
                            }
                    }
                }
                .padding(10)
                .background(ProTheme.innerContainerFill(colorScheme: colorScheme), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            if taskType == .serviceControl {
                VStack(alignment: .leading, spacing: 8) {
                    if store.services.isEmpty {
                        Label(L("尚未添加任何服务，请先在「服务」面板添加服务", "No services yet. Add a service first."), systemImage: "info.circle")
                            .font(.caption)
                            .foregroundColor(.orange)
                    } else {
                        HStack {
                            Text(L("目标服务:", "Target service:")).frame(width: 90, alignment: .trailing)
                            Picker("", selection: $targetServiceId) {
                                Text(L("请选择服务...", "Select a service...")).tag("")
                                ForEach(store.services) { s in
                                    Text("\(s.name) (\(s.id))").tag(s.id)
                                }
                            }
                            .frame(maxWidth: 280)
                            .onChange(of: targetServiceId) { _, _ in
                                autoFillServiceTaskNameIfEmpty()
                            }
                        }

                        HStack {
                            Text(L("执行动作:", "Action:")).frame(width: 90, alignment: .trailing)
                            Picker("", selection: $serviceAction) {
                                ForEach(ScheduledServiceAction.allCases, id: \.self) { a in
                                    Text(a.displayName).tag(a)
                                }
                            }
                            .pickerStyle(.segmented)
                            .frame(width: 260)
                            .onChange(of: serviceAction) { _, _ in
                                autoFillServiceTaskNameIfEmpty()
                            }
                        }

                        Text(L("通过 ServiceHub 守护引擎执行，自动同步服务状态、崩溃守护与公网隧道。", "Executed via ServiceHub Supervisor, keeping status, keep-alive guard, and tunnels in sync."))
                            .font(.system(size: 10.5))
                            .foregroundColor(.secondary)
                            .padding(.leading, 96)
                    }
                }
            } else {
                HStack(spacing: 8) {
                    Text(L("执行命令:", "Command:")).frame(width: 90, alignment: .trailing)
                    TextField(
                        taskType == .script
                            ? L("如 /path/to/backup.sh 或 echo hello", "e.g. /path/to/backup.sh or echo hello")
                            : L("已根据所选应用自动填充，也可自行修改", "Auto-filled from picked app; editable"),
                        text: $command
                    )
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12, design: .monospaced))

                    if taskType == .script {
                        Button(action: {
                            if let path = AppPickerHelper.pickFile(title: L("选择可执行脚本或文件", "Choose Script or File")) {
                                command = path.contains(" ") ? "\"\(path)\"" : path
                                if name.trimmingCharacters(in: .whitespaces).isEmpty {
                                    name = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
                                    syncAutoIdIfNeeded()
                                }
                            }
                        }) {
                            Text(L("浏览...", "Browse..."))
                                .lineLimit(1)
                                .fixedSize()
                        }
                        .proButton()
                        .controlSize(.small)
                        .fixedSize()
                    }
                }

                if taskType == .script {
                    HStack(spacing: 8) {
                        Text(L("工作目录:", "Work dir:")).frame(width: 90, alignment: .trailing)
                        TextField(L("选填，默认使用当前用户环境目录", "Optional working directory"), text: $workingDirectory)
                            .textFieldStyle(.roundedBorder)
                        Button(action: {
                            if let dir = AppPickerHelper.pickDirectory(title: L("选择工作目录", "Choose Working Directory")) {
                                workingDirectory = dir
                            }
                        }) {
                            Text(L("浏览...", "Browse..."))
                                .lineLimit(1)
                                .fixedSize()
                        }
                        .proButton()
                        .controlSize(.small)
                        .fixedSize()
                    }
                }
            }
        }
    }

    // MARK: - 2. 触发调度计划

    @ViewBuilder
    private var scheduleSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("触发计划", "Schedule"))
                .font(.caption.bold())
                .foregroundColor(.secondary)

            Picker("", selection: $scheduleMode) {
                ForEach(ScheduleMode.allCases, id: \.self) { m in
                    Text(m.displayName).tag(m)
                }
            }
            .pickerStyle(.segmented)

            Group {
                switch scheduleMode {
                case .interval:
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Text(L("每隔:", "Every:")).frame(width: 90, alignment: .trailing)
                            TextField("", value: $intervalValue, format: .number)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 72)
                            Stepper("", value: $intervalValue, in: (intervalUnit == .seconds ? 10 : 1)...10000)
                                .labelsHidden()
                            Picker("", selection: $intervalUnit) {
                                ForEach(IntervalUnit.allCases, id: \.self) { u in
                                    Text(u.title).tag(u)
                                }
                            }
                            .frame(width: 95)
                            Spacer()
                        }

                        HStack(spacing: 6) {
                            Spacer().frame(width: 90)
                            quickIntervalChip(L("5分钟", "5m"), value: 5, unit: .minutes)
                            quickIntervalChip(L("15分钟", "15m"), value: 15, unit: .minutes)
                            quickIntervalChip(L("30分钟", "30m"), value: 30, unit: .minutes)
                            quickIntervalChip(L("1小时", "1h"), value: 1, unit: .hours)
                            quickIntervalChip(L("6小时", "6h"), value: 6, unit: .hours)
                        }
                    }

                case .daily:
                    HStack(spacing: 8) {
                        Text(L("执行时间:", "Time:")).frame(width: 90, alignment: .trailing)
                        DatePicker("", selection: $scheduleTime, displayedComponents: .hourAndMinute)
                            .labelsHidden()
                            .frame(width: 110)
                        Spacer()
                    }

                case .weekly:
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Text(L("重复星期:", "Weekdays:")).frame(width: 90, alignment: .trailing)
                            HStack(spacing: 5) {
                                let ordered: [(Int, String)] = [
                                    (2, L("一", "Mo")), (3, L("二", "Tu")), (4, L("三", "We")),
                                    (5, L("四", "Th")), (6, L("五", "Fr")), (7, L("六", "Sa")), (1, L("日", "Su"))
                                ]
                                ForEach(ordered, id: \.0) { day, label in
                                    let active = weekdays.contains(day)
                                    Button(action: {
                                        if active { weekdays.remove(day) } else { weekdays.insert(day) }
                                    }) {
                                        Text(label)
                                            .font(.system(size: 11, weight: .semibold))
                                            .frame(width: 28, height: 24)
                                            .foregroundColor(active ? .white : .secondary)
                                            .background(
                                                active ? Color.accentColor : ProTheme.innerContainerFill(colorScheme: colorScheme),
                                                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            Spacer()
                        }

                        HStack(spacing: 6) {
                            Spacer().frame(width: 90)
                            Button(L("工作日", "Weekdays")) { weekdays = [2, 3, 4, 5, 6] }
                                .proButton(size: .mini)
                            Button(L("周末", "Weekends")) { weekdays = [1, 7] }
                                .proButton(size: .mini)
                            Button(L("每天", "Every Day")) { weekdays = [1, 2, 3, 4, 5, 6, 7] }
                                .proButton(size: .mini)
                        }

                        HStack(spacing: 8) {
                            Text(L("执行时间:", "Time:")).frame(width: 90, alignment: .trailing)
                            DatePicker("", selection: $scheduleTime, displayedComponents: .hourAndMinute)
                                .labelsHidden()
                                .frame(width: 110)
                            Spacer()
                        }
                    }

                case .monthly:
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Text(L("每月日期:", "Day:")).frame(width: 90, alignment: .trailing)
                            Stepper(L("第 \(dayOfMonth) 日", "Day \(dayOfMonth)"), value: $dayOfMonth, in: 1...31)
                                .frame(width: 120)
                            Text(L("若当月不足该天数，将自动按月末日执行", "Clamps to last day in shorter months"))
                                .font(.system(size: 10.5))
                                .foregroundColor(.secondary)
                        }

                        HStack(spacing: 8) {
                            Text(L("执行时间:", "Time:")).frame(width: 90, alignment: .trailing)
                            DatePicker("", selection: $scheduleTime, displayedComponents: .hourAndMinute)
                                .labelsHidden()
                                .frame(width: 110)
                            Spacer()
                        }
                    }

                case .once:
                    HStack(spacing: 8) {
                        Text(L("指定时间:", "Run at:")).frame(width: 90, alignment: .trailing)
                        DatePicker("", selection: $onceDate, displayedComponents: [.date, .hourAndMinute])
                            .labelsHidden()
                        Text(L("执行一次后自动停用", "Auto-disables after running once"))
                            .font(.system(size: 10.5))
                            .foregroundColor(.secondary)
                        Spacer()
                    }

                case .cron:
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Text("Cron:").frame(width: 90, alignment: .trailing)
                            TextField("0 9 * * 1-5", text: $cronExpression)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12, design: .monospaced))
                            Menu(L("常用预设", "Presets")) {
                                Button(L("每 5 分钟 (*/5 * * * *)", "Every 5 min (*/5 * * * *)")) { cronExpression = "*/5 * * * *" }
                                Button(L("每小时整点 (0 * * * *)", "Hourly (0 * * * *)")) { cronExpression = "0 * * * *" }
                                Button(L("每天 09:00 (0 9 * * *)", "Daily 09:00 (0 9 * * *)")) { cronExpression = "0 9 * * *" }
                                Button(L("工作日 09:00 (0 9 * * 1-5)", "Weekdays 09:00 (0 9 * * 1-5)")) { cronExpression = "0 9 * * 1-5" }
                                Button(L("工作日 18:30 (30 18 * * 1-5)", "Weekdays 18:30 (30 18 * * 1-5)")) { cronExpression = "30 18 * * 1-5" }
                                Button(L("每周日 03:00 (0 3 * * 0)", "Sundays 03:00 (0 3 * * 0)")) { cronExpression = "0 3 * * 0" }
                            }
                            .menuStyle(.borderlessButton)
                            .fixedSize()
                        }

                        Text(L("标准 5 段格式：分(0-59) 时(0-23) 日(1-31) 月(1-12) 周(0-7)，支持 */n、a-b、列表与 @daily 等宏", "Standard 5-field format: min hour day month weekday (supports */n, a-b, lists, @daily)"))
                            .font(.system(size: 10))
                            .foregroundColor(.secondary)
                            .padding(.leading, 96)
                    }
                }
            }

            // 实时下次触发时间预览
            schedulePreviewBanner
        }
    }

    @ViewBuilder
    private func quickIntervalChip(_ label: String, value: Int, unit: IntervalUnit) -> some View {
        Button(label) {
            intervalValue = value
            intervalUnit = unit
        }
        .proButton(size: .mini)
    }

    @ViewBuilder
    private var schedulePreviewBanner: some View {
        let sched = currentSchedule
        HStack(spacing: 6) {
            if let err = sched.validationError {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundColor(.orange)
                    .font(.system(size: 11))
                Text(err)
                    .font(.system(size: 11))
                    .foregroundColor(.orange)
            } else {
                let upcoming = sched.nextRunDates(after: Date(), count: 3)
                Image(systemName: "calendar.badge.clock")
                    .foregroundColor(.accentColor)
                    .font(.system(size: 11))
                if upcoming.isEmpty {
                    Text(L("该单次计划时间已早于当前时间", "Selected one-shot time is in the past"))
                        .font(.system(size: 11))
                        .foregroundColor(.orange)
                } else {
                    Text(L("接下来触发: ", "Next runs: ") + upcoming.map { TaskTimeFormatter.formatPreview($0) }.joined(separator: "  ·  "))
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(ProTheme.innerContainerFill(colorScheme: colorScheme), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
    // MARK: - 3. 基础信息

    @ViewBuilder
    private var basicsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("基础信息", "Basics"))
                .font(.caption.bold())
                .foregroundColor(.secondary)

            HStack {
                Text(L("任务名称:", "Task Name:")).frame(width: 90, alignment: .trailing)
                TextField(L("如 每日清理缓存 / 定时打开微信", "e.g. Daily Cleanup / Open WeChat"), text: $name)
                    .textFieldStyle(.roundedBorder)
                    .onChange(of: name) { _, _ in
                        syncAutoIdIfNeeded()
                    }
            }

            HStack {
                Text(L("任务 ID:", "Task ID:")).frame(width: 90, alignment: .trailing)
                TextField(L("留空将自动生成唯一 ID", "Auto-generated if empty"), text: Binding(
                    get: { id },
                    set: {
                        id = $0
                        userEditedId = !$0.trimmingCharacters(in: .whitespaces).isEmpty
                    }
                ))
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12, design: .monospaced))
                .disabled(taskToEdit != nil)
            }

            if !appPath.isEmpty && FileManager.default.fileExists(atPath: appPath) {
                HStack(spacing: 8) {
                    Text(L("图标:", "Icon:")).frame(width: 90, alignment: .trailing)
                    Image(nsImage: NSWorkspace.shared.icon(forFile: appPath))
                        .resizable()
                        .frame(width: 22, height: 22)
                    Text(L("使用应用原生图标", "Using native app icon"))
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Spacer()
                    Button(L("清除", "Clear")) { appPath = "" }
                        .buttonStyle(.plain)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            } else {
                HStack {
                    Text(L("图标:", "Icon:")).frame(width: 90, alignment: .trailing)
                    Picker("", selection: $icon) {
                        ForEach(availableIcons, id: \.self) { ic in
                            Label(ic, systemImage: ic).tag(ic)
                        }
                    }
                    .frame(maxWidth: 200)
                }
            }

            HStack {
                Text(L("启用状态:", "Enabled:")).frame(width: 90, alignment: .trailing)
                Toggle(L("保存后立即启用定时调度", "Enable schedule immediately after saving"), isOn: $enabled)
            }
        }
    }

    // MARK: - 4. 前置条件与执行选项

    @ViewBuilder
    private var executionOptionsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("前置条件与执行策略", "Precondition & Execution Options"))
                .font(.caption.bold())
                .foregroundColor(.secondary)

            HStack(alignment: .top) {
                Text(L("前置条件:", "Precondition:")).frame(width: 90, alignment: .trailing)
                VStack(alignment: .leading, spacing: 4) {
                    Picker("", selection: $precondition) {
                        Section(L("通用", "General")) {
                            Label(PreconditionType.none.displayName, systemImage: PreconditionType.none.systemIcon).tag(PreconditionType.none)
                        }
                        Section(L("网络", "Network")) {
                            Label(PreconditionType.networkConnected.displayName, systemImage: PreconditionType.networkConnected.systemIcon).tag(PreconditionType.networkConnected)
                            Label(PreconditionType.wifiConnected.displayName, systemImage: PreconditionType.wifiConnected.systemIcon).tag(PreconditionType.wifiConnected)
                            Label(PreconditionType.wifiDisconnected.displayName, systemImage: PreconditionType.wifiDisconnected.systemIcon).tag(PreconditionType.wifiDisconnected)
                            Label(PreconditionType.networkDisconnected.displayName, systemImage: PreconditionType.networkDisconnected.systemIcon).tag(PreconditionType.networkDisconnected)
                            Label(PreconditionType.vpnActive.displayName, systemImage: PreconditionType.vpnActive.systemIcon).tag(PreconditionType.vpnActive)
                        }
                        Section(L("硬件与电源", "Hardware & Power")) {
                            Label(PreconditionType.acPower.displayName, systemImage: PreconditionType.acPower.systemIcon).tag(PreconditionType.acPower)
                            Label(PreconditionType.onBattery.displayName, systemImage: PreconditionType.onBattery.systemIcon).tag(PreconditionType.onBattery)
                            Label(PreconditionType.externalDisplay.displayName, systemImage: PreconditionType.externalDisplay.systemIcon).tag(PreconditionType.externalDisplay)
                            Label(PreconditionType.volumeMounted.displayName, systemImage: PreconditionType.volumeMounted.systemIcon).tag(PreconditionType.volumeMounted)
                            Label(PreconditionType.bluetoothOn.displayName, systemImage: PreconditionType.bluetoothOn.systemIcon).tag(PreconditionType.bluetoothOn)
                            Label(PreconditionType.bluetoothConnected.displayName, systemImage: PreconditionType.bluetoothConnected.systemIcon).tag(PreconditionType.bluetoothConnected)
                        }
                        Section(L("高级", "Advanced")) {
                            Label(PreconditionType.portAvailable.displayName, systemImage: PreconditionType.portAvailable.systemIcon).tag(PreconditionType.portAvailable)
                            Label(PreconditionType.hostReachable.displayName, systemImage: PreconditionType.hostReachable.systemIcon).tag(PreconditionType.hostReachable)
                            Label(PreconditionType.custom.displayName, systemImage: PreconditionType.custom.systemIcon).tag(PreconditionType.custom)
                        }
                    }
                    .frame(maxWidth: 280)

                    if let prompt = precondition.paramPrompt {
                        TextField(prompt, text: $preconditionParam)
                            .textFieldStyle(.roundedBorder)
                    }
                }
            }

            if taskType != .serviceControl {
                HStack(spacing: 8) {
                    Text(L("执行超时:", "Timeout:")).frame(width: 90, alignment: .trailing)
                    Stepper(L("\(timeoutSeconds) 秒", "\(timeoutSeconds)s"), value: $timeoutSeconds, in: 5...3600, step: 15)
                        .frame(width: 120)
                    Text(L("超时后自动中止整个子进程树", "Terminates process tree on timeout"))
                        .font(.system(size: 10.5))
                        .foregroundColor(.secondary)
                }
            }

            HStack {
                Spacer().frame(width: 90)
                Toggle(L("错过计划时补执行（如 Mac 休眠唤醒后补跑一次）", "Catch up if missed (run once after waking from sleep)"), isOn: $runOnMissedSchedule)
                    .font(.system(size: 11.5))
            }

            HStack {
                Spacer().frame(width: 90)
                Toggle(L("允许并发执行（上次未结束时仍按计划触发新实例）", "Allow overlapping runs if previous run is still active"), isOn: $allowOverlap)
                    .font(.system(size: 11.5))
            }
        }
    }

    // MARK: - 5. 内联测试运行

    @ViewBuilder
    private var testRunSection: some View {
        if taskType != .serviceControl && !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Button(action: testRunCommand) {
                        if isTesting {
                            ProgressView().controlSize(.small)
                            Text(L("执行中...", "Running..."))
                        } else {
                            Label(L("测试执行命令", "Test Command"), systemImage: "play.circle")
                        }
                    }
                    .proButton()
                    .controlSize(.small)
                    .disabled(isTesting)
                    Spacer()
                }

                if let output = testOutput {
                    ScrollView {
                        Text(output)
                            .font(.system(size: 11, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(6)
                    }
                    .frame(height: 80)
                    .background(Color(NSColor.textBackgroundColor))
                    .cornerRadius(6)
                }
            }
        }
    }

    // MARK: - Helpers

    private func loadExistingTaskIfNeeded() {
        guard let t = taskToEdit else {
            if targetServiceId.isEmpty {
                targetServiceId = store.services.first?.id ?? ""
            }
            return
        }
        id = t.id
        userEditedId = true
        name = t.name
        icon = t.icon
        appPath = t.appPath ?? ""
        enabled = t.enabled
        taskType = t.taskType
        command = t.command
        workingDirectory = t.workingDirectory ?? ""
        timeoutSeconds = t.timeoutSeconds
        targetServiceId = t.targetServiceId ?? store.services.first?.id ?? ""
        serviceAction = t.serviceAction ?? .restart
        precondition = t.precondition
        preconditionParam = t.preconditionParam ?? ""
        allowOverlap = t.allowOverlap
        runOnMissedSchedule = t.runOnMissedSchedule

        openAppInBackground = t.command.contains("open -g ")
        forceQuitApp = t.command.contains("killall ") || t.command.contains("pkill ")
        if !appPath.isEmpty {
            pickedAppMetadata = AppPickerHelper.metadata(forAppPath: appPath)
        }

        scheduleMode = t.schedule.mode
        let secs = max(10, t.schedule.intervalSeconds)
        if secs % 3600 == 0 {
            intervalUnit = .hours
            intervalValue = secs / 3600
        } else if secs % 60 == 0 {
            intervalUnit = .minutes
            intervalValue = secs / 60
        } else {
            intervalUnit = .seconds
            intervalValue = secs
        }
        scheduleTime = Self.defaultTime(hour: t.schedule.hour, minute: t.schedule.minute)
        weekdays = Set(t.schedule.weekdays)
        dayOfMonth = t.schedule.dayOfMonth
        onceDate = t.schedule.onceDate ?? Date().addingTimeInterval(600)
        cronExpression = t.schedule.cronExpression
    }

    private func handleTaskTypeChange(_ newType: ScheduledTaskType) {
        if taskToEdit == nil {
            icon = newType.systemIcon
            if newType != .openApp && newType != .closeApp {
                appPath = ""
                pickedAppMetadata = nil
            }
        }
        if newType == .serviceControl {
            if targetServiceId.isEmpty {
                targetServiceId = store.services.first?.id ?? ""
            }
            autoFillServiceTaskNameIfEmpty()
        } else if newType == .openApp || newType == .closeApp {
            if pickedAppMetadata == nil && !appPath.isEmpty {
                pickedAppMetadata = AppPickerHelper.metadata(forAppPath: appPath)
            }
            rebuildAppCommandIfPicked()
        }
    }

    private func pickAppForTask() {
        guard let meta = AppPickerHelper.pickApplication() else { return }
        pickedAppMetadata = meta
        appPath = meta.appPath
        let prefix = (taskType == .openApp) ? L("打开 ", "Open ") : L("关闭 ", "Close ")
        if taskToEdit == nil || name.trimmingCharacters(in: .whitespaces).isEmpty {
            name = "\(prefix)\(meta.appName)"
        }
        if taskToEdit == nil && !userEditedId {
            let slugPrefix = (taskType == .openApp) ? "open" : "close"
            id = uniqueSlug(from: "\(slugPrefix)-\(meta.executableName)")
        }
        rebuildAppCommandIfPicked()
    }

    private func rebuildAppCommandIfPicked() {
        guard let meta = pickedAppMetadata else { return }
        if taskType == .openApp {
            command = openAppInBackground ? meta.recommendedBackgroundOpenCmd : meta.recommendedStartCmd
        } else if taskType == .closeApp {
            command = forceQuitApp ? meta.recommendedForceCloseCmd : meta.recommendedGracefulCloseCmd
        }
    }

    private func autoFillServiceTaskNameIfEmpty() {
        guard taskToEdit == nil,
              let svc = store.services.first(where: { $0.id == targetServiceId }) else { return }
        let isAutoOrEmpty = name.trimmingCharacters(in: .whitespaces).isEmpty
            || store.services.contains(where: { s in
                ScheduledServiceAction.allCases.contains(where: { act in
                    name == "\(act.shortName) \(s.name)"
                })
            })
        if isAutoOrEmpty {
            name = "\(serviceAction.shortName) \(svc.name)"
            syncAutoIdIfNeeded()
        }
    }

    private func syncAutoIdIfNeeded() {
        guard taskToEdit == nil, !userEditedId else { return }
        if taskType == .serviceControl, !targetServiceId.isEmpty {
            id = uniqueSlug(from: "\(serviceAction.rawValue)-\(targetServiceId)")
        } else {
            id = uniqueSlug(from: name)
        }
    }

    private func uniqueSlug(from source: String) -> String {
        let lower = source.lowercased()
        let allowed = CharacterSet.alphanumerics
        var pieces: [String] = []
        var current = ""
        for scalar in lower.unicodeScalars {
            if allowed.contains(scalar) && scalar.isASCII {
                current.append(Character(scalar))
            } else if !current.isEmpty {
                pieces.append(current)
                current = ""
            }
        }
        if !current.isEmpty { pieces.append(current) }

        let base = pieces.isEmpty
            ? "task-\(UUID().uuidString.prefix(6).lowercased())"
            : pieces.joined(separator: "-")

        let existing = Set(store.scheduledTasks.map(\.id))
        if !existing.contains(base) { return base }
        var idx = 2
        while existing.contains("\(base)-\(idx)") {
            idx += 1
        }
        return "\(base)-\(idx)"
    }

    private func testRunCommand() {
        isTesting = true
        testOutput = nil
        let cmd = command
        let wd = workingDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            let res = await ProcessRunner.runCancellable(
                command: cmd,
                workingDirectory: wd.isEmpty ? nil : wd,
                timeout: 15
            )
            isTesting = false
            testOutput = L("退出码: \(res.exitCode)\n\(res.output)", "Exit code: \(res.exitCode)\n\(res.output)")
        }
    }

    private func saveAction() {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawId = id.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalId = taskToEdit?.id ?? (rawId.isEmpty ? uniqueSlug(from: trimmedName) : rawId)
        let trimmedWd = workingDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedPreParam = preconditionParam.trimmingCharacters(in: .whitespacesAndNewlines)

        let task = ScheduledTask(
            id: finalId,
            name: trimmedName,
            icon: icon,
            appPath: appPath.isEmpty ? nil : appPath,
            enabled: enabled,
            taskType: taskType,
            command: taskType == .serviceControl ? "" : command.trimmingCharacters(in: .whitespacesAndNewlines),
            workingDirectory: (taskType == .script && !trimmedWd.isEmpty) ? trimmedWd : nil,
            timeoutSeconds: max(5, timeoutSeconds),
            targetServiceId: taskType == .serviceControl ? targetServiceId : nil,
            serviceAction: taskType == .serviceControl ? serviceAction : nil,
            schedule: currentSchedule,
            precondition: precondition,
            preconditionParam: trimmedPreParam.isEmpty ? nil : trimmedPreParam,
            allowOverlap: allowOverlap,
            runOnMissedSchedule: runOnMissedSchedule
        )
        onSave(task)
        dismiss()
    }
}
