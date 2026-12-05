import XCTest
import AppKit
import CoreGraphics

/// TDD: 幽灵光标（参考样式 = ZCode 幽灵光标，用户定案 2026-12-05）：
/// 蓝色圆角三角形 + 白描边 + 柔和蓝辉光，点击扩散涟漪环。
/// 纯逻辑（几何 / 渲染 / 涟漪 / 平滑），运行时在 Sources/App/GhostCursor/。
final class GhostCursorTests: XCTestCase {

    // MARK: - 几何：三角路径与热点

    /// 三角形路径：热点（真实指针尖端）在三角尖上，路径在单位盒内。
    func test_trianglePath_tipAtHotspot_withinUnitBox() {
        let path = GhostCursorModel.trianglePath(in: CGSize(width: 100, height: 100))
        let bounds = path.boundingBox
        XCTAssertGreaterThan(bounds.width, 0.5, "路径应占单位盒主体")
        XCTAssertLessThanOrEqual(bounds.maxX, 100.001, "路径不得超出单位盒")
        XCTAssertLessThanOrEqual(bounds.maxY, 100.001, "路径不得超出单位盒")
        // 热点 = 尖端顶点：可见尖端因圆角略收，但热点必须是路径的左极值点，
        // 且尖端邻域（向主体偏移 6%）落在路径内
        let size = CGSize(width: 100, height: 100)
        let hotspot = GhostCursorModel.hotspot(in: size)
        XCTAssertEqual(hotspot.x, bounds.minX, accuracy: 1.5, "热点必须是尖端（最左极值点）")
        let inner = CGPoint(x: hotspot.x + size.width * 0.06, y: hotspot.y + size.height * 0.06)
        XCTAssertTrue(path.contains(inner), "热点邻域必须落在三角尖端区域内")
    }

    /// 热点位于左上区域（幽灵光标尖朝左上，主体向右下延伸——参考样式构图）。
    func test_hotspotPosition_upperLeftRegion() {
        let size = CGSize(width: 100, height: 100)
        let hotspot = GhostCursorModel.hotspot(in: size)
        XCTAssertLessThan(hotspot.x, size.width * 0.4, "热点应在左侧")
        XCTAssertGreaterThan(hotspot.y, size.height * 0.3, "热点应在垂直中上部（CG 坐标 y 向下）")
    }

    // MARK: - 渲染：位图非空 + 结构（蓝主体/白描边/透明角落）

    /// 位图渲染：中心是蓝色主体、边缘有白色描边、远离主体的角落透明——
    /// 防止「渲染失败出空图/纯色块」类回归（白屏历史问题的防线同款）。
    func test_ghostImage_rendersBlueBodyWhiteOutlineTransparentCorner() throws {
        let size = CGSize(width: 96, height: 96)
        let (image, hotspot) = try XCTUnwrap(GhostCursorRenderer.image(size: size),
                                             "幽灵光标位图渲染失败")
        let w = Int(size.width), h = Int(size.height)
        var data = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = CGContext(data: &data, width: w, height: h, bitsPerComponent: 8,
                            bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.interpolationQuality = .none
        // CGImage 内存首行 = 图像顶部；热点给的是 CG 坐标（原点左下）→ 换算到内存行
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))

        func pixel(atCG x: Int, _ y: Int) -> (Int, Int, Int, Int) {
            let row = h - 1 - y
            let i = (row * w + x) * 4
            return (Int(data[i]), Int(data[i + 1]), Int(data[i + 2]), Int(data[i + 3]))
        }
        // 1) 尖端像素不透明（描边或主体）
        let tip = pixel(atCG: Int(hotspot.x), Int(hotspot.y))
        XCTAssertGreaterThan(tip.3, 200, "热点处应不透明（实际 alpha \(tip.3)）")
        // 2) 三角主体内出现蓝色（B 分量显著高于 R）
        let hx = Int(hotspot.x), hy = Int(hotspot.y)
        let body = pixel(atCG: min(w - 1, hx + 18), min(h - 1, hy + 24))
        XCTAssertGreaterThan(body.3, 80, "主体应不透明（实际 alpha \(body.3)）")
        XCTAssertGreaterThan(body.2, body.0, "主体应为蓝色系（B \(body.2) > R \(body.0)）")
        // 3) 远离主体的角落近透明（辉光允许少量溢出，但不得成块）
        let corner = pixel(atCG: w - 2, 2)
        XCTAssertLessThan(corner.3, 60, "角落应近透明（实际 alpha \(corner.3)）")
        // 4) 存在白色描边：沿热点向右下扫描，找到近白像素（R/G/B 均 ≥220）
        var foundWhite = false
        for step in 4...40 where !foundWhite {
            let x = min(w - 1, hx + step), y = min(h - 1, hy + step * 3 / 4)
            let p = pixel(atCG: x, y)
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
