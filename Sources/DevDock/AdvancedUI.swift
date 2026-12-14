import SwiftUI
import AppKit

enum ThemeMode: String, CaseIterable {
    case system = "系统", light = "浅色", dark = "深色", black = "纯黑"
    var appearance: NSAppearance? {
        self == .system ? nil : NSAppearance(named: self == .light ? .aqua : .darkAqua)
    }
}

enum Seed: String, CaseIterable {
    case automatic = "默认", blue = "蓝色", orange = "暖橙", system = "系统色"
}

// FlClash roles. Keep text emphasis separate from the brighter chart and icon fill.
enum ModernTheme {
    static let primary = adaptive(0x005DBD, 0xFF9A49, orange: 0x934600, blue: 0xA1CCFF, role: .ink)
    static let accent = adaptive(0x007AFF, 0xFF9A49, orange: 0xD46600, blue: 0x83BBFF, role: .icon)
    static let primarySoft = adaptive(0xE3EBFA, 0x3E3126, orange: 0xFFE6D1, blue: 0x263A50, role: .soft)
    static let fill = adaptive(0x0065D2, 0xFF9A49, orange: 0xA44C00, blue: 0xA1CCFF, role: .ink)
    static let onFill = adaptive(0xFFFFFF, 0x321600, blue: 0x002E54, role: .onInk)

    static let success = adaptive(0x004E11, 0x94F990)
    static let successBg = adaptive(0x94F990, 0x005313)
    static let warning = adaptive(0x80510B, 0xFFDFA3)
    static let warningBg = adaptive(0xFFDFAB, 0x644000)
    static let danger = adaptive(0x9C2929, 0xFFB4AB)
    static let dangerBg = adaptive(0xFFDAD6, 0x7D2421)
    static let sidebar = adaptive(0xE4E2E4, 0x211D1A, orange: 0xEAE1D9, blue: 0x191D25)
    static let selected = adaptive(0xD4D2D5, 0x322D2A, orange: 0xDAD1CA, blue: 0x2D3543)
    static let background = adaptive(0xEFEDF0, 0x171310, orange: 0xF4EEE9, blue: 0x10141A, black: 0)
    static let surface = adaptive(0xFCF8F9, 0x292522, orange: 0xFFFAF6, blue: 0x202630)
    static let surfaceSubtle = adaptive(0xEFEDF0, 0x37322F, orange: 0xF4EEE9, blue: 0x2C3340)
    static let surfaceHover = adaptive(0xE4E2E4, 0x443F3C, orange: 0xEAE1D9, blue: 0x384150)
    static let border = adaptive(0xD5D2D6, 0x4C423B, orange: 0xDED0C4, blue: 0x465261)
    static let textPrimary = adaptive(0x181C23, 0xFFF4EF, orange: 0x291B10, blue: 0xEEF4FF)
    static let textSecondary = adaptive(0x404657, 0xDFC4B5, orange: 0x5C4435, blue: 0xC2D1E4)
    static let textTertiary = adaptive(0x626978, 0xC6B0A3, orange: 0x706256, blue: 0xACBDD3)

    enum AccentRole { case ink, onInk, icon, soft, neutral }

    // Derive readable accent pairs from the current macOS accent, including very
    // light seeds such as yellow. Semantic status colors remain independent.
    private static func systemColor(base: NSColor, dark: Bool, role: AccentRole) -> NSColor {
        guard let accent = NSColor.controlAccentColor.usingColorSpace(.sRGB) else { return base }
        let ink: NSColor = dark ? .white : .black
        let paper: NSColor = dark ? .black : .white
        switch role {
        case .neutral: return base.blended(withFraction: 0.045, of: accent) ?? base
        case .onInk: return paper
        case .soft: return paper.blended(withFraction: dark ? 0.21 : 0.10, of: accent) ?? base
        case .icon, .ink:
            func linear(_ n: CGFloat) -> CGFloat { n < 0.04045 ? n / 12.92 : pow((n + 0.055) / 1.055, 2.4) }
            for step in 0...20 {
                guard let c = accent.blended(withFraction: CGFloat(step) / 20, of: ink)?.usingColorSpace(.sRGB) else { continue }
                let luminance = 0.2126 * linear(c.redComponent) + 0.7152 * linear(c.greenComponent) + 0.0722 * linear(c.blueComponent)
                if dark ? luminance >= (role == .ink ? 0.58 : 0.39) : luminance <= (role == .ink ? 0.11 : 0.25) { return c }
            }
            return ink
        }
    }

