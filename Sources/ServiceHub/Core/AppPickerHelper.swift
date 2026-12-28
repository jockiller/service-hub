import Foundation
import AppKit
import UniformTypeIdentifiers

public struct AppMetadata {
    public let appName: String
    public let appPath: String
    public let executableName: String
    public let bundleIdentifier: String?
    public let recommendedStartCmd: String
    public let recommendedBackgroundOpenCmd: String
    public let recommendedStopCmd: String
    public let recommendedGracefulCloseCmd: String
    public let recommendedForceCloseCmd: String
    public let recommendedStatusCmd: String
}

public final class AppPickerHelper {
    private static func shellDoubleQuoteEscape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "$", with: "\\$")
            .replacingOccurrences(of: "`", with: "\\`")
    }

    private static func appleScriptEscape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "'", with: "'\\''")
    }

    /// 弹出选择 macOS 应用程序 (.app)
    @MainActor
    public static func pickApplication() -> AppMetadata? {
        let openPanel = NSOpenPanel()
        openPanel.title = L("选择 macOS 应用程序", "Choose a macOS Application")
        openPanel.prompt = L("选取应用", "Choose")
        openPanel.directoryURL = URL(fileURLWithPath: "/Applications")
        openPanel.allowedContentTypes = [.application, .applicationBundle]
        openPanel.allowsMultipleSelection = false
        openPanel.canChooseDirectories = false
        openPanel.canChooseFiles = true

        guard openPanel.runModal() == .OK, let url = openPanel.url else {
            return nil
        }
        return metadata(forAppURL: url)
    }

    /// 根据已知 `.app` 路径解析应用元数据与推荐启停命令
    public static func metadata(forAppPath path: String) -> AppMetadata? {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, FileManager.default.fileExists(atPath: trimmed) else {
            return nil
        }
        return metadata(forAppURL: URL(fileURLWithPath: trimmed))
    }

    public static func metadata(forAppURL url: URL) -> AppMetadata {
        let bundle = Bundle(url: url)
        let displayName = (bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")

        let execName = bundle?.executableURL?.lastPathComponent
            ?? url.deletingPathExtension().lastPathComponent
        let bundleId = bundle?.bundleIdentifier

        let appPath = url.path
        let escapedPath = shellDoubleQuoteEscape(appPath)
        let escapedExec = shellDoubleQuoteEscape(execName)

        let startCmd = "open -a \"\(escapedPath)\""
        let bgOpenCmd = "open -g -a \"\(escapedPath)\""
        let forceCloseCmd = "killall \"\(escapedExec)\" 2>/dev/null || pkill -f \"\(escapedExec)\""
        let gracefulCloseCmd: String
        if let bid = bundleId, !bid.isEmpty {
            let escapedBid = appleScriptEscape(bid)
            gracefulCloseCmd = "osascript -e 'tell application id \"\(escapedBid)\" to quit'"
        } else {
            let escapedApplePath = appleScriptEscape(appPath)
            gracefulCloseCmd = "osascript -e 'tell application \"\(escapedApplePath)\" to quit'"
        }
        let statusCmd = "pgrep -x \"\(escapedExec)\" >/dev/null 2>&1 || pgrep -f \"\(escapedExec)\" >/dev/null 2>&1"

        return AppMetadata(
            appName: displayName,
            appPath: appPath,
            executableName: execName,
            bundleIdentifier: bundleId,
            recommendedStartCmd: startCmd,
            recommendedBackgroundOpenCmd: bgOpenCmd,
            recommendedStopCmd: forceCloseCmd,
            recommendedGracefulCloseCmd: gracefulCloseCmd,
            recommendedForceCloseCmd: forceCloseCmd,
            recommendedStatusCmd: statusCmd
        )
    }

    /// 弹出选择任意文件（脚本、二进制、日志文件等）
    @MainActor
    public static func pickFile(title: String? = nil) -> String? {
        let openPanel = NSOpenPanel()
        openPanel.title = title
        openPanel.prompt = L("选取", "Choose")
        openPanel.allowsMultipleSelection = false
        openPanel.canChooseDirectories = false
        openPanel.canChooseFiles = true

        guard openPanel.runModal() == .OK, let url = openPanel.url else {
            return nil
        }
        return url.path
    }

    /// 弹出选择目录（用于定时任务工作目录）
    @MainActor
    public static func pickDirectory(title: String? = nil) -> String? {
        let openPanel = NSOpenPanel()
        openPanel.title = title
        openPanel.prompt = L("选取目录", "Choose Folder")
        openPanel.allowsMultipleSelection = false
        openPanel.canChooseDirectories = true
        openPanel.canChooseFiles = false

        guard openPanel.runModal() == .OK, let url = openPanel.url else {
            return nil
        }
        return url.path
    }
}
