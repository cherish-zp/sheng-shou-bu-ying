import AppKit
import CoreGraphics

/// 幽灵光标（参考样式 = ZCode 幽灵光标，用户定案 2026-12-05）：
/// 蓝色圆角三角形 + 白描边 + 柔和蓝辉光，点击扩散涟漪环。
/// 本文件是纯逻辑（几何 / 调色板 / 渲染 / 涟漪 / 平滑），无副作用、便于单测；
/// 运行时（overlay 面板跟随真实指针、App 内隐藏系统指针）在 Sources/App/GhostCursor/。
///
/// **坐标约定：视觉坐标**（原点左上、y 向下——与屏幕观感/位图行序一致）。
/// 真机实证（2026-12-06）：早期实现用 CG 坐标（y 向上）定义几何却被位图行序反转，
/// 返回热点与视觉尖端偏差 (17, 15)pt，幽灵叠在真实箭头外围、真实指针露出一角
/// （用户：「鼠标的外围加了一个指针的样式，真正鼠标的外观没有改变」）。
///
/// 可行性边界（macOS 27.2.1 实测，见会话记录）：系统箭头指针的注册在
/// `com.apple.coregraphics.*` 保护前缀下，第三方进程**不能**全局替换——
/// 因此幽灵光标以「叠加跟随」实现：App 自己的窗口内隐藏真实指针（NSCursor 语义），
/// 其余场景幽灵跟随在真实指针旁。
public enum GhostCursorModel {

    /// 系统鼠标箭头轮廓（相对热点尖端，视觉坐标 y 向下；macOS 默认指针实测 13.2×21.4pt）：
    /// 尖 → 左缘下端 → 内凹 → 柄底左 → 柄底右 → 柄右上 → 右翼。
    /// 幽灵按同一轮廓**放大**绘制——「一个完整的鼠标指针」，方向/结构/覆盖与系统箭头同构
    /// （用户实证：三角形渲染像播放键▶，方向错、真实箭头露出）。
    public static let arrowOutline: [CGPoint] = [
        CGPoint(x: 0.0, y: 0.0),
        CGPoint(x: 0.6, y: 16.2),
        CGPoint(x: 4.6, y: 12.9),
        CGPoint(x: 7.2, y: 21.4),
        CGPoint(x: 10.4, y: 19.9),
        CGPoint(x: 8.2, y: 11.4),
        CGPoint(x: 13.2, y: 9.0),
    ]

    /// 画布内留白（上/左）：给白描边与辉光留空间；热点 = 箭头尖。
    public static func inset(in size: CGSize) -> CGPoint {
        CGPoint(x: size.width * 0.143, y: size.height * 0.10)
    }

    /// 箭头轮廓在画布内的缩放（保持系统箭头比例，填满可用区域）。
    public static func outlineScale(in size: CGSize) -> CGFloat {
        let ins = inset(in: size)
        return min((size.width - ins.x * 2) / 13.2, (size.height - ins.y * 2) / 21.4)
    }

    /// 鼠标指针主体路径：系统箭头 7 点轮廓按画布缩放（视觉坐标，原点左上、y 向下）。
    /// 直多边形 + 描边 round join（填充尖角锐利——与系统箭头一致）。
    public static func cursorPath(in size: CGSize) -> CGPath {
        let ins = inset(in: size)
        let scale = outlineScale(in: size)
        let path = CGMutablePath()
        for (index, point) in arrowOutline.enumerated() {
            let p = CGPoint(x: ins.x + point.x * scale, y: ins.y + point.y * scale)
            if index == 0 { path.move(to: p) } else { path.addLine(to: p) }
        }
        path.closeSubpath()
        return path
    }