    static func adaptive(_ light: UInt32, _ dark: UInt32, orange: UInt32? = nil,
                         blue: UInt32? = nil, black: UInt32? = nil, role: AccentRole = .neutral) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let defaults = UserDefaults.standard
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let seed = defaults.string(forKey: "seed")
            let rgb: UInt32
            if isDark, let black, defaults.string(forKey: "theme") == ThemeMode.black.rawValue { rgb = black }
            else if isDark { rgb = seed == Seed.blue.rawValue ? blue ?? dark : dark }
            else { rgb = seed == Seed.orange.rawValue ? orange ?? light : light }
            let base = NSColor(srgbRed: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
            if seed == Seed.system.rawValue, rgb != 0, orange != nil || blue != nil {
                return systemColor(base: base, dark: isDark, role: role)
            }
            return base
        })
    }

    static func abbreviatedPath(_ path: String) -> String {
        (path as NSString).abbreviatingWithTildeInPath
    }
}

struct DockLayout: Equatable {
    let size: CGSize
    var collapsed = false
    var phone: Bool { size.width <= 600 }
    var expanded: Bool { size.width > 840 && !collapsed }
    var rail: CGFloat { phone ? 0 : expanded ? AppConfiguration.sidebarWidth : 68 }
    var margin: CGFloat { phone ? 16 : size.width > 1200 ? 28 : 20 }
    var available: CGFloat { size.width - rail - 2 * margin }
    var columns: Int { available < 640 ? 1 : available < 860 ? 2 : 4 }
    var compact: Bool { columns == 4 && (available < 1040 || size.height < 824) }
    var gap: CGFloat { phone ? 8 : compact || columns < 4 ? 12 : 16 }
    var maxWidth: CGFloat { columns == 1 ? 560 : 1450 }
    var cardRadius: CGFloat { phone ? 34 : 32 }
    var insetRadius: CGFloat { phone ? 22 : 20 }
    var h: CGFloat { phone || compact ? 20 : 22 }
    var v: CGFloat { phone ? 18 : compact ? 16 : 20 }
    var heading: Font { .system(size: phone ? 15 : 13, weight: .semibold) }
    var numberSize: CGFloat { phone ? 28 : compact ? 34 : 40 }
}
private struct LayoutKey: EnvironmentKey {
    static let defaultValue = DockLayout(size: CGSize(width: 1220, height: 840))
}
extension EnvironmentValues {
    var dockLayout: DockLayout {
        get { self[LayoutKey.self] }
        set { self[LayoutKey.self] = newValue }
    }
}

struct DockCard<Content: View>: View {
    var padded = true
    @ViewBuilder let content: () -> Content
    @Environment(\.dockLayout) private var layout
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: layout.cardRadius, style: .continuous)
        content()
            .padding(.horizontal, padded ? layout.h : 0)
            .padding(.vertical, padded ? layout.v : 0)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(ModernTheme.surface)
            .clipShape(shape)
            .background(shape.fill(ModernTheme.surface)
                .shadow(color: .black.opacity(scheme == .dark ? 0.5 : 0.05), radius: 1, y: 1)
                .shadow(color: .black.opacity(scheme == .dark ? 0.38 : 0.077), radius: scheme == .dark ? 12 : 10, y: 6))
    }
}
// MARK: - 状态语义映射
struct StatusVisual {
    let text: String
    let color: Color
    let background: Color
    let icon: String
    let isRunning: Bool
    let isBusy: Bool

    static func forProject(_ status: String) -> StatusVisual {
        switch status {
        case "已就绪":
            return StatusVisual(text: status, color: ModernTheme.success, background: ModernTheme.successBg, icon: "checkmark.circle.fill", isRunning: true, isBusy: false)
        case "运行中", "外部运行", "外部监听":
            return StatusVisual(text: status, color: ModernTheme.success, background: ModernTheme.successBg, icon: "bolt.horizontal.circle.fill", isRunning: true, isBusy: false)
        case "部分服务未就绪", "端口被占用":
            return StatusVisual(text: status, color: ModernTheme.warning, background: ModernTheme.warningBg, icon: "exclamationmark.circle.fill", isRunning: status == "部分服务未就绪", isBusy: false)
        case "启动失败", "需要关注":
            return StatusVisual(text: status, color: ModernTheme.danger, background: ModernTheme.dangerBg, icon: "exclamationmark.triangle.fill", isRunning: status == "需要关注", isBusy: false)
        case "已停止", "未添加":
            return StatusVisual(text: status, color: ModernTheme.textSecondary, background: ModernTheme.surfaceHover, icon: "circle", isRunning: false, isBusy: false)
        default:
            return StatusVisual(text: status, color: ModernTheme.primary, background: ModernTheme.primarySoft, icon: "arrow.triangle.2.circlepath", isRunning: false, isBusy: true)
        }
    }

