import AppKit
import Foundation

/// 皮肤背景规格（纯逻辑，对标浮引逆向结论）：统一 blob 引擎——
/// 底渐变（axial）+ 径向渐变 blob 编排 + 可选装饰层。App 层按规格绘制。
public struct SkinBlob: Equatable {
    /// blob 颜色（径向渐变中心色，边缘自动淡出）。
    public let color: NSColor
    /// 中心点（相对面板 0...1，y 向上）。
    public let center: CGPoint
    /// 半径（相对 max(宽,高)）。
    public let radius: CGFloat
    /// 漂移周期（秒）。
    public let period: Double
    /// 相位（秒，错开各 blob 的运动节奏）。
    public let phase: Double
    /// 漂移幅度（相对面板尺寸）。
    public let amplitude: CGPoint
    /// 透明度呼吸区间。
    public let opacityRange: ClosedRange<CGFloat>
    /// 缓慢摇摆旋转（弧度振幅，0 = 不转；丝带用）。
    public let rotationAmplitude: CGFloat

    public init(color: NSColor, center: CGPoint, radius: CGFloat, period: Double,
                phase: Double = 0, amplitude: CGPoint = CGPoint(x: 0.03, y: 0.02),
                opacityRange: ClosedRange<CGFloat> = 0.55...0.9,
                rotationAmplitude: CGFloat = 0) {
        self.color = color; self.center = center; self.radius = radius
        self.period = period; self.phase = phase; self.amplitude = amplitude
        self.opacityRange = opacityRange; self.rotationAmplitude = rotationAmplitude
    }
}

/// 装饰层：网格线 / 静态星点 / 流星（纯 Core Animation，无发射器——浮引同款约束）。
public enum SkinDecoration: Equatable {
    case none
    case grid(lineColor: NSColor, spacing: CGFloat)      // spacing 相对边长
    case stars(count: Int, color: NSColor)               // 静态小星点
    case meteor(color: NSColor, period: Double)          // 周期划过的流星
}

/// 皮肤背景规格。
public struct SkinBackdropSpec: Equatable {
    /// 底渐变色（axial，左下→右上）。
    public let baseColors: [NSColor]
    /// blob 编排。
    public let blobs: [SkinBlob]
    /// 装饰层。
    public let decoration: SkinDecoration
    /// 调色板轮换（幻彩流光专用：blob 颜色按套轮换淡入淡出）。
    public let rotatingPalettes: [[NSColor]]?
}

public extension SkinThemeID {