    /// 热点（箭头尖在位图中的位置，视觉坐标：原点左上、y 向下）。
    public static func hotspot(in size: CGSize) -> CGPoint {
        inset(in: size)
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
        // 视觉坐标（原点左上、y 向下）→ CG 绘制坐标（原点左下、y 向上）：整幅翻转。
        // 几何/热点/位图行序三者由此统一——早期未翻转导致热点与视觉尖端错位 (17,15)pt
        ctx.translateBy(x: 0, y: size.height)
        ctx.scaleBy(x: 1, y: -1)
        let path = GhostCursorModel.cursorPath(in: size)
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

        let image = ctx.makeImage()!
        // 3) 热点 = 位图实测视觉尖端（描边外缘）：圆角会把路径顶点削掉几 pt、描边又向外
        //    扩出 ~半宽，用路径顶点当热点会让真实指针尖端露出。扫描与测试同一算法：
        //    蓝/白不透明像素中视觉最上行的最左点。
        return (image, Self.visualTip(of: image, scale: scale) ?? CGPoint(x: hotspot.x, y: hotspot.y))
    }
}

extension GhostCursorRenderer {
    /// 位图视觉尖端（图像原点左上、y 向下）：蓝/白不透明像素的「最上行最左点」。
    /// image/scale：位图与逻辑尺寸比（2x）。
    static func visualTip(of image: CGImage, scale: CGFloat) -> CGPoint? {
        let w = image.width, h = image.height
        var data = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &data, width: w, height: h, bitsPerComponent: 8,
                                  bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        // 视觉尖角 = 最上行（±2px）幽灵像素的 x 中点。形状修正（箭头 + 180° 预旋转）
        // 后最上行只剩尖端；此前取「左上角交集」会因辉光在下方左侧的低亮像素拉低 minX
        // 而把交集滤空（除零崩溃实证）。
        var minY = Int.max
        var points: [(Int, Int)] = []
        for y in 0..<h {
            for x in 0..<w {
                let i = (y * w + x) * 4
                let r = Int(data[i]), g = Int(data[i + 1]), b = Int(data[i + 2]), a = Int(data[i + 3])
                let blue = a > 100 && b > 140 && b > r + 40
                let white = a > 150 && r > 220 && g > 220 && b > 220
                guard blue || white else { continue }
                points.append((x, y))
                minY = min(minY, y)
            }
        }
        guard minY != Int.max else { return nil }
        let topRow = points.filter { $0.1 <= minY + 2 }.map(\.0)
        guard !topRow.isEmpty else { return nil }
        let midX = topRow.reduce(0, +) / topRow.count
        return CGPoint(x: CGFloat(midX) / scale, y: CGFloat(minY) / scale)
    }
}

/// 叠加层布局（视觉坐标约定）。
/// 定标结论修正（2026-12-06 二次实证）：渲染器改为视觉坐标绘制后，输出的图**视觉方向
/// 已正确**；CALayer.contents 显示**不翻转**——早期「contents 翻转」结论来自旧渲染器
/// （直接在 CG 位图上画视觉坐标路径，位图本身上下颠倒）。layerReadyImage 因此改为恒等：
/// 再翻转会把箭头倒置（真机实证：新箭头形状尖朝下、柄朝上）。
public enum GhostCursorLayout {

    /// 坐标系说明（三轮实证归纳）：
    /// 1. NSView-backed layer 与 CARenderer 的子层几何**都是视觉语义（y 向下、原点左上）**
    ///    ——AppKit 视图 backing layer 默认 isGeometryFlipped；锚点/位置/面板原点直接用
    ///    视觉坐标，不做换算。
    /// 2. `contents` 位图的**显示**相对位图行序只做**垂直镜像**（gcal3 金标准数值
    ///    实证：180° 预旋转下 y 对齐、x 被镜像到翼尖位置——排除水平镜像）。因此
    ///    `layerReadyImage` 对「视觉正立图」仅预翻垂直。
    /// 非翻转 sublayer（origin bottom-left, y 向上）：恒等图像的视觉热点 (hx, hy)
    /// （距图像顶）在该坐标系里距底 = H − hy → anchorPoint.y = (H − hy) / H。
    public static func anchorPoint(hotspot: CGPoint, ghostSize: CGSize) -> CGPoint {
        CGPoint(x: hotspot.x / ghostSize.width,
                y: (ghostSize.height - hotspot.y) / ghostSize.height)
    }