    static func forEndpoint(_ state: EndpointState) -> StatusVisual {
        switch state {
        case .ready:
            return StatusVisual(text: "已就绪", color: ModernTheme.success, background: ModernTheme.successBg, icon: "checkmark.circle.fill", isRunning: true, isBusy: false)
        case .listening:
            return StatusVisual(text: "监听中", color: ModernTheme.primary, background: ModernTheme.primarySoft, icon: "dot.radiowaves.left.and.right", isRunning: true, isBusy: false)
        case .unready:
            return StatusVisual(text: "未就绪", color: ModernTheme.warning, background: ModernTheme.warningBg, icon: "clock.fill", isRunning: true, isBusy: false)
        case .occupied(let pid):
            return StatusVisual(text: "占用 (PID \(String(pid)))", color: ModernTheme.danger, background: ModernTheme.dangerBg, icon: "xmark.octagon.fill", isRunning: false, isBusy: false)
        case .stopped:
            return StatusVisual(text: "未监听", color: ModernTheme.textSecondary, background: ModernTheme.surfaceHover, icon: "minus.circle", isRunning: false, isBusy: false)
        }
    }
}

struct PressStyle: ButtonStyle {
    var cornerRadius: CGFloat = 14
    var isCircle = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.isEnabled) private var enabled
    @Environment(\.isFocused) private var focused
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(enabled ? (configuration.isPressed ? 0.76 : 1) : 0.48)
            .scaleEffect(configuration.isPressed && !reduced ? 0.97 : 1)
            .overlay {
                if focused {
                    if isCircle { Circle().strokeBorder(ModernTheme.primary, lineWidth: 2) }
                    else { RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).strokeBorder(ModernTheme.primary, lineWidth: 2) }
                }
            }
            .animation(reduced ? nil : .easeOut(duration: 0.09), value: configuration.isPressed)
    }
}

struct ModernButtonStyle: ButtonStyle {
    var variant: Variant = .primary
    var size: Size = .medium
    var fullWidth = false
    enum Variant { case primary, secondary, ghost, danger }
    enum Size { case xs, small, medium, large }

    func foregroundColor(isPressed: Bool) -> Color {
        let base: Color
        switch variant {
        case .primary: base = ModernTheme.onFill
        case .danger: base = ModernTheme.danger
        case .secondary: base = ModernTheme.primary
        case .ghost: base = ModernTheme.textSecondary
        }
        return isPressed ? base.opacity(0.8) : base
    }

    func makeBody(configuration: Configuration) -> some View {
        ButtonContent(style: self, configuration: configuration)
    }

    private struct ButtonContent: View {
        let style: ModernButtonStyle
        let configuration: Configuration
        @Environment(\.isFocused) private var focused
        @Environment(\.accessibilityReduceMotion) private var reduced
        @Environment(\.isEnabled) private var enabled
        @ViewState private var hovered = false

        private var fill: Color {
            switch style.variant {
            case .primary: return ModernTheme.fill
            case .secondary: return ModernTheme.primarySoft
            case .danger: return ModernTheme.dangerBg
            case .ghost: return hovered && enabled ? ModernTheme.surfaceHover : .clear
            }
        }

        private var hoverOverlay: Color {
            guard hovered && enabled && !configuration.isPressed else { return .clear }
            switch style.variant {
            case .primary: return Color.white.opacity(0.1)
            case .secondary: return ModernTheme.primary.opacity(0.08)
            case .danger: return ModernTheme.danger.opacity(0.08)
            case .ghost: return .clear
            }
        }

