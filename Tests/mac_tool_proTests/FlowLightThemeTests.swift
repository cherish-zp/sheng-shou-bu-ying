import XCTest
import AppKit

/// TDD: 皮肤 blob 引擎 —— 结构（容器层+底渐变+blob 编排）、渲染回归网
/// （bitmap 实渲染像素采样，白屏历史问题的防线）、换肤重建、动效策略。
final class FlowLightThemeTests: XCTestCase {

    // MARK: - 动效策略

    func test_motionPolicy_respectsReducedMotion() {
        XCTAssertFalse(FlowLightMotion.shouldAnimate(reduceMotion: true),
                       "系统开启减弱动态效果时必须静止")
        XCTAssertTrue(FlowLightMotion.shouldAnimate(reduceMotion: false))
    }

    func test_paletteRotationInterval_slow() {
        XCTAssertGreaterThanOrEqual(FlowLightMotion.paletteRotationInterval, 6,
                                    "调色板轮换须缓慢（省电）")
    }

    // MARK: - 结构

    func test_flowingGlass_structure() {
        // backing layer 为容器：底渐变 + 每个 blob 一个径向渐变子层
        let spec = SkinThemeID.aurora.backdropSpec
        let glass = FlowingGlassView(skin: .aurora)
        glass.frame = NSRect(x: 0, y: 0, width: 300, height: 200)

        XCTAssertFalse(glass is NSVisualEffectView, "不得基于特效视图（会干扰动画）")
        XCTAssertFalse(glass.layer is CAGradientLayer, "backing 层应为容器而非单渐变")

        let gradients = glass.layer!.sublayers?.compactMap { $0 as? CAGradientLayer } ?? []
        XCTAssertEqual(gradients.count, spec.blobs.count + 1,
                       "子层 = 底渐变 1 + blob \(spec.blobs.count)")
        XCTAssertEqual(gradients.first?.type, .axial, "首层为底渐变")
        let blobs = gradients.dropFirst()
        XCTAssertTrue(blobs.allSatisfy { $0.type == .radial }, "blob 必须是径向渐变（浮引同款）")
    }

    func test_flowingGlass_switchSkin_rebuildsLayers() {
        let glass = FlowingGlassView(skin: .calm)
        let before = glass.layer!.sublayers?.count ?? 0
        glass.apply(skin: .stardust)
        let after = glass.layer!.sublayers?.count ?? 0
        XCTAssertNotEqual(before, after, "换肤必须重建子层（静谧 3 blob → 星尘 2 blob+20 星点）")
        XCTAssertEqual(glass.skin, .stardust)
    }

    /// 幻彩流光 1:1 结构：双 conic 彩环（容器+遮罩+conic 子层）。
    func test_flowingGlass_prismaticHasConicRings() {
        let glass = FlowingGlassView(skin: .prismaticFlow)
        glass.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        var names: [String] = []
        func walk(_ layer: CALayer) {
            if let name = layer.value(forKey: "name") as? String { names.append(name) }
            layer.sublayers?.forEach(walk)
        }
        walk(glass.layer!)
        XCTAssertEqual(names.filter { $0.hasSuffix("-conic") }.count, 2,
                       "幻彩流光必须有两个 conic 彩环（光谱环+丝带环）")
        XCTAssertEqual(names.filter { $0.hasPrefix("ring-") && !$0.hasSuffix("-conic") }.count, 2,
                       "每个彩环应有独立容器（挂径向羽化遮罩）")
    }

    /// 流星 1:1 结构：6 条独立流星层。
    func test_flowingGlass_meteorHasSixStreaks() {
        let glass = FlowingGlassView(skin: .meteor)
        glass.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        var names: [String] = []
        func walk(_ layer: CALayer) {
            if let name = layer.value(forKey: "name") as? String { names.append(name) }
            layer.sublayers?.forEach(walk)
        }
        walk(glass.layer!)
        XCTAssertEqual(names.filter { $0.hasPrefix("meteor-") }.count, 6,
                       "流星皮肤必须有 6 条错峰流星（官方分布）")
    }

    // MARK: - 渲染回归网（白屏历史问题的决定性防线）

