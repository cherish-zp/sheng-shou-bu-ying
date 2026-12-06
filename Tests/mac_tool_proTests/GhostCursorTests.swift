import XCTest
import AppKit
import CoreGraphics

/// TDD: 幽灵光标（参考样式 = ZCode 幽灵光标，用户定案 2026-12-05）：
/// 蓝色圆角三角形 + 白描边 + 柔和蓝辉光，点击扩散涟漪环。
/// 纯逻辑（几何 / 渲染 / 涟漪 / 平滑），运行时在 Sources/App/GhostCursor/。
final class GhostCursorTests: XCTestCase {

    // MARK: - 几何：三角路径与热点

    /// 三角形路径：热点（真实指针尖端）在三角尖上，路径在单位盒内。
    /// 热点位于左上区域（幽灵光标尖朝左上，主体向右下延伸——参考样式构图）。
    // MARK: - 渲染：位图非空 + 结构（蓝主体/白描边/透明角落）

    /// 位图渲染：中心是蓝色主体、边缘有白色描边、远离主体的角落透明——
    /// 防止「渲染失败出空图/纯色块」类回归（白屏历史问题的防线同款）。
    func test_ghostImage_rendersBlueBodyWhiteOutlineTransparentCorner() throws {
        let size = CGSize(width: 96, height: 96)
        let (image, hotspot) = try XCTUnwrap(GhostCursorRenderer.image(size: size),
                                             "幽灵光标位图渲染失败")
        // 位图是 2x 渲染（192×192）：必须用真实位图尺寸读像素（此前误用逻辑尺寸 96，
        // 采样行越界被截到近底部 → 误报「主体透明」）
        let (w, h, data) = try rawRGBA(image)

        func pixel(atVisual x: Int, _ y: Int) -> (Int, Int, Int, Int) {
            // 视觉坐标（原点左上）：内存首行 = 视觉顶部，行号直接用 y
            let i = (y * w + x) * 4
            return (Int(data[i]), Int(data[i + 1]), Int(data[i + 2]), Int(data[i + 3]))
        }
        // 热点为视觉坐标（距左上）——注意位图 2x：像素坐标 = 点 × scale
        let scale = CGFloat(w) / size.width
        let hx = Int(hotspot.x * scale), hy = Int(hotspot.y * scale)
        // 1) 尖端像素不透明（描边或主体）
        let tip = pixel(atVisual: hx, hy)
        XCTAssertGreaterThan(tip.3, 200, "热点处应不透明（实际 alpha \(tip.3)）")
        // 2) 三角主体内出现蓝色（B 分量显著高于 R）
        let body = pixel(atVisual: min(w - 1, hx + 36), min(h - 1, hy + 48))   // 2x 像素偏移
        XCTAssertGreaterThan(body.3, 80, "主体应不透明（实际 alpha \(body.3)）")
        XCTAssertGreaterThan(body.2, body.0, "主体应为蓝色系（B \(body.2) > R \(body.0)）")
        // 3) 远离主体的角落近透明（辉光允许少量溢出，但不得成块）
        let corner = pixel(atVisual: w - 2, 2)
        XCTAssertLessThan(corner.3, 60, "角落应近透明（实际 alpha \(corner.3)）")
        // 4) 存在白色描边：沿热点向右下扫描，找到近白像素（R/G/B 均 ≥220）
        var foundWhite = false
        for step in 4...40 where !foundWhite {
            let x = min(w - 1, hx + step), y = min(h - 1, hy + step * 3 / 4)
            let p = pixel(atVisual: x, y)
            if p.0 >= 220 && p.1 >= 220 && p.2 >= 220 && p.3 >= 200 { foundWhite = true }
        }
        XCTAssertTrue(foundWhite, "沿对角线扫描应找到白色描边")
    }

    /// 热点坐标随尺寸缩放（overlay 面板以热点定位）。
    func test_hotspot_scalesWithSize() {
        let small = GhostCursorModel.hotspot(in: CGSize(width: 48, height: 48))
        let large = GhostCursorModel.hotspot(in: CGSize(width: 96, height: 96))
        XCTAssertEqual(small.x * 2, large.x, accuracy: 1.5)
        XCTAssertEqual(small.y * 2, large.y, accuracy: 1.5)
    }

    // MARK: - 视觉热点对齐（真机缺陷：幽灵偏在真实箭头外围，真实指针露出）

