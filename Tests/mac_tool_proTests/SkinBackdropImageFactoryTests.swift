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

    // MARK: - conic 彩环：逐像素语义与接缝（楔形画法的接缝真机实证为星形摩尔纹）

    /// 语义不变契约（重写前后都须通过）：角度 → 色走 CG conic 语义（+x 轴起、逆时针），
    /// 取色 = 首尾相接均匀分布线性插值；环带 alpha 遮罩四段与 maskStops 一致。
    func test_conicRingImage_semanticsConsistent() throws {
        let colors: [NSColor] = [
            .systemRed, .systemGreen, .systemBlue, .systemRed,   // 首尾相接闭环
        ]
        let startAngle: CGFloat = 30
        let image = try XCTUnwrap(SkinBackdropImageFactory.conicRingImage(
            conicColors: colors, startAngleDegrees: startAngle, maskStops: [0.2, 0.4, 0.6, 0.8]))
        // 直接读位图（RGBA8 premultiplied；内存首行 = 图像顶部）
        let (w, h, data) = try rawRGBA(image)
        func sample(_ angleDeg: CGFloat) -> (CGFloat, CGFloat, CGFloat, CGFloat) {
            let rad = angleDeg * .pi / 180
            // CG 坐标（原点左下）：内存行 = h − 1 − y
            let x = Int(0.5 * CGFloat(w) + 0.5 * CGFloat(h) / 2 * cos(rad) - 0.5)
            let y = Int(0.5 * CGFloat(h) + 0.5 * CGFloat(h) / 2 * sin(rad) - 0.5)
            let i = ((h - 1 - y) * w + x) * 4
            return (CGFloat(data[i]) / 255, CGFloat(data[i + 1]) / 255,
                    CGFloat(data[i + 2]) / 255, CGFloat(data[i + 3]) / 255)
        }
        // 各色段中部（避开颜色边界）：期望 t = ((φ − start) mod 360)/360
        for angle in stride(from: 60.0, to: 360.0, by: 30.0) {
            let p = sample(CGFloat(angle))
            var t = (Double(angle) - Double(startAngle)) / 360
            t = t - floor(t)
            let expected = Self.interpolateExpectation(colors, at: t)
            XCTAssertEqual(p.0, expected.0, accuracy: 0.03, "angle=\(angle) R 通道偏移（实际 \(p) 期望 \(expected)）")
            XCTAssertEqual(p.1, expected.1, accuracy: 0.03, "angle=\(angle) G 通道偏移")
            XCTAssertEqual(p.2, expected.2, accuracy: 0.03, "angle=\(angle) B 通道偏移")
            XCTAssertGreaterThan(p.3, 0.95, "angle=\(angle) 环带应不透明（实际 \(p.3)）")
        }
        // 遮罩四段：r < 0.2 与 r > 0.8 透空；羽化中点约半透明
        func alphaAt(radius: CGFloat) -> CGFloat {
            let i = ((h - 1 - Int(0.5 * CGFloat(h))) * w + Int(0.5 * CGFloat(w) + radius * CGFloat(w) / 2 - 0.5)) * 4
            return CGFloat(data[i + 3]) / 255
        }
        XCTAssertEqual(alphaAt(radius: 0.1), 0, accuracy: 0.02, "内孔应透空")
        XCTAssertEqual(alphaAt(radius: 0.9), 0, accuracy: 0.02, "环外应透空")
        XCTAssertEqual(alphaAt(radius: 0.3), 0.5, accuracy: 0.08, "羽化带中点约半透明")
    }

    /// interpolate 语义的测试侧复刻（与工厂实现一致的取色公式）。
    private static func interpolateExpectation(_ colors: [NSColor], at t: Double) -> (CGFloat, CGFloat, CGFloat) {
        let clamped = min(max(t, 0), 0.999999)
        let scaled = clamped * Double(colors.count - 1)
        let index = min(Int(scaled), colors.count - 2)
        let frac = CGFloat(scaled - Double(index))
        let a = colors[index].usingColorSpace(.deviceRGB)!
        let b = colors[index + 1].usingColorSpace(.deviceRGB)!
        return (a.redComponent + (b.redComponent - a.redComponent) * frac,
                a.greenComponent + (b.greenComponent - a.greenComponent) * frac,
                a.blueComponent + (b.blueComponent - a.blueComponent) * frac)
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

    /// 接缝根除契约：全保留带内沿圆周密集采样，每个采样点与切向邻域中位数比较——
    /// 楔形接缝（每 0.5° 一条抗锯齿暗线，缩放采样后成摩尔纹）表现为对邻域中位数的
    /// 周期性偏差。实测（512px）：旧楔形实现比例 82.1%、最大偏差 70/255（整环欠覆盖）；
    /// 逐像素实现比例 <2%、最大偏差 3.0/255——残差来自 conic 颜色梯度陡处的像素量化
    /// 锯齿（非接缝），阈值 4/255 仍保有 17 倍检测余量。
    func test_conicRingImage_noSeamArtifacts() throws {
        let colors: [NSColor] = [
            NSColor(srgbRed: 0.063, green: 0.886, blue: 1.0, alpha: 1),
            NSColor(srgbRed: 0.09, green: 0.349, blue: 1.0, alpha: 1),
            NSColor(srgbRed: 0.475, green: 0.22, blue: 1.0, alpha: 1),
            NSColor(srgbRed: 1.0, green: 0.055, blue: 0.718, alpha: 1),
            NSColor(srgbRed: 1.0, green: 0.235, blue: 0.412, alpha: 1),
            NSColor(srgbRed: 1.0, green: 0.608, blue: 0.184, alpha: 1),
            NSColor(srgbRed: 1.0, green: 0.843, blue: 0.502, alpha: 1),
            NSColor(srgbRed: 0.063, green: 0.886, blue: 1.0, alpha: 1),
        ]
        let image = try XCTUnwrap(SkinBackdropImageFactory.conicRingImage(
            conicColors: colors, startAngleDegrees: 32, maskStops: [0.15, 0.35, 0.52, 0.71]))
        let (w, h, data) = try rawRGBA(image)
        let half = CGFloat(h) / 2
        var worstRatio: Double = 0
        var worstMax: Double = 0
        // 全保留带 [0.35, 0.52] 内三个半径（留出像素量化余量）
        for rFrac in [CGFloat(0.38), 0.43, 0.48] {
            let r = rFrac * half
            let samples = 4096
            var values: [Double] = []
            var reds: [Double] = []
            for i in 0..<samples {
                let ang = Double(i) / Double(samples) * 2 * .pi
                let x = Int(0.5 * CGFloat(w) + r * CGFloat(cos(ang)))
                let y = Int(0.5 * CGFloat(h) + r * CGFloat(sin(ang)))
                let idx = ((h - 1 - y) * w + x) * 4
                values.append(Double(data[idx + 1]) + Double(data[idx + 2]))
                reds.append(Double(data[idx]))
            }
            // 切向邻域中位数（±24 采样点 ≈ ±4.7px，缝宽 ~1px 不污染中位数）
            let win = 24
            var exceeded = 0
            var maxDev = 0.0
            for i in 0..<samples {
                var window: [Double] = []
                for d in -win...win {
                    let j = (i + d + samples) % samples
                    window.append(values[j])
                }
                window.sort()
                let median = window[win]
                let dev = abs(values[i] - median)
                maxDev = max(maxDev, dev)
                if dev > 1.0 { exceeded += 1 }
            }
            let ratio = Double(exceeded) / Double(samples)
            worstRatio = max(worstRatio, ratio)
            worstMax = max(worstMax, maxDev)
        }
        XCTAssertLessThan(worstRatio, 0.02,
            String(format: "接缝比例 %.1f%% 超标（楔形抗锯齿暗线的摩尔纹）", worstRatio * 100))
        XCTAssertLessThan(worstMax, 4.0,
            String(format: "接缝最大偏差 %.1f/255 超标", worstMax))
    }

    /// 生成耗时护栏（512px；逐像素 O(面积)，防退化成超线性）。
    func test_conicRingImage_generationWithinBudget() throws {
        let colors = (0..<8).map { _ in NSColor.systemBlue }
        let start = Date()
        _ = try XCTUnwrap(SkinBackdropImageFactory.conicRingImage(
            conicColors: colors, startAngleDegrees: 0, maskStops: [0.15, 0.35, 0.52, 0.71]))
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertLessThan(elapsed, 0.4, "512px 生成耗时 \(elapsed)s 超预算")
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