    /// 热点在面板内的位置（parent 坐标系：bottom-left, y 向上）。
    /// 恒等图像顶在面板 visual (offsetX, offsetY)；热点在图像 visual (hx, hy)；
    /// parent 坐标系 y（距底）= panelSize − (offsetY + hy)。
    public static func positionInPanel(hotspot: CGPoint, ghostSize: CGSize,
                                       panelSize: CGFloat) -> CGPoint {
        let ox = (panelSize - ghostSize.width) / 2
        let oy = (panelSize - ghostSize.height) / 2
        return CGPoint(x: ox + hotspot.x, y: panelSize - oy - hotspot.y)
    }

    /// 面板原点（视觉坐标，y 向下）：origin = mouse − 热点在面板内的位置。
    public static func panelOrigin(mouse: CGPoint, hotspotInPanel: CGPoint) -> CGPoint {
        CGPoint(x: mouse.x - hotspotInPanel.x, y: mouse.y - hotspotInPanel.y)
    }

    /// 面板 frame 原点（**AppKit** 坐标，y 向上、距屏幕底）——运行时 setFrameOrigin 用。
    /// hotspotInPanel 已是 parent（bottom-left, y 向上）坐标：同系直减即得原点。
    public static func appKitPanelOrigin(mouse: CGPoint, hotspotInPanel: CGPoint) -> CGPoint {
        CGPoint(x: mouse.x - hotspotInPanel.x, y: mouse.y - hotspotInPanel.y)
    }

    /// 热点在面板内的视觉位置（距左、距顶）——CG 空间直移管线用。
    /// hotspotInPanel 是 parent（bottom-left, y up）；CG 窗口原点语义是「左上角」、
    /// CGEvent.location 是全局 y 向下：距顶 = panelSize − 距底。
    public static func hotspotFromTopLeft(hotspotInPanel: CGPoint, panelSize: CGFloat) -> CGPoint {
        CGPoint(x: hotspotInPanel.x, y: panelSize - hotspotInPanel.y)
    }

    /// 面板原点（**CG 全局坐标**，y 向下、窗口左上角语义）——CGEventTap 回调线程
    /// CGSMoveWindow 直移用（绕过主线程/CA 提交；origin + 距左距顶热点 == 鼠标）。
    public static func cgPanelOrigin(mouseCG: CGPoint, hotspotFromTopLeft: CGPoint) -> CGPoint {
        CGPoint(x: mouseCG.x - hotspotFromTopLeft.x, y: mouseCG.y - hotspotFromTopLeft.y)
    }

    /// 供 CALayer.contents 使用的图像：恒等。
    /// 真机实证（用户拍屏）：垂直预翻让箭头在真实屏幕上倒置（尖朝下）——
    /// 真实窗口的 contents 显示不翻转，恒等即正立。
    public static func layerReadyImage(_ image: CGImage) -> CGImage? {
        image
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

    /// 参考样式的默认涟漪（对照 ghost_demo_ripple_badge 复原图；适配 64pt 面板）。
    public static let `default` = GhostRippleSpec(startRadius: 4, endRadius: 13, duration: 0.45)
}

public extension GhostCursorModel {
    /// 跟随系数：**1.0 = 零延迟**。幽灵必须与真实指针同刻同点——任何平滑滞后都会让
    /// 真实箭头从幽灵前侧露出（真机实证：静态对齐再好，快速移动时仍看到原箭头）。
    static let followFactor: CGFloat = 1.0

    /// 指数平滑插值：幽灵向真实指针收敛（factor ∈ 0...1，1 = 即时）。
    static func smoothed(_ current: CGPoint, toward target: CGPoint, factor: CGFloat) -> CGPoint {
        let f = min(max(factor, 0), 1)
        return CGPoint(x: current.x + (target.x - current.x) * f,
                       y: current.y + (target.y - current.y) * f)
    }
}