    var backdropSpec: SkinBackdropSpec {
        switch self {
        case .calm:
            // 静谧：近黑底 + 左下品红微光，基本静态（浮引免费款）
            return SkinBackdropSpec(
                baseColors: [NSColor(srgbRed: 0.05, green: 0.03, blue: 0.06, alpha: 1),
                             NSColor(srgbRed: 0.10, green: 0.05, blue: 0.13, alpha: 1)],
                blobs: [SkinBlob(color: NSColor(srgbRed: 0.72, green: 0.12, blue: 0.52, alpha: 0.55),
                                 center: CGPoint(x: 0.12, y: 0.18), radius: 0.52,
                                 period: 22, opacityRange: 0.45...0.6)],
                decoration: .none, rotatingPalettes: nil)

        case .aurora:
            // 极光：深黑绿底 + 青绿光幕自底部垂落摆动（默认皮肤）
            return SkinBackdropSpec(
                baseColors: [NSColor(srgbRed: 0.015, green: 0.05, blue: 0.03, alpha: 1),
                             NSColor(srgbRed: 0.03, green: 0.11, blue: 0.08, alpha: 1)],
                blobs: [
                    SkinBlob(color: NSColor(srgbRed: 0.24, green: 0.85, blue: 0.42, alpha: 0.75),
                             center: CGPoint(x: 0.62, y: 0.42), radius: 0.5,
                             period: 11, amplitude: CGPoint(x: 0.05, y: 0.09),
                             opacityRange: 0.55...0.85),
                    SkinBlob(color: NSColor(srgbRed: 0.16, green: 0.72, blue: 0.58, alpha: 0.6),
                             center: CGPoint(x: 0.28, y: 0.22), radius: 0.42,
                             period: 14, phase: 3.5, amplitude: CGPoint(x: 0.06, y: 0.05),
                             opacityRange: 0.4...0.7),
                    SkinBlob(color: NSColor(srgbRed: 0.35, green: 0.9, blue: 0.55, alpha: 0.4),
                             center: CGPoint(x: 0.82, y: 0.68), radius: 0.3,
                             period: 9, phase: 6, amplitude: CGPoint(x: 0.04, y: 0.07),
                             opacityRange: 0.3...0.55),
                ],
                decoration: .none, rotatingPalettes: nil)

        case .prismaticFlow:
            // 幻彩流光：深海军蓝底 + blob 群漂移 + 六套调色板轮换（浮引：琥珀/碧礁/晚霞/深海/花绽/星夜）
            let blob = SkinBlob(color: NSColor(srgbRed: 0.3, green: 0.4, blue: 0.95, alpha: 0.7),
                                center: CGPoint(x: 0.3, y: 0.55), radius: 0.4,
                                period: 13, amplitude: CGPoint(x: 0.07, y: 0.06))
            let blob2 = SkinBlob(color: NSColor(srgbRed: 0.6, green: 0.3, blue: 0.9, alpha: 0.65),
                                 center: CGPoint(x: 0.72, y: 0.35), radius: 0.38,
                                 period: 16, phase: 4, amplitude: CGPoint(x: 0.06, y: 0.07))
            let blob3 = SkinBlob(color: NSColor(srgbRed: 0.2, green: 0.75, blue: 0.85, alpha: 0.55),
                                 center: CGPoint(x: 0.5, y: 0.75), radius: 0.34,
                                 period: 10, phase: 7, amplitude: CGPoint(x: 0.05, y: 0.04))
            let palettes: [[NSColor]] = [
                // 幻彩（默认套）
                [NSColor(srgbRed: 0.3, green: 0.4, blue: 0.95, alpha: 0.7),
                 NSColor(srgbRed: 0.6, green: 0.3, blue: 0.9, alpha: 0.65),
                 NSColor(srgbRed: 0.2, green: 0.75, blue: 0.85, alpha: 0.55)],
                // 琥珀
                [NSColor(srgbRed: 0.95, green: 0.6, blue: 0.2, alpha: 0.7),
                 NSColor(srgbRed: 0.9, green: 0.35, blue: 0.25, alpha: 0.6),
                 NSColor(srgbRed: 0.98, green: 0.8, blue: 0.4, alpha: 0.5)],
                // 碧礁
                [NSColor(srgbRed: 0.1, green: 0.75, blue: 0.6, alpha: 0.7),
                 NSColor(srgbRed: 0.15, green: 0.6, blue: 0.8, alpha: 0.6),
                 NSColor(srgbRed: 0.4, green: 0.9, blue: 0.7, alpha: 0.5)],
                // 晚霞
                [NSColor(srgbRed: 0.95, green: 0.35, blue: 0.5, alpha: 0.7),
                 NSColor(srgbRed: 0.85, green: 0.45, blue: 0.25, alpha: 0.6),
                 NSColor(srgbRed: 0.7, green: 0.3, blue: 0.7, alpha: 0.5)],
                // 深海
                [NSColor(srgbRed: 0.1, green: 0.35, blue: 0.8, alpha: 0.7),
                 NSColor(srgbRed: 0.15, green: 0.55, blue: 0.75, alpha: 0.6),
                 NSColor(srgbRed: 0.3, green: 0.4, blue: 0.95, alpha: 0.5)],
                // 花绽
                [NSColor(srgbRed: 0.9, green: 0.4, blue: 0.75, alpha: 0.7),
                 NSColor(srgbRed: 0.95, green: 0.55, blue: 0.55, alpha: 0.6),
                 NSColor(srgbRed: 0.75, green: 0.4, blue: 0.9, alpha: 0.5)],
            ]
            return SkinBackdropSpec(
                baseColors: [NSColor(srgbRed: 0.03, green: 0.03, blue: 0.10, alpha: 1),
                             NSColor(srgbRed: 0.06, green: 0.06, blue: 0.18, alpha: 1)],
                blobs: [blob, blob2, blob3],
                decoration: .none, rotatingPalettes: palettes)

        case .gradient:
            // 渐变：暗酒红 → 柔光暖色，大 blob 极慢漂移（浮引「自动生成渐变与柔光」）
            return SkinBackdropSpec(
                baseColors: [NSColor(srgbRed: 0.28, green: 0.07, blue: 0.11, alpha: 1),
                             NSColor(srgbRed: 0.55, green: 0.22, blue: 0.2, alpha: 1)],
                blobs: [
                    SkinBlob(color: NSColor(srgbRed: 0.95, green: 0.75, blue: 0.6, alpha: 0.5),
                             center: CGPoint(x: 0.75, y: 0.7), radius: 0.5,
                             period: 20, amplitude: CGPoint(x: 0.05, y: 0.04),
                             opacityRange: 0.35...0.55),
                    SkinBlob(color: NSColor(srgbRed: 0.5, green: 0.1, blue: 0.2, alpha: 0.6),
                             center: CGPoint(x: 0.2, y: 0.3), radius: 0.45,
                             period: 24, phase: 8, amplitude: CGPoint(x: 0.04, y: 0.05),
                             opacityRange: 0.45...0.65),
                ],
                decoration: .none, rotatingPalettes: nil)

        case .ribbon:
            // 丝带：粉紫亮色带缓慢摇摆（长条形 blob = 大半径低透明 + 旋转）
            return SkinBackdropSpec(
                baseColors: [NSColor(srgbRed: 0.92, green: 0.45, blue: 0.72, alpha: 1),
                             NSColor(srgbRed: 0.75, green: 0.35, blue: 0.85, alpha: 1)],
                blobs: [
                    SkinBlob(color: NSColor(srgbRed: 1.0, green: 0.85, blue: 0.92, alpha: 0.6),
                             center: CGPoint(x: 0.35, y: 0.65), radius: 0.55,
                             period: 15, amplitude: CGPoint(x: 0.06, y: 0.03),
                             opacityRange: 0.5...0.7, rotationAmplitude: 0.16),
                    SkinBlob(color: NSColor(srgbRed: 0.98, green: 0.6, blue: 0.8, alpha: 0.55),
                             center: CGPoint(x: 0.7, y: 0.3), radius: 0.5,
                             period: 18, phase: 6, amplitude: CGPoint(x: 0.05, y: 0.04),
                             opacityRange: 0.45...0.65, rotationAmplitude: -0.14),
                ],
                decoration: .none, rotatingPalettes: nil)

        case .wave:
            // 波浪：青蓝 blob 上下错相浮动（正弦相位差）
            return SkinBackdropSpec(
                baseColors: [NSColor(srgbRed: 0.02, green: 0.35, blue: 0.5, alpha: 1),
                             NSColor(srgbRed: 0.05, green: 0.55, blue: 0.7, alpha: 1)],
                blobs: [
                    SkinBlob(color: NSColor(srgbRed: 0.2, green: 0.85, blue: 0.95, alpha: 0.6),
                             center: CGPoint(x: 0.25, y: 0.45), radius: 0.42,
                             period: 8, amplitude: CGPoint(x: 0.03, y: 0.1),
                             opacityRange: 0.45...0.7),
                    SkinBlob(color: NSColor(srgbRed: 0.15, green: 0.7, blue: 0.9, alpha: 0.55),
                             center: CGPoint(x: 0.55, y: 0.4), radius: 0.4,
                             period: 10, phase: 2.5, amplitude: CGPoint(x: 0.03, y: 0.09),
                             opacityRange: 0.4...0.65),
                    SkinBlob(color: NSColor(srgbRed: 0.3, green: 0.9, blue: 0.85, alpha: 0.5),
                             center: CGPoint(x: 0.82, y: 0.5), radius: 0.38,
                             period: 12, phase: 5, amplitude: CGPoint(x: 0.04, y: 0.08),
                             opacityRange: 0.35...0.6),
                ],
                decoration: .none, rotatingPalettes: nil)

        case .grid:
            // 网格：深紫底 + 静态网格线 + 微光晕漂移
            return SkinBackdropSpec(
                baseColors: [NSColor(srgbRed: 0.07, green: 0.04, blue: 0.16, alpha: 1),
                             NSColor(srgbRed: 0.12, green: 0.07, blue: 0.25, alpha: 1)],
                blobs: [SkinBlob(color: NSColor(srgbRed: 0.45, green: 0.3, blue: 0.95, alpha: 0.35),
                                 center: CGPoint(x: 0.6, y: 0.6), radius: 0.45,
                                 period: 18, opacityRange: 0.25...0.4)],
                decoration: .grid(lineColor: NSColor(srgbRed: 0.55, green: 0.42, blue: 1.0, alpha: 0.30),
                                  spacing: 0.07),
                rotatingPalettes: nil)

        case .stardust:
            // 星尘：靛紫渐变 + 静态星点 + 柔光呼吸
            return SkinBackdropSpec(
                baseColors: [NSColor(srgbRed: 0.16, green: 0.12, blue: 0.42, alpha: 1),
                             NSColor(srgbRed: 0.32, green: 0.25, blue: 0.72, alpha: 1)],
                blobs: [
                    SkinBlob(color: NSColor(srgbRed: 0.55, green: 0.45, blue: 0.95, alpha: 0.5),
                             center: CGPoint(x: 0.3, y: 0.6), radius: 0.4,
                             period: 14, opacityRange: 0.35...0.55),
                    SkinBlob(color: NSColor(srgbRed: 0.4, green: 0.35, blue: 0.9, alpha: 0.45),
                             center: CGPoint(x: 0.75, y: 0.3), radius: 0.36,
                             period: 17, phase: 5, opacityRange: 0.3...0.5),
                ],
                decoration: .stars(count: 18, color: NSColor.white.withAlphaComponent(0.85)),
                rotatingPalettes: nil)

        case .meteor:
            // 流星：深棕黑底 + 周期划过的金色流星 + 少量星点
            return SkinBackdropSpec(
                baseColors: [NSColor(srgbRed: 0.06, green: 0.045, blue: 0.035, alpha: 1),
                             NSColor(srgbRed: 0.14, green: 0.09, blue: 0.06, alpha: 1)],
                blobs: [SkinBlob(color: NSColor(srgbRed: 0.85, green: 0.6, blue: 0.3, alpha: 0.3),
                                 center: CGPoint(x: 0.7, y: 0.65), radius: 0.4,
                                 period: 21, opacityRange: 0.2...0.35)],
                decoration: .meteor(color: NSColor(srgbRed: 1.0, green: 0.85, blue: 0.55, alpha: 0.95),
                                    period: 7),
                rotatingPalettes: nil)
        }
    }
}

