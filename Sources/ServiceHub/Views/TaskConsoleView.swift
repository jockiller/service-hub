import SwiftUI

@MainActor
struct TaskConsoleView: View {
    let task: ScheduledTask
    var header: AnyView? = nil

    @ObservedObject var scheduler = TaskScheduler.shared
    @ObservedObject var localization = Localization.shared
    @Environment(\.colorScheme) private var colorScheme

    @State private var selectedRunId: UUID? = nil
    @State private var filterText: String = ""

    private var runs: [TaskRunRecord] {
        scheduler.historyByTask[task.id] ?? []
    }

    private var activeRun: TaskRunRecord? {
        if let id = selectedRunId, let match = runs.first(where: { $0.id == id }) {
            return match
        }
        return runs.first
    }

    var body: some View {
        VStack(spacing: 0) {
            // 工具栏（与 LogView 保持完全一致的高度与风格）
            HStack(spacing: 10) {
                if let header {
                    header
                    Rectangle()
                        .fill(Color.secondary.opacity(0.3))
                        .frame(width: 1, height: 14)
                }

                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundColor(.secondary)
                        .font(.system(size: 11))
                    TextField(L("过滤输出关键词...", "Filter output..."), text: $filterText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))

                    if !filterText.isEmpty {
                        Button(action: { filterText = "" }) {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundColor(.secondary)
                                .font(.system(size: 11))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Color.primary.opacity(0.05), in: Capsule(style: .continuous))
                .frame(maxWidth: 240)

                Spacer()

                if !runs.isEmpty {
                    Text(L("最近 \(runs.count) 次执行", "Last \(runs.count) runs"))
                        .font(.caption2.weight(.medium))
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2.5)
                        .background(Color.secondary.opacity(0.12), in: Capsule(style: .continuous))
                }

                if let run = activeRun, !run.output.isEmpty {
                    Button(action: {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(run.output, forType: .string)
                    }) {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help(L("复制本次输出内容", "Copy output"))
                }

                Button(action: {
                    scheduler.clearHistory(for: task.id)
                    selectedRunId = nil
                }) {
                    Image(systemName: "trash")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
                .help(L("清空当前任务的执行记录（不删除日志文件）", "Clear run history (log file kept)"))
                .disabled(runs.isEmpty)

                let logURL = scheduler.logFileURL(for: task.id)
                if FileManager.default.fileExists(atPath: logURL.path) {
                    Button(action: {
                        NSWorkspace.shared.activateFileViewerSelecting([logURL])
                    }) {
                        Label(L("在访达中显示", "Reveal in Finder"), systemImage: "folder")
                            .font(.system(size: 11))
                    }
                    .liquidGlassButton()
                    .controlSize(.small)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .proBar()

            Divider()

            if runs.isEmpty {
                VStack(spacing: 8) {
                    Text(L("该定时任务尚未执行过", "This task has not run yet"))
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                    Button(action: { scheduler.runNow(task) }) {
                        Label(L("立即执行一次", "Run Now"), systemImage: "play.fill")
                    }
                    .proButton(tint: .accentColor, isProminent: true, size: .small)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.primary.opacity(0.02))
            } else {
                HStack(spacing: 0) {
                    // 左侧：历史执行列表
                    ScrollView {
                        LazyVStack(spacing: 3) {
                            ForEach(runs) { run in
                                let isSelected = activeRun?.id == run.id
                                Button(action: { selectedRunId = run.id }) {
                                    HStack(spacing: 7) {
                                        if run.status == .running {
                                            ProgressView().controlSize(.mini).frame(width: 10, height: 10)
                                        } else {
                                            StatusDotView(color: run.status.color, size: 6.5)
                                        }

                                        VStack(alignment: .leading, spacing: 2) {
                                            HStack(spacing: 4) {
                                                Text(run.status.displayName)
                                                    .font(.system(size: 11, weight: .semibold))
                                                    .foregroundColor(run.status.color)
                                                Text("· \(run.trigger.displayName)")
                                                    .font(.system(size: 9.5))
                                                    .foregroundColor(.secondary)
                                                    .lineLimit(1)
                                            }
                                            HStack(spacing: 5) {
                                                Text(TaskTimeFormatter.formatTimestamp(run.startedAt))
                                                    .font(.system(size: 9.5, design: .monospaced))
                                                    .foregroundColor(.secondary)
                                                Text(run.formattedDuration)
                                                    .font(.system(size: 9.5, design: .monospaced))
                                                    .foregroundColor(.secondary)
                                            }
                                        }

                                        Spacer(minLength: 2)

                                        if let code = run.exitCode {
                                            Text("\(code)")
                                                .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                                .foregroundColor(code == 0 ? .secondary : .red)
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 1)
                                                .background(
                                                    (code == 0 ? Color.secondary : Color.red).opacity(0.12),
                                                    in: RoundedRectangle(cornerRadius: 4)
                                                )
                                        }
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 6)
                                    .background(
                                        isSelected
                                            ? Color.accentColor.opacity(colorScheme == .dark ? 0.22 : 0.14)
                                            : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    )
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(6)
                    }
                    .frame(width: 240)
                    .background(Color.primary.opacity(0.015))

                    Divider()

                    // 右侧：选中执行的详细输出
                    if let run = activeRun {
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 2) {
                                let lines = filteredOutputLines(for: run)
                                if run.status == .running && lines.isEmpty {
                                    HStack(spacing: 6) {
                                        ProgressView().controlSize(.small)
                                        Text(L("任务正在执行中，完成后将显示完整输出...", "Task is running; output will appear upon completion..."))
                                            .font(.system(size: 11))
                                            .foregroundColor(.secondary)
                                    }
                                    .padding(.top, 8)
                                } else if lines.isEmpty {
                                    Text(filterText.isEmpty
                                         ? L("(本次执行无标准输出)", "(No output produced)")
                                         : L("未找到匹配「\(filterText)」的输出行", "No lines matching \"\(filterText)\""))
                                        .font(.system(size: 11))
                                        .foregroundColor(.secondary)
                                        .padding(.top, 8)
                                } else {
                                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                                        Text(line)
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundColor(colorForLine(line))
                                            .textSelection(.enabled)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                }
                            }
                            .padding(10)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color.primary.opacity(0.02))
                    }
                }
            }
        }
        .onChange(of: task.id) { _, _ in
            selectedRunId = nil
        }
    }

    private func filteredOutputLines(for run: TaskRunRecord) -> [String] {
        let raw = run.output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return [] }
        let all = raw.components(separatedBy: .newlines)
        let q = filterText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return all }
        return all.filter { $0.localizedCaseInsensitiveContains(q) }
    }

    private func colorForLine(_ line: String) -> Color {
        let lower = line.lowercased()
        if lower.contains("error") || lower.contains("fail") || lower.contains("[!]") {
            return .red
        } else if lower.contains("warn") {
            return .orange
        }
        return .primary
    }
}
