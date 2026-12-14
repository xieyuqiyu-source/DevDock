import SwiftUI
import AppKit

struct ModernProjectEditor: View {
    let project: Project
    let size: CGSize
    let onSave: (Project) throws -> Void

    @Environment(\.dismiss) private var dismiss
    @ViewState private var editedProject: Project
    @ViewState private var errorMessage: String?

    init(project: Project, size: CGSize, onSave: @escaping (Project) throws -> Void) {
        self.project = project
        self.size = size
        self.onSave = onSave
        self._editedProject = ViewState(initialValue: project)
    }

    var body: some View {
        VStack(spacing: 0) {
            // 弹窗顶栏
            HStack(spacing: 12) {
                if size.width > 560 { ProjectIconView(name: editedProject.name.isEmpty ? "DevDock" : editedProject.name, size: 34) }

                Text(size.width < 500 ? "启动配置" : "编辑项目启动配置")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(ModernTheme.textPrimary)

                Spacer()

                Button("取消") {
                    dismiss()
                }
                .buttonStyle(ModernButtonStyle(variant: .secondary, size: .small))
                .keyboardShortcut(.cancelAction)

                Button("保存") {
                    do {
                        try onSave(editedProject)
                        dismiss()
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                }
                .buttonStyle(ModernButtonStyle(variant: .primary, size: .small))
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .background(ModernTheme.surface)

            Rectangle()
                .fill(ModernTheme.border.opacity(0.45))
                .frame(height: 0.5)

            // 错误提示横幅
            if let error = errorMessage {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.octagon.fill")
                        .foregroundStyle(ModernTheme.danger)
                    Text(error)
                        .font(.system(size: 12.5))
                        .foregroundStyle(ModernTheme.danger)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button {
                        errorMessage = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(ModernTheme.danger)
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(PressStyle(isCircle: true))
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .background(ModernTheme.dangerBg)

                Rectangle()
                    .fill(ModernTheme.border.opacity(0.45))
                    .frame(height: 0.5)
            }

            // 滚动表单主体
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    // 基本信息卡片
                    VStack(alignment: .leading, spacing: 10) {
                        Text("基本信息")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(ModernTheme.textSecondary)
                            .padding(.leading, 4)

                        VStack(spacing: 12) {
                            EditorFieldRow(label: "项目名称") {
                                DockTextField(placeholder: "例如：football 后端与管理台", text: $editedProject.name)
                            }

                            EditorFieldRow(label: "项目目录") {
                                HStack(spacing: 8) {
                                    DockTextField(placeholder: "/Users/you/Documents/project", text: $editedProject.path, monospaced: true)
                                    Button("选择…") {
                                        chooseProjectDirectory()
                                    }
                                    .buttonStyle(ModernButtonStyle(variant: .secondary, size: .xs))
                                }
                            }

                            EditorFieldRow(label: "备注说明") {
                                DockTextField(placeholder: "可选备注（显示在详情头部）", text: $editedProject.note)
                            }
                        }
                        .padding(16)
                        .background(ModernTheme.surface, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                    }

                    // 启动项卡片列表
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("启动单元（\(editedProject.units.count)）")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(ModernTheme.textSecondary)
                            Spacer()
                            Text("启用多个启动单元时将按顺序依次启动")
                                .font(.system(size: 11.5))
                                .foregroundStyle(ModernTheme.textTertiary)
                        }
                        .padding(.horizontal, 4)

                        ForEach($editedProject.units) { $unit in
                            LaunchUnitEditorCard(
                                unit: $unit,
                                canRemove: editedProject.units.count > 1,
                                onRemove: {
                                    editedProject.units.removeAll { $0.id == unit.id }
                                }
                            )
                        }

                        Button {
                            editedProject.units.append(LaunchUnit(name: "新启动项", command: ""))
                        } label: {
                            Label("添加启动单元", systemImage: "plus")
                        }
                        .buttonStyle(ModernButtonStyle(variant: .secondary, size: .small, fullWidth: true))
                    }
                }
                .padding(size.width < 480 ? 12 : 20)
                .hideScrollBars()
            }
            .scrollIndicators(.hidden)
        }
        .frame(width: min(size.width - 12, 720), height: min(size.height - 56, 670))
        .foregroundStyle(ModernTheme.textPrimary)
        .background(ModernTheme.background)
        .tint(ModernTheme.primary)
    }

    private func chooseProjectDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.title = "选择项目根目录"
        if FileManager.default.fileExists(atPath: editedProject.path) {
            panel.directoryURL = URL(fileURLWithPath: editedProject.path)
        }
        if panel.runModal() == .OK, let url = panel.url {
            editedProject.path = url.path
        }
    }
}

private struct EditorFieldRow<Content: View>: View {
    let label: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(ModernTheme.textSecondary)

            content
        }
    }
}

private struct LaunchUnitEditorCard: View {
    @Binding var unit: LaunchUnit
    let canRemove: Bool
    let onRemove: () -> Void

    @ViewState private var showAdvanced = false
    @ViewState private var showEndpoints = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text(unit.name.isEmpty ? "未命名启动项" : unit.name)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(ModernTheme.textPrimary)
                    .lineLimit(1)

                Spacer(minLength: 8)

                Toggle(isOn: $unit.enabled) {
                    Text(unit.enabled ? "已启用" : "已停用")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(ModernTheme.textSecondary)
                }
                .toggleStyle(DockSwitch(compact: true))