        var body: some View {
            configuration.label
                .font(.system(size: style.size == .xs ? 12 : style.size == .small ? 13 : 15, weight: .semibold))
                .lineLimit(1)
                .foregroundStyle(style.foregroundColor(isPressed: configuration.isPressed))
                .padding(.horizontal, style.size == .xs ? 10 : 15)
                .frame(maxWidth: style.fullWidth ? .infinity : nil)
                .frame(height: style.size == .xs ? 32 : style.size == .small ? 36 : 44)
                .background(fill, in: Capsule())
                .overlay(hoverOverlay, in: Capsule())
                .overlay { if focused { Capsule().strokeBorder(ModernTheme.primary, lineWidth: 2) } }
                .contentShape(Capsule())
                .opacity(enabled ? 1 : 0.5)
                .scaleEffect(configuration.isPressed && !reduced ? 0.97 : 1)
                .animation(reduced ? nil : .easeOut(duration: 0.09), value: configuration.isPressed)
                .onHover { hovered = $0 }
        }
    }
}

struct IconActionButton: View {
    let icon: String
    var title: String? = nil
    var isActive = false
    var size: CGFloat = 44
    var helpText: String = ""
    let action: () -> Void
    @ViewState private var hovered = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: size >= 40 ? 18 : 15, weight: .medium))
                if let title { Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1) }
            }
            .padding(.horizontal, title == nil ? 0 : 12)
            .frame(minWidth: max(size, 32), minHeight: max(size, 32))
            .foregroundStyle(isActive ? ModernTheme.primary : ModernTheme.textSecondary)
            .background(isActive ? ModernTheme.primarySoft : hovered ? ModernTheme.surfaceHover : .clear, in: Capsule())
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(cornerRadius: max(size, 32) / 2))
        .help(helpText)
        .accessibilityLabel(helpText.isEmpty ? title ?? icon : helpText)
        .onHover { hovered = $0 }
    }
}

struct StatusBadge: View {
    let visual: StatusVisual
    var compact = false
    var body: some View {
        HStack(spacing: 5) {
            if visual.isBusy { ProgressView().controlSize(.mini) }
            else { Image(systemName: visual.icon).font(.system(size: 12)) }
            Text(visual.text).font(.system(size: compact ? 11 : 12, weight: .semibold)).lineLimit(1)
        }
        .foregroundStyle(visual.color)
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(visual.background, in: Capsule()).help(visual.text)
    }
}

struct ProjectIconView: View {
    let name: String
    var size: CGFloat = 40

    private var symbol: String {
        let value = name.lowercased()
        if value.contains("football") || value.contains("球") { return "soccerball" }
        if value.contains("hospital") || value.contains("医") { return "cross.case.fill" }
        if value.contains("game") || value.contains("游戏") { return "gamecontroller.fill" }
        if value.contains("web") || value.contains("admin") { return "globe" }
        if value.contains("api") || value.contains("server") { return "server.rack" }
        if value.contains("助手") || value.contains("bot") { return "cpu" }
        return "terminal"
    }
    var body: some View {
        Image(systemName: symbol).font(.system(size: size * 0.48, weight: .medium))
            .frame(width: size, height: size)
            .foregroundStyle(ModernTheme.primary)
            .background(ModernTheme.primarySoft, in: RoundedRectangle(cornerRadius: size * 0.38, style: .continuous))
            .accessibilityHidden(true)
    }
}

struct DockSwitch: ToggleStyle {
    var compact = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    func makeBody(configuration: Configuration) -> some View {
        let width: CGFloat = compact ? 42 : 52
        let height: CGFloat = compact ? 24 : 32
        let thumb: CGFloat = compact ? 18 : 24
        let inset: CGFloat = compact ? 3 : 4
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: compact ? 8 : 10) {
                configuration.label
                if !compact { Spacer(minLength: 8) }
                Capsule().fill(configuration.isOn ? ModernTheme.fill : ModernTheme.surfaceHover)
                    .frame(width: width, height: height)
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                        Circle().fill(configuration.isOn ? ModernTheme.onFill : ModernTheme.textSecondary)
                            .frame(width: thumb, height: thumb).padding(inset)
                    }
                    .animation(reduced ? nil : .easeInOut(duration: 0.3), value: configuration.isOn)
            }
            .frame(minHeight: compact ? 30 : 44).contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(cornerRadius: 12)).accessibilityValue(configuration.isOn ? "已开启" : "已关闭")
    }
}