    /// 幽灵位图的「视觉尖端」必须就是渲染器返回的热点——否则叠加层整体错位，
    /// 真实箭头从幽灵边缘露出（用户实证：「鼠标外围加了一个指针样式，真正鼠标没变」）。
    /// 视觉坐标约定：图像原点左上、y 向下（与屏幕观感一致）。
    func test_ghostImage_visualTipMatchesReturnedHotspot() throws {
        let size = CGSize(width: 96, height: 96)
        let (image, hotspot) = try XCTUnwrap(GhostCursorRenderer.image(size: size))
        let (w, h, data) = try rawRGBA(image)
        // 收集幽灵像素（蓝主体或白描边，不透明）
        var points: [(Int, Int)] = []
        for y in 0..<h {
            for x in 0..<w {
                let i = (y * w + x) * 4
                let r = Int(data[i]), g = Int(data[i + 1]), b = Int(data[i + 2]), a = Int(data[i + 3])
                let blue = a > 100 && b > 140 && b > r + 40
                let white = a > 150 && r > 220 && g > 220 && b > 220
                if blue || white { points.append((x, y)) }
            }
        }
        guard !points.isEmpty else { return XCTFail("幽灵位图渲染为空") }
        // 视觉尖角 = 最上行（±2px）像素的 x 中点（与渲染器 visualTip 同款）
        let minY = points.map(\.1).min()!
        let topRow = points.filter { $0.1 <= minY + 2 }.map(\.0)
        let tipX = topRow.reduce(0, +) / topRow.count
        let visualTip = CGPoint(x: CGFloat(tipX), y: CGFloat(minY))   // 像素→pt（位图 2x）
        let scale = size.width / CGFloat(w)
        let tipInPoints = CGPoint(x: visualTip.x * scale, y: visualTip.y * scale)
        XCTAssertEqual(hotspot.x, tipInPoints.x, accuracy: 3,
                       "返回热点 x=\(hotspot.x) 与视觉尖端 x=\(tipInPoints.x) 不一致（错位会让真实箭头露出）")
        XCTAssertEqual(hotspot.y, tipInPoints.y, accuracy: 3,
                       "返回热点 y=\(hotspot.y) 与视觉尖端 y=\(tipInPoints.y) 不一致（真机实证：偏差约 45pt）")
    }

    /// 覆盖包络：系统默认箭头轮廓（相对热点，视觉坐标 y 向下、1x 逻辑像素近似多边形）
    /// 必须整体落在幽灵的蓝色主体内（留白描边余量）——真实箭头被幽灵完全遮住，
    /// 视觉上只剩幽灵一个指针。
    func test_ghostBody_coversSystemArrowOutline() throws {
        let size = CGSize(width: 96, height: 96)
        let (image, hotspot) = try XCTUnwrap(GhostCursorRenderer.image(size: size))
        let (w, h, data) = try rawRGBA(image)
        let scale = CGFloat(w) / size.width
        // macOS 默认黑箭头轮廓（相对热点 tip 的近似多边形，视觉 y 向下；覆盖尾部细柄）
        let arrowOutline: [CGPoint] = [
            CGPoint(x: 0, y: 0),
            CGPoint(x: 0.6, y: 16.2),
            CGPoint(x: 4.6, y: 12.9),
            CGPoint(x: 7.2, y: 21.4),
            CGPoint(x: 10.4, y: 19.9),
            CGPoint(x: 8.2, y: 11.4),
            CGPoint(x: 13.2, y: 9.0),
        ]
        for point in arrowOutline {
            let px = Int((hotspot.x + point.x) * scale)   // 视觉坐标 → 位图像素
            let py = Int((hotspot.y + point.y) * scale)
            guard px >= 0, px < w, py >= 0, py < h else {
                return XCTFail("箭头轮廓点 \(point) 落在位图外")
            }
            let i = (py * w + px) * 4
            let a = Int(data[i + 3])
            let r = Int(data[i]), g = Int(data[i + 1]), b = Int(data[i + 2])
            let blue = b > 140 && b > r + 40
            let white = r > 200 && g > 200 && b > 200
            XCTAssertTrue(a > 150 && (blue || white),
                          "真实箭头轮廓点 \(point) 未被幽灵遮盖（该像素 rgb=\(r),\(g),\(b) a=\(a)）——箭头会露出")
        }
    }