    /// 亮色皮肤（丝带）实渲染：大面积高饱和像素，纯白/纯灰 = 渲染失败。
    func test_flowingGlass_rendersSaturatedPixels() throws {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 120, height: 120))
        let glass = FlowingGlassView(skin: .ribbon)
        glass.frame = container.bounds
        container.addSubview(glass)
        container.layoutSubtreeIfNeeded()

        let bmp = try XCTUnwrap(container.bitmapImageRepForCachingDisplay(in: container.bounds))
        container.cacheDisplay(in: container.bounds, to: bmp)

        var saturated = 0
        var samples = 0
        for (x, y) in [(10, 10), (110, 10), (10, 110), (110, 110), (60, 60)] {
            guard let c = bmp.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
            samples += 1
            let comps = [c.redComponent, c.greenComponent, c.blueComponent]
            if (comps.max() ?? 0) - (comps.min() ?? 0) > 0.1 { saturated += 1 }
        }
        XCTAssertGreaterThanOrEqual(saturated, 3,
                                    "皮肤玻璃必须渲染出高饱和像素（\(saturated)/\(samples)）")
    }

    /// 默认皮肤（极光）实渲染：不能是纯白（浅色玻璃时代的回归防线）。
    func test_flowingGlass_auroraDarkNotWhite() throws {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 120, height: 120))
        let glass = FlowingGlassView(skin: .aurora)
        glass.frame = container.bounds
        container.addSubview(glass)
        container.layoutSubtreeIfNeeded()

        let bmp = try XCTUnwrap(container.bitmapImageRepForCachingDisplay(in: container.bounds))
        container.cacheDisplay(in: container.bounds, to: bmp)
        guard let c = bmp.colorAt(x: 60, y: 60)?.usingColorSpace(.deviceRGB) else {
            return XCTFail("采样失败")
        }
        let brightness = (c.redComponent + c.greenComponent + c.blueComponent) / 3
        XCTAssertLessThan(brightness, 0.75, "极光中心必须为深色玻璃，不得白屏：\(brightness)")
    }

    /// app 同构（NSWindow + applyDark + 玻璃注入）实渲染。
    func test_appStructure_rendersBackdrop() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 200),
                              styleMask: [.titled, .closable, .resizable],
                              backing: .buffered, defer: false)
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 200))
        window.contentView = content
        UITheme.applyDark(window)

        content.layoutSubtreeIfNeeded()
        guard let bmp = content.bitmapImageRepForCachingDisplay(in: content.bounds) else {
            return XCTFail("bitmap nil")
        }
        content.cacheDisplay(in: content.bounds, to: bmp)

        guard let c = bmp.colorAt(x: 100, y: 100)?.usingColorSpace(.deviceRGB) else {
            return XCTFail("采样失败")
        }
        let brightness = (c.redComponent + c.greenComponent + c.blueComponent) / 3
        XCTAssertLessThan(brightness, 0.85, "app 同构必须渲染深色皮肤背景（不得白屏）")
    }

    // MARK: - 令牌（深色族）

    func test_tokens_darkFamily() {
        // 深色皮肤：主文字=亮白、卡片=深色低透明玻璃（合成亮度须乘 alpha）
        func composited(_ c: NSColor) -> Double {
            let rgb = c.usingColorSpace(.deviceRGB)!
            let a = rgb.alphaComponent
            return (rgb.redComponent * a + rgb.greenComponent * a + rgb.blueComponent * a) / 3
        }
        XCTAssertGreaterThan(composited(UITheme.textPrimary), 0.6, "深色皮肤上主文字应为亮色")
        XCTAssertLessThan(composited(UITheme.cardBackground), 0.3, "卡片应为深色低透明玻璃")
    }

    func test_applyDark_titleBarReadable() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.backgroundColor = .clear
        UITheme.applyDark(window)
        XCTAssertEqual(window.backgroundColor, UITheme.panelBackground,
                       "标题栏底色必须为皮肤兜底色（不能透明）")
        XCTAssertTrue(window.titlebarAppearsTransparent, "标题栏透明化与玻璃统一")
    }
}