struct SegmentGroup<Option: Hashable>: View {
    let options: [Option]
    @Binding var selection: Option
    var label: (Option) -> String
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        HStack(spacing: 3) {
            ForEach(options, id: \.self) { option in
                SegmentOptionButton(title: label(option), selected: option == selection) { selection = option }
            }
        }
        .clipShape(Capsule())
        .animation(reduced ? nil : .easeInOut(duration: 0.24), value: selection)
    }
}

private struct SegmentOptionButton: View {
    let title: String
    let selected: Bool
    let action: () -> Void
    @ViewState private var hovered = false

    var body: some View {
        let radius: CGFloat = selected ? 20 : 10
        Button(action: action) {
            HStack(spacing: 4) {
                if selected { Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)) }
                Text(title).lineLimit(1).minimumScaleFactor(0.82)
            }
            .font(.system(size: 14, weight: .semibold))
            .frame(maxWidth: .infinity).frame(height: 40)
            .foregroundStyle(selected ? ModernTheme.onFill : ModernTheme.textSecondary)
            .background(selected ? ModernTheme.fill : ModernTheme.surfaceHover,
                        in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(hovered && !selected ? ModernTheme.textPrimary.opacity(0.05) : .clear,
                     in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(cornerRadius: radius))
        .onHover { hovered = $0 }
        .accessibilityLabel(title).accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct ModernSearchBar: View {
    @Binding var text: String
    let placeholder: String
    var shortcutHint: String? = nil
    var compact = false
    var fill: Color? = nil
    var requestedFocus: Binding<Bool>? = nil
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: compact ? 12 : 14, weight: .medium))
                .foregroundStyle(focused ? ModernTheme.primary : ModernTheme.textSecondary)
            TextField(placeholder, text: $text, prompt: Text(placeholder).foregroundColor(ModernTheme.textTertiary))
                .font(.system(size: compact ? 13 : 15))
                .textFieldStyle(.plain)
                .focused($focused)
                .accessibilityLabel(placeholder)
                .onExitCommand { if text.isEmpty { focused = false } else { text = "" } }
                .onChange(of: requestedFocus?.wrappedValue) { if $0 == true { focused = true } }
                .onChange(of: focused) { requestedFocus?.wrappedValue = $0 }
                .onAppear { if requestedFocus?.wrappedValue == true { focused = true } }
            if !text.isEmpty {
                Button { text = ""; focused = true } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(ModernTheme.textSecondary)
                        .frame(width: 24, height: 24)
                }.buttonStyle(PressStyle(isCircle: true)).accessibilityLabel("清除搜索")
            } else if let shortcutHint, !focused {
                Text(shortcutHint).font(.system(size: 11, weight: .medium))
                    .foregroundStyle(ModernTheme.textSecondary).padding(.horizontal, 6).padding(.vertical, 2)
                    .background(ModernTheme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
        }
        .padding(.horizontal, 12)
        .frame(height: compact ? 32 : 40)
        .background(fill ?? (compact ? ModernTheme.surfaceSubtle : ModernTheme.surface), in: Capsule())
        .overlay {
            Capsule().strokeBorder(focused ? ModernTheme.primary : ModernTheme.border.opacity(0.45),
                                   lineWidth: focused ? 2 : 0.75)
        }
    }
}

struct DockTextField: View {
    let placeholder: String
    @Binding var text: String
    var monospaced = false
    var fill: Color = ModernTheme.surfaceSubtle
    @FocusState private var focused: Bool

    var body: some View {
        TextField(placeholder, text: $text, prompt: Text(placeholder).foregroundColor(ModernTheme.textTertiary))
            .font(.system(size: monospaced ? 12.5 : 13.5, design: monospaced ? .monospaced : .default))
            .textFieldStyle(.plain)
            .focused($focused)
            .padding(.horizontal, 11)
            .frame(height: 34)
            .background(fill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(focused ? ModernTheme.primary : ModernTheme.border.opacity(0.45),
                                  lineWidth: focused ? 1.5 : 0.75)
            }
    }
}

private final class ScrollBarHidingNSView: NSView {
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        apply()
        DispatchQueue.main.async { [weak self] in self?.apply() }
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        apply()
    }

    override func layout() {
        super.layout()
        apply()
    }

    func apply() {
        guard let scrollView = enclosingScrollView else { return }
        if scrollView.scrollerStyle != .overlay { scrollView.scrollerStyle = .overlay }
        if scrollView.hasVerticalScroller { scrollView.hasVerticalScroller = false }
        if scrollView.hasHorizontalScroller { scrollView.hasHorizontalScroller = false }
        if scrollView.verticalScroller?.isHidden == false { scrollView.verticalScroller?.isHidden = true }
        if scrollView.horizontalScroller?.isHidden == false { scrollView.horizontalScroller?.isHidden = true }
    }
}

