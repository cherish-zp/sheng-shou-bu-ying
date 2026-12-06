import AppKit
import Foundation

/// 皮肤背景规格（1:1 对标浮引官网 fg.vkr.me 提取的官方参数）：
/// 统一 blob 引擎——底渐变 + 径向 blob（ease-in-out 往返漂移+缩放）+
/// conic 彩环（旋转形变）+ 装饰层（网格/闪烁星尘/流星群）。
/// 纯逻辑，App 层按规格绘制。
public struct SkinBlob: Equatable {
    /// 中心色（径向光斑 0 点）。
    public let innerColor: NSColor
    /// 可选中间色（浮引双段渐变：#1ad8ff → #2762ff 33% → 透明）。
    public let midColor: NSColor?
    public let midLocation: CGFloat
    /// 轨道中心（相对 0...1，y 向上；官方流光默认绕画布中心公转）。
    public let center: CGPoint
    /// 公转轨道半径（相对面板；.zero = 静驻）。
    public let orbitRadius: CGPoint
    /// 公转整圈时长（秒；官方流场 28/36/44s）。0 = 不公转。
    public let orbitPeriod: Double
    /// 公转方向：+1 顺时针视觉 / -1 反向（官方第三团反向）。
    public let orbitDirection: CGFloat
    /// 公转初始角（弧度）。
    public let orbitPhase: Double
    /// 复合轨道次级摆幅（相对轨道半径；0 = 纯椭圆公转）。>0 时位置 = 主椭圆 + 反向 3:2
    /// 次级小圆（外摆线）：光斑沿轨道忽快忽慢地「游移」，整环 2 圈闭合——摆脱钟表式匀速圆周。
    public let orbitWobble: CGFloat
    /// 半径（相对 max(宽,高)）。
    public let radius: CGFloat
    /// 纵向压扁比例（>1 纵向拉长：官方流光 size 2.1/1.2）。
    public let squash: CGFloat
    /// 呼吸缩放：fromScale ↔ toScale 往返（官方 alternate）。
    public let fromScale: CGFloat
    public let toScale: CGFloat
    /// 呼吸单程时长（秒）。
    public let period: Double
    /// 负起始相位（秒）：>0 表示动画「已在途中」（官方负 delay 同款）。
    public let phase: Double
    /// 透明度区间（上下相等 = 恒定，不挂呼吸动画——官方 cyan/coral 同款）。
    public let opacityRange: ClosedRange<CGFloat>
    /// 摇摆旋转振幅（弧度，0 = 不转）。
    public let rotationAmplitude: CGFloat
    /// 是否归入 field 渐隐遮罩容器（官方 colorflow-field：环+光斑整体边缘消融）。
    public let inField: Bool
    /// 官方 screen 加色混合（流光叠亮不叠脏）。
    public let blendScreen: Bool
    /// 官方「流光团」标记（三团主光，28/36/44s 公转）。
    public let isFlow: Bool
    /// 色相流动（度）：光斑 inner/mid 色相往返偏移本值（0 = 颜色恒定）。同色系内小幅流动
    /// （15–25°）让整片光斑的颜色缓缓「淌」起来——低对比皮肤可感知流动的主要来源。
    /// 带调色板轮换（rotatingPalettes）的皮肤不挂（轮换会整体替换 contents）。
    public let hueShift: CGFloat
    /// 色相流动单程时长（秒）。
    public let huePeriod: Double

    public init(innerColor: NSColor, midColor: NSColor? = nil, midLocation: CGFloat = 0.33,
                center: CGPoint = CGPoint(x: 0.5, y: 0.5),
                orbitRadius: CGPoint = .zero, orbitPeriod: Double = 0,
                orbitDirection: CGFloat = 1, orbitPhase: Double = 0,
                radius: CGFloat, squash: CGFloat = 1,
                fromScale: CGFloat = 1, toScale: CGFloat = 1.08, period: Double,
                phase: Double = 0, opacityRange: ClosedRange<CGFloat> = 0.55...0.9,
                rotationAmplitude: CGFloat = 0, inField: Bool = false,
                blendScreen: Bool = false, isFlow: Bool = false,
                orbitWobble: CGFloat = 0,
                hueShift: CGFloat = 0, huePeriod: Double = 10) {
        self.innerColor = innerColor
        self.midColor = midColor
        self.midLocation = midLocation
        self.center = center
        self.orbitRadius = orbitRadius
        self.orbitPeriod = orbitPeriod
        self.orbitDirection = orbitDirection
        self.orbitPhase = orbitPhase
        self.radius = radius
        self.squash = squash
        self.fromScale = fromScale
        self.toScale = toScale
        self.period = period
        self.phase = phase
        self.opacityRange = opacityRange
        self.rotationAmplitude = rotationAmplitude
        self.inField = inField
        self.blendScreen = blendScreen
        self.isFlow = isFlow
        self.orbitWobble = orbitWobble
        self.hueShift = hueShift
        self.huePeriod = huePeriod
    }
}

/// conic 彩环（幻彩流光「光谱环/丝带环」——官方 colorflow-spectrum/ribbon 1:1）：
/// conic 渐变经径向羽化遮罩成环；旋转+形变+平移作用在整环容器上
/// （遮罩随动，环形状随之呼吸——官方 border-radius 有机形变的等价实现）；
/// ease-in-out **alternate 往返**（官方同款，非单向循环）。
public struct SkinRing: Equatable {
    /// conic 渐变色（首尾相接）。
    public let conicColors: [NSColor]
    public let startAngleDegrees: CGFloat
    /// 环容器外半径（相对 max 边）。
    public let innerRadius: CGFloat
    public let outerRadius: CGFloat
    public let alpha: CGFloat
    /// 径向遮罩四段 stops（相对容器半径：透明起→黑→黑→透明止，官方精确值）。
    public let maskStops: [CGFloat]
    /// 旋转+形变+平移关键帧（同长度；官方 -22°→12°→46° morph + translate）。
    public let rotationDegrees: [CGFloat]
    public let scaleX: [CGFloat]
    public let scaleY: [CGFloat]
    public let translations: [CGPoint]
    /// 丝带环官方 mix-blend-mode: screen（加色混合发亮）。
    public let blendScreen: Bool
    /// 整段 morph 单程时长（秒，alternate 往返）。
    public let period: Double
    public let phase: Double
    /// 连续单向循环（false = 官方 alternate 往返）。true 时旋转关键帧首末须相差整圈
    /// （conic 一周才自洽，如 [0, 360]），线性匀速、永不回头；缩放/平移关键帧首末自动闭合。
    public let continuous: Bool

