import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct SoftwareUpdateView: View {
    private enum Phase: Equatable {
        case checking, current, available(SoftwareUpdate), downloading(SoftwareUpdate, URL?), saved(URL), failed(String)
    }

    @ViewState private var phase: Phase = .checking
    @Environment(\.dismiss) private var dismiss
    private let currentVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    private var isFailed: Bool { if case .failed = phase { return true }; return false }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(ModernTheme.primary)
                    .frame(width: 40, height: 40)
                    .background(ModernTheme.primarySoft, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("DevDock 软件更新").font(.system(size: 17, weight: .semibold))
                    if let currentVersion {
                        Text("当前版本 v\(currentVersion)")
                            .font(.system(size: 12.5))
                            .foregroundStyle(ModernTheme.textSecondary)
                    }
                }
                Spacer(minLength: 0)
            }
            Group {
                switch phase {
                case .checking:
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text("正在检查更新…").font(.system(size: 13.5)).foregroundStyle(ModernTheme.textSecondary)
                    }
                case .current:
                    Label("你使用的已是最新版本。", systemImage: "checkmark.circle.fill")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(ModernTheme.success)
                case .available(let update):
                    VStack(alignment: .leading, spacing: 6) {
                        Text("发现新版本 \(update.tag)").font(.system(size: 14, weight: .semibold))
                        Text("下载完成后，退出应用并替换旧版即可完成升级。")
                            .font(.system(size: 12.5)).foregroundStyle(ModernTheme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                case .downloading(let update, _):
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text("正在下载并校验 \(update.tag)…").font(.system(size: 13.5)).foregroundStyle(ModernTheme.textSecondary)
                    }
                case .saved:
                    Text("下载完成。准备好停止托管服务时，退出 DevDock，解压并替换旧版应用。")
                        .font(.system(size: 13)).foregroundStyle(ModernTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                case .failed(let message):
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 13)).foregroundStyle(ModernTheme.danger)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isFailed ? ModernTheme.dangerBg : ModernTheme.surfaceSubtle,
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            HStack(spacing: 8) {
                switch phase {
                case .available(let update):
                    Button("另存为…") { chooseDestination(for: update) }
                        .buttonStyle(ModernButtonStyle(variant: .secondary, size: .small))
                    Spacer()
                    Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
                        .buttonStyle(ModernButtonStyle(variant: .ghost, size: .small))
                    Button("下载新版") { phase = .downloading(update, nil) }.keyboardShortcut(.defaultAction)
                        .buttonStyle(ModernButtonStyle(variant: .primary, size: .small))
                case .saved(let url):
                    Spacer()
                    Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
                        .buttonStyle(ModernButtonStyle(variant: .secondary, size: .small))
                    Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                        .buttonStyle(ModernButtonStyle(variant: .primary, size: .small))
                case .failed:
                    Spacer()
                    Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
                        .buttonStyle(ModernButtonStyle(variant: .secondary, size: .small))
                    Button("重试") { phase = .checking }
                        .buttonStyle(ModernButtonStyle(variant: .primary, size: .small))
                default:
                    Spacer()
                    Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
                        .buttonStyle(ModernButtonStyle(variant: .secondary, size: .small))
                }
            }
        }
        .padding(22)
        .frame(width: 376)
        .foregroundStyle(ModernTheme.textPrimary)
        .background(ModernTheme.surface)
        .tint(ModernTheme.primary)
        .task(id: phase) {
            do {
                switch phase {
                case .checking:
                    guard let currentVersion else { throw AppError.message("请从 DevDock.app 检查更新。") }
                    let update = try await SoftwareUpdate.latest(current: currentVersion)
                    try Task.checkCancellation()
                    phase = update.map(Phase.available) ?? .current
                case .downloading(let update, let url):
                    let destination = try url ?? update.cachedArchive(in: FileManager.default.url(
                        for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
                    try await update.download(to: destination)
                    try Task.checkCancellation()
                    phase = .saved(destination)
                default: break
                }
            } catch {
                if !Task.isCancelled { phase = .failed(error.localizedDescription) }
            }
        }
    }

    private func chooseDestination(for update: SoftwareUpdate) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.zip]
        panel.canCreateDirectories = true
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        panel.nameFieldStringValue = update.filename
        panel.begin { response in
            if response == .OK, let url = panel.url { phase = .downloading(update, url) }
            else if response != .cancel { phase = .failed("无法打开保存窗口。请点“重试”，然后选择“下载新版”。") }
        }
    }
}