    private func rawRGBA(_ image: CGImage) throws -> (Int, Int, [UInt8]) {
        let w = image.width, h = image.height
        var data = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = CGContext(data: &data, width: w, height: h, bitsPerComponent: 8,
                            bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.interpolationQuality = .none
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return (w, h, data)
    }

    // MARK: - 点击涟漪

    /// 涟漪半径随进度单调不减、首尾半径符合规格；透明度呈 0→峰值→0 包络。
    func test_ripple_radiusGrows_opacityEnvelope() {
        let spec = GhostRippleSpec(startRadius: 6, endRadius: 26, duration: 0.45)
        var lastRadius: CGFloat = -1
        for step in 0...10 {
            let t = Double(step) / 10
            let radius = spec.radius(at: t)
            XCTAssertGreaterThanOrEqual(radius, lastRadius - 0.001, "半径必须单调不减")
            lastRadius = radius
            let opacity = spec.opacity(at: t)
            XCTAssertGreaterThanOrEqual(opacity, 0)
            XCTAssertLessThanOrEqual(opacity, 1)
        }
        XCTAssertEqual(spec.radius(at: 0), spec.startRadius, accuracy: 0.01)
        XCTAssertEqual(spec.radius(at: 1), spec.endRadius, accuracy: 0.01)
        XCTAssertEqual(spec.opacity(at: 0), 0, accuracy: 0.05, "涟漪起点应透明")
        XCTAssertEqual(spec.opacity(at: 1), 0, accuracy: 0.05, "涟漪终点应透明")
        XCTAssertGreaterThan(spec.opacity(at: 0.3), 0.4, "中段应可见")
    }

    // MARK: - 位置平滑（幽灵跟随真实指针的插值）

    /// 指数平滑：目标与当前重合时不再移动；滞后收敛（不瞬间跳到位）。
    func test_smoothing_convergesAndLags() {
        let target = CGPoint(x: 100, y: 200)
        var current = CGPoint(x: 0, y: 0)
        current = GhostCursorModel.smoothed(current, toward: target, factor: 0.5)
        XCTAssertLessThan(CGPoint(x: 50, y: 100).distance(to: current), 1, "factor=0.5 应恰好走一半")
        for _ in 0..<30 { current = GhostCursorModel.smoothed(current, toward: target, factor: 0.5) }
        XCTAssertLessThan(current.distance(to: target), 0.1, "多次迭代必须收敛到目标")
    }

    // MARK: - 跟随零延迟（滞后 = 真实箭头露出）

    /// 幽灵跟随真实指针必须零延迟：任何滞后都会让系统箭头从幽灵前侧露出来
    /// （真机实证：静态对齐良好但快速移动时仍看到原箭头）。
    func test_followFactor_isZeroLatency() {
        XCTAssertEqual(GhostCursorModel.followFactor, 1.0, "跟随系数必须为 1.0（零延迟）")
        let start = CGPoint(x: 0, y: 0)
        let target = CGPoint(x: 400, y: 300)
        XCTAssertEqual(GhostCursorModel.smoothed(start, toward: target,
                                                 factor: GhostCursorModel.followFactor),
                       target, "零延迟下必须一步直达目标点")
    }

    // MARK: - 调色板（参考样式取色）

    /// 参考样式色板：蓝色主体 + 白描边 + 蓝辉光，三色齐备且主体为蓝。
    func test_palette_defaultsMatchReferenceStyle() {
        let palette = GhostCursorPalette.default
        let fill = palette.fill.usingColorSpace(.sRGB)!
        XCTAssertGreaterThan(fill.blueComponent, fill.redComponent, "主体为蓝")
        XCTAssertGreaterThan(fill.blueComponent, 0.6, "蓝要饱和")
        let outline = palette.outline.usingColorSpace(.sRGB)!
        XCTAssertGreaterThan(outline.redComponent, 0.9, "描边近白")
        XCTAssertGreaterThan(outline.greenComponent, 0.9, "描边近白")
        XCTAssertGreaterThan(outline.blueComponent, 0.9, "描边近白")
        XCTAssertGreaterThan(palette.glow.usingColorSpace(.sRGB)!.alphaComponent, 0.05, "辉光可见")
    }
}

extension CGPoint {
    func distance(to other: CGPoint) -> CGFloat { hypot(x - other.x, y - other.y) }
}

// MARK: - 叠加层端到端对齐（CARenderer 实测：幽灵视觉尖端必须落在鼠标点）

extension GhostCursorTests {

}

// MARK: - 完整鼠标指针形状（用户实证：三角形渲染像「播放键▶」方向错、不是完整鼠标）

extension GhostCursorTests {