    public init(conicColors: [NSColor], startAngleDegrees: CGFloat,
                innerRadius: CGFloat, outerRadius: CGFloat, alpha: CGFloat,
                maskStops: [CGFloat],
                rotationDegrees: [CGFloat], scaleX: [CGFloat], scaleY: [CGFloat],
                translations: [CGPoint]? = nil, blendScreen: Bool = false,
                period: Double, phase: Double = 0, continuous: Bool = false) {
        self.conicColors = conicColors
        self.startAngleDegrees = startAngleDegrees
        self.innerRadius = innerRadius
        self.outerRadius = outerRadius
        self.alpha = alpha
        self.maskStops = maskStops
        self.rotationDegrees = rotationDegrees
        self.scaleX = scaleX
        self.scaleY = scaleY
        self.translations = translations ?? Array(repeating: .zero, count: rotationDegrees.count)
        self.blendScreen = blendScreen
        self.period = period
        self.phase = phase
        self.continuous = continuous
    }
}

/// 流星：官方「白头→淡蓝→紫尾」渐变线 + 双层辉光 + scaleX 生长，
/// 一个周期内只在 flightStart...flightEnd 窗口划过（其余隐没）。
public struct SkinMeteorStreak: Equatable {
    /// 起点（相对 0...1）。
    public let startX: CGFloat
    public let startY: CGFloat
    /// 长度（相对宽度）。
    public let length: CGFloat
    /// 飞行方向（度，官方 -22°/-28°）。
    public let angleDegrees: CGFloat
    /// 整循环时长（秒，含隐没期）。
    public let cycle: Double
    /// 负起始相位（秒）。
    public let delay: Double
    /// 飞行窗口（占整循环比例，官方稀疏流星 ≈0.04，流星雨 ≈0.35）。
    public let flightStart: Double
    public let flightEnd: Double

    public init(startX: CGFloat, startY: CGFloat, length: CGFloat, angleDegrees: CGFloat,
                cycle: Double, delay: Double = 0,
                flightStart: Double = 0.42, flightEnd: Double = 0.7) {
        self.startX = startX; self.startY = startY; self.length = length
        self.angleDegrees = angleDegrees
        self.cycle = cycle; self.delay = delay
        self.flightStart = flightStart; self.flightEnd = flightEnd
    }
}

/// 闪烁星尘（真实星空语言，canvas starfield 成熟算法移植）：
/// 每颗星沿 travel 方向**匀速单向穿越全画布**（不往返——钟摆即「跳」），
/// 起终点均在画布外（回绕跳变不可见）；进入点/时长 per-star 互不相同
/// （视差分层），闪烁（opacity 呼吸）独立于移动。
public struct SkinStarField: Equatable {
    public let count: Int
    public let color: NSColor
    /// 辉光色（官方紫晕 #a894ff）。
    public let glowColor: NSColor
    /// 穿越时长范围（秒，per-star 在此区间分层——视差）。
    public let durationRange: ClosedRange<Double>
    /// 穿越向量（相对面板；量级 ≥1.2 画布——流过整个背景）。.zero = 原地闪烁不穿越
    /// （真实星空：恒星不漂移，只有大气闪烁）。
    public let travel: CGPoint
    /// 星点尺寸范围（pt，视星等分层：亮星取上界）。
    public let sizeRange: ClosedRange<CGFloat>

    public init(count: Int, color: NSColor, glowColor: NSColor,
                durationRange: ClosedRange<Double>, travel: CGPoint,
                sizeRange: ClosedRange<CGFloat> = 1.6...4.6) {
        self.count = count; self.color = color; self.glowColor = glowColor
        self.durationRange = durationRange; self.travel = travel
        self.sizeRange = sizeRange
    }
}

public enum SkinDecoration: Equatable {
    case none
    /// 霓虹网格：scrollPeriod = 网格匀速平移一个间距的周期（秒，synthwave
    /// 无缝回绕——均匀图案平移一个间距后图案重合，回绕不可见）
    case grid(lineColor: NSColor, spacing: CGFloat, scrollPeriod: Double)
    case stars(SkinStarField)
    case meteors([SkinMeteorStreak])
}

/// 底渐变轴向。
public enum SkinGradientAxis: Equatable {
    case diagonal   // 左下→右上（默认）
    case vertical   // 下→上（夜空：地平线亮→天顶暗）
}

/// 皮肤背景规格。
public struct SkinBackdropSpec: Equatable {
    public let baseColors: [NSColor]
    /// 底渐变轴向（默认对角）。
    public let baseAxis: SkinGradientAxis
    public let blobs: [SkinBlob]
    public let rings: [SkinRing]
    public let decoration: SkinDecoration
    /// 调色板轮换（幻彩流光：blob 颜色按套轮换淡入淡出——浮引 prismatic.palette）。
    public let rotatingPalettes: [[NSColor]]?
    /// 底渐变颜色流动（丝绸质感灵魂：底色缓慢往返变化，nil = 静态）。
    public struct BaseColorShift: Equatable {
        public let toColors: [NSColor]
        public let period: Double
        public init(toColors: [NSColor], period: Double) {
            self.toColors = toColors; self.period = period
        }
    }
    public let baseColorShift: BaseColorShift?
    /// field 渐隐遮罩（官方 colorflow-field 语义：环+光斑整体边缘消融，nil = 无）。
    public let fieldMask: FieldMask?