// MARK: - 选择 / 随机 / 持久化（浮引语义：枚举含 random + 随机池）

/// 皮肤偏好：selection 为 SkinThemeID.rawValue 或「随机」；randomPool 参与随机的皮肤。
public struct SkinPreference: Codable, Equatable {
    public static let randomSelection = "random"

    public var selection: String
    public var randomPool: [String]

    public init(selection: String, randomPool: [String]) {
        self.selection = selection
        self.randomPool = randomPool
    }

    /// 默认：极光 + 随机范围为全目录。
    public static let `default` = SkinPreference(
        selection: SkinThemeID.default.rawValue,
        randomPool: SkinThemeID.allCases.map(\.rawValue))

    public var isRandom: Bool { selection == Self.randomSelection }
}

public enum SkinPlan {

    /// 解析当前皮肤：固定选择直取（无效回退默认）；随机走注入的随机源。
    public static func resolve(selection: String, pool: [String],
                               random: () -> SkinThemeID) -> SkinThemeID {
        guard selection == SkinPreference.randomSelection else {
            return SkinThemeID(rawValue: selection) ?? SkinThemeID.default
        }
        return random()
    }

    /// 随机池消毒：无效剔除、去重保序；空/全无效回退全目录。
    public static func sanitizedPool(_ raw: [String]) -> [SkinThemeID] {
        var seen = Set<String>()
        var result: [SkinThemeID] = []
        for item in raw {
            guard let skin = SkinThemeID(rawValue: item), !seen.contains(item) else { continue }
            seen.insert(item)
            result.append(skin)
        }
        return result.isEmpty ? SkinThemeID.allCases : result
    }
}

