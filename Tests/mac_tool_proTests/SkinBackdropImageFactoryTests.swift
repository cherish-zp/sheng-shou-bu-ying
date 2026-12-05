import XCTest
import AppKit

/// TDD: 皮肤光斑/彩环 CGImage 预渲染工厂。
/// 背景（真机实证）：macOS 26 上 CAGradientLayer 的 .radial/.conic 子层
/// 在真实窗口中不渲染（仅 .axial 正常）——缩略图/面板光斑全部消失。
/// 改用 CGContext 预渲染位图挂 layer.contents，绕开层类型渲染缺陷。
final class SkinBackdropImageFactoryTests: XCTestCase {

    /// 位图中心采样。
    private func pixel(of image: CGImage, at x: CGFloat, _ y: CGFloat) -> (r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat) {
        let w = image.width, h = image.height
        let rep = NSBitmapImageRep(cgImage: image)
        let c = rep.colorAt(x: Int(x * CGFloat(w)), y: Int(y * CGFloat(h)))!
            .usingColorSpace(.deviceRGB)!
        return (c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent)
    }

    // MARK: - 径向光斑

    func test_radialImage_centerIsInnerColor() throws {
        let inner = NSColor(srgbRed: 0.22, green: 0.86, blue: 0.44, alpha: 0.9)
        let image = try XCTUnwrap(SkinBackdropImageFactory.radialImage(
            inner: inner, mid: nil, midLocation: 0.4))
        let center = pixel(of: image, at: 0.5, 0.5)
        XCTAssertGreaterThan(center.g, 0.5, "中心必须是绿色主色（实际 \(center)）")
        XCTAssertGreaterThan(center.g, center.r, "绿主导")
    }

    func test_radialImage_edgeIsTransparent() throws {
        let image = try XCTUnwrap(SkinBackdropImageFactory.radialImage(
            inner: .systemBlue, mid: nil, midLocation: 0.4))
        let edge = pixel(of: image, at: 0.02, 0.5)
        XCTAssertLessThan(edge.a, 0.05, "边缘必须透明（实际 \(edge)）")
    }

    func test_radialImage_midStopVisible() throws {
        let mid = NSColor(srgbRed: 1.0, green: 0.14, blue: 0.49, alpha: 0.84)
        let image = try XCTUnwrap(SkinBackdropImageFactory.radialImage(
            inner: NSColor(srgbRed: 1.0, green: 0.52, blue: 0.16, alpha: 0.9),
            mid: mid, midLocation: 0.33))
        // 中段采样应呈粉红（mid 色）
        let midPixel = pixel(of: image, at: 0.72, 0.5)   // 半径 33% 处 → x = 0.5+0.33/2≈0.665
        XCTAssertGreaterThan(midPixel.r, midPixel.g, "中段应为珊瑚粉主导（实际 \(midPixel)）")
    }

    // MARK: - conic 彩环

    func test_conicRingImage_centerHoleTransparent() throws {
        let image = try XCTUnwrap(SkinBackdropImageFactory.conicRingImage(
            conicColors: [.systemBlue, .systemRed, .systemGreen, .systemBlue],
            startAngleDegrees: 0,
            maskStops: [0.2, 0.4, 0.6, 0.8]))
        let center = pixel(of: image, at: 0.5, 0.5)
        XCTAssertLessThan(center.a, 0.05, "环心必须透空（实际 \(center)）")
    }

    func test_conicRingImage_bandColoredAtMidRadius() throws {
        let image = try XCTUnwrap(SkinBackdropImageFactory.conicRingImage(
            conicColors: [.systemBlue, .systemRed, .systemGreen, .systemBlue],
            startAngleDegrees: 0,
            maskStops: [0.2, 0.4, 0.6, 0.8]))
        // 环带中部半径（0.2+0.8)/2=0.5 → 采样 (0.5+0.25, 0.5)
        let band = pixel(of: image, at: 0.75, 0.5)
        XCTAssertGreaterThan(band.a, 0.2, "环带必须不透明可见（实际 \(band)）")
        // 外缘应透空
        let outside = pixel(of: image, at: 0.02, 0.5)
        XCTAssertLessThan(outside.a, 0.05, "环外必须透空（实际 \(outside)）")
    }

    func test_conicRingImage_allBandsVisible() throws {
        // 环带一圈多点采样均应有内容（conic 覆盖 360°）
        let image = try XCTUnwrap(SkinBackdropImageFactory.conicRingImage(
            conicColors: [.systemBlue, .systemRed, .systemGreen, .systemBlue],
            startAngleDegrees: 0, maskStops: [0.2, 0.4, 0.6, 0.8]))
        let radius = 0.25   // 环带中带相对半边
        for angle in stride(from: 0.0, to: 360.0, by: 45.0) {
            let rad = CGFloat(angle) * .pi / 180
            let x = 0.5 + radius * CGFloat(cos(rad))
            let y = 0.5 + radius * CGFloat(sin(rad))
            let p = pixel(of: image, at: x, y)
            XCTAssertGreaterThan(p.a, 0.15, "angle=\(angle) 环带应可见（实际 \(p)）")
        }
    }

    // MARK: - field 渐隐遮罩

    /// field 遮罩位图的径向轮廓：中心不透明、inner 起线性渐隐、inner+fade 处全透明、各向同性
    /// （位图里是圆，半径以位图内切圆为单位——引擎用 contentsGravity = .resize 拉伸到容器，
    /// 即成「轴比 = 容器宽高比」的椭圆）。背景：CAGradientLayer .radial 作 mask 本机不渲染
    /// （整块 field 不可见），遮罩必须走位图。
    func test_fieldMaskImage_radialFadeProfile() throws {
        let image = try XCTUnwrap(SkinBackdropImageFactory.fieldMaskImage(inner: 0.8, fade: 0.2),
                                  "field 遮罩位图必须可生成")
        // 位图内切圆 = 半径 1 → 采样 x = 0.5 + r / 2
        func alpha(radius: CGFloat) -> CGFloat { pixel(of: image, at: 0.5 + radius / 2, 0.5).a }
        XCTAssertEqual(alpha(radius: 0), 1, accuracy: 0.02, "中心必须完全不透明")
        XCTAssertEqual(alpha(radius: 0.7), 1, accuracy: 0.03, "inner 以内必须全保留")
        XCTAssertEqual(alpha(radius: 0.9), 0.5, accuracy: 0.12, "渐隐带中点约半透明（线性渐隐）")
        XCTAssertLessThan(alpha(radius: 0.999), 0.06, "inner+fade 处必须全透明")
        // 各向同性：45° 方向同半径处 alpha 与 x 轴一致
        let offset = 0.9 / 2 * cos(CGFloat.pi / 4)
        XCTAssertEqual(pixel(of: image, at: 0.5 + offset, 0.5 + offset).a,
                       alpha(radius: 0.9), accuracy: 0.05, "同半径各方向 alpha 必须一致（圆形，拉伸后成椭圆）")
    }
}