    /// 半径均相对「面板内切椭圆」（轴比 = 面板宽高比），任意面板尺寸都随面板自适应。
    public struct FieldMask: Equatable {
        public let inner: CGFloat   // 全保留半径（以内切椭圆为 1，以内完全不透明）
        public let fade: CGFloat    // 渐隐带宽（inner → inner+fade 线性降到全透明）
        public init(inner: CGFloat, fade: CGFloat) {
            self.inner = inner; self.fade = fade
        }
    }
    /// 上下暗角（官方 art:after：顶部/底部压暗给内容让层次；自上而下色标）。
    public let vignette: [NSColor]?
    /// 叠加装饰（与 decoration 并存，nil = 无）：流星皮肤 = 流星 + 闪烁星点。
    /// 主装饰保持「每皮肤一种」的映射契约，叠加装饰只做补充。
    public let overlayDecoration: SkinDecoration?

    init(baseColors: [NSColor], blobs: [SkinBlob], rings: [SkinRing],
         decoration: SkinDecoration, rotatingPalettes: [[NSColor]]? = nil,
         fieldMask: FieldMask? = nil, vignette: [NSColor]? = nil,
         baseAxis: SkinGradientAxis = .diagonal,
         baseColorShift: SkinBackdropSpec.BaseColorShift? = nil,
         overlayDecoration: SkinDecoration? = nil) {
        self.baseColors = baseColors
        self.baseAxis = baseAxis
        self.baseColorShift = baseColorShift
        self.blobs = blobs
        self.rings = rings
        self.decoration = decoration
        self.rotatingPalettes = rotatingPalettes
        self.fieldMask = fieldMask
        self.vignette = vignette
        self.overlayDecoration = overlayDecoration
    }
}

public extension SkinThemeID {

