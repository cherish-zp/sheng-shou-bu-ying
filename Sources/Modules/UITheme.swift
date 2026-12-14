import AppKit

/// UI 设计令牌：所有窗口统一从此取色保证视觉一致。
/// 皮肤化（对标浮引 9 种背景动效）：颜色令牌不再写死，动态委托给
/// 当前皮肤的 chrome 调色板（SkinStore 驱动，skinDidChange 广播重建）；
/// 几何常量与语义强调色保持不变。
public enum UITheme {

    // MARK: - 面板基调（随皮肤）

    /// 面板底色（流光玻璃由 FlowingGlassView 承担，此处为兜底色）。
    public static var panelBackground: NSColor { SkinStore.shared.currentChrome.panelBackground }
    /// 卡片底色（玻璃上再叠一层）。
    public static var cardBackground: NSColor { SkinStore.shared.currentChrome.cardBackground }
    /// 卡片悬停底色。
    public static var cardHover: NSColor { SkinStore.shared.currentChrome.cardHover }
    /// 描边/分隔。
    public static var hairline: NSColor { SkinStore.shared.currentChrome.hairline }

    // MARK: - 文字

    public static var textPrimary: NSColor { SkinStore.shared.currentChrome.textPrimary }
    public static var textSecondary: NSColor { SkinStore.shared.currentChrome.textSecondary }

    // MARK: - 强调与语义色

    /// 主强调色（系统蓝，对齐浮引 AccentColor）。
    public static let accent = NSColor.systemBlue

    /// 当前皮肤是否深色族（自绘控件据此选轨道/文字色）。
    public static var prefersDark: Bool { SkinStore.shared.currentChrome.prefersDark }
    public static let destructive = NSColor.systemRed
    public static let success = NSColor.systemGreen
    public static let warning = NSColor.systemOrange

    // MARK: - 分类色板（浮引 8 色马卡龙板，用于模块/条目分类点缀）

    public static let categoryPalette: [NSColor] = [
        NSColor(srgbRed: 0xE8 / 255, green: 0x73 / 255, blue: 0x4A / 255, alpha: 1),
        NSColor(srgbRed: 0xD9 / 255, green: 0xA0 / 255, blue: 0x3C / 255, alpha: 1),
        NSColor(srgbRed: 0xD9 / 255, green: 0x57 / 255, blue: 0x5C / 255, alpha: 1),
        NSColor(srgbRed: 0xD8 / 255, green: 0x5B / 255, blue: 0x64 / 255, alpha: 1),
        NSColor(srgbRed: 0x8B / 255, green: 0x6C / 255, blue: 0xD9 / 255, alpha: 1),
        NSColor(srgbRed: 0x4A / 255, green: 0x87 / 255, blue: 0xD9 / 255, alpha: 1),
        NSColor(srgbRed: 0x3F / 255, green: 0xA8 / 255, blue: 0xB8 / 255, alpha: 1),
        NSColor(srgbRed: 0x33 / 255, green: 0xA0 / 255, blue: 0x7A / 255, alpha: 1),
    ]

    /// 按稳定 key（如工具 id）散列取分类色，同一 key 永远同色。
    public static func categoryColor(for key: String) -> NSColor {
        let index = abs(key.unicodeScalars.reduce(0) { $0 &+ Int($1.value) }) % categoryPalette.count
        return categoryPalette[index]
    }

    // MARK: - 截图套件工具条（随皮肤 chrome）

    /// 工具条/浮层底色（流光化：玻璃由 FlowingGlassView 承担，此为兜底色）。
    public static var toolbarBackground: NSColor { SkinStore.shared.currentChrome.toolbarBackground }
    /// 工具条上的次级控件底（低透明叠加）。
    public static var toolbarControl: NSColor { SkinStore.shared.currentChrome.toolbarControl }
    /// 工具条分隔线。
    public static var toolbarSeparator: NSColor { SkinStore.shared.currentChrome.toolbarSeparator }
    /// 工具条文字/单色图标色。
    public static var chromeText: NSColor { textPrimary }

    // MARK: - 控件外观（皮肤深色族 → darkAqua，原生控件白字深底）

    public static var controlAppearance: NSAppearance.Name {
        SkinStore.shared.currentChrome.prefersDark ? .darkAqua : .aqua
    }

    // MARK: - 几何

    public static let panelCornerRadius: CGFloat = 14
    public static let cardCornerRadius: CGFloat = 10
    public static let controlCornerRadius: CGFloat = 6

    // MARK: - 便捷样式

    /// 统一流光注入点（幂等）：把 FlowingGlassView 垫到宿主视图最底层，
    /// 全部面板/窗口/子面板共用——增删流光只改这一处。
    /// 宿主必须 layer-backed：macOS 26 实测，非 layer-backed 窗口中 layer-backed
    /// 玻璃的自定义图层内容不被合成（图层树正常、屏幕全白）。
    public static func installFlowingGlass(in view: NSView) {
        view.wantsLayer = true
        guard !view.subviews.contains(where: { $0 is FlowingGlassView }) else { return }
        let glass = FlowingGlassView()
        glass.frame = view.bounds
        glass.autoresizingMask = [.width, .height]
        view.addSubview(glass, positioned: .below, relativeTo: nil)
    }

    /// 把窗口居中到目标屏（默认鼠标所在屏——用户视线所在处）。
    public static func center(_ window: NSWindow, on screen: NSScreen? = nil) {
        let target = screen
            ?? NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }
            ?? NSScreen.main
        guard let target = target else { return }
        let frame = window.frame
        window.setFrameOrigin(NSPoint(
            x: target.frame.midX - frame.width / 2,
            y: target.frame.midY - frame.height / 2))
    }

    /// 窗口流光化：透明底 + 皮肤族外观 + 异步注入流光玻璃背景层。
    /// 所有功能窗口 show/init 时必须调用；contentView 稍后设置也能生效（异步兜底）。
    public static func applyDark(_ window: NSWindow) {
        // 标题栏不在 contentView 内、玻璃管不到——底色必须可读（不能透明）
        window.backgroundColor = panelBackground
        window.titlebarAppearsTransparent = true
        window.appearance = NSAppearance(named: controlAppearance)
        if let content = window.contentView {
            installFlowingGlass(in: content)
        }
    }

    /// 滚动区深色化：关闭白底（NSScrollView 默认白）、清表格底色、去交替行浅色条。
    public static func darkScroll(_ scroll: NSScrollView) {
        scroll.drawsBackground = false
        scroll.backgroundColor = .clear
        if let table = scroll.documentView as? NSTableView {
            table.backgroundColor = .clear
            table.usesAlternatingRowBackgroundColors = false
        }
    }

    /// 给面板视图统一上深色底 + 圆角 + 描边。
    public static func stylePanel(_ view: NSView) {
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.clear.cgColor
        view.layer?.cornerRadius = panelCornerRadius
        view.layer?.borderWidth = 1
        view.layer?.borderColor = hairline.cgColor
    }

    /// 给卡片视图统一卡片样式。
    public static func styleCard(_ view: NSView, tint: NSColor? = nil) {
        view.wantsLayer = true
        view.layer?.backgroundColor = cardBackground.cgColor
        view.layer?.cornerRadius = cardCornerRadius
        view.layer?.borderWidth = 1
        view.layer?.borderColor = hairline.cgColor
        if let tint = tint {
            view.layer?.borderColor = tint.withAlphaComponent(0.45).cgColor
        }
    }
}
