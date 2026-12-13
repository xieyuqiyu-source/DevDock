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

                VStack(alignment: .leading, spacing: 2) {
                    Text(size.width < 500 ? "启动配置" : "编辑项目启动配置")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(ModernTheme.textPrimary)

                }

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
            .padding(.vertical, 16)
            .background(ModernTheme.surface)

            Rectangle()
                .fill(ModernTheme.border)
                .frame(height: 1)

            // 错误提示横幅
            if let error = errorMessage {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.octagon.fill")
                        .foregroundStyle(ModernTheme.danger)
                    Text(error)
                        .font(.system(size: 12))
                        .foregroundStyle(ModernTheme.textPrimary)
                    Spacer()
                    Button {
                        errorMessage = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(ModernTheme.textTertiary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .background(ModernTheme.dangerBg)

                Rectangle()
                    .fill(ModernTheme.border)
                    .frame(height: 1)
            }

            // 滚动表单主体
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    // 基本信息卡片
                    VStack(alignment: .leading, spacing: 12) {
                        Text("基本信息")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(ModernTheme.textSecondary)

                        VStack(spacing: 10) {
                            EditorFieldRow(label: "项目名称") {
                                TextField("例如：football 后端与管理台", text: $editedProject.name)
                                    .textFieldStyle(.roundedBorder)
                            }

                            EditorFieldRow(label: "项目目录") {
                                HStack(spacing: 8) {
                                    TextField("/Users/you/Documents/project", text: $editedProject.path)
                                        .textFieldStyle(.roundedBorder)
                                        .font(.system(size: 12, design: .monospaced))
                                    Button("选择…") {
                                        chooseProjectDirectory()
                                    }
                                    .buttonStyle(ModernButtonStyle(variant: .secondary, size: .xs))
                                }
                            }

                            EditorFieldRow(label: "备注说明") {
                                TextField("可选备注（显示在详情头部）", text: $editedProject.note)
                                    .textFieldStyle(.roundedBorder)
                            }
                        }
                        .padding(14)
                        .background(ModernTheme.surface, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
                    }

                    // 启动项卡片列表
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("启动单元（\(editedProject.units.count)）")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(ModernTheme.textSecondary)
                            Spacer()
                            Text("启用多个启动单元时将按顺序依次启动")
                                .font(.system(size: 11))
                                .foregroundStyle(ModernTheme.textTertiary)
                        }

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
                .padding(size.width < 480 ? 10 : 20)
            }
        }
        .frame(width: min(size.width - 12, 720), height: min(size.height - 56, 670))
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
            HStack {
                Toggle(isOn: $unit.enabled) {
                    Text(unit.name.isEmpty ? "未命名启动项" : unit.name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(ModernTheme.textPrimary)
                }
                .toggleStyle(DockSwitch())
                .controlSize(.small)

                Spacer()

                if canRemove {
                    Button(role: .destructive, action: onRemove) {
                        Label("移除", systemImage: "trash")
                            .font(.system(size: 13))
                            .foregroundStyle(ModernTheme.danger)
                    }
                    .buttonStyle(.plain)
                }
            }

            Divider().overlay(ModernTheme.border)

            EditorFieldRow(label: "单元名称") {
                TextField("例如：API 服务", text: $unit.name)
                    .textFieldStyle(.roundedBorder)
            }

            EditorFieldRow(label: "启动命令") {
                TextField("例如 pnpm dev 或 cargo run", text: $unit.command)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12, design: .monospaced))
            }

            DisclosureGroup(isExpanded: $showAdvanced) {
                VStack(alignment: .leading, spacing: 10) {
                    EditorFieldRow(label: "工作目录") {
                        TextField("相对项目根目录，默认为 .", text: $unit.directory)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                    }
                    EditorFieldRow(label: "日志文件") {
                        TextField("可选：已有业务日志文件路径", text: $unit.logFile)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                    }
                    Toggle("后台守护模式", isOn: $unit.detached).toggleStyle(DockSwitch())
                        .font(.system(size: 12))
                        .padding(.top, 2)

                    if unit.detached {
                        EditorFieldRow(label: "停止命令") {
                            TextField("例如：./go-start stop admin", text: $unit.stopCommand)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12, design: .monospaced))
                        }
                        EditorFieldRow(label: "PID 文件") {
                            TextField("例如：.run/admin.pid", text: $unit.pidFile)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12, design: .monospaced))
                        }
                        EditorFieldRow(label: "可执行文件") {
                            TextField("后台二进制相对或绝对路径", text: $unit.executable)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12, design: .monospaced))
                        }
                    }
                }
                .padding(.top, 8)
            } label: {
                Text("工作目录与后台守护选项")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(ModernTheme.textSecondary)
            }

            DisclosureGroup(isExpanded: $showEndpoints) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach($unit.endpoints) { $endpoint in
                        VStack(spacing: 8) {
                            HStack(spacing: 8) {
                                TextField("服务名称", text: $endpoint.name)
                                    .textFieldStyle(.roundedBorder)

                                Picker("类型", selection: $endpoint.role) {
                                    Text("自动识别").tag(nil as ServiceRole?)
                                    ForEach(ServiceRole.allCases, id: \.self) { role in
                                        Text(role.label).tag(Optional(role))
                                    }
                                }
                                .labelsHidden().frame(maxWidth: 100)

                                Button {
                                    unit.endpoints.removeAll { $0.id == endpoint.id }
                                } label: {
                                    Image(systemName: "minus.circle.fill")
                                        .foregroundStyle(ModernTheme.danger)
                                }
                                .buttonStyle(.plain)
                                .help("移除此服务检查")
                            }

                            VStack(spacing: 8) {
                                TextField("打开地址 (http://localhost:3000)", text: $endpoint.url)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 13, design: .monospaced))
                                TextField("就绪检查 (http://localhost:3000/health)", text: $endpoint.healthURL)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 13, design: .monospaced))
                            }
                        }
                        .padding(10)
                        .background(ModernTheme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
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
                            .font(.system(size: 12, weight: .medium))
                    }
                    .buttonStyle(ModernButtonStyle(variant: .ghost, size: .xs))
                }
                .padding(.top, 8)
            } label: {
                Text("服务地址与 HTTP 就绪检查（\(unit.endpoints.count)）")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(ModernTheme.textSecondary)
            }
        }
        .onAppear {
            showAdvanced = unit.detached || unit.directory != "." || !unit.logFile.isEmpty
            showEndpoints = !unit.endpoints.isEmpty
        }
        .padding(14)
        .background(ModernTheme.surface, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
    }
}