    var backdropSpec: SkinBackdropSpec {
        switch self {
        case .calm:
            // 静谧：近黑底 + 左侧品红辉光 + 右上微紫蓝（官方卡语义，nebula 公转呼吸）
            return SkinBackdropSpec(
                baseColors: [NSColor(srgbRed: 0.02, green: 0.02, blue: 0.028, alpha: 1),
                             NSColor(srgbRed: 0.04, green: 0.03, blue: 0.07, alpha: 1)],
                blobs: [
                    // 流动性补强（帧差 0.4–0.8 原本不可感）：轨道放大提速 + 外摆线游移
                    // + 同色系色相流动（品红↔紫红，两斑反向错频）
                    SkinBlob(innerColor: NSColor(srgbRed: 0.78, green: 0.10, blue: 0.55, alpha: 0.55),
                             center: CGPoint(x: 0.16, y: 0.74),
                             orbitRadius: CGPoint(x: 0.11, y: 0.08), orbitPeriod: 14,
                             orbitPhase: 0.4, radius: 0.52, toScale: 1.1, period: 16,
                             phase: 2, opacityRange: 0.75...1.0, rotationAmplitude: 0.14,
                             orbitWobble: 0.38, hueShift: 18, huePeriod: 10),
                    SkinBlob(innerColor: NSColor(srgbRed: 0.35, green: 0.25, blue: 0.9, alpha: 0.3),
                             center: CGPoint(x: 0.72, y: 0.64),
                             orbitRadius: CGPoint(x: 0.09, y: 0.09), orbitPeriod: 18,
                             orbitDirection: -1, orbitPhase: 2.2, radius: 0.44,
                             toScale: 1.08, period: 19, phase: 6, opacityRange: 0.7...1.0,
                             rotationAmplitude: -0.1,
                             orbitWobble: 0.36, hueShift: -18, huePeriod: 9),
                ],
                rings: [
                    // 星云漩涡环：同色系 conic 连续单向整圈（42s/圈），宽羽化淡环
                    // 给近黑底一片缓慢流动的「星云」——低对比皮肤的第二流动源
                    SkinRing(conicColors: [
                        // 同色系但提亮（星云发光）：低α环叠在同色背景上必须靠明度差可辨
                        NSColor(srgbRed: 1.0, green: 0.32, blue: 0.72, alpha: 1),
                        NSColor(srgbRed: 0.68, green: 0.36, blue: 1.0, alpha: 1),
                        NSColor(srgbRed: 0.55, green: 0.42, blue: 1.0, alpha: 1),
                        NSColor(srgbRed: 1.0, green: 0.32, blue: 0.72, alpha: 1),
                    ], startAngleDegrees: 210, innerRadius: 0.2, outerRadius: 0.55, alpha: 0.34,
                       // 内孔透空 → 环带（m0=0 会渲成实心盘）；外径 0.55×maxDim 使环带
                       // （0.42–0.58 半径）完整落在 600×400 级面板画布内
                       maskStops: [0.18, 0.42, 0.58, 1.0],
                       rotationDegrees: [0, 360], scaleX: [1], scaleY: [1],
                       period: 42, continuous: true),
                ],
                decoration: .none, rotatingPalettes: nil)

        case .aurora:
            // 极光：青绿幕帘绕中心缓慢公转（垂落摆动 = 椭圆长轴旋转 + 公转错相）
            return SkinBackdropSpec(
                baseColors: [NSColor(srgbRed: 0.008, green: 0.028, blue: 0.02, alpha: 1),
                             NSColor(srgbRed: 0.016, green: 0.062, blue: 0.045, alpha: 1)],
                blobs: [
                    SkinBlob(innerColor: NSColor(srgbRed: 0.22, green: 0.86, blue: 0.44, alpha: 0.62),
                             midColor: NSColor(srgbRed: 0.1, green: 0.6, blue: 0.42, alpha: 0.3),
                             midLocation: 0.45,
                             center: CGPoint(x: 0.58, y: 0.4),
                             orbitRadius: CGPoint(x: 0.1, y: 0.07), orbitPeriod: 13,
                             orbitPhase: 0.8, radius: 0.62, squash: 0.62, toScale: 1.1,
                             period: 11, phase: 3, opacityRange: 0.5...0.85,
                             rotationAmplitude: 0.12,
                             orbitWobble: 0.3, hueShift: 10, huePeriod: 9),
                    SkinBlob(innerColor: NSColor(srgbRed: 0.14, green: 0.74, blue: 0.58, alpha: 0.5),
                             center: CGPoint(x: 0.24, y: 0.24),
                             orbitRadius: CGPoint(x: 0.08, y: 0.06), orbitPeriod: 16,
                             orbitDirection: -1, orbitPhase: 2.6, radius: 0.5, squash: 0.7,
                             toScale: 1.12, period: 14, phase: 7.5, opacityRange: 0.4...0.7,
                             rotationAmplitude: -0.1,
                             orbitWobble: 0.3, hueShift: -10, huePeriod: 11),
                    SkinBlob(innerColor: NSColor(srgbRed: 0.36, green: 0.92, blue: 0.55, alpha: 0.3),
                             center: CGPoint(x: 0.84, y: 0.66),
                             orbitRadius: CGPoint(x: 0.06, y: 0.09), orbitPeriod: 11,
                             orbitPhase: 4.4, radius: 0.34, toScale: 1.15, period: 9,
                             phase: 1.2, opacityRange: 0.28...0.55,
                             orbitWobble: 0.3, hueShift: 8, huePeriod: 8),
                ],
                rings: [], decoration: .none, rotatingPalettes: nil)

        case .prismaticFlow:
            // 幻彩流光（官方 WebGL 流场着色器 1:1）：三团流光绕面板中心公转
            // （28/36/44s，第三团反向）+ screen 加色 + 双静态光晕 + 双 conic 彩环 + 稀疏流星
            let flow1 = SkinBlob(innerColor: NSColor(srgbRed: 0.545, green: 0.467, blue: 0.882, alpha: 0.42),
                                 orbitRadius: CGPoint(x: 0.3, y: 0.14), orbitPeriod: 28,
                                 orbitPhase: 0.26, radius: 0.6, squash: 1.75,
                                 toScale: 1.06, period: 13, phase: 3,
                                 opacityRange: 0.42...0.42, inField: true,
                                 blendScreen: true, isFlow: true)
            let flow2 = SkinBlob(innerColor: NSColor(srgbRed: 0.376, green: 0.592, blue: 0.894, alpha: 0.4),
                                 orbitRadius: CGPoint(x: 0.26, y: 0.12), orbitPeriod: 36,
                                 orbitPhase: 1.3, radius: 0.54, squash: 1.7,
                                 toScale: 1.05, period: 16, phase: 8,
                                 opacityRange: 0.4...0.4, inField: true,
                                 blendScreen: true, isFlow: true)
            let flow3 = SkinBlob(innerColor: NSColor(srgbRed: 0.925, green: 0.588, blue: 1.0, alpha: 0.2),
                                 orbitRadius: CGPoint(x: 0.28, y: 0.1), orbitPeriod: 44,
                                 orbitDirection: -1, orbitPhase: 3.6, radius: 0.66,
                                 toScale: 1.08, period: 20, phase: 12,
                                 opacityRange: 0.2...0.2, inField: true,
                                 blendScreen: true, isFlow: true)
            let spectrum = SkinRing(
                conicColors: [
                    NSColor(srgbRed: 0.063, green: 0.886, blue: 1.0, alpha: 1),   // #10e2ff
                    NSColor(srgbRed: 0.09, green: 0.349, blue: 1.0, alpha: 1),    // #1759ff
                    NSColor(srgbRed: 0.475, green: 0.22, blue: 1.0, alpha: 1),    // #7938ff
                    NSColor(srgbRed: 1.0, green: 0.055, blue: 0.718, alpha: 1),   // #ff0eb7
                    NSColor(srgbRed: 1.0, green: 0.235, blue: 0.412, alpha: 1),   // #ff3c69
                    NSColor(srgbRed: 1.0, green: 0.608, blue: 0.184, alpha: 1),   // #ff9b2f
                    NSColor(srgbRed: 1.0, green: 0.843, blue: 0.502, alpha: 1),   // #ffd780
                    NSColor(srgbRed: 0.063, green: 0.886, blue: 1.0, alpha: 1),   // 闭环
                ],
                startAngleDegrees: 32, innerRadius: 0.16, outerRadius: 0.56, alpha: 0.96,
                maskStops: [0.15, 0.35, 0.52, 0.71],   // 官方环带羽化
                rotationDegrees: [-22, 12, 46], scaleX: [1.06, 0.95, 1.08],
                scaleY: [0.88, 1.03, 0.86],
                translations: [CGPoint(x: 0, y: 0), CGPoint(x: -0.02, y: 0.03), CGPoint(x: 0.01, y: -0.02)],
                period: 16)                            // 官方 16s alternate
            let ribbon = SkinRing(
                conicColors: [
                    NSColor(srgbRed: 0.039, green: 0.812, blue: 1.0, alpha: 1),   // #0acfff
                    NSColor(srgbRed: 0.204, green: 0.345, blue: 1.0, alpha: 1),   // #3458ff
                    NSColor(srgbRed: 0.659, green: 0.184, blue: 1.0, alpha: 1),   // #a82fff
                    NSColor(srgbRed: 1.0, green: 0.259, blue: 0.808, alpha: 1),   // #ff42ce
                    NSColor(srgbRed: 1.0, green: 0.427, blue: 0.2, alpha: 1),     // #ff6d33
                    NSColor(srgbRed: 1.0, green: 0.769, blue: 0.412, alpha: 1),   // #ffc469
                    NSColor(srgbRed: 0.039, green: 0.812, blue: 1.0, alpha: 1),   // 闭环
                ],
                startAngleDegrees: 194, innerRadius: 0.46, outerRadius: 0.62, alpha: 1,
                maskStops: [0.49, 0.54, 0.59, 0.65],   // 官方细环带
                rotationDegrees: [-30, 16], scaleX: [1.08, 0.94],
                scaleY: [0.74, 0.92],
                translations: [CGPoint(x: 0, y: 0), CGPoint(x: 0.05, y: -0.03)],
                blendScreen: true,                     // 官方 mix-blend-mode: screen
                period: 12, phase: 4)                  // 官方 12s alternate
            return SkinBackdropSpec(
                baseColors: [NSColor(srgbRed: 0.031, green: 0.028, blue: 0.086, alpha: 1),   // #080716
                             NSColor(srgbRed: 0.043, green: 0.059, blue: 0.133, alpha: 1)],  // #0b0f22
                blobs: [
                    // 官方静态光晕（halo，不公转只呼吸）
                    SkinBlob(innerColor: NSColor(srgbRed: 0.471, green: 0.408, blue: 0.902, alpha: 0.22),
                             center: CGPoint(x: 0.5, y: 1.0), radius: 0.6,
                             toScale: 1.08, period: 19, phase: 5, opacityRange: 0.8...1.0),
                    SkinBlob(innerColor: NSColor(srgbRed: 0.431, green: 0.322, blue: 0.745, alpha: 0.16),
                             center: CGPoint(x: 0.18, y: 0.22), radius: 0.5,
                             toScale: 1.06, period: 21, phase: 9, opacityRange: 0.75...1.0),
                    SkinBlob(innerColor: NSColor(srgbRed: 0.275, green: 0.431, blue: 0.824, alpha: 0.16),
                             center: CGPoint(x: 0.82, y: 0.3), radius: 0.48,
                             toScale: 1.06, period: 23, phase: 14, opacityRange: 0.75...1.0),
                    flow1, flow2, flow3,
                ],
                rings: [spectrum, ribbon],
                decoration: .meteors([
                    // 官方稀疏流星：29-43s 循环，仅 4% 时间可见
                    SkinMeteorStreak(startX: 0.28, startY: 0.86, length: 0.11, angleDegrees: -28,
                                     cycle: 29, delay: 4, flightStart: 0.01, flightEnd: 0.04),
                    SkinMeteorStreak(startX: 0.17, startY: 0.62, length: 0.11, angleDegrees: -28,
                                     cycle: 37, delay: 15, flightStart: 0.01, flightEnd: 0.04),
                    SkinMeteorStreak(startX: 0.48, startY: 0.91, length: 0.11, angleDegrees: -28,
                                     cycle: 43, delay: 26, flightStart: 0.01, flightEnd: 0.04),
                ]),
                rotatingPalettes: [
                    // 官方三团流光色（着色器同源）
                    [NSColor(srgbRed: 0.545, green: 0.467, blue: 0.882, alpha: 0.42),
                     NSColor(srgbRed: 0.376, green: 0.592, blue: 0.894, alpha: 0.4),
                     NSColor(srgbRed: 0.925, green: 0.588, blue: 1.0, alpha: 0.2)],
                    // 琥珀
                    [NSColor(srgbRed: 0.95, green: 0.6, blue: 0.2, alpha: 0.5),
                     NSColor(srgbRed: 0.9, green: 0.35, blue: 0.25, alpha: 0.45),
                     NSColor(srgbRed: 0.98, green: 0.8, blue: 0.4, alpha: 0.3)],
                    // 碧礁
                    [NSColor(srgbRed: 0.1, green: 0.75, blue: 0.6, alpha: 0.5),
                     NSColor(srgbRed: 0.15, green: 0.6, blue: 0.8, alpha: 0.45),
                     NSColor(srgbRed: 0.4, green: 0.9, blue: 0.7, alpha: 0.3)],
                    // 晚霞
                    [NSColor(srgbRed: 0.95, green: 0.35, blue: 0.5, alpha: 0.5),
                     NSColor(srgbRed: 0.85, green: 0.45, blue: 0.25, alpha: 0.45),
                     NSColor(srgbRed: 0.7, green: 0.3, blue: 0.7, alpha: 0.3)],
                    // 深海
                    [NSColor(srgbRed: 0.1, green: 0.35, blue: 0.8, alpha: 0.5),
                     NSColor(srgbRed: 0.15, green: 0.55, blue: 0.75, alpha: 0.45),
                     NSColor(srgbRed: 0.3, green: 0.4, blue: 0.95, alpha: 0.3)],
                    // 花绽
                    [NSColor(srgbRed: 0.9, green: 0.4, blue: 0.75, alpha: 0.5),
                     NSColor(srgbRed: 0.95, green: 0.55, blue: 0.55, alpha: 0.45),
                     NSColor(srgbRed: 0.75, green: 0.4, blue: 0.9, alpha: 0.3)],
                ],
                // 面板内切椭圆 80%→100%：双彩环环带主体（外缘落在此椭圆 67%–107%）基本全保留，
                // 流光/彩环到面板边缘恰好消融。官方值 40%→53%→72% 是相对 field 元素（比卡片
                // 大 72%）的最远角椭圆，换算到面板自身坐标落在面板之外；本引擎 field 容器就是
                // 面板，故直接按面板内切椭圆取值
                fieldMask: SkinBackdropSpec.FieldMask(inner: 0.80, fade: 0.20),
                vignette: [
                    // 官方 art:after 上下暗角（面板等比弱化）
                    NSColor(srgbRed: 0.031, green: 0.028, blue: 0.086, alpha: 0.55),
                    NSColor(srgbRed: 0.031, green: 0.028, blue: 0.086, alpha: 0.42),
                    NSColor(srgbRed: 0.031, green: 0.028, blue: 0.086, alpha: 0.15),
                    NSColor(srgbRed: 0.031, green: 0.028, blue: 0.086, alpha: 0.0),
                    NSColor(srgbRed: 0.031, green: 0.028, blue: 0.086, alpha: 0.6),
                ])

        case .gradient:
            // 渐变：暖色光团反向公转 + 柔光呼吸
            return SkinBackdropSpec(
                baseColors: [NSColor(srgbRed: 0.16, green: 0.05, blue: 0.08, alpha: 1),
                             NSColor(srgbRed: 0.28, green: 0.11, blue: 0.11, alpha: 1)],
                blobs: [
                    // 流动性补强（帧差 0.6–1.0）：公转提速 + 轨道放大 + 游移 + 橙↔玫红
                    // 同色系色相流动
                    SkinBlob(innerColor: NSColor(srgbRed: 1.0, green: 0.522, blue: 0.157, alpha: 0.5),
                             midColor: NSColor(srgbRed: 1.0, green: 0.141, blue: 0.494, alpha: 0.4),
                             center: CGPoint(x: 0.72, y: 0.66),
                             orbitRadius: CGPoint(x: 0.13, y: 0.09), orbitPeriod: 12,
                             orbitPhase: 1.1, radius: 0.5, toScale: 0.88, period: 16,
                             phase: 4, opacityRange: 0.4...0.6,
                             orbitWobble: 0.4, hueShift: 16, huePeriod: 8),
                    SkinBlob(innerColor: NSColor(srgbRed: 0.95, green: 0.72, blue: 0.55, alpha: 0.35),
                             center: CGPoint(x: 0.25, y: 0.35),
                             orbitRadius: CGPoint(x: 0.11, y: 0.10), orbitPeriod: 15,
                             orbitDirection: -1, orbitPhase: 3.0, radius: 0.45,
                             toScale: 1.1, period: 20, phase: 9, opacityRange: 0.35...0.55,
                             orbitWobble: 0.4, hueShift: -14, huePeriod: 10),
                ],
                rings: [], decoration: .none, rotatingPalettes: nil,
                // 底色呼吸：深暖底 ↔ 略亮略偏橙（每通道差 ≤0.08，18s 往返）
                baseColorShift: SkinBackdropSpec.BaseColorShift(
                    toColors: [NSColor(srgbRed: 0.22, green: 0.09, blue: 0.10, alpha: 1),
                               NSColor(srgbRed: 0.34, green: 0.17, blue: 0.13, alpha: 1)],
                    period: 18))

        case .ribbon:
            // 丝带·绸缎质感（丝绸配方调研）：中饱和深底 + 缎面高光带沿丝带
            // 缓慢流动（光泽随角度流动 8-20s）+ 同色系阴影晕 + 底色颜色流动
            return SkinBackdropSpec(
                baseColors: [NSColor(srgbRed: 0.52, green: 0.16, blue: 0.45, alpha: 1),   // 深粉紫
                             NSColor(srgbRed: 0.40, green: 0.13, blue: 0.52, alpha: 1)],  // 深紫
                blobs: [
                    // 缎面高光带（宽而柔的冷白粉长条——光泽载体，沿丝带流动）
                    SkinBlob(innerColor: NSColor(srgbRed: 1.0, green: 0.88, blue: 0.95, alpha: 0.8),
                             center: CGPoint(x: 0.38, y: 0.6),
                             orbitRadius: CGPoint(x: 0.14, y: 0.08), orbitPeriod: 9,
                             orbitPhase: 0.8, radius: 0.55, squash: 0.28, toScale: 1.08,
                             period: 10, phase: 2, opacityRange: 0.65...0.85,
                             rotationAmplitude: 0.35, orbitWobble: 0.25),
                    // 第二光泽带：错相位反向（绸面多处反光）
                    SkinBlob(innerColor: NSColor(srgbRed: 0.95, green: 0.8, blue: 0.98, alpha: 0.7),
                             center: CGPoint(x: 0.68, y: 0.3),
                             orbitRadius: CGPoint(x: 0.11, y: 0.09), orbitPeriod: 12,
                             orbitDirection: -1, orbitPhase: 2.6, radius: 0.48, squash: 0.32,
                             toScale: 1.1, period: 12, phase: 7, opacityRange: 0.55...0.8,
                             rotationAmplitude: -0.3, orbitWobble: 0.25),
                    // 阴影晕（同色系加深，亮面/哑面对比）
                    SkinBlob(innerColor: NSColor(srgbRed: 0.24, green: 0.06, blue: 0.2, alpha: 0.45),
                             center: CGPoint(x: 0.2, y: 0.2),
                             orbitRadius: CGPoint(x: 0.06, y: 0.05), orbitPeriod: 22,
                             orbitDirection: -1, orbitPhase: 3.4, radius: 0.5,
                             toScale: 1.1, period: 20, phase: 9, opacityRange: 0.4...0.6),
                ],
                rings: [], decoration: .none,
                rotatingPalettes: nil,
                baseAxis: .diagonal,
                baseColorShift: SkinBackdropSpec.BaseColorShift(
                    // 底色流动：深粉紫 ↔ 亮紫粉，缓慢往返（丝绸感灵魂——
                    // 缎面光泽随角度的明暗变化）
                    toColors: [NSColor(srgbRed: 0.62, green: 0.26, blue: 0.60, alpha: 1),
                               NSColor(srgbRed: 0.50, green: 0.20, blue: 0.66, alpha: 1)],
                    period: 16))

        case .wave:
            // 波浪：青色光团上下主导公转（纵向轨道大、横向小 = 起伏感），错相
            return SkinBackdropSpec(
                baseColors: [NSColor(srgbRed: 0.02, green: 0.16, blue: 0.23, alpha: 1),
                             NSColor(srgbRed: 0.03, green: 0.28, blue: 0.37, alpha: 1)],
                blobs: [
                    SkinBlob(innerColor: NSColor(srgbRed: 0.102, green: 0.847, blue: 1.0, alpha: 0.55),
                             midColor: NSColor(srgbRed: 0.153, green: 0.384, blue: 1.0, alpha: 0.4),
                             center: CGPoint(x: 0.25, y: 0.5),
                             orbitRadius: CGPoint(x: 0.04, y: 0.12), orbitPeriod: 9,
                             orbitPhase: 0.3, radius: 0.42, toScale: 1.17, period: 10,
                             phase: 1, opacityRange: 0.45...0.7,
                             orbitWobble: 0.35, hueShift: 12, huePeriod: 9),
                    SkinBlob(innerColor: NSColor(srgbRed: 0.15, green: 0.7, blue: 0.9, alpha: 0.5),
                             center: CGPoint(x: 0.55, y: 0.4),
                             orbitRadius: CGPoint(x: 0.05, y: 0.1), orbitPeriod: 12,
                             orbitDirection: -1, orbitPhase: 2.1, radius: 0.4,
                             toScale: 1.1, period: 13, phase: 5, opacityRange: 0.4...0.65,
                             orbitWobble: 0.35, hueShift: -10, huePeriod: 12),
                    SkinBlob(innerColor: NSColor(srgbRed: 0.3, green: 0.9, blue: 0.85, alpha: 0.45),
                             center: CGPoint(x: 0.82, y: 0.5),
                             orbitRadius: CGPoint(x: 0.04, y: 0.09), orbitPeriod: 14,
                             orbitPhase: 4.2, radius: 0.36, toScale: 1.12, period: 12,
                             phase: 8, opacityRange: 0.35...0.6,
                             orbitWobble: 0.35, hueShift: 10, huePeriod: 10),
                ],
                rings: [], decoration: .none, rotatingPalettes: nil)

        case .grid:
            // 网格：深紫底 + 光晕公转漂移（官方 halo 漂移语义）
            return SkinBackdropSpec(
                baseColors: [NSColor(srgbRed: 0.031, green: 0.028, blue: 0.086, alpha: 1),
                             NSColor(srgbRed: 0.09, green: 0.063, blue: 0.2, alpha: 1)],
                blobs: [
                    SkinBlob(innerColor: NSColor(srgbRed: 0.22, green: 0.13, blue: 0.38, alpha: 0.5),
                             center: CGPoint(x: 0.2, y: 0.3),
                             orbitRadius: CGPoint(x: 0.08, y: 0.06), orbitPeriod: 16,
                             orbitPhase: 1.6, radius: 0.5, toScale: 1.08, period: 14,
                             phase: 2, opacityRange: 0.5...0.85,
                             orbitWobble: 0.35, hueShift: 15, huePeriod: 9),
                    SkinBlob(innerColor: NSColor(srgbRed: 0.35, green: 0.24, blue: 0.8, alpha: 0.3),
                             center: CGPoint(x: 0.75, y: 0.65),
                             orbitRadius: CGPoint(x: 0.06, y: 0.06), orbitPeriod: 20,
                             orbitDirection: -1, orbitPhase: 3.9, radius: 0.42,
                             toScale: 1.1, period: 17, phase: 7, opacityRange: 0.4...0.7,
                             orbitWobble: 0.35, hueShift: -15, huePeriod: 11),
                ],
                rings: [],
                decoration: .grid(lineColor: NSColor(srgbRed: 0.55, green: 0.42, blue: 1.0, alpha: 0.30),
                                  spacing: 0.07, scrollPeriod: 5.0),
                rotatingPalettes: nil)

        case .stardust:
            // 星尘：靛紫光晕公转 + 闪烁星尘（紫晕辉光）
            return SkinBackdropSpec(
                baseColors: [NSColor(srgbRed: 0.031, green: 0.028, blue: 0.086, alpha: 1),
                             NSColor(srgbRed: 0.22, green: 0.13, blue: 0.38, alpha: 1)],
                blobs: [
                    // 流动性补强（帧差 0.4–0.8 原本不可感）：轨道放大提速 + 游移 +
                    // 靛↔紫↔品红同色系色相流动
                    SkinBlob(innerColor: NSColor(srgbRed: 0.42, green: 0.33, blue: 0.9, alpha: 0.5),
                             center: CGPoint(x: 0.3, y: 0.55),
                             orbitRadius: CGPoint(x: 0.12, y: 0.08), orbitPeriod: 11,
                             orbitPhase: 2.0, radius: 0.5, toScale: 1.1, period: 14,
                             phase: 3, opacityRange: 0.35...0.55,
                             orbitWobble: 0.4, hueShift: 20, huePeriod: 8),
                    SkinBlob(innerColor: NSColor(srgbRed: 0.55, green: 0.4, blue: 0.95, alpha: 0.46),
                             center: CGPoint(x: 0.74, y: 0.3),
                             orbitRadius: CGPoint(x: 0.09, y: 0.09), orbitPeriod: 14,
                             orbitDirection: -1, orbitPhase: 4.1, radius: 0.42,
                             toScale: 1.12, period: 17, phase: 9, opacityRange: 0.3...0.5,
                             orbitWobble: 0.4, hueShift: -18, huePeriod: 10),
                ],
                rings: [
                    // 星云漩涡环：靛/紫/品红 conic 连续整圈（40s），宽羽化淡环
                    SkinRing(conicColors: [
                        // 同色系提亮（星云发光）
                        NSColor(srgbRed: 0.62, green: 0.46, blue: 1.0, alpha: 1),
                        NSColor(srgbRed: 0.80, green: 0.56, blue: 1.0, alpha: 1),
                        NSColor(srgbRed: 1.0, green: 0.45, blue: 0.90, alpha: 1),
                        NSColor(srgbRed: 0.62, green: 0.46, blue: 1.0, alpha: 1),
                    ], startAngleDegrees: 40, innerRadius: 0.2, outerRadius: 0.55, alpha: 0.32,
                       // 内孔透空 → 环带（m0=0 会渲成实心盘：与同色系背景融合不可辨）
                       maskStops: [0.16, 0.40, 0.58, 1.0],
                       rotationDegrees: [0, 360], scaleX: [1], scaleY: [1],
                       period: 40, continuous: true),
                ],
                decoration: .stars(SkinStarField(
                    count: 24,
                    color: NSColor(srgbRed: 0.96, green: 0.95, blue: 1.0, alpha: 0.9),
                    glowColor: NSColor(srgbRed: 0.66, green: 0.58, blue: 1.0, alpha: 0.35),
                    durationRange: 26...62,
                    travel: CGPoint(x: -1.35, y: -0.95),
                    sizeRange: 1.6...4.6)),                  // 星等分层：亮星 4.6pt
                rotatingPalettes: nil)

        case .meteor:
            // 流星·草地仰视（用户验收）：真实夜空是深蓝而非黑——
            // 地平线 #1d3468（大气厚、散射亮）→ 天顶 #0a1230，垂直渐变下亮上暗；
            // 银河带乳白微光斜跨 + 地平线蓝白辉光 + 高层夜雾 + 6 条错峰流星
            return SkinBackdropSpec(
                baseColors: [NSColor(srgbRed: 0.114, green: 0.204, blue: 0.408, alpha: 1),   // #1d3468 地平线
                             NSColor(srgbRed: 0.039, green: 0.071, blue: 0.188, alpha: 1)],  // #0a1230 天顶
                blobs: [
                    // 银河微光带：横宽纵窄的斜带（压扁+旋转 34°），居中天区不侵天顶。
                    // 流动性补强：色相同色系流动 + 游移（构图/配色钉死不动，见契约测试）
                    SkinBlob(innerColor: NSColor(srgbRed: 0.72, green: 0.76, blue: 0.92, alpha: 0.08),
                             center: CGPoint(x: 0.38, y: 0.5),
                             orbitRadius: CGPoint(x: 0.03, y: 0.03), orbitPeriod: 30,
                             orbitPhase: 1.2, radius: 0.55, squash: 0.35, toScale: 1.06,
                             period: 26, phase: 4, opacityRange: 0.8...1.0,
                             rotationAmplitude: 0.6,
                             orbitWobble: 0.3, hueShift: 12, huePeriod: 12),
                    // 地平线蓝白辉光（大气亮带，贴底横带）
                    SkinBlob(innerColor: NSColor(srgbRed: 0.28, green: 0.46, blue: 0.85, alpha: 0.4),
                             center: CGPoint(x: 0.5, y: 0.06), radius: 0.55, squash: 0.5,
                             toScale: 1.08, period: 20, phase: 6, opacityRange: 0.7...0.95,
                             hueShift: 15, huePeriod: 10),
                    // 高层夜雾微光（缓慢公转，给天空层次，不侵天顶）
                    SkinBlob(innerColor: NSColor(srgbRed: 0.16, green: 0.26, blue: 0.58, alpha: 0.3),
                             center: CGPoint(x: 0.32, y: 0.45),
                             orbitRadius: CGPoint(x: 0.08, y: 0.05), orbitPeriod: 20,
                             orbitPhase: 2.4, radius: 0.38, toScale: 1.1, period: 18,
                             phase: 5, opacityRange: 0.5...0.8,
                             orbitWobble: 0.35, hueShift: 14, huePeriod: 11),
                ],
                rings: [],
                decoration: .meteors([
                    SkinMeteorStreak(startX: 0.82, startY: 0.86, length: 0.12, angleDegrees: -22,
                                     cycle: 8.7, delay: 4.2),
                    SkinMeteorStreak(startX: 0.94, startY: 0.62, length: 0.1, angleDegrees: -22,
                                     cycle: 10.9, delay: 2.4),
                    SkinMeteorStreak(startX: 0.54, startY: 0.9, length: 0.13, angleDegrees: -22,
                                     cycle: 13.1, delay: 9.2),
                    SkinMeteorStreak(startX: 0.72, startY: 0.32, length: 0.1, angleDegrees: -22,
                                     cycle: 9.7, delay: 6.8),
                    SkinMeteorStreak(startX: 0.4, startY: 0.74, length: 0.11, angleDegrees: -22,
                                     cycle: 14.3, delay: 4.1),
                    SkinMeteorStreak(startX: 0.92, startY: 0.42, length: 0.1, angleDegrees: -22,
                                     cycle: 11.9, delay: 8.6),
                ]),
                rotatingPalettes: nil,
                baseAxis: .vertical,   // 下（地平线亮）→ 上（天顶深）
                // 叠加装饰：原地闪烁的星点（恒星不漂移——真实星空只有大气闪烁；
                // 2–4s 眨眼周期安静地亮，与 6 条错峰流星并存）
                overlayDecoration: .stars(SkinStarField(
                    count: 20,
                    color: NSColor(srgbRed: 0.92, green: 0.94, blue: 1.0, alpha: 0.85),
                    glowColor: NSColor(srgbRed: 0.62, green: 0.70, blue: 1.0, alpha: 0.30),
                    durationRange: 16...32,
                    travel: .zero,
                    sizeRange: 1.4...3.6)))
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
