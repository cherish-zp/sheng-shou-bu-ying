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

    /// conic 彩环位图：conic 渐变整圆 + 径向 alpha 遮罩（官方环带四段 stops）。
    /// - Parameters:
    ///   - conicColors: 首尾相接的环带色。
    ///   - startAngleDegrees: conic 起始角（0 = 数学 +x 轴，逆时针，CG 语义）。
    ///   - maskStops: [透明起, 黑, 黑, 透明止]（相对半径，官方羽化值）。
    public static func conicRingImage(conicColors: [NSColor], startAngleDegrees: CGFloat,
                                      maskStops: [CGFloat], pixel: CGFloat = 512) -> CGImage? {
        let size = Int(pixel)
        guard size > 0, conicColors.count >= 2, maskStops.count == 4,
              let ctx = CGContext(data: nil, width: size, height: size,
                                  bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        let center = CGPoint(x: pixel / 2, y: pixel / 2)
        let radius = pixel / 2

        // 1. conic 整圆——macOS 无 drawConicGradient（iOS 专属），720 楔形分段模拟
        let segments = 720
        let startAngle = startAngleDegrees * .pi / 180
        for i in 0..<segments {
            let t0 = CGFloat(i) / CGFloat(segments)
            let t1 = CGFloat(i + 1) / CGFloat(segments)
            let color = Self.interpolate(conicColors, at: (t0 + t1) / 2)
            let a0 = startAngle + t0 * 2 * .pi
            let a1 = startAngle + t1 * 2 * .pi
            ctx.setFillColor(color.cgColor)
            ctx.move(to: center)
            ctx.addLine(to: CGPoint(x: center.x + radius * cos(a0),
                                    y: center.y + radius * sin(a0)))
            ctx.addLine(to: CGPoint(x: center.x + radius * cos(a1),
                                    y: center.y + radius * sin(a1)))
            ctx.closePath()
            ctx.fillPath()
        }

        // 2. 径向 alpha 遮罩（destinationIn 乘法）：环带四段
        let mask = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                              colors: [NSColor.clear.cgColor,
                                       NSColor.black.cgColor,
                                       NSColor.black.cgColor,
                                       NSColor.clear.cgColor] as CFArray,
                              locations: maskStops.map { CGFloat($0) })!
        ctx.setBlendMode(.destinationIn)
        ctx.drawRadialGradient(mask,
                               startCenter: center, startRadius: 0,
                               endCenter: center, endRadius: radius,
                               options: [])
        return ctx.makeImage()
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
