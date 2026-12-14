import AppKit
import SwiftUI
import Combine
import Sparkle

@MainActor
final class WindowSelection: ObservableObject {
    @Published var id: UUID?
    @Published var logProject: UUID?
    @Published var page: WorkspacePage = .dashboard
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, SPUUpdaterDelegate {
    private var updates: SPUStandardUpdaterController?
    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    private var window: NSWindow?
    private let selection = WindowSelection()
    private var store: ProjectStore!
    private var subscription: AnyCancellable?
    private var quitting = false
    private var quitReady = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        let smoke = CommandLine.arguments.contains("--smoke-ui")
        let isolated = ProcessInfo.processInfo.environment["DEVDOCK_SUPPORT_DIR"].map { URL(fileURLWithPath: $0) }
            ?? (smoke ? FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) : nil)
        store = ProjectStore(support: isolated, seed: !smoke, monitor: !smoke)
        if smoke {
            store.projects = [Project(name: "Studio Web", path: isolated?.path ?? NSTemporaryDirectory(), units: [LaunchUnit(name: "日志检查", command: "printf '%s\\n' '[INFO] 隔离验证进程已启动' '[INFO] 日志支持中文、搜索和复制' '[ERROR] 这是一条验证高亮的示例日志，并非业务错误'; /bin/sleep 60")])]
            store.projects += [
                Project(name: "Football API", path: "/tmp/Workspace/football", units: [LaunchUnit(name: "API · Web · Admin", command: "./dev.sh")]),
                Project(name: "医院助手", path: "/tmp/Workspace/hospital", units: [LaunchUnit(name: "管理 API", command: "./go-start start-bg admin")])
            ]
        }
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "terminal", accessibilityDescription: "DevDock 项目启动器")
            button.target = self
            button.action = #selector(togglePopover)
            button.toolTip = "DevDock · 项目启动器"
        }
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(rootView: MenuPanel(store: store, openProject: { [weak self] id, logs in self?.showWindow(id, logs: logs) }, checkUpdates: { [weak self] in self?.checkForUpdates() }, quit: { NSApp.terminate(nil) }))
        subscription = store.$revision.sink { [weak self] _ in
            guard let self else { return }
            self.statusItem.button?.title = self.store.activeCount > 0 ? " \(self.store.activeCount)" : ""
        }
        if !smoke, Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil {
            updates = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self, userDriverDelegate: nil)
        }
        installMenu()
        showWindow(nil)
        if smoke {
            Task {
                store.launch(store.projects[0])
                for _ in 0..<150 {
                    if store.busy.isEmpty { break }
                    try? await Task.sleep(nanoseconds: 100_000_000)
                }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                await captureSmoke()
                precondition(NSApp.activationPolicy() == .regular)
                let managed = store.hasManagedServices
                let close = NSApp.mainMenu?.items.compactMap(\.submenu).flatMap(\.items).first { $0.keyEquivalent == "w" }
                precondition(close?.action == #selector(NSWindow.performClose(_:)))
                window?.makeKeyAndOrderFront(nil)
                precondition(NSApp.sendAction(#selector(NSWindow.performClose(_:)), to: window, from: close))
                precondition(window?.isVisible == false)
                precondition(store.hasManagedServices == managed)
                _ = applicationShouldHandleReopen(NSApp, hasVisibleWindows: false)
                precondition(window?.isVisible == true)
                print("PASS regular app activation, window close, service retention and reopen")
                fflush(stdout)
                let appMenu = NSApp.mainMenu!.items[0].submenu!
                let updateItem = appMenu.indexOfItem(withTarget: self, andAction: #selector(checkForUpdates))
                precondition(updateItem >= 0)
                precondition(updates == nil)
                print("PASS update menu registered, smoke mode does not check for updates")
                if let smokeServer, smokeServer.isRunning { smokeServer.terminate() }
                await store.shutdown()
                precondition(!store.hasManagedServices)
                quitReady = true
                NSApp.terminate(nil)
            }
        }
    }

    @objc private func togglePopover() {
        guard let button = statusItem.button else { return }
        if popover.isShown { popover.performClose(nil) }
        else { popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY); NSApp.activate(ignoringOtherApps: true) }
    }

    func showWindow(_ id: UUID?, logs: Bool = false) {
        popover.performClose(nil)
        if let id {
            selection.id = id
            selection.logProject = logs ? id : nil
        }
        let created = window == nil
        if created {
            let automatic = updates.map { controller in
                Binding(get: { controller.updater.automaticallyChecksForUpdates },
                        set: { controller.updater.automaticallyChecksForUpdates = $0 })
            }
            let root = WindowRoot(store: store, selection: selection, automaticChecks: automatic,
                                  checkUpdates: { [weak self] in self?.checkForUpdates() })
            let controller = NSHostingController(rootView: root)
            let window = NSWindow(contentViewController: controller)
            window.title = "DevDock · 项目与日志"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.setContentSize(NSSize(width: 1240, height: 800))
            window.minSize = NSSize(width: 340, height: 470)
            window.isReleasedWhenClosed = false
            window.center()
            if !CommandLine.arguments.contains("--smoke-ui") { window.setFrameAutosaveName("DevDockMain") }
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        if window?.isMiniaturized == true { window?.deminiaturize(nil) }
        window?.makeKeyAndOrderFront(nil)
        if created { window?.makeFirstResponder(nil) }
    }

    private func installMenu() {
        let main = NSMenu()
        let item = NSMenuItem()
        let app = NSMenu()
        app.addItem(withTitle: "项目与日志…", action: #selector(showMain), keyEquivalent: "0").target = self
        app.addItem(withTitle: "检查更新…", action: #selector(checkForUpdates), keyEquivalent: "").target = self
        app.addItem(.separator())
        app.addItem(withTitle: "退出 DevDock", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.submenu = app
        main.addItem(item)
        let file = NSMenuItem()
        let fileMenu = NSMenu(title: "文件")
        fileMenu.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        file.submenu = fileMenu
        main.addItem(file)
        let edit = NSMenuItem()
        let menu = NSMenu(title: "编辑")
        menu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        menu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        menu.addItem(withTitle: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        menu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        menu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.submenu = menu
        main.addItem(edit)
        NSApp.mainMenu = main
    }

    @objc private func showMain() { showWindow(nil) }

    @objc private func checkForUpdates() {
        popover.performClose(nil)
        guard let updates else {
            showWindow(nil)
            store.error = "请从打包的 DevDock.app 检查更新。"
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        if updates.updater.canCheckForUpdates { updates.checkForUpdates(nil) }
    }

    func updaterShouldRelaunchApplication(_ updater: SPUUpdater) -> Bool {
        guard store.canRestartForUpdate else {
            showWindow(nil)
            store.error = "更新已暂停。请先停止托管服务并等待当前操作完成，再检查更新。"
            return false
        }
        return !quitting
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow(nil)
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard store != nil else { return .terminateNow }
        if quitReady { return .terminateNow }
        if quitting { return .terminateCancel }
        quitting = true
        Task {
            await store.shutdown()
            if store.hasManagedServices {
                store.resumeAfterCancelledQuit()
                store.error = "部分服务尚未停止，请处理后再次退出。"
                quitting = false
                showWindow(nil)
            } else {
                quitReady = true
                NSApp.terminate(nil)
            }
        }
        // Cancel this request while async cleanup runs. terminateLater's nested event loop can
        // starve MainActor tasks when quitting from a dispatch callback.
        return .terminateCancel
    }

    // The preview server runs only inside the isolated UI check. Match our
    // subprocess by PID and start time before exposing it to the smoke window.
    private var smokeServer: Process?
    private func previewServer() async -> ExternalService? {
        let folder = store.support.appendingPathComponent("示例预览 · Studio Preview")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let server = Process()
        server.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        server.arguments = ["-m", "http.server", "0", "--bind", "127.0.0.1"]
        server.currentDirectoryURL = folder
        server.standardInput = FileHandle.nullDevice
        server.standardOutput = FileHandle.nullDevice
        server.standardError = FileHandle.nullDevice
        do { try server.run() } catch { return nil }
        smokeServer = server
        for _ in 0..<20 where server.isRunning {
            try? await Task.sleep(nanoseconds: 100_000_000)
            if let snapshot = await System.processSnapshot(), let identity = ProcessIdentity(server.processIdentifier, parent: getpid()) {
                let results = RuntimeInventory(snapshot, projects: [], managed: [])
                if let sample = results.services.first(where: { $0.id == identity && $0.launcher == identity }) {
                    return sample
                }
            }
        }
        if server.isRunning { server.terminate() }
        return nil
    }

    private func captureSmoke() async {
        guard let directory = ProcessInfo.processInfo.environment["DEVDOCK_SCREENSHOT_DIR"], let view = window?.contentView else { return }
        store.preparePreview()
        store.projects[0].path = "/tmp/Workspace/studio-web"
        // Presentation-only fixtures; smoke mode never opens these URLs.
        let links = [Endpoint(name: "Vite 页面（布局示例）", url: "http://localhost:15175", healthURL: "http://localhost:15175"),
                     Endpoint(name: "Go API（布局示例）", url: "http://localhost:15176", healthURL: "http://localhost:15176")]
        store.discoveredEndpoints[store.projects[0].units[0].id] = links
        for link in links { store.endpointStates[link.id] = .listening }
        store.endpointActivity[links[0].id] = EndpointActivity(pids: [31001], inferredRole: .frontend)
        store.endpointActivity[links[1].id] = EndpointActivity(pids: [31002], inferredRole: .backend)
        func write(_ view: NSView, _ name: String) {
            view.layoutSubtreeIfNeeded()
            guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            if let data = bitmap.representation(using: .png, properties: [:]) { try? data.write(to: URL(fileURLWithPath: directory).appendingPathComponent(name)) }
        }
        for dark in [false, true] {
            window?.setContentSize(NSSize(width: 1340, height: 840))
            let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window?.appearance = appearance
            selection.id = nil
            try? await Task.sleep(nanoseconds: 250_000_000)
            write(view, dark ? "dashboard-dark.png" : "dashboard.png")
            if !dark, let window {
                let shortcut = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                    characters: "f", charactersIgnoringModifiers: "f", isARepeat: false, keyCode: 3)!
                let handled = window.performKeyEquivalent(with: shortcut)
                try? await Task.sleep(nanoseconds: 250_000_000)
                precondition(handled && window.firstResponder is NSTextView, "⌘F did not focus the project search field")
                write(view, "keyboard.png")
                let tab = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                    characters: "\t", charactersIgnoringModifiers: "\t", isARepeat: false, keyCode: 48)!
                window.sendEvent(tab)
                try? await Task.sleep(nanoseconds: 180_000_000)
                precondition(window.firstResponder != nil && !(window.firstResponder is NSTextView))
                print("PASS search shortcut, field focus and Tab traversal")
                write(view, "keyboard-tab.png")
                window.makeFirstResponder(nil)
            }
            selection.id = store.projects[0].id
            try? await Task.sleep(nanoseconds: 250_000_000)
            write(view, dark ? "window-dark.png" : "window.png")
            selection.id = nil
            window?.setContentSize(NSSize(width: 390, height: 812))
            try? await Task.sleep(nanoseconds: 300_000_000)
            write(view, dark ? "mobile-dark.png" : "mobile.png")
            selection.id = store.projects[0].id
            selection.logProject = selection.id
            try? await Task.sleep(nanoseconds: 400_000_000)
            write(view, dark ? "mobile-logs-dark.png" : "mobile-logs.png")
            selection.logProject = nil
            selection.id = nil
            selection.page = .settings
            try? await Task.sleep(nanoseconds: 250_000_000)
            write(view, dark ? "settings-dark.png" : "settings.png")
            selection.page = .dashboard
            let panel = NSHostingView(rootView: MenuPanel(store: store, openProject: { _, _ in }, checkUpdates: {}, quit: {}).environment(\.colorScheme, dark ? .dark : .light))
            panel.frame = NSRect(x: 0, y: 0, width: AppConfiguration.menuPanelWidth, height: 400)
            let host = NSWindow(contentRect: panel.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            host.appearance = appearance
            host.contentView = panel
            panel.setFrameSize(panel.fittingSize)
            try? await Task.sleep(nanoseconds: 150_000_000)
            write(panel, dark ? "menu-dark.png" : "menu.png")
            var sampleProject = store.projects[0]
            sampleProject.units[0].endpoints = links
            let editor = NSHostingView(rootView: ModernProjectEditor(project: sampleProject, size: CGSize(width: 900, height: 740)) { _ in }.environment(\.colorScheme, dark ? .dark : .light))
            editor.frame = NSRect(x: 0, y: 0, width: 720, height: 670)
            let editorHost = NSWindow(contentRect: editor.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            editorHost.appearance = appearance
            editorHost.contentView = editor
            try? await Task.sleep(nanoseconds: 150_000_000)
            write(editor, dark ? "editor-dark.png" : "editor.png")
        }
        window?.appearance = NSAppearance(named: .aqua)
        window?.setContentSize(NSSize(width: 810, height: 700))
        try? await Task.sleep(nanoseconds: 300_000_000)
        write(view, "rail.png")
        selection.id = store.projects[0].id
        window?.setContentSize(NSSize(width: 900, height: 600))
        try? await Task.sleep(nanoseconds: 200_000_000)
        write(view, "window-compact.png")
        selection.logProject = store.projects[0].id
        try? await Task.sleep(nanoseconds: 300_000_000)
        write(view, "window-logs.png")
        selection.logProject = nil
        selection.id = nil
        selection.page = .external
        window?.setContentSize(NSSize(width: 340, height: 650))
        if let service = await previewServer() {
            store.preparePreview(servers: [service])
            try? await Task.sleep(nanoseconds: 250_000_000)
            write(view, "external.png")
            store.requestStop(service)
            for _ in 0..<30 where window?.attachedSheet == nil { try? await Task.sleep(nanoseconds: 50_000_000) }
            if let sheet = window?.attachedSheet?.contentView {
                try? await Task.sleep(nanoseconds: 250_000_000)
                write(sheet, "confirm.png")
            }
            store.confirmation = nil
            for _ in 0..<30 where window?.attachedSheet != nil { try? await Task.sleep(nanoseconds: 50_000_000) }
            await store.stopServices([service])
            precondition(!service.id.isAlive)
            store.preparePreview()
            print("PASS external service sheet and verified stop")
        }
        selection.page = .dashboard
        window?.setContentSize(NSSize(width: 900, height: 600))
    }
}

struct WindowRoot: View {
    @ObservedObject var store: ProjectStore
    @ObservedObject var selection: WindowSelection
    let automaticChecks: Binding<Bool>?
    let checkUpdates: () -> Void
    @AppStorage("theme") private var theme: ThemeMode = .system
    var body: some View {
        ModernMainView(store: store, selected: $selection.id, logProject: $selection.logProject,
                       page: $selection.page, automaticChecks: automaticChecks, checkUpdates: checkUpdates)
            .onAppear { NSApp.appearance = theme.appearance }
            .onChange(of: theme) { NSApp.appearance = $0.appearance }
    }
}

@main
struct DevDockApp {
    @MainActor static func main() {
        runHelperIfRequested()
        if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--inspect" {
            let projects = Discovery.scan(URL(fileURLWithPath: CommandLine.arguments[2]))
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            if let data = try? encoder.encode(projects) { print(String(decoding: data, as: UTF8.self)) }
            return
        }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
