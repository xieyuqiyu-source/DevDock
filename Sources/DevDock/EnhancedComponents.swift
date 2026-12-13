import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct EnhancedLogViewer: View {
    @ObservedObject var store: ProjectStore
    let project: Project
    let onClose: () -> Void
    @ViewState private var selectedSource = ""
    @ViewState private var searchText = ""
    @ViewState private var filterLevel: LogLevel = .all
    @ViewState private var bookmarksOnly = false
    @AppStorage("followLogs") private var autoScroll = true
    @ViewState private var bookmarks: Set<String> = []
    @ViewState private var page = LogPage()
    @ViewState private var copied = false
    @Environment(\.dockLayout) private var layout

    var body: some View {
        let sources = store.logSources(project)
        let source = sources.first(where: { $0.id == selectedSource }) ?? sources.first ?? .events
        let events = store.events[project.id] ?? []
        let current = source == .events ? LogPage.events(events) : page
        let lines = current.lines.filter {
            (!bookmarksOnly || bookmarks.contains($0.id)) &&
            (filterLevel == .all || filterLevel == $0.level) &&
            (searchText.isEmpty || $0.text.localizedCaseInsensitiveContains(searchText))
        }
        VStack(spacing: 6) {
            let stack = layout.available < 780 ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 12))
            stack {
                HStack(spacing: 6) {
                    NativeMenuButton(items: [MenuAction(title: "自动选择") { selectedSource = "" }] + sources.map { item in
                        MenuAction(title: item.name) { selectedSource = item.id }
                    }, style: ModernButtonStyle(variant: .secondary, size: .xs), accessibilityTitle: "日志来源 · " + source.name) {
                        HStack(spacing: 5) {
                            Image(systemName: "terminal")
                            Text(source.name).lineLimit(1).truncationMode(.middle)
                            Image(systemName: "chevron.down")
                        }
                    }.frame(maxWidth: 240, alignment: .leading).help(source.url?.path ?? source.name)
                    Spacer(minLength: 0)
                    IconActionButton(icon: "arrow.down.to.line", isActive: autoScroll, size: 32,
                                     helpText: autoScroll ? "暂停自动跟随" : "跟随最新日志") { autoScroll.toggle() }
                    NativeMenuButton(items: [
                        MenuAction(title: "复制当前筛选结果", isEnabled: !lines.isEmpty) { copy(lines) },
                        MenuAction(title: source == .events ? "导出运行记录…" : "导出完整日志…") { export(source, entries: current.lines) },
                        .separator,
                        MenuAction(title: bookmarksOnly ? "显示全部行" : "仅查看书签", isEnabled: !bookmarks.isEmpty) { bookmarksOnly.toggle() },
                        MenuAction(title: "清空书签", isEnabled: !bookmarks.isEmpty) { bookmarks.removeAll(); bookmarksOnly = false }
                    ], accessibilityTitle: "复制、导出与书签") {
                        Image(systemName: copied ? "checkmark" : "ellipsis").frame(width: 32, height: 32).contentShape(Rectangle())
                    }
                    IconActionButton(icon: "xmark", size: 32, helpText: "收起日志 ⌘L", action: onClose)
                }
                HStack(spacing: 8) {
                    ModernSearchBar(text: $searchText, placeholder: "搜索日志", compact: true)
                    NativeMenuButton(items: LogLevel.allCases.map { level in
                        MenuAction(title: level.rawValue + " · " + String(level == .all ? current.lines.count : current.lines.filter { $0.level == level }.count)) { filterLevel = level }
                    }, style: ModernButtonStyle(variant: .secondary, size: .xs), accessibilityTitle: "按日志级别筛选") {
                        Label(filterLevel.rawValue, systemImage: "line.3.horizontal.decrease")
                    }.fixedSize()
                }.frame(maxWidth: layout.available >= 780 ? 330 : .infinity)
            }
            if source == .events && store.isExternal(project) {
                Text("外部终端的历史输出无法回读。可切换到服务日志或重定向文件。")
                    .font(.system(size: 12)).foregroundStyle(ModernTheme.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            }
            terminal(lines: lines, current: current, source: source)
            HStack(spacing: 10) {
                Text(autoScroll ? "跟随中" : "已暂停滚动")
                Text("\(lines.count) / \(current.lines.count) 行")
                if !bookmarks.isEmpty {
                    Button { bookmarksOnly.toggle() } label: {
                        Label("\(bookmarks.count)", systemImage: bookmarksOnly ? "bookmark.fill" : "bookmark")
                    }.buttonStyle(PressStyle()).accessibilityLabel("仅查看书签")
                }
                Spacer()
                if current.truncated { Text("已截取末尾").help("最多 512 KB 或 5,000 行") }
                else if source == .events { Text("本次会话") }
            }.font(.system(size: 12)).monospacedDigit().foregroundStyle(ModernTheme.textSecondary)
        }
        .padding(.horizontal, layout.phone ? 12 : 18).padding(.bottom, 12)
        .task(id: source.id) {
            page = LogPage()
            bookmarks.removeAll()
            bookmarksOnly = false
            guard let url = source.url else { return }
            while !Task.isCancelled {
                let stamp = page.signature
                let next = await Task.detached(priority: .utility) { LogPage.read(url, previous: stamp) }.value
                guard !Task.isCancelled else { return }
                if let next {
                    page = next
                    if !bookmarks.isEmpty {
                        bookmarks.formIntersection(next.lines.map(\.id))
                        if bookmarks.isEmpty { bookmarksOnly = false }
                    }
                }
                try? await Task.sleep(nanoseconds: UInt64(AppConfiguration.logTailInterval * 1_000_000_000))
            }
        }
        .onChange(of: sources.map(\.id)) { ids in if !ids.contains(selectedSource) { selectedSource = "" } }
    }

    @ViewBuilder private func terminal(lines: [LogEntry], current: LogPage, source: LogSource) -> some View {
        if lines.isEmpty {
            VStack(spacing: 4) {
                Text(current.issue ?? (current.lines.isEmpty ? (source == .events ? "暂无运行记录" : "暂无输出") : "没有匹配的日志"))
                    .font(.system(size: 13)).foregroundStyle(ModernTheme.textSecondary)
                if !current.lines.isEmpty {
                    Button("重置筛选") { searchText = ""; filterLevel = .all; bookmarksOnly = false }
                        .buttonStyle(ModernButtonStyle(variant: .secondary, size: .xs))
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(lines) { line in
                            LogLineView(line: line, marked: bookmarks.contains(line.id)) {
                                if bookmarks.contains(line.id) { bookmarks.remove(line.id) }
                                else { bookmarks.insert(line.id) }
                                if bookmarks.isEmpty { bookmarksOnly = false }
                            }.id(line.id)
                        }
                    }.padding(.vertical, 8)
                }
                .background(ModernTheme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .onAppear { if autoScroll, let id = lines.last?.id { proxy.scrollTo(id, anchor: .bottom) } }
                .onChange(of: lines.last?.id) { id in if autoScroll, let id { proxy.scrollTo(id, anchor: .bottom) } }
                .onChange(of: autoScroll) { follow in if follow, let id = lines.last?.id { proxy.scrollTo(id, anchor: .bottom) } }
            }
        }
    }

    private func copy(_ lines: [LogEntry]) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lines.map(\.text).joined(separator: "\n"), forType: .string)
        copied = true
        Task { try? await Task.sleep(nanoseconds: 1_200_000_000); copied = false }
    }

    private func export(_ source: LogSource, entries: [LogEntry]) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = project.name + "-log.txt"
        panel.allowedContentTypes = [.plainText]
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        Task {
            do {
                try await Task.detached(priority: .utility) {
                    if let url = source.url {
                        guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                            throw AppError.message("所选日志不是普通文件")
                        }
                        try Data(contentsOf: url, options: .mappedIfSafe).write(to: destination, options: .atomic)
                    } else {
                        try entries.map(\.text).joined(separator: "\n").write(to: destination, atomically: true, encoding: .utf8)
                    }
                }.value
            } catch { store.error = "导出失败 · \(error.localizedDescription)" }
        }
    }
}

private struct LogLineView: View {
    let line: LogEntry
    let marked: Bool
    let toggle: () -> Void

    private var color: Color {
        switch line.level {
        case .error: return ModernTheme.danger
        case .warning: return ModernTheme.warning
        case .debug: return ModernTheme.textSecondary
        default: return ModernTheme.textPrimary
        }
    }
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Button(action: toggle) {
                HStack(spacing: 4) {
                    Image(systemName: marked ? "bookmark.fill" : "bookmark").font(.system(size: 11))
                    Text(String(line.number)).font(.system(size: 11, design: .monospaced))
                }
                .foregroundStyle(marked ? ModernTheme.warning : ModernTheme.textSecondary).frame(minWidth: 32, minHeight: 25)
            }.buttonStyle(PressStyle()).accessibilityLabel(marked ? "移除书签" : "添加书签")
            Text(verbatim: line.text.isEmpty ? " " : line.text)
                .font(.system(size: 13, design: .monospaced)).foregroundStyle(color)
                .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 10).padding(.vertical, 2)
        .background(marked ? ModernTheme.warningBg : line.level == .error ? ModernTheme.dangerBg : .clear)
    }
}
