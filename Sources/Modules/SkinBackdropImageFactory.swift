import AppKit
import CoreGraphics

/// 皮肤光斑/彩环 CGImage 预渲染工厂。
/// 背景（真机实证 2026-11-22）：macOS 26 上 CAGradientLayer 的 .radial/.conic
/// 子层在真实窗口中不渲染（.axial 正常）——面板光斑与外观卡缩略图全部消失。
/// 改用 CGContext 预渲染位图挂 layer.contents（图像渲染无层类型依赖），
/// 位置/缩放/透明度/旋转动画语义不变。
public enum SkinBackdropImageFactory {

    /// 径向光斑位图：中心 innerColor →（可选 mid 色）→ 边缘透明。
    /// - Parameters:
    ///   - pixel: 位图边长（放大挂载，256 足够柔滑）。
    public static func radialImage(inner: NSColor, mid: NSColor?, midLocation: CGFloat,
                                   pixel: CGFloat = 256) -> CGImage? {
        let size = Int(pixel)
        guard let ctx = CGContext(data: nil, width: size, height: size,
                                  bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        let center = CGPoint(x: pixel / 2, y: pixel / 2)
        var colors: [CGColor] = [inner.cgColor]
        var locations: [CGFloat] = [0]
        if let mid = mid {
            colors.append(mid.cgColor)
            locations.append(min(max(midLocation, 0.05), 0.95))
        }
        colors.append(NSColor.clear.cgColor)
        locations.append(1)

        let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                  colors: colors as CFArray,
                                  locations: locations.map { CGFloat($0) })!
        ctx.drawRadialGradient(gradient,
                               startCenter: center, startRadius: 0,
                               endCenter: center, endRadius: pixel / 2,
                               options: [])
        return ctx.makeImage()
    }

    /// field 渐隐遮罩位图（正方形）：中心不透明，inner 起线性渐隐，inner+fade 处全透明。
    /// 半径以位图内切圆为单位——配合 contentsGravity = .resize 拉伸到容器 bounds，
    /// 即成「轴比 = 容器宽高比」的椭圆（半径相对容器内切椭圆），任意宽高比都随容器自适应。
    /// 背景（真机实证）：CAGradientLayer .radial 直接作 mask 不渲染，遮罩必须走位图。
    /// - Parameters:
    ///   - inner: 全保留半径（相对容器内切椭圆，0...1）。
    ///   - fade: 渐隐带宽（同上单位，inner → inner+fade 由不透明线性降到全透明）。
    public static func fieldMaskImage(inner: CGFloat, fade: CGFloat, pixel: CGFloat = 512) -> CGImage? {
        let size = Int(pixel)
        guard size > 0, inner >= 0, fade > 0,
              let ctx = CGContext(data: nil, width: size, height: size,
                                  bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        let center = CGPoint(x: pixel / 2, y: pixel / 2)
        // 遮罩只取 alpha：白色 RGB + alpha 渐变（mask 层以 alpha 通道决定透过程度）
        let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                  colors: [NSColor.white.cgColor,
                                           NSColor.white.cgColor,
                                           NSColor.white.withAlphaComponent(0).cgColor] as CFArray,
                                  locations: [0, min(max(inner, 0), 1), min(max(inner + fade, 0), 1)])!
        ctx.drawRadialGradient(gradient,
                               startCenter: center, startRadius: 0,
                               endCenter: center, endRadius: pixel / 2,
                               options: [])
        return ctx.makeImage()
    }

