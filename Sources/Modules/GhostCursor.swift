import AppKit
import CoreGraphics

/// 幽灵光标（参考样式 = ZCode 幽灵光标，用户定案 2026-12-05）：
/// 蓝色圆角三角形 + 白描边 + 柔和蓝辉光，点击扩散涟漪环。
/// 本文件是纯逻辑（几何 / 调色板 / 渲染 / 涟漪 / 平滑），无副作用、便于单测；
/// 运行时（overlay 面板跟随真实指针、App 内隐藏系统指针）在 Sources/App/GhostCursor/。
///
/// 可行性边界（macOS 27.2.1 实测，见会话记录）：系统箭头指针的注册在
/// `com.apple.coregraphics.*` 保护前缀下，第三方进程**不能**全局替换——
/// 因此幽灵光标以「叠加跟随」实现：App 自己的窗口内隐藏真实指针（NSCursor 语义），
/// 其余场景幽灵跟随在真实指针旁。
public enum GhostCursorModel {

    /// 三角形主体路径（圆角，尖朝左上、主体向右下延伸——参考样式构图）。
    /// 归一化坐标：size 内边距 12%（辉光描边留白），热点 = 尖端。
    public static func trianglePath(in size: CGSize) -> CGPath {
        let inset = min(size.width, size.height) * 0.12
        let w = size.width - inset * 2, h = size.height - inset * 2
        // 三个顶点：尖端（热点）在左上；底边两点构成向右下的直角三角（带圆角）
        let tip = CGPoint(x: inset + w * 0.06, y: inset + h * 0.30)
        let bottom = CGPoint(x: inset + w * 0.34, y: inset + h * 0.88)
        let back = CGPoint(x: inset + w * 0.80, y: inset + h * 0.52)
        let radius = min(w, h) * 0.10
        // 尖端圆角取小值：可见尖端紧贴热点顶点（主体两角正常圆角）
        return roundedPath(for: [tip, bottom, back], radii: [radius * 0.3, radius, radius])
    }

    /// 热点（真实指针尖端在位图中的位置，CG 坐标原点左下）。
    public static func hotspot(in size: CGSize) -> CGPoint {
        let inset = min(size.width, size.height) * 0.12
        let w = size.width - inset * 2, h = size.height - inset * 2
        return CGPoint(x: inset + w * 0.06, y: inset + h * 0.30)
    }

    /// 折线圆角化：每顶点处用二次贝塞尔切圆角（三点闭合路径，圆角可逐点指定）。
    private static func roundedPath(for points: [CGPoint], radii: [CGFloat]) -> CGPath {
        let path = CGMutablePath()
        let n = points.count
        for i in 0..<n {
            let prev = points[(i - 1 + n) % n], cur = points[i], next = points[(i + 1) % n]
            let toPrev = CGPoint(x: prev.x - cur.x, y: prev.y - cur.y)
            let toNext = CGPoint(x: next.x - cur.x, y: next.y - cur.y)
            let lenPrev = hypot(toPrev.x, toPrev.y), lenNext = hypot(toNext.x, toNext.y)
            let radius = radii[i % radii.count]
            let r = min(radius, lenPrev / 2, lenNext / 2)
            let a = CGPoint(x: cur.x + toPrev.x / lenPrev * r, y: cur.y + toPrev.y / lenPrev * r)
            let b = CGPoint(x: cur.x + toNext.x / lenNext * r, y: cur.y + toNext.y / lenNext * r)
            if i == 0 { path.move(to: a) } else { path.addLine(to: a) }
            path.addQuadCurve(to: b, control: cur)
        }
        path.closeSubpath()
        return path
    }
}

/// 参考样式色板：蓝色主体 + 白描边 + 蓝辉光。
public struct GhostCursorPalette: Equatable {
    public let fill: NSColor
    public let outline: NSColor
    public let glow: NSColor
    /// 描边宽度（相对 min(宽,高)）。
    public let outlineWidth: CGFloat
    /// 辉光半径（相对 min(宽,高)）。
    public let glowRadius: CGFloat