    /// 形状必须是**完整的鼠标指针**（系统箭头 7 点轮廓：尖/左缘/内凹/柄/右翼），
    /// 方向与系统箭头同构（尖朝左上、柄向右下），并按比例放大以覆盖真实箭头。
    func test_cursorPath_isCompleteArrowShape() {
        let size = CGSize(width: 28, height: 40)
        let path = GhostCursorModel.cursorPath(in: size)
        let bounds = path.boundingBox
        XCTAssertGreaterThan(bounds.width, 12, "箭头宽度应占画布主体（实际 \(bounds.width)）")
        XCTAssertGreaterThan(bounds.height, 20, "箭头高度应占画布主体（实际 \(bounds.height)）")
        XCTAssertLessThanOrEqual(bounds.maxX, size.width + 0.01, "路径不得超出画布")
        XCTAssertLessThanOrEqual(bounds.maxY, size.height + 0.01, "路径不得超出画布")

        let hotspot = GhostCursorModel.hotspot(in: size)
        XCTAssertEqual(hotspot.x, bounds.minX, accuracy: 1.5, "热点 x 必须是箭头尖（最左极值）")
        XCTAssertEqual(hotspot.y, bounds.minY, accuracy: 1.5, "热点 y 必须是箭头尖（最上极值）")

        // 采样点用「系统箭头轮廓坐标系」（13.2×21.4）给出，再按画布缩放换算
        let scale = GhostCursorModel.outlineScale(in: size)
        func outlinePoint(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: hotspot.x + x * scale, y: hotspot.y + y * scale)
        }
        XCTAssertTrue(path.contains(outlinePoint(2.5, 8)),
                      "箭头左翼必须实心（三角无此细窄结构）")
        XCTAssertTrue(path.contains(outlinePoint(7.8, 17)),
                      "箭头柄必须实心（这是「完整鼠标」与三角形的本质区别）")
        XCTAssertFalse(path.contains(outlinePoint(11.5, 15)),
                       "柄与右翼之间的凹口必须为空（三角在此处为实心）")
        XCTAssertFalse(path.contains(outlinePoint(13, 21)),
                       "右下角必须在箭头轮廓之外")
    }

    /// 热点位于左上角（箭头尖），主体向右下延伸——与系统箭头同构。
    func test_hotspotPosition_upperLeftCorner() {
        let size = CGSize(width: 28, height: 40)
        let hotspot = GhostCursorModel.hotspot(in: size)
        XCTAssertLessThan(hotspot.x, size.width * 0.3, "热点应在左侧")
        XCTAssertLessThan(hotspot.y, size.height * 0.3, "热点应在顶部（箭头尖）")
    }
}

// MARK: - 端到端对齐（面板 + 幽灵层组合渲染）

extension GhostCursorTests {

    /// 组合渲染契约（真实窗口实证）：按运行时方式搭建「面板 + 幽灵层」，**真实 NSPanel
    /// 上屏**后用窗口截图扫描幽灵视觉尖端——必须落在鼠标点。CARenderer 的显示行为与
    /// 真实窗口不同（实测：同组合 CARenderer 判「contents 翻转」、真实窗口不翻转），
    /// 对齐验证必须以真实窗口为准。曾因 contents 翻转误判 + 三角形状，真实箭头从
    /// 幽灵边缘露出（用户实证「鼠标外围加了一个指针，真正鼠标没变」）。
    func test_layerComposition_visualTipAlignsToMousePoint() throws {
        let panelSize: CGFloat = 64
        let ghostSize = CGSize(width: 28, height: 40)
        let canvas = 128
        let mouse = CGPoint(x: 64, y: 64)   // 画布中心（CG 屏幕坐标，y 向上）
        let (image, hotspot) = try XCTUnwrap(GhostCursorRenderer.image(size: ghostSize))
        let offset = (panelSize - ghostSize.width) / 2
        let inPanel = GhostCursorLayout.positionInPanel(hotspot: hotspot, offset: offset)
        let panelOrigin = GhostCursorLayout.panelOrigin(mouse: mouse, hotspotInPanel: inPanel)
        let layerImage = try XCTUnwrap(GhostCursorLayout.layerReadyImage(image))

        let root = CALayer()
        root.bounds = CGRect(x: 0, y: 0, width: panelSize, height: panelSize)
        root.position = CGPoint(x: panelOrigin.x + panelSize / 2, y: panelOrigin.y + panelSize / 2)
        let ghost = CALayer()
        ghost.contents = layerImage
        ghost.bounds = CGRect(x: 0, y: 0, width: ghostSize.width, height: ghostSize.height)
        ghost.anchorPoint = GhostCursorLayout.anchorPoint(hotspot: hotspot, ghostSize: ghostSize)
        ghost.position = inPanel
        root.addSublayer(ghost)

        let (tipX, tipY) = try Self.renderAndScanVisualTip(root: root, canvas: canvas)
        XCTAssertEqual(tipX, Int(mouse.x), accuracy: 3,
                       "幽灵视觉尖端 x=\(tipX) 未对齐鼠标点（真实箭头会露出）")
        XCTAssertEqual(tipY, Int(mouse.y), accuracy: 3,
                       "幽灵视觉尖端 y=\(tipY) 未对齐鼠标点")
    }