    /// conic 彩环位图：逐像素渲染——角度 LUT 取色 + 径向 alpha 遮罩，一次成型。
    /// 背景（真机实证 2026-12-05）：旧实现用 720 个楔形 fillPath 模拟 conic（macOS 无
    /// drawConicGradient），相邻楔形的抗锯齿边互相欠覆盖——每 0.5° 一条暗缝（512px 圆周上
    /// 缝距 ≈1.1px，几乎每个像素受染），位图挂 layer 被缩放采样后呈现星形/编织状摩尔纹
    /// （幻彩流光环带肉眼可见的「X」接缝），同时整环 alpha 欠覆盖 ~17%（实测环带 α≈0.83，
    /// 颜色整体偏暗）。逐像素无接缝、alpha 恰为遮罩值；512px 优化构建 ~7ms、调试构建 ~76ms。
    /// - Parameters:
    ///   - conicColors: 首尾相接的环带色。
    ///   - startAngleDegrees: conic 起始角（0 = 数学 +x 轴，逆时针，CG 语义）。
    ///   - maskStops: [透明起, 黑, 黑, 透明止]（相对半径，官方羽化值）。
    public static func conicRingImage(conicColors: [NSColor], startAngleDegrees: CGFloat,
                                      maskStops: [CGFloat], pixel: CGFloat = 512) -> CGImage? {
        let size = Int(pixel)
        guard size > 0, conicColors.count >= 2, maskStops.count == 4 else { return nil }
        let m0 = maskStops[0], m1 = maskStops[1], m2 = maskStops[2], m3 = maskStops[3]

        // 角度 → 颜色 LUT（4096 档，conic 从 startAngle 逆时针一周）
        let lutCount = 4096
        var lut = [(UInt8, UInt8, UInt8, UInt8)](repeating: (0, 0, 0, 0), count: lutCount)
        let rgbColors = conicColors.map { $0.usingColorSpace(.deviceRGB)! }
        for i in 0..<lutCount {
            let color = Self.interpolate(rgbColors, at: CGFloat(i) / CGFloat(lutCount))
            lut[i] = (UInt8(color.redComponent * 255), UInt8(color.greenComponent * 255),
                      UInt8(color.blueComponent * 255), UInt8(color.alphaComponent * 255))
        }

        let half = CGFloat(size) / 2
        let start = startAngleDegrees * .pi / 180
        var data = [UInt8](repeating: 0, count: size * size * 4)
        for row in 0..<size {
            // 内存首行 = 图像顶部：CG y = size − 1 − row（CG 坐标原点左下）
            let dy = CGFloat(size - 1 - row) + 0.5 - half
            for column in 0..<size {
                let dx = CGFloat(column) + 0.5 - half
                // 角度归一化必须用 floor：atan2 − start 可低至 −π−2π（startAngleDegrees
                // 最大 194°），「负则加一圈」只够一圈——实测幻彩丝带环（194°）有 8117 个
                // 像素归一化后仍为负，LUT 负索引直接 Index out of range（真机实证）
                var t = (atan2(dy, dx) - start) / (2 * .pi)
                t -= t.rounded(.down)                      // ∈ [0, 1)，任意 startAngle 成立
                let color = lut[min(Int(t * CGFloat(lutCount)), lutCount - 1)]
                let r = hypot(dx, dy) / half
                // 径向 alpha 遮罩四段：内孔透空 → 线性升 → 全保留 → 线性降 → 透空
                var alpha: CGFloat
                if r <= m0 || r >= m3 {
                    alpha = 0
                } else if r < m1 {
                    alpha = (r - m0) / (m1 - m0)
                } else if r <= m2 {
                    alpha = 1
                } else {
                    alpha = 1 - (r - m2) / (m3 - m2)
                }
                let a = alpha * CGFloat(color.3) / 255     // 含颜色自身 alpha
                let i = (row * size + column) * 4
                data[i] = UInt8(CGFloat(color.0) * a)      // premultipliedLast
                data[i + 1] = UInt8(CGFloat(color.1) * a)
                data[i + 2] = UInt8(CGFloat(color.2) * a)
                data[i + 3] = UInt8(a * 255)
            }
        }
        let bitmap = CGContext(data: &data, width: size, height: size, bitsPerComponent: 8,
                               bytesPerRow: size * 4, space: CGColorSpaceCreateDeviceRGB(),
                               bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        return bitmap?.makeImage()
    }

    /// 色环插值：colors 首尾相接均匀分布，t∈[0,1) 线性取色。
    private static func interpolate(_ colors: [NSColor], at t: CGFloat) -> NSColor {
        let clamped = min(max(t, 0), 0.999999)
        let scaled = clamped * CGFloat(colors.count - 1)
        let index = min(Int(scaled), colors.count - 2)
        let frac = scaled - CGFloat(index)
        let a = colors[index].usingColorSpace(.deviceRGB)!
        let b = colors[index + 1].usingColorSpace(.deviceRGB)!
        return NSColor(srgbRed: a.redComponent + (b.redComponent - a.redComponent) * frac,
                       green: a.greenComponent + (b.greenComponent - a.greenComponent) * frac,
                       blue: a.blueComponent + (b.blueComponent - a.blueComponent) * frac,
                       alpha: a.alphaComponent + (b.alphaComponent - a.alphaComponent) * frac)
    }
}