                if canRemove {
                    Button(role: .destructive, action: onRemove) {
                        Label("移除", systemImage: "trash")
                    }
                    .buttonStyle(ModernButtonStyle(variant: .danger, size: .xs))
                }
            }

            Rectangle().fill(ModernTheme.border.opacity(0.4)).frame(height: 0.5)

            EditorFieldRow(label: "单元名称") {
                DockTextField(placeholder: "例如：API 服务", text: $unit.name)
            }

            EditorFieldRow(label: "启动命令") {
                DockTextField(placeholder: "例如 pnpm dev 或 cargo run", text: $unit.command, monospaced: true)
            }

            collapsibleHeader("工作目录与后台守护选项", expanded: $showAdvanced)
            if showAdvanced {
                VStack(alignment: .leading, spacing: 10) {
                    EditorFieldRow(label: "工作目录") {
                        DockTextField(placeholder: "相对项目根目录，默认为 .", text: $unit.directory, monospaced: true)
                    }
                    EditorFieldRow(label: "日志文件") {
                        DockTextField(placeholder: "可选：已有业务日志文件路径", text: $unit.logFile, monospaced: true)
                    }
                    Toggle("后台守护模式", isOn: $unit.detached)
                        .toggleStyle(DockSwitch(compact: true))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(ModernTheme.textPrimary)
                        .padding(.top, 2)

                    if unit.detached {
                        EditorFieldRow(label: "停止命令") {
                            DockTextField(placeholder: "例如：./go-start stop admin", text: $unit.stopCommand, monospaced: true)
                        }
                        EditorFieldRow(label: "PID 文件") {
                            DockTextField(placeholder: "例如：.run/admin.pid", text: $unit.pidFile, monospaced: true)
                        }
                        EditorFieldRow(label: "可执行文件") {
                            DockTextField(placeholder: "后台二进制相对或绝对路径", text: $unit.executable, monospaced: true)
                        }
                    }
                }
                .padding(.top, 2)
            }

            collapsibleHeader("服务地址与 HTTP 就绪检查（\(unit.endpoints.count)）", expanded: $showEndpoints)
            if showEndpoints {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach($unit.endpoints) { $endpoint in
                        VStack(spacing: 8) {
                            HStack(spacing: 8) {
                                DockTextField(placeholder: "服务名称", text: $endpoint.name, fill: ModernTheme.surface)

                                roleDropdown(selection: $endpoint.role)

                                Button {
                                    unit.endpoints.removeAll { $0.id == endpoint.id }
                                } label: {
                                    Image(systemName: "minus.circle.fill")
                                        .font(.system(size: 16))
                                        .foregroundStyle(ModernTheme.danger)
                                        .frame(width: 28, height: 28)
                                }
                                .buttonStyle(PressStyle(isCircle: true))
                                .help("移除此服务检查")
                            }

                            VStack(spacing: 8) {
                                DockTextField(placeholder: "打开地址 (http://localhost:3000)", text: $endpoint.url, monospaced: true, fill: ModernTheme.surface)
                                DockTextField(placeholder: "就绪检查 (http://localhost:3000/health)", text: $endpoint.healthURL, monospaced: true, fill: ModernTheme.surface)
                            }
                        }
                        .padding(12)
                        .background(ModernTheme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }

                    Button {
                        let nextPort = 3000 + unit.endpoints.count
                        unit.endpoints.append(
                            Endpoint(
                                name: "服务 \(unit.endpoints.count + 1)",
                                url: "http://127.0.0.1:\(nextPort)",
                                healthURL: "http://127.0.0.1:\(nextPort)"
                            )
                        )
                    } label: {
                        Label("添加服务地址与就绪检查", systemImage: "plus.circle")
                            .font(.system(size: 12.5, weight: .medium))
                    }
                    .buttonStyle(ModernButtonStyle(variant: .ghost, size: .xs))
                }
                .padding(.top, 2)
            }
        }
        .onAppear {
            showAdvanced = unit.detached || unit.directory != "." || !unit.logFile.isEmpty
            showEndpoints = !unit.endpoints.isEmpty
        }
        .padding(16)
        .background(ModernTheme.surface, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private func collapsibleHeader(_ title: String, expanded: Binding<Bool>) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.18)) { expanded.wrappedValue.toggle() }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .rotationEffect(.degrees(expanded.wrappedValue ? 90 : 0))
                Text(title).font(.system(size: 12.5, weight: .semibold))
                Spacer(minLength: 0)
            }
            .foregroundStyle(ModernTheme.textSecondary)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(cornerRadius: 8))
    }

    private func roleDropdown(selection: Binding<ServiceRole?>) -> some View {
        let items: [MenuAction] = [
            MenuAction(title: "自动识别", isSelected: selection.wrappedValue == nil) { selection.wrappedValue = nil }
        ] + ServiceRole.allCases.map { role in
            MenuAction(title: role.label, isSelected: selection.wrappedValue == role) { selection.wrappedValue = role }
        }
        return NativeMenuButton(items: items, alignment: .trailing, matchWidth: true, accessibilityTitle: "服务类型") {
            HStack(spacing: 6) {
                Text(selection.wrappedValue?.label ?? "自动识别")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(ModernTheme.textPrimary)
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(ModernTheme.textSecondary)
            }
            .padding(.horizontal, 10)
            .frame(minWidth: 96, idealHeight: 34, maxHeight: 34)
            .background(ModernTheme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(ModernTheme.border.opacity(0.45), lineWidth: 0.75)
            }
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }
}
