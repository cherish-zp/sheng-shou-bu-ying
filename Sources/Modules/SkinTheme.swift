import AppKit

/// 皮肤目录（对标浮引 9 种背景动效，逆向结论：calm/aurora/prismaticFlow/gradient/
/// ribbon/wave/grid/stardust/meteor）。皮肤 = 背景动画（SkinBackdropPlan 规格）
/// + 前景调色板（chrome）的组合包——深底皮肤必须配亮色文字，Q6 用户定案。
public enum SkinThemeID: String, Codable, CaseIterable {

    case calm          // 静谧
    case aurora        // 极光（默认，用户定案 Q2）
    case prismaticFlow // 幻彩流光
    case gradient      // 渐变
    case ribbon        // 丝带
    case wave          // 波浪
    case grid          // 网格
    case stardust      // 星尘
    case meteor        // 流星

    public static let `default`: SkinThemeID = .aurora

    public var displayName: String {
        switch self {
        case .calm: return "静谧"
        case .aurora: return "极光"
        case .prismaticFlow: return "幻彩流光"
        case .gradient: return "渐变"
        case .ribbon: return "丝带"
        case .wave: return "波浪"
        case .grid: return "网格"
        case .stardust: return "星尘"
        case .meteor: return "流星"
        }
    }

    /// 外观卡片图标（SF Symbols，参照浮引卡片图）。
    public var symbolName: String {
        switch self {
        case .calm: return "circle.lefthalf.filled"
        case .aurora: return "wind"
        case .prismaticFlow: return "camera.filters"
        case .gradient: return "circle.dashed"
        case .ribbon: return "waveform.path"
        case .wave: return "water.waves"
        case .grid: return "number"
        case .stardust: return "sparkles"
        case .meteor: return "sparkle"
        }
    }

    /// 前景调色板：当前 9 张全为深色族（浮引同款深底卡片白字），
    /// 结构按皮肤独立以备后续浅色皮肤。
    public var chrome: SkinChrome {
        SkinChrome.dark
    }
}

/// 前景调色板：面板玻璃兜底色、卡片、描边、文字、工具条三件套——
/// UITheme 的动态令牌源（换肤即整包切换）。
public struct SkinChrome: Equatable {
    public let panelBackground: NSColor
    public let cardBackground: NSColor
    public let cardHover: NSColor
    public let hairline: NSColor
    public let textPrimary: NSColor
    public let textSecondary: NSColor
    public let toolbarBackground: NSColor
    public let toolbarControl: NSColor
    public let toolbarSeparator: NSColor
    /// 深色族：原生控件（搜索框/开关/按钮）应渲染为 darkAqua。
    public let prefersDark: Bool

    /// 深色族调色板：深玻璃 + 白字（对比度由 SkinThemeTests 锁定 ≥0.35）。
    public static let dark = SkinChrome(
        panelBackground: NSColor(srgbRed: 0.09, green: 0.08, blue: 0.14, alpha: 0.72),
        cardBackground: NSColor.white.withAlphaComponent(0.12),
        cardHover: NSColor.white.withAlphaComponent(0.20),
        hairline: NSColor.white.withAlphaComponent(0.16),
        textPrimary: NSColor.white.withAlphaComponent(0.92),
        textSecondary: NSColor.white.withAlphaComponent(0.58),
        toolbarBackground: NSColor.white.withAlphaComponent(0.10),
        toolbarControl: NSColor.white.withAlphaComponent(0.12),
        toolbarSeparator: NSColor.white.withAlphaComponent(0.16),
        prefersDark: true
    )
}