private struct ScrollBarHider: NSViewRepresentable {
    func makeNSView(context: Context) -> ScrollBarHidingNSView { ScrollBarHidingNSView() }
    func updateNSView(_ nsView: ScrollBarHidingNSView, context: Context) {
        nsView.apply()
        DispatchQueue.main.async { nsView.apply() }
    }
}

extension View {
    /// Hide macOS legacy scrollbar gutters while preserving wheel, trackpad, and programmatic scrolling.
    func hideScrollBars() -> some View {
        background(ScrollBarHider().frame(width: 0, height: 0).allowsHitTesting(false))
    }
}

// MARK: - 原生 NSMenu 触发按钮（完全保留自定义 SwiftUI 按钮视觉，消除 NSPopUpButton 边框割裂）
struct MenuAction {
    enum Role { case normal, destructive, separator }
    let title: String
    var role: Role = .normal
    var isEnabled: Bool = true
    var isSelected: Bool = false
    var icon: String? = nil
    var action: () -> Void = {}

    static var separator: MenuAction { MenuAction(title: "", role: .separator) }
}

private final class MenuTarget: NSObject {
    let handler: () -> Void
    init(_ handler: @escaping () -> Void) { self.handler = handler }
    @objc func invoke() { handler() }
}

private final class AnchorBox { weak var view: NSView? }

private struct AnchorViewReader: NSViewRepresentable {
    let box: AnchorBox
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        box.view = view
        return view
    }
    func updateNSView(_ nsView: NSView, context: Context) {
        box.view = nsView
    }
}

struct NativeMenuButton<Label: View>: View {
    enum HoverShape { case none, circle, capsule }
    let items: [MenuAction]
    var style: ModernButtonStyle? = nil
    var alignment: HorizontalAlignment = .leading
    var matchWidth = false
    var hoverShape: HoverShape = .none
    var accessibilityTitle: String = ""
    @ViewBuilder let label: () -> Label

    @ViewState private var anchor = AnchorBox()
    @ViewState private var hovered = false

    var body: some View {
        Group {
            if let style {
                Button(action: showMenu, label: label)
                    .buttonStyle(style)
            } else {
                Button(action: showMenu) {
                    label()
                        .background {
                            if hovered {
                                switch hoverShape {
                                case .circle: Circle().fill(ModernTheme.surfaceHover)
                                case .capsule: Capsule().fill(ModernTheme.surfaceHover)
                                case .none: Color.clear
                                }
                            }
                        }
                }
                .buttonStyle(PressStyle(cornerRadius: hoverShape == .capsule ? 18 : 14, isCircle: hoverShape == .circle))
                .onHover { hovered = $0 }
            }
        }
        .background(AnchorViewReader(box: anchor))
        .accessibilityLabel(accessibilityTitle)
    }

    private func showMenu() {
        guard let view = anchor.view else { return }
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.font = .systemFont(ofSize: 13)
        for entry in items {
            if entry.role == .separator {
                menu.addItem(.separator())
                continue
            }
            let target = MenuTarget(entry.action)
            let item = NSMenuItem(title: entry.title, action: #selector(MenuTarget.invoke), keyEquivalent: "")
            item.target = target
            item.isEnabled = entry.isEnabled
            item.state = entry.isSelected ? .on : .off
            item.representedObject = target
            if let icon = entry.icon {
                let symbol = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
                symbol?.isTemplate = true
                item.image = symbol
            }
            if entry.role == .destructive && entry.isEnabled {
                item.attributedTitle = NSAttributedString(
                    string: entry.title,
                    attributes: [.foregroundColor: NSColor.systemRed, .font: NSFont.systemFont(ofSize: 13)]
                )
            }
            menu.addItem(item)
        }
        if matchWidth {
            menu.minimumWidth = max(view.bounds.width, 136)
        }
        menu.update()
        let x: CGFloat = alignment == .trailing ? view.bounds.width - menu.size.width : 0
        menu.popUp(positioning: nil, at: NSPoint(x: x, y: -4), in: view)
    }
}