/// 皮肤存储与运行时状态（Modules 层无 UI 依赖；App 层监听通知重建窗口）。
public final class SkinStore {

    public static let shared = SkinStore()

    public static let defaultsKey = "skinPreference"
    /// 换肤广播：各活窗口监听后重建/重着色。
    public static let skinDidChange = Notification.Name("com.zp.shengshoubuying.skin-did-change")

    public private(set) var preference: SkinPreference
    /// 当前生效皮肤（随机模式在面板呼出时滚动一次）。
    public private(set) var activeSkin: SkinThemeID
    /// 预览皮肤（外观卡片 hover 实时预览，不落盘）。
    public private(set) var previewSkin: SkinThemeID?

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.preference = SkinStore.load(defaults: defaults)
        self.activeSkin = SkinPlan.resolve(selection: preference.selection,
                                           pool: preference.randomPool) {
            SkinThemeID.allCases.randomElement() ?? SkinThemeID.default
        }
    }

    public var currentSkin: SkinThemeID { previewSkin ?? activeSkin }
    public var currentChrome: SkinChrome { currentSkin.chrome }

    /// 提交皮肤选择（设置卡片点击 / 右键菜单）。
    public func select(_ skin: SkinThemeID) {
        preference.selection = skin.rawValue
        previewSkin = nil
        activeSkin = skin
        save()
        postChange()
    }

    /// 切换「每次打开随机」。
    public func setRandom(_ enabled: Bool) {
        preference.selection = enabled ? SkinPreference.randomSelection
                                       : activeSkin.rawValue
        previewSkin = nil
        save()
        postChange()
    }

    /// 更新随机范围（勾选卡片）。
    public func setRandomPool(_ skins: [SkinThemeID]) {
        preference.randomPool = skins.map(\.rawValue)
        save()
        postChange()
    }

    /// 面板呼出时滚动随机皮肤（仅随机模式；变化才广播）。
    public func rollForSummon() {
        guard preference.isRandom else { return }
        let pool = SkinPlan.sanitizedPool(preference.randomPool)
        let rolled = pool.randomElement() ?? SkinThemeID.default
        if rolled != activeSkin {
            activeSkin = rolled
            postChange()
        }
    }

    /// hover 实时预览（不落盘）。
    public func beginPreview(_ skin: SkinThemeID) {
        guard previewSkin != skin else { return }
        previewSkin = skin
        postChange()
    }

    public func endPreview() {
        guard previewSkin != nil else { return }
        previewSkin = nil
        postChange()
    }

    // MARK: - 持久化（注入 defaults，可测；损坏回默认）

    public static func load(defaults: UserDefaults) -> SkinPreference {
        guard let data = defaults.data(forKey: defaultsKey) else { return .default }
        guard let decoded = try? JSONDecoder().decode(SkinPreference.self, from: data) else {
            return .default
        }
        return decoded
    }

    /// 静态保存（可测契约）。
    public static func save(_ preference: SkinPreference, defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(preference) {
            defaults.set(data, forKey: defaultsKey)
        }
    }

    public func save(defaults: UserDefaults? = nil) {
        let target = defaults ?? self.defaults
        Self.save(preference, defaults: target)
    }

    private func postChange() {
        NotificationCenter.default.post(name: Self.skinDidChange, object: nil)
    }
}