    public init(fill: NSColor, outline: NSColor, glow: NSColor,
                outlineWidth: CGFloat = 0.10, glowRadius: CGFloat = 0.18) {
        self.fill = fill
        self.outline = outline
        self.glow = glow
        self.outlineWidth = outlineWidth
        self.glowRadius = glowRadius
    }

    /// ZCode 幽灵光标取色（对照 /tmp/zc_ghost 复原图实测采样）。
    public static let `default` = GhostCursorPalette(
        fill: NSColor(srgbRed: 0.24, green: 0.52, blue: 1.0, alpha: 1),
        outline: NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 1),
        glow: NSColor(srgbRed: 0.42, green: 0.62, blue: 1.0, alpha: 0.85),
        outlineWidth: 0.10, glowRadius: 0.18)
}

/// 幽灵光标位图渲染（CGContext：辉光 shadow → 蓝色填充 → 白描边）。
public enum GhostCursorRenderer {

    /// 渲染位图；返回（图像, 热点）。overlay 面板按热点对齐真实指针。
    public static func image(size: CGSize, palette: GhostCursorPalette = .default,
                             scale: CGFloat = 2) -> (CGImage, CGPoint)? {
        let w = Int(size.width * scale), h = Int(size.height * scale)
        guard w > 0, h > 0,
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        let minDim = min(size.width, size.height)
        ctx.scaleBy(x: scale, y: scale)
        let path = GhostCursorModel.trianglePath(in: size)
        let hotspot = GhostCursorModel.hotspot(in: size)

        // 1) 柔和辉光：以描边路径的 shadow 展开（一次描边同时画出白边与外圈辉光）
        ctx.setShadow(offset: .zero, blur: palette.glowRadius * minDim,
                      color: palette.glow.cgColor)
        ctx.setStrokeColor(palette.outline.cgColor)
        ctx.setLineWidth(palette.outlineWidth * minDim)
        ctx.setLineJoin(.round)
        ctx.addPath(path)
        ctx.strokePath()
        ctx.setShadow(offset: .zero, blur: 0, color: nil)   // 关掉 shadow（CGContext 无 clearShadow）

        // 2) 蓝色主体（盖在描边内侧之上）
        ctx.addPath(path)
        ctx.setFillColor(palette.fill.cgColor)
        ctx.fillPath()

        return (ctx.makeImage()!, CGPoint(x: hotspot.x, y: hotspot.y))
    }
}

/// 点击涟漪规格：半径线性扩张、透明度快起慢落包络（参考样式：细白圈扩散后消失）。
public struct GhostRippleSpec {
    public let startRadius: CGFloat
    public let endRadius: CGFloat
    public let duration: TimeInterval

    public init(startRadius: CGFloat, endRadius: CGFloat, duration: TimeInterval) {
        self.startRadius = startRadius
        self.endRadius = endRadius
        self.duration = duration
    }

    /// 半径（t ∈ 0...1，超界截断）。
    public func radius(at t: Double) -> CGFloat {
        let clamped = min(max(t, 0), 1)
        return startRadius + (endRadius - startRadius) * CGFloat(clamped)
    }

    /// 透明度包络：0 → 0.9（前 30%）→ 0（线性回落）。
    public func opacity(at t: Double) -> Double {
        let clamped = min(max(t, 0), 1)
        if clamped <= 0.3 { return clamped / 0.3 * 0.9 }
        return (1 - (clamped - 0.3) / 0.7) * 0.9
    }

    /// 参考样式的默认涟漪（对照 ghost_demo_ripple_badge 复原图）。
    public static let `default` = GhostRippleSpec(startRadius: 6, endRadius: 26, duration: 0.45)
}

public extension GhostCursorModel {
    /// 指数平滑插值：幽灵向真实指针收敛（factor ∈ 0...1，1 = 即时）。
    static func smoothed(_ current: CGPoint, toward target: CGPoint, factor: CGFloat) -> CGPoint {
        let f = min(max(factor, 0), 1)
        return CGPoint(x: current.x + (target.x - current.x) * f,
                       y: current.y + (target.y - current.y) * f)
    }
}