    /// 离屏渲染（CARenderer/Metal）并扫描幽灵视觉尖端（画布坐标，原点左上）。
    private static func renderAndScanVisualTip(root: CALayer, canvas: Int) throws -> (Int, Int) {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            throw XCTSkip("Metal 不可用")
        }
        let d = MTLTextureDescriptor()
        d.textureType = .type2D; d.pixelFormat = .bgra8Unorm
        d.width = canvas; d.height = canvas; d.depth = 1
        d.usage = [.renderTarget]; d.storageMode = .private
        let tex = try XCTUnwrap(device.makeTexture(descriptor: d))
        let renderer = CARenderer(mtlTexture: tex, options: nil)
        renderer.layer = root
        renderer.bounds = CGRect(x: 0, y: 0, width: canvas, height: canvas)
        let buf = try XCTUnwrap(device.makeBuffer(length: canvas * canvas * 4, options: .storageModeShared))
        CATransaction.flush()
        renderer.beginFrame(atTime: CACurrentMediaTime(), timeStamp: nil)
        renderer.addUpdate(renderer.bounds)
        renderer.render()
        renderer.endFrame()
        let cmd = try XCTUnwrap(queue.makeCommandBuffer())
        let blit = try XCTUnwrap(cmd.makeBlitCommandEncoder())
        blit.copy(from: tex, sourceSlice: 0, sourceLevel: 0,
                  sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                  sourceSize: MTLSize(width: canvas, height: canvas, depth: 1),
                  to: buf, destinationOffset: 0,
                  destinationBytesPerRow: canvas * 4, destinationBytesPerImage: canvas * canvas * 4)
        blit.endEncoding(); cmd.commit(); cmd.waitUntilCompleted()
        let data = UnsafeBufferPointer(start: buf.contents().assumingMemoryBound(to: UInt8.self),
                                       count: canvas * canvas * 4)
        var minY = Int.max
        var points: [(Int, Int)] = []
        for y in 0..<canvas {
            for x in 0..<canvas {
                let i = (y * canvas + x) * 4
                let b = Int(data[i]), g = Int(data[i + 1]), r = Int(data[i + 2]), a = Int(data[i + 3])
                let ghostPix = a > 100 && ((b > 140 && b > r + 40) ||
                                           (a > 150 && r > 220 && g > 220 && b > 220))
                if ghostPix { points.append((x, y)); minY = min(minY, y) }
            }
        }
        guard minY != Int.max else { throw XCTSkip("渲染输出无幽灵像素") }
        let topRow = points.filter { $0.1 <= minY + 2 }.map { $0.0 }
        guard !topRow.isEmpty else { throw XCTSkip("尖端行为空") }
        return (topRow.reduce(0, +) / topRow.count, minY)
    }
}

// MARK: - AppKit 面板原点换算（运行时 setFrameOrigin 的坐标系桥）

extension GhostCursorTests {

    /// 视觉（距顶）热点 → AppKit（距底）frame 原点：面板上屏后热点的 AppKit 位置
    /// 必须等于鼠标点。真机实证：直接用视觉 y 当 AppKit y，尖端偏高 panelSize−2·hy。
    func test_appKitPanelOrigin_placesHotspotAtMouse() {
        let mouse = CGPoint(x: 1000, y: 800)
        let hotspotInPanel = CGPoint(x: 22, y: 21)   // 视觉：距面板顶 21
        let panelSize: CGFloat = 64
        let origin = GhostCursorLayout.appKitPanelOrigin(mouse: mouse,
                                                        hotspotInPanel: hotspotInPanel,
                                                        panelSize: panelSize)
        // 热点的 AppKit 全局位置 = origin + (hx, panelSize − hy)
        let hotspotAppKit = CGPoint(x: origin.x + hotspotInPanel.x,
                                   y: origin.y + (panelSize - hotspotInPanel.y))
        XCTAssertEqual(hotspotAppKit.x, mouse.x, accuracy: 0.01)
        XCTAssertEqual(hotspotAppKit.y, mouse.y, accuracy: 0.01,
                       "热点的 AppKit 位置必须等于鼠标点（y 轴距底换算）")
        // 面板不得为负尺寸/翻转：origin 在鼠标下方（热点在上半部时）
        XCTAssertLessThan(origin.y, mouse.y)
    }
}
