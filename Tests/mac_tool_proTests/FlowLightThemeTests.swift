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
        // backing layer 为容器：底渐变(axial) + blob 图像层（CGImage 预渲染——
        // macOS 26 径向/conic 子层不渲染，真机实证）
        let spec = SkinThemeID.aurora.backdropSpec
        let glass = FlowingGlassView(skin: .aurora, reduceMotion: false)
        glass.frame = NSRect(x: 0, y: 0, width: 300, height: 200)

        XCTAssertFalse(glass is NSVisualEffectView, "不得基于特效视图（会干扰动画）")
        XCTAssertFalse(glass.layer is CAGradientLayer, "backing 层应为容器而非单渐变")

        var all: [CALayer] = []
        func collect(_ layer: CALayer) { all.append(layer); layer.sublayers?.forEach(collect) }
        collect(glass.layer!)
        let base = all.compactMap { $0 as? CAGradientLayer }.filter {
            ($0.value(forKey: "name") as? String) != "vignette"
        }
        XCTAssertEqual(base.count, 1, "仅底渐变一个 CAGradientLayer（axial）")
        XCTAssertEqual(base.first?.type, .axial, "底渐变为 axial")

        let blobs = all.filter { ($0.value(forKey: "name") as? String)?.hasPrefix("blob-") == true }
        XCTAssertEqual(blobs.count, spec.blobs.count, "blob 层 = 规格编排数")
        XCTAssertTrue(blobs.allSatisfy { $0.contents != nil }, "blob 必须挂预渲染图像（径向子层本机不渲染）")
    }

    func test_flowingGlass_switchSkin_rebuildsLayers() {
        let glass = FlowingGlassView(skin: .calm, reduceMotion: false)
        glass.layoutSubtreeIfNeeded()
        func countLayers(_ root: CALayer) -> Int {
            var n = 0
            func walk(_ l: CALayer) { n += 1; l.sublayers?.forEach(walk) }
            walk(root)
            return n
        }
        let before = countLayers(glass.layer!)
        glass.apply(skin: .stardust)
        glass.layoutSubtreeIfNeeded()
        let after = countLayers(glass.layer!)
        XCTAssertNotEqual(before, after, "换肤必须重建子层（静谧 3 blob → 星尘 2 blob+20 星点）")
        XCTAssertEqual(glass.skin, .stardust)
    }

    /// 幻彩流光 1:1 结构：双彩环（环带遮罩烘进位图，挂 contents）。
    func test_flowingGlass_prismaticHasRingImages() {
        let glass = FlowingGlassView(skin: .prismaticFlow, reduceMotion: false)
        glass.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        var names: [String] = []
        func walk(_ layer: CALayer) {
            if let name = layer.value(forKey: "name") as? String { names.append(name) }
            layer.sublayers?.forEach(walk)
        }
        walk(glass.layer!)
        let rings = names.filter { $0.hasPrefix("ring-") }
        XCTAssertEqual(rings.count, 2, "光谱环 + 丝带环")
        let ringLayers = glass.layer!.sublayers?.filter { ($0.value(forKey: "name") as? String)?.hasPrefix("ring-") == true } ?? []
        XCTAssertTrue(ringLayers.allSatisfy { $0.contents != nil },
                      "彩环必须挂预渲染图像（conic 子层本机不渲染）")
    }

    /// 流星 1:1 结构：6 条独立流星层。
    func test_flowingGlass_meteorHasSixStreaks() {
        let glass = FlowingGlassView(skin: .meteor, reduceMotion: false)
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
        let glass = FlowingGlassView(skin: .ribbon, reduceMotion: false)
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
        let glass = FlowingGlassView(skin: .aurora, reduceMotion: false)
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

// MARK: - 皮肤卡视觉区分度（用户实证：静谧与极光两张卡近乎全黑——不作辨识）

extension FlowLightThemeTests {

    /// 位图采样辅助：relX/relY 为视图相对坐标（relY 以视图上缘为 0）。
    /// renderInContext 采样：cacheDisplay 的 HDR 转换会压暗层内容（真机实证），不可信。
    private func samplePixel(_ view: NSView, relX: CGFloat, relY: CGFloat) throws -> (r: CGFloat, g: CGFloat, b: CGFloat) {
        let bounds = view.bounds
        let bmp = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(bounds.width), pixelsHigh: Int(bounds.height),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bmp)
        view.layer!.render(in: NSGraphicsContext.current!.cgContext)
        NSGraphicsContext.restoreGraphicsState()
        let x = Int(bounds.width * relX)
        let y = Int(bounds.height * relY)
        let c = try XCTUnwrap(bmp.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB))
        return (c.redComponent, c.greenComponent, c.blueComponent)
    }

    private func renderedThumb(_ skin: SkinThemeID) -> NSView {
        let thumb = SkinThumbView(skin: skin)
        thumb.frame = NSRect(x: 0, y: 0, width: 168, height: 64)
        thumb.layoutSubtreeIfNeeded()
        thumb.layout()
        return thumb
    }

    /// 极光卡：主幕帘中心必须渲染出**可见的绿色辉光**（亮度 ≥0.2 且绿主导）。
    func test_thumb_aurora_visibleGreenGlow() throws {
        let pixel = try samplePixel(renderedThumb(.aurora), relX: 0.58, relY: 0.60)
        XCTAssertGreaterThan(max(pixel.r, pixel.g, pixel.b), 0.2,
                             "极光主幕帘中心必须可见（实际 \(pixel)）")
        XCTAssertGreaterThan(pixel.g, pixel.r + 0.05, "极光应绿主导（实际 \(pixel)）")
        XCTAssertGreaterThan(pixel.g, pixel.b + 0.05, "极光应绿主导（实际 \(pixel)）")
    }

    /// 静谧卡：品红辉光必须可见（官方卡：黑底 + 左侧品红光）。
    func test_thumb_calm_visibleMagentaGlow() throws {
        let pixel = try samplePixel(renderedThumb(.calm), relX: 0.18, relY: 0.24)
        XCTAssertGreaterThan(max(pixel.r, pixel.g, pixel.b), 0.15,
                             "静谧品红光必须可见（实际 \(pixel)）")
        XCTAssertGreaterThan(pixel.r, pixel.g + 0.08, "静谧应红主导（实际 \(pixel)）")
        XCTAssertGreaterThan(pixel.b, pixel.g + 0.05, "静谧应紫红主导（实际 \(pixel)）")
    }

    /// 两张卡不得雷同（用户实证回归）：主光斑采样像素距离 ≥ 0.15。
    func test_thumb_calmAndAurora_visuallyDistinct() throws {
        let calm = try samplePixel(renderedThumb(.calm), relX: 0.18, relY: 0.24)
        let aurora = try samplePixel(renderedThumb(.aurora), relX: 0.58, relY: 0.60)
        let distance = abs(calm.r - aurora.r) + abs(calm.g - aurora.g) + abs(calm.b - aurora.b)
        XCTAssertGreaterThanOrEqual(distance, 0.15,
                                    "静谧与极光必须视觉可辨（像素距离 \(distance)，calm=\(calm) aurora=\(aurora)）")
    }
}

// MARK: - 流动感引擎契约（连续公转 + 悬停涌动）

extension FlowLightThemeTests {

    /// blob 位置动画必须是圆周轨道关键帧：采样到圆心距离恒定、覆盖全圆（非两点往返）。
    /// 用合成规格（纯椭圆、无 wobble）——真实皮肤已按流动性阶段接入游移轨道，
    /// 其半径包络由 orbitWobble 专项测试覆盖。
    func test_engine_blobPath_isCircularOrbit() {
        let glass = Self.makeGlass(
            spec: Self.makeSpec(blobs: [Self.makeBlob(orbitRadius: CGPoint(x: 0.2, y: 0.1),
                                                      orbitPeriod: 10)]),
            size: CGSize(width: 300, height: 200))
        var all: [CALayer] = []
        func collect(_ layer: CALayer) { all.append(layer); layer.sublayers?.forEach(collect) }
        collect(glass.layer!)
        let blob = all.first {
            ($0.value(forKey: "name") as? String) == "blob-0"
        }!
        let drift = blob.animation(forKey: "skinDrift") as? CAKeyframeAnimation
        XCTAssertNotNil(drift, "blob 必须挂公转关键帧")
        let values = (drift!.values as? [NSValue])?.compactMap { $0.pointValue } ?? []
        XCTAssertGreaterThanOrEqual(values.count, 48, "轨道采样必须足够密（≥48）")
        // 轨道 = 椭圆（官方语义 x/y 半轴不同）：归一化半径恒为 1（波动 <8%）
        let cx = values.map(\.x).reduce(0, +) / CGFloat(values.count)
        let cy = values.map(\.y).reduce(0, +) / CGFloat(values.count)
        let rx = values.map { abs($0.x - cx) }.max() ?? 0
        let ry = values.map { abs($0.y - cy) }.max() ?? 0
        XCTAssertGreaterThan(rx, 5, "横向轨道振幅必须可见")
        XCTAssertGreaterThan(ry, 3, "纵向轨道振幅必须可见")
        let normSpread = values.map {
            abs(hypot(($0.x - cx) / rx, ($0.y - cy) / ry) - 1)
        }.max() ?? 0
        XCTAssertLessThan(normSpread, 0.08, "轨道必须是规整椭圆（归一化波动 \(normSpread)）")
        // 全圆覆盖：非闭合相邻步进总和 ≈ 2π（末样本不含，避免闭合步抵消）
        var totalAngle: CGFloat = 0
        for i in 0..<(values.count - 1) {
            let a = values[i], b = values[i + 1]
            var d = atan2(b.y - cy, b.x - cx) - atan2(a.y - cy, a.x - cx)
            if d > .pi { d -= 2 * .pi }
            if d < -.pi { d += 2 * .pi }
            totalAngle += d
        }
        XCTAssertGreaterThan(abs(totalAngle), 2 * .pi * 0.9,
                             "公转必须覆盖整圈（实际 \(abs(totalAngle) / .pi)π）")
    }

    /// 按名字深度查找子层。
    private func layer(named name: String, in view: NSView) -> CALayer? {
        func find(_ layer: CALayer) -> CALayer? {
            if (layer.value(forKey: "name") as? String) == name { return layer }
            for sub in layer.sublayers ?? [] {
                if let hit = find(sub) { return hit }
            }
            return nil
        }
        return view.layer.flatMap(find)
    }

    /// 公转回绕必须无缝：关键帧首尾重合、每段等角。
    /// 症状（实测）：采样写成 0..<72 只覆盖 355°，每圈末尾从第 72 点瞬跳回第 1 点——
    /// 5° 弦长在 600×400 面板上是 2–5pt 的可见跳动（每 11–44s 一次，全皮肤所有光斑）。
    /// CAKeyframeAnimation 的 repeat 直接从末值回到首值，末值必须就是首值。
    func test_engine_orbitKeys_closeSeamlessly_noWrapJump() {
        let size = CGSize(width: 600, height: 400)
        var checked = 0
        for skin in SkinThemeID.allCases {
            let spec = skin.backdropSpec
            let glass = FlowingGlassView(skin: skin, reduceMotion: false)
            glass.frame = NSRect(origin: .zero, size: size)
            glass.layoutSubtreeIfNeeded()   // 触发 layout()：轨迹动画在尺寸就绪后挂载
            for (index, blob) in spec.blobs.enumerated() where blob.orbitPeriod > 0 {
                let drift = layer(named: "blob-\(index)", in: glass)?
                    .animation(forKey: "skinDrift") as? CAKeyframeAnimation
                guard let drift else {
                    XCTFail("\(skin.rawValue) blob-\(index) 公转光斑必须挂 skinDrift"); continue
                }
                let values = (drift.values as? [NSValue])?.compactMap { $0.pointValue } ?? []
                guard let first = values.first, let last = values.last, values.count >= 48 else {
                    XCTFail("\(skin.rawValue) blob-\(index) 公转采样不足（\(values.count)）"); continue
                }
                checked += 1
                let wrapGap = hypot(last.x - first.x, last.y - first.y)
                XCTAssertLessThan(wrapGap, 0.01,
                                  "\(skin.rawValue) blob-\(index) 回绕处首尾必须重合（跳变 \(wrapGap)pt）")
                if blob.orbitWobble > 0 {
                    // 外摆线游移轨道：145 点覆盖主椭圆 2 圈，段长天然不均——只查时长与
                    // 闭合，等角断言不适用（见 test_engine_orbitWobble_epicycloidKeyframes）
                    XCTAssertEqual(values.count, 145,
                                   "\(skin.rawValue) blob-\(index) 游移轨道采样 144 段")
                    XCTAssertEqual(drift.duration, blob.orbitPeriod * 2, accuracy: 0.001,
                                   "\(skin.rawValue) blob-\(index) 游移轨道 duration = 2×公转周期")
                    continue
                }
                // 等角：以轨道中心为原点、按椭圆半轴归一化后，相邻采样的夹角恒等于
                // 2π/(采样数−1)——即一圈恰好被 (采样数−1) 段等分、不多不少
                let center = CGPoint(x: size.width * blob.center.x, y: size.height * blob.center.y)
                let rx = size.width * abs(blob.orbitRadius.x)
                let ry = size.height * abs(blob.orbitRadius.y)
                let angles = values.map {
                    atan2(($0.y - center.y) / ry, ($0.x - center.x) / rx)
                }
                let direction: Double = blob.orbitDirection >= 0 ? 1 : -1
                let expectedStep = 2 * Double.pi / Double(values.count - 1)
                var maxStepError = 0.0
                for i in 0..<(values.count - 1) {
                    var delta = angles[i + 1] - angles[i]
                    if delta > .pi { delta -= 2 * .pi }
                    if delta < -.pi { delta += 2 * .pi }
                    maxStepError = max(maxStepError, abs(delta - direction * expectedStep))
                }
                XCTAssertLessThan(maxStepError, 0.002,
                                  "\(skin.rawValue) blob-\(index) 公转每段必须等角（最大偏差 \(maxStepError)rad）")
            }
        }
        XCTAssertGreaterThanOrEqual(checked, 12, "应覆盖全皮肤绝大多数光斑（实际 \(checked)）")
    }


    /// 悬停涌动（官方文案「悬停时流光涌动」）：surge 提速后可恢复 1×。
    func test_engine_surge_speedsUpAndRestores() {
        let glass = FlowingGlassView(skin: .calm, reduceMotion: false)
        glass.frame = NSRect(x: 0, y: 0, width: 200, height: 150)
        glass.syncPauseStateForTesting(forceVisible: true)
        XCTAssertEqual(glass.containerSpeedForTesting, 1.0)
        glass.surge()
        XCTAssertGreaterThan(glass.containerSpeedForTesting, 1.3, "涌动必须提速")
        glass.restoreSurge()
        XCTAssertEqual(glass.containerSpeedForTesting, 1.0, "涌动后必须回到原速")
    }

    /// 遮挡事件去抖：可见态同步循环不得反复重挂流星动画（相位重置=抖动/呆板）。
    func test_engine_occlusionChurn_doesNotReattachAnimations() {
        let glass = FlowingGlassView(skin: .meteor, reduceMotion: false)
        glass.frame = NSRect(x: 0, y: 0, width: 300, height: 200)
        glass.syncPauseStateForTesting(forceVisible: true)
        XCTAssertEqual(glass.decorationAttachCountForTesting, 1, "首次可见挂载一次")
        glass.syncPauseStateForTesting(forceVisible: true)
        glass.syncPauseStateForTesting(forceVisible: true)
        XCTAssertEqual(glass.decorationAttachCountForTesting, 1,
                       "动画已在位时重复同步不得重挂（去抖）")
    }
}

// MARK: - 相位连续性（用户实证：星尘「切画面」= 动画重挂相位跳变）

extension FlowLightThemeTests {

    /// 重挂必须保相位：同 key 动画重挂时 beginTime 沿用旧相位（不得从 0 重播）。
    /// 症状：layout/遮挡路径重挂 → 亮度/位置瞬跳 =「切画面」。
    func test_reattach_preservesPhase() throws {
        let layer = CALayer()
        let old = CABasicAnimation(keyPath: "opacity")
        old.fromValue = 0.18
        old.toValue = 0.72
        old.duration = 10
        old.autoreverses = true
        old.repeatCount = .infinity
        let beginOffset: CFTimeInterval = 4.2   // 已播 4.2s
        old.beginTime = CACurrentMediaTime() - beginOffset
        layer.add(old, forKey: "starTwinkle")

        // 引擎重挂（replace 语义）
        let fresh = CABasicAnimation(keyPath: "opacity")
        fresh.fromValue = 0.18
        fresh.toValue = 0.72
        fresh.duration = 10
        fresh.autoreverses = true
        fresh.repeatCount = .infinity
        FlowingGlassView.reattachPreservingPhase(layer, key: "starTwinkle") { fresh }

        let now = layer.convertTime(CACurrentMediaTime(), from: nil)
        let newAnim = try XCTUnwrap(layer.animation(forKey: "starTwinkle"))
        let elapsed = now - newAnim.beginTime
        let cycle = 20.0
        let expected = beginOffset.truncatingRemainder(dividingBy: cycle)
        let delta = abs(elapsed.truncatingRemainder(dividingBy: cycle) - expected)
        XCTAssertLessThan(min(delta, cycle - delta), 0.3,
                          "重挂后相位必须连续（elapsed=\(elapsed), expected≈\(expected)）")
    }

    /// 鼠标监听不得吞事件（此前 return nil 吞掉 mouseMoved，悬停链路受损）。
    func test_mouseMonitor_passesEventThrough() {
        guard let event = NSEvent.mouseEvent(
            with: .mouseMoved, location: NSPoint(x: 10, y: 10),
            modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            eventNumber: 0, clickCount: 0, pressure: 0) else {
            return XCTFail("构造测试事件失败")
        }
        XCTAssertTrue(FlowingGlassView.shouldForwardMouseEvent(event),
                      "鼠标移动事件必须放行（不得 return nil 吞掉）")
    }

    /// 涌动节流：连续 mouseMove 只计一次涌动（不反复重置衰减计时）。
    func test_surge_throttled() {
        let glass = FlowingGlassView(skin: .calm, reduceMotion: false)
        glass.frame = NSRect(x: 0, y: 0, width: 200, height: 150)
        glass.syncPauseStateForTesting(forceVisible: true)
        glass.surge()
        let first = glass.surgeCountForTesting
        glass.surge()   // 节流窗口内
        XCTAssertEqual(glass.surgeCountForTesting - first, 0,
                       "节流窗口内的重复涌动不得重复计数/重置衰减")
    }
}

// MARK: - 可见性判定（真机实证：macOS 26 对 nonactivatingPanel 的
// occlusionState.visible 误报 false——面板在屏却判定不可见，动画 1-2s 冻死）

extension FlowLightThemeTests {

    /// 暂停判定必须基于 window.isVisible（我们自己的 orderOut 语义），
    /// 不得信任 occlusionState（macOS 26 对悬浮面板误判）。
    func test_pauseGate_usesIsVisible_notOcclusionState() {
        let glass = FlowingGlassView(skin: .calm, reduceMotion: false)
        glass.frame = NSRect(x: 0, y: 0, width: 300, height: 200)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView?.addSubview(glass)
        window.orderFrontRegardless()
        glass.syncPauseStateForTesting()
        XCTAssertEqual(glass.containerSpeedForTesting, 1.0,
                       "窗口在屏（isVisible=true）时动画必须运行——即使 occlusion 误报")

        window.orderOut(nil)
        glass.syncPauseStateForTesting()
        XCTAssertEqual(glass.containerSpeedForTesting, 0.0, "窗口离屏后暂停")

        window.orderFrontRegardless()
        glass.syncPauseStateForTesting()
        XCTAssertEqual(glass.containerSpeedForTesting, 1.0, "重新在屏后必须恢复")
        window.orderOut(nil)
    }
}

// MARK: - 星尘穿越引擎契约（真实星空语言）

extension FlowLightThemeTests {

    /// 星点位置动画 = 单向匀速穿越：linear、无 autoreverse（钟摆=跳掉感根源）、
    /// 首末点均在画布边界外（回绕跳变不可见）。
    func test_starPath_oneWayLinearSweep_exitsCanvas() throws {
        let thumb = FlowingGlassView(skin: .stardust, reduceMotion: false)
        thumb.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        // 直接调用 layout()：无窗口/CI 环境下 layoutSubtreeIfNeeded 不保证触发布局，
        // 星点穿越动画就不会挂载（CI 上实测全部 starSweep 为 nil）
        thumb.layout()

        var checked = 0
        func walk(_ layer: CALayer) {
            guard let name = layer.value(forKey: "name") as? String, name.hasPrefix("star-") else {
                layer.sublayers?.forEach(walk); return
            }
            let sweep = layer.animation(forKey: "starSweep") as? CAKeyframeAnimation
            XCTAssertNotNil(sweep, "星点必须挂穿越动画（starSweep）")
            guard let sweep else { return }
            XCTAssertFalse(sweep.autoreverses, "穿越不得往返（autoreverses=true=钟摆跳）")
            XCTAssertEqual(sweep.calculationMode, .linear, "穿越必须匀速（非 ease 钟摆）")
            let values = (sweep.values as? [NSValue])?.compactMap { $0.pointValue } ?? []
            XCTAssertGreaterThanOrEqual(values.count, 2)
            if let first = values.first, let last = values.last {
                let bounds = thumb.bounds
                // 判定：起终点必须在画布矩形外（回绕跳变发生在画布外=不可见）
                let inside = { (p: CGPoint) in bounds.contains(p) }
                XCTAssertFalse(inside(first) || inside(last),
                    "首末点必须在画布矩形外（first=\(first) last=\(last) bounds=\(bounds)）——回绕跳变不可见")
            }
            // 每颗星时长分层（视差）
            XCTAssertGreaterThanOrEqual(sweep.duration, 25, "穿越时长须 ≥25s")
            XCTAssertLessThanOrEqual(sweep.duration, 120, "穿越时长须 ≤120s")
            checked += 1
            layer.sublayers?.forEach(walk)
        }
        walk(thumb.layer!)
        XCTAssertGreaterThanOrEqual(checked, 12, "应校验大部分星点（实际 \(checked)）")
    }

    /// 每颗星进入点互不相同（用户验收「从头来的位置都是不一样的」）。
    func test_starPath_entryPointsDistinct() throws {
        let thumb = FlowingGlassView(skin: .stardust, reduceMotion: false)
        thumb.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        // 直接调用 layout()：无窗口/CI 环境下 layoutSubtreeIfNeeded 不保证触发布局，
        // 星点穿越动画就不会挂载（CI 上实测全部 starSweep 为 nil）
        thumb.layout()

        var entries: Set<String> = []
        var durations: Set<Double> = []
        func walk(_ layer: CALayer) {
            guard let name = layer.value(forKey: "name") as? String, name.hasPrefix("star-") else {
                layer.sublayers?.forEach(walk); return
            }
            if let sweep = layer.animation(forKey: "starSweep") as? CAKeyframeAnimation,
               let values = sweep.values as? [NSValue], let first = values.first?.pointValue {
                entries.insert(String(format: "%.0f,%.0f", first.x, first.y))
                durations.insert(sweep.duration)
            }
            layer.sublayers?.forEach(walk)
        }
        walk(thumb.layer!)
        XCTAssertGreaterThan(entries.count, 12, "进入点必须互不相同（实际 \(entries.count) 个）")
        XCTAssertGreaterThan(durations.count, 3, "穿越时长必须分层（视差）")
    }
}

// MARK: - 流星夜空（用户验收：躺在草地仰头看流星——真实夜空是深蓝而非黑，
// 地平线亮蓝、天顶深、银河微光斜跨）

extension FlowLightThemeTests {

    /// 采样辅助：区域平均（relRect 为视图相对坐标，relY 向上）。
    private func sampleRegion(_ view: NSView, _ relRect: CGRect) throws -> (r: Double, g: Double, b: Double) {
        let bounds = view.bounds
        let bmp = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(bounds.width), pixelsHigh: Int(bounds.height),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bmp)
        view.layer!.render(in: NSGraphicsContext.current!.cgContext)
        NSGraphicsContext.restoreGraphicsState()
        var r = 0.0, g = 0.0, b = 0.0, n = 0.0
        let x0 = Int(bounds.width * relRect.minX), x1 = Int(bounds.width * relRect.maxX)
        let y0 = Int(bounds.height * relRect.minY), y1 = Int(bounds.height * relRect.maxY)
        for y in stride(from: y0, to: max(y1, y0 + 1), by: 4) {
            for x in stride(from: x0, to: max(x1, x0 + 1), by: 4) {
                if let c = bmp.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) {
                    r += Double(c.redComponent); g += Double(c.greenComponent); b += Double(c.blueComponent)
                    n += 1
                }
            }
        }
        return (r / n, g / n, b / n)
    }

    /// 「草地仰视」夜空契约（渲染实证）：
    /// 1) 整体非黑：地平线区亮度 ≥ 0.05 且蓝主导（b > r）——真实夜空是深蓝；
    /// 2) 下亮上暗：地平线区亮度 > 天顶区亮度 × 1.3（大气厚度散射）。
    func test_meteor_sky_horizonBlueZenithDark_notBlack() throws {
        let glass = FlowingGlassView(skin: .meteor, reduceMotion: false)
        glass.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        glass.layoutSubtreeIfNeeded()

        // NSBitmapImageRep 像素坐标 y 从顶部算：relY 0 = 画面顶部。
        // 地平线（画面底部）= 顶部坐标 y 0.76–0.94；天顶 = y 0.06–0.24
        let horizon = try sampleRegion(glass, CGRect(x: 0.15, y: 0.76, width: 0.7, height: 0.18))
        let zenith = try sampleRegion(glass, CGRect(x: 0.15, y: 0.06, width: 0.7, height: 0.18))
        let horizonLum = (horizon.r + horizon.g + horizon.b) / 3
        let zenithLum = (zenith.r + zenith.g + zenith.b) / 3

        // 真实夜空及格线（天文摄影校准，面板尺度）：地平线 #1d3468 亮度 0.24 的
        // 一半 ≈ 0.12；天顶 #0a1230 ≈ 0.05——低于此线真机上就是「黑」
        XCTAssertGreaterThanOrEqual(horizonLum, 0.12,
            String(format: "地平线区必须深蓝可感（亮度 %.3f ≥0.12）——夜空不是纯黑", horizonLum))
        XCTAssertGreaterThanOrEqual(zenithLum, 0.05,
            String(format: "天顶区不能死黑（亮度 %.3f ≥0.05）", zenithLum))
        XCTAssertGreaterThan(horizon.b, horizon.r + 0.05,
            String(format: "夜空必须蓝主导（r=%.3f b=%.3f）", horizon.r, horizon.b))
        XCTAssertGreaterThan(horizonLum, zenithLum * 1.3,
            String(format: "下亮上暗（地平线 %.3f vs 天顶 %.3f）——仰视大气渐变", horizonLum, zenithLum))
    }
}

// MARK: - 星等分层（用户验收：星点太小太暗像灰尘——真实星空是
// 少数醒目亮星 + 多数暗星的分层结构，视星等每差一级亮度差 2.512×）

extension FlowLightThemeTests {

    private struct StarProbe {
        var size: CGFloat
        var twinkleTo: Double
        var shadowRadius: CGFloat
        var entry: CGPoint
    }

    /// 收集全部星点的分层参数（size/twinkle/辉光/进入点）。
    private func probeStars(_ skin: SkinThemeID, width: CGFloat = 400, height: CGFloat = 300) -> [StarProbe] {
        let glass = FlowingGlassView(skin: skin, reduceMotion: false)
        glass.frame = NSRect(x: 0, y: 0, width: width, height: height)
        glass.layoutSubtreeIfNeeded()
        var probes: [StarProbe] = []
        func walk(_ layer: CALayer) {
            guard let name = layer.value(forKey: "name") as? String, name.hasPrefix("star-") else {
                layer.sublayers?.forEach(walk); return
            }
            let twinkle = layer.animation(forKey: "starTwinkle") as? CABasicAnimation
            probes.append(StarProbe(
                size: layer.bounds.width,
                twinkleTo: (twinkle?.toValue as? NSNumber)?.doubleValue ?? 0,
                shadowRadius: layer.shadowRadius,
                entry: (layer.animation(forKey: "starSweep") as? CAKeyframeAnimation)
                    .flatMap { ($0.values as? [NSValue])?.first?.pointValue } ?? .zero))
            layer.sublayers?.forEach(walk)
        }
        walk(glass.layer!)
        return probes
    }

    /// 尺寸分层：最大星 ≥3.5pt、最小星 ≤2.2pt——不再均匀一片（灰尘感根源）。
    func test_starTiers_sizeSpread() {
        let probes = probeStars(.stardust)
        XCTAssertGreaterThanOrEqual(probes.count, 12)
        let maxSize = probes.map(\.size).max() ?? 0
        let minSize = probes.map(\.size).min() ?? 0
        XCTAssertGreaterThanOrEqual(maxSize, 3.5, "必须有醒目亮星（最大 \(maxSize)pt）")
        XCTAssertLessThanOrEqual(minSize, 2.2, "必须有远景暗星（最小 \(minSize)pt）")
    }

    /// 亮度分层：亮星呼吸到 ≥0.95、暗星上界 ≤0.75（Pogson 亮度阶梯）。
    func test_starTiers_brightnessSpread() {
        let probes = probeStars(.stardust)
        let maxTo = probes.map(\.twinkleTo).max() ?? 0
        let minTo = probes.map(\.twinkleTo).max() == nil ? 0 : probes.map(\.twinkleTo).min() ?? 0
        XCTAssertGreaterThanOrEqual(maxTo, 0.95, "亮星必须呼吸到满亮（实际 \(maxTo)）")
        XCTAssertLessThanOrEqual(minTo, 0.75, "暗星不得与亮星同亮（实际 \(minTo)）")
    }

    /// 辉光分层：亮星辉光半径 ≥9、暗星 ≤6（辉光撑起存在感）。
    func test_starTiers_glowSpread() {
        let probes = probeStars(.stardust)
        let maxGlow = probes.map(\.shadowRadius).max() ?? 0
        let minGlow = probes.map(\.shadowRadius).min() ?? 0
        XCTAssertGreaterThanOrEqual(maxGlow, 9, "亮星辉光必须强（实际 \(maxGlow)）")
        XCTAssertLessThanOrEqual(minGlow, 6, "暗星辉光必须弱（实际 \(minGlow)）")
    }

    /// 分层关联性：尺寸最大的星必须同时是最亮的（星等一致性——大而亮的才像一等星）。
    func test_starTiers_sizeCorrelatesBrightness() {
        let probes = probeStars(.stardust).sorted { $0.size > $1.size }
        XCTAssertGreaterThanOrEqual(probes.count, 4)
        XCTAssertGreaterThanOrEqual(probes[0].twinkleTo, 0.95,
            "最大的星必须是最亮的星（星等一致）")
        XCTAssertGreaterThanOrEqual(probes[0].shadowRadius, probes.last!.shadowRadius,
            "最大的星辉光不得弱于最小的星")
    }
}

// MARK: - 换肤交叉淡入淡出（用户实证：设置里 hover 皮肤卡片预览时星尘
// 「跳跃感」——apply(skin:) 全层销毁重建=画面瞬切；F1 不换肤故无感）

extension FlowLightThemeTests {

    /// 换肤必须交叉过渡：旧皮肤内容层淡出（opacity→0 动画）、新内容层淡入
    /// （0→1），不得硬切（硬切=跳跃感）。前提是面板**在屏**（层树运行态）——
    /// 隐藏态换肤无画面可过渡，走直接切换（见 test_skinApply_whileHidden_switchesDirectly）。
    func test_skinApply_crossfadesOldAndNewContent() throws {
        let glass = FlowingGlassView(skin: .calm, reduceMotion: false)
        glass.frame = NSRect(x: 0, y: 0, width: 300, height: 200)
        glass.layoutSubtreeIfNeeded()
        glass.syncPauseStateForTesting(forceVisible: true)   // 无窗口 glass 初始是暂停态：先置运行态

        glass.apply(skin: .stardust)
        glass.layoutSubtreeIfNeeded()

        // 新内容容器：淡入动画（opacity 0→1）
        let content = try XCTUnwrap(glass.layer?.sublayers?.first {
            ($0.value(forKey: "name") as? String) == "skinContent"
        }, "应有独立内容容器层（skinContent）")
        let fadeIn = content.animation(forKey: "skinFadeIn") as? CABasicAnimation
        XCTAssertNotNil(fadeIn, "换肤后新内容必须淡入")
        XCTAssertEqual(fadeIn?.fromValue as? CGFloat ?? 1, 0, "淡入起点为透明")
        XCTAssertEqual(fadeIn?.toValue as? CGFloat ?? 0, 1, "淡入终点为不透明")

        // 旧内容容器：淡出动画（opacity→0），过渡后移除
        let fading = glass.layer!.sublayers?.first {
            ($0.value(forKey: "name") as? String) == "skinContentOld"
        }
        XCTAssertNotNil(fading, "旧内容容器必须保留并淡出（不得瞬间移除=硬切）")
        let fadeOut = fading?.animation(forKey: "skinFadeOut") as? CABasicAnimation
        XCTAssertNotNil(fadeOut, "旧内容必须挂淡出动画")
        XCTAssertEqual(fadeOut?.toValue as? CGFloat ?? 1, 0, "淡出终点为透明")
    }

    /// 首次构建（无旧层）不得触发交叉过渡（正常直出）。
    func test_firstBuild_noCrossfade() {
        let glass = FlowingGlassView(skin: .calm, reduceMotion: false)
        glass.layoutSubtreeIfNeeded()
        let hasOld = glass.layer!.sublayers?.contains {
            ($0.value(forKey: "name") as? String) == "skinContentOld"
        } ?? true
        XCTAssertFalse(hasOld, "首次构建无旧层，不得有淡出容器")
    }
}

// MARK: - 网格流动引擎契约（synthwave 手法：匀速平移一个间距→无缝回绕）

extension FlowLightThemeTests {

    /// 网格层必须挂匀速平移动画：恰好一个网格间距（回绕无缝=图案周期性）、
    /// linear 单向（无往返）、周期 3-8s；并有霓虹脉动。
    func test_gridLayer_scrollAnimation_seamlessWrap() throws {
        let glass = FlowingGlassView(skin: .grid, reduceMotion: false)
        glass.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        glass.layoutSubtreeIfNeeded()

        var gridLayer: CAShapeLayer?
        func walk(_ layer: CALayer) {
            if let l = layer as? CAShapeLayer, (l.value(forKey: "name") as? String) == "grid" {
                gridLayer = l
            }
            layer.sublayers?.forEach(walk)
        }
        walk(glass.layer!)
        let grid = try XCTUnwrap(gridLayer, "应有网格层")

        let scroll = grid.animation(forKey: "gridScroll") as? CAKeyframeAnimation
        XCTAssertNotNil(scroll, "网格必须挂匀速平移动画（gridScroll）")
        guard let scroll else { return }
        XCTAssertFalse(scroll.autoreverses, "网格平移必须单向（往返=不来回流动感）")
        XCTAssertEqual(scroll.calculationMode, .linear, "匀速（synthwave 网格恒速滑动）")
        XCTAssertGreaterThanOrEqual(scroll.duration, 3)
        XCTAssertLessThanOrEqual(scroll.duration, 8)
        let values = (scroll.values as? [NSValue])?.compactMap { $0.pointValue } ?? []
        XCTAssertEqual(values.count, 2, "位移关键帧 = 起点 → 一个晶格矢量")
        guard values.count == 2 else { return }
        guard case .grid(_, let spacing, let scrollPeriod) = SkinThemeID.grid.backdropSpec.decoration else {
            return XCTFail("网格皮肤必须有网格装饰")
        }
        // position 是层中心的**绝对坐标**：起点必须是网格层自己的模型位（画布中心）——
        // 此前写成 (0,0)→(step, 0.6·step) 绝对坐标，把网格层中心拖到面板左下角
        XCTAssertEqual(values[0].x, grid.position.x, accuracy: 0.01,
                       "平移起点必须是网格层模型位（实际 \((values[0].x, values[0].y))，模型位 \((grid.position.x, grid.position.y))）")
        XCTAssertEqual(values[0].y, grid.position.y, accuracy: 0.01, "平移起点必须是网格层模型位")
        // 位移必须是间距的整数倍晶格矢量 → 回绕时图案重合 = 无缝；间距取自网格层
        let step = try XCTUnwrap(grid.value(forKey: "gridStep") as? NSNumber,
                                 "网格层必须记录实际间距 gridStep").doubleValue
        XCTAssertEqual(step, Double(max(spacing * min(glass.bounds.width, glass.bounds.height), 12)),
                       accuracy: 0.01, "位移必须跟随布局间距")
        let dx = values[1].x - values[0].x
        let dy = values[1].y - values[0].y
        XCTAssertGreaterThan(dx + dy, 4, "位移必须可见（实际 \(dx)+\(dy)）")
        for (axis, delta) in [("x", dx), ("y", dy)] {
            let lattice = delta / step
            XCTAssertEqual(lattice, lattice.rounded(), accuracy: 0.001,
                           "\(axis) 位移必须是间距的整数倍（\(delta) / \(step) = \(lattice)）——否则回绕不无缝")
        }
        XCTAssertEqual(scroll.duration, scrollPeriod, accuracy: 0.001,
                       "每个滚动周期恰好平移一个晶格矢量")

        let pulse = grid.animation(forKey: "gridPulse")
        XCTAssertNotNil(pulse, "网格线必须有霓虹脉动")
    }

    /// 渲染层树为 RGBA 字节（行 0 = 顶部）。render(in:) 只出模型态、不求值动画——
    /// 需要动画周期内某一帧时，由测试把层摆到该帧的位置再渲染。
    private func renderedRGBA(_ view: NSView) -> (width: Int, height: Int, pixels: [UInt8]) {
        let width = Int(view.bounds.width), height = Int(view.bounds.height)
        let count = width * height * 4
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: count, alignment: 16)
        defer { buffer.deallocate() }
        let context = CGContext(data: buffer, width: width, height: height, bitsPerComponent: 8,
                                bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        view.layer!.render(in: context)
        return (width, height, [UInt8](UnsafeRawBufferPointer(start: buffer, count: count)))
    }

    /// 把网格层中心摆到指定位置渲染：返回整图 + 线像素检出的竖线列 / 横线行。
    /// 线像素 = 网格层开/关两幅渲染有差异的像素（底渐变与光斑两图相同，差异只来自网格线）。
    private func gridProbe(_ glass: FlowingGlassView, grid: CALayer, at position: CGPoint)
        -> (image: [UInt8], columns: [Int], rows: [Int]) {
        let saved = grid.position
        func set(_ block: () -> Void) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            block()
            CATransaction.commit()
        }
        set { grid.position = position; grid.opacity = 1 }
        let on = renderedRGBA(glass)
        set { grid.opacity = 0 }
        let off = renderedRGBA(glass)
        set { grid.opacity = 1; grid.position = saved }

        let width = on.width, height = on.height
        // 一条贯通画布的竖线 / 横线：该列 / 行过半像素是线像素
        var columnHits = [Int](repeating: 0, count: width)
        var rowHits = [Int](repeating: 0, count: height)
        on.pixels.withUnsafeBufferPointer { on in
            off.pixels.withUnsafeBufferPointer { off in
                var i = 0
                for y in 0..<height {
                    for x in 0..<width {
                        let p = i * 4
                        i += 1
                        let red = abs(Int(on[p]) - Int(off[p]))
                        let green = abs(Int(on[p + 1]) - Int(off[p + 1]))
                        let blue = abs(Int(on[p + 2]) - Int(off[p + 2]))
                        if max(red, max(green, blue)) > 8 {
                            columnHits[x] += 1
                            rowHits[y] += 1
                        }
                    }
                }
            }
        }
        let columns = (0..<width).filter { columnHits[$0] > height / 2 }
        let rows = (0..<height).filter { rowHits[$0] > width / 2 }
        return (on.pixels, columns, rows)
    }

    /// 均匀线族覆盖断言：相邻线间距恒为一个间距（1pt 线落在整数坐标占两列，先归并），
    /// 两侧边缘一个间距之内必有线。两条合起来即：面板内部任意位置到最近网格线 ≤ 半个间距；
    /// 边缘留白 ≤ 一个间距（画布尺寸不是间距整数倍时，流动中边缘留白在 0…一个间距间变化，
    /// 这是均匀网格的固有几何，与「大面积无网格线」的缺陷性质不同）。
    private func assertGridLattice(_ lines: [Int], span: Int, step: Double, _ label: String,
                                   file: StaticString = #filePath, line: UInt = #line) {
        guard let firstLine = lines.first else {
            return XCTFail("\(label) 未检出网格线（面板此相位没有网格）", file: file, line: line)
        }
        var groups: [[Int]] = [[firstLine]]
        for line in lines.dropFirst() {
            if line - groups[groups.count - 1].last! <= 1 { groups[groups.count - 1].append(line) }
            else { groups.append([line]) }
        }
        let centers = groups.map { Double($0.reduce(0, +)) / Double($0.count) }
        for i in 1..<centers.count {
            XCTAssertEqual(centers[i] - centers[i - 1], step, accuracy: 1.5,
                           "\(label) 相邻线间距必须恒为一个间距（实际 \(centers)）", file: file, line: line)
        }
        XCTAssertLessThanOrEqual(centers[0], step + 2,
                                 "\(label) 起始边缘一个间距内必须有网格线（实际 \(centers)）", file: file, line: line)
        XCTAssertGreaterThanOrEqual(centers[centers.count - 1], Double(span) - step - 2,
                                    "\(label) 末侧边缘一个间距内必须有网格线（实际 \(centers)）", file: file, line: line)
    }

    /// 网格必须铺满整个面板且回绕无缝（实测缺陷：position 关键帧是绝对坐标，
    /// 网格层中心被拖到面板左下角，600×400 下 52–62% 面积没有网格线）。
    /// 对动画周期内三个相位（起点 / 中点 / 终点）逐个摆位渲染：线族间距恒定且覆盖到两侧边缘；
    /// 周期末画面与周期初画面逐像素一致（平移整数个间距后图案重合）。
    func test_gridLayer_fillsPanelAcrossScrollPeriod_andWrapsSeamlessly() throws {
        guard case .grid(_, let spacing, _) = SkinThemeID.grid.backdropSpec.decoration else {
            return XCTFail("网格皮肤必须有网格装饰")
        }
        // Toast / 常规面板 / F1 面板
        for size in [CGSize(width: 128, height: 44), CGSize(width: 600, height: 400),
                     CGSize(width: 1472, height: 600)] {
            let label = "\(Int(size.width))x\(Int(size.height))"
            let glass = FlowingGlassView(skin: .grid, reduceMotion: false)
            glass.frame = NSRect(origin: .zero, size: size)
            glass.layoutSubtreeIfNeeded()
            let grid = try XCTUnwrap(layer(named: "grid", in: glass), "\(label) 应有网格层")
            let scroll = try XCTUnwrap(grid.animation(forKey: "gridScroll") as? CAKeyframeAnimation,
                                       "\(label) 网格必须挂 gridScroll")
            let values = (scroll.values as? [NSValue])?.compactMap { $0.pointValue } ?? []
            guard values.count == 2 else {
                XCTFail("\(label) 位移关键帧应为 2 个"); continue
            }
            let step = Double(max(spacing * min(size.width, size.height), 12))

            var frames: [[UInt8]] = []
            for progress in [0.0, 0.5, 1.0] {
                let position = CGPoint(x: values[0].x + (values[1].x - values[0].x) * CGFloat(progress),
                                       y: values[0].y + (values[1].y - values[0].y) * CGFloat(progress))
                let probe = gridProbe(glass, grid: grid, at: position)
                frames.append(probe.image)
                assertGridLattice(probe.columns, span: Int(size.width), step: step,
                                  "\(label) t=\(progress) 竖线")
                assertGridLattice(probe.rows, span: Int(size.height), step: step,
                                  "\(label) t=\(progress) 横线")
            }
            var worst = 0
            frames[0].withUnsafeBufferPointer { start in
                frames[2].withUnsafeBufferPointer { end in
                    for i in 0..<start.count {
                        worst = max(worst, abs(Int(start[i]) - Int(end[i])))
                    }
                }
            }
            XCTAssertLessThanOrEqual(worst, 3,
                                     "\(label) 回绕处画面必须与周期初一致（最大像素差 \(worst)/255）")
        }
    }
}

// MARK: - 幻彩流光 field 渐隐遮罩（实测缺陷：CAGradientLayer .radial 作 mask 不渲染，
// 整个 field 容器——三团流光+双彩环——不可见；且遮罩半径按「半宽」取基准，
// 透明边界只有 0.36 倍面板宽，丝带环环带半径 0.30–0.40 倍面板宽基本落在渐隐区外）

extension FlowLightThemeTests {

    /// 面板相对坐标采样（relY 向上；renderedRGBA 的行 0 是顶部）。
    private func pixel(_ image: (width: Int, height: Int, pixels: [UInt8]),
                       relX: CGFloat, relY: CGFloat) -> (r: Int, g: Int, b: Int) {
        let x = min(max(Int(relX * CGFloat(image.width)), 0), image.width - 1)
        let y = min(max(Int((1 - relY) * CGFloat(image.height)), 0), image.height - 1)
        let p = (y * image.width + x) * 4
        return (Int(image.pixels[p]), Int(image.pixels[p + 1]), Int(image.pixels[p + 2]))
    }

    /// 两像素最大通道差（0…255）。
    private func contrast(_ a: (r: Int, g: Int, b: Int), _ b: (r: Int, g: Int, b: Int)) -> Int {
        max(abs(a.r - b.r), abs(a.g - b.g), abs(a.b - b.b))
    }

    private func setLayer(_ block: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        block()
        CATransaction.commit()
    }

    /// field 容器的遮罩必须是位图层（本机 CAGradientLayer .radial 作 mask 不渲染），
    /// 且拉伸铺满容器——遮罩成「轴比 = 容器宽高比」的椭圆，随面板尺寸自适应。
    func test_fieldMask_isBitmapMask_stretchedToContainer() throws {
        let glass = FlowingGlassView(skin: .prismaticFlow, reduceMotion: false)
        glass.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
        glass.layoutSubtreeIfNeeded()
        let field = try XCTUnwrap(layer(named: "field", in: glass), "幻彩流光必须有 field 容器")
        let mask = try XCTUnwrap(field.mask, "field 容器必须有渐隐遮罩")
        XCTAssertFalse(mask is CAGradientLayer,
                       "遮罩不得是 CAGradientLayer（.radial 作 mask 本机不渲染 = 整块 field 不可见）")
        XCTAssertNotNil(mask.contents, "遮罩必须是预渲染位图")
        XCTAssertEqual(mask.contentsGravity, .resize, "遮罩位图必须拉伸到容器（椭圆轴比 = 容器宽高比）")
        XCTAssertEqual(mask.frame, field.bounds, "遮罩必须铺满 field 容器")

        glass.frame = NSRect(x: 0, y: 0, width: 128, height: 44)   // Toast 尺寸
        glass.layoutSubtreeIfNeeded()
        XCTAssertEqual(field.mask?.frame, field.bounds, "容器改尺寸后遮罩必须跟随")
        XCTAssertEqual(field.bounds.size, CGSize(width: 128, height: 44), "field 容器必须跟随面板尺寸")
    }

    /// field 内容可见且有边缘渐隐（render(in:) 模型态；对照 = field 容器整体透明）：
    /// 双彩环环带中心线、三团流光处差异显著；四边中点与四角差异≈0。
    /// 尺寸覆盖 Toast → F1 面板，外加竖长面板（贴图窗口任意尺寸）。
    func test_fieldMask_showsRingsAndFlow_withEdgeFade_acrossSizes() throws {
        let spec = SkinThemeID.prismaticFlow.backdropSpec
        let sizes = [CGSize(width: 128, height: 44), CGSize(width: 400, height: 300),
                     CGSize(width: 600, height: 400), CGSize(width: 880, height: 280),
                     CGSize(width: 1472, height: 600), CGSize(width: 300, height: 400)]
        for size in sizes {
            let label = "\(Int(size.width))x\(Int(size.height))"
            let glass = FlowingGlassView(skin: .prismaticFlow, reduceMotion: false)
            glass.frame = NSRect(origin: .zero, size: size)
            glass.layoutSubtreeIfNeeded()
            let field = try XCTUnwrap(layer(named: "field", in: glass), "\(label) 应有 field 容器")
            let shown = renderedRGBA(glass)
            setLayer { field.opacity = 0 }
            let hidden = renderedRGBA(glass)
            setLayer { field.opacity = 1 }
            let width = size.width, height = size.height, maxDim = max(width, height)
            func delta(_ relX: CGFloat, _ relY: CGFloat) -> Int {
                contrast(pixel(shown, relX: relX, relY: relY), pixel(hidden, relX: relX, relY: relY))
            }

            // 双彩环环带中心线（左右两侧）：必须可见
            for (index, ring) in spec.rings.enumerated() {
                let radius = (ring.maskStops[1] + ring.maskStops[2]) / 2 * ring.outerRadius * maxDim
                for side in [CGFloat(-1), CGFloat(1)] {
                    let value = delta(0.5 + side * radius / width, 0.5)
                    XCTAssertGreaterThanOrEqual(value, 30,
                                                "\(label) 环 \(index) 环带必须可见（对比 \(value)/255）")
                }
            }
            // 三团流光（模型态在面板中心）及其公转轨道处：必须可见
            XCTAssertGreaterThanOrEqual(delta(0.5, 0.5), 30, "\(label) 流光团必须可见")
            XCTAssertGreaterThanOrEqual(delta(0.5 + 0.3 * width / width, 0.5), 30,
                                        "\(label) 流光公转轨道处必须可见")

            // 边缘渐隐：四边中点与四角，field 内容必须消融
            let edgeX = 0.5 / width, edgeY = 0.5 / height
            let edges: [(String, CGFloat, CGFloat)] = [
                ("上中", 0.5, 1 - edgeY), ("下中", 0.5, edgeY),
                ("左中", edgeX, 0.5), ("右中", 1 - edgeX, 0.5),
                ("左下角", edgeX, edgeY), ("右上角", 1 - edgeX, 1 - edgeY),
            ]
            for (name, x, y) in edges {
                let value = delta(x, y)
                XCTAssertLessThanOrEqual(value, 8, "\(label) 面板边缘必须消融（\(name) 对比 \(value)/255）")
            }
        }
    }

    /// 遮罩自适应不得以切掉环带为代价：宽面板（宽 ≥ 高）上环带中心线处，
    /// 有无遮罩的像素必须一致——环带主体落在遮罩全保留区内。
    func test_fieldMask_doesNotClipRingBands_onWidePanels() throws {
        let spec = SkinThemeID.prismaticFlow.backdropSpec
        for size in [CGSize(width: 128, height: 44), CGSize(width: 600, height: 400),
                     CGSize(width: 1472, height: 600)] {
            let label = "\(Int(size.width))x\(Int(size.height))"
            let glass = FlowingGlassView(skin: .prismaticFlow, reduceMotion: false)
            glass.frame = NSRect(origin: .zero, size: size)
            glass.layoutSubtreeIfNeeded()
            let field = try XCTUnwrap(layer(named: "field", in: glass), "\(label) 应有 field 容器")
            let mask = try XCTUnwrap(field.mask)
            let masked = renderedRGBA(glass)
            setLayer { field.mask = nil }
            let unmasked = renderedRGBA(glass)
            setLayer { field.mask = mask }
            let maxDim = max(size.width, size.height)
            for (index, ring) in spec.rings.enumerated() {
                let radius = (ring.maskStops[1] + ring.maskStops[2]) / 2 * ring.outerRadius * maxDim
                for side in [CGFloat(-1), CGFloat(1)] {
                    let x = 0.5 + side * radius / size.width
                    let value = contrast(pixel(masked, relX: x, relY: 0.5), pixel(unmasked, relX: x, relY: 0.5))
                    XCTAssertLessThanOrEqual(value, 4,
                                             "\(label) 环 \(index) 环带主体不得被遮罩削弱（有无遮罩差 \(value)/255）")
                }
            }
        }
    }
}

// MARK: - 层树时间基（实测缺陷：换肤后新皮肤在已存在的面板上整段静止）
//
// 机制：面板 orderOut 隐藏即暂停根层，恢复时根层 beginTime = 媒体时间 − 累计隐藏时长，
// 整棵层树的本地时间从此比媒体时间滞后同等时长（面板长期复用，滞后量随使用时间累积）。
// 动画 beginTime 相对的是层本地时间——挂动画若用媒体时间起算，新动画要等
// 「累计隐藏时长 − 相位」秒才启动，其间层停在模型态（光斑在中心位、不透明度 1.0）。

extension FlowLightThemeTests {

    /// 离屏面板（所有屏幕并集的左下角外侧，用户不可见）：让层树进入渲染进程，presentation 层可用。
    private func offscreenPanel() -> NSPanel {
        let left = NSScreen.screens.map { $0.frame.minX }.min() ?? -6000
        let bottom = NSScreen.screens.map { $0.frame.minY }.min() ?? -6000
        let panel = NSPanel(contentRect: NSRect(x: left - 700, y: bottom - 500, width: 600, height: 400),
                            styleMask: [.borderless], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.stationary, .ignoresCycle, .transient, .fullScreenAuxiliary]
        panel.hasShadow = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.ignoresMouseEvents = true
        panel.orderFrontRegardless()
        return panel
    }

    /// 驱动主 run loop 让层树提交 / presentation 层刷新。
    private func spin(_ seconds: TimeInterval) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.003))
        }
    }

    private func distance(_ a: CGPoint?, _ b: CGPoint?) -> CGFloat {
        guard let a, let b else { return .greatestFiniteMagnitude }
        return hypot(a.x - b.x, a.y - b.y)
    }

    /// 挂载时间基契约（数值，零等待）：在「已累计隐藏 12s」的层树上换肤并恢复，
    /// 新皮肤每一个动画在层本地时间轴上都必须立即处于规格相位（已在途中），不得未启动。
    /// 真实路径：无窗口 glass = 隐藏态，apply 走真实 rebuild，再经 syncPauseState 恢复；
    /// 根层 beginTime 拨成「媒体时间 − 12」即 resumeAnimations 隐藏 12s 后恢复写入的时间基。
    func test_engine_attachmentsUseLayerTreeTimeBase_afterHiddenTimeAccumulates() {
        let hidden: CFTimeInterval = 12
        let from: SkinThemeID = .aurora
        for skin in SkinThemeID.allCases where skin != from {
            let glass = FlowingGlassView(skin: from, reduceMotion: false)
            glass.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
            glass.layoutSubtreeIfNeeded()
            glass.syncPauseStateForTesting(forceVisible: true)          // 运行态
            glass.layer!.beginTime = CACurrentMediaTime() - hidden       // 累计隐藏 12s
            glass.syncPauseStateForTesting()                             // 面板隐藏 → 暂停（真实触发面）
            XCTAssertEqual(glass.containerSpeedForTesting, 0, "隐藏后面板应暂停")
            glass.apply(skin: skin)                                      // 隐藏中收到 skinDidChange
            glass.layoutSubtreeIfNeeded()
            glass.syncPauseStateForTesting(forceVisible: true)           // 重新在屏 → 恢复

            // 1) 层树里不允许存在任何「尚未启动」的动画
            var checked = 0
            func audit(_ layer: CALayer) {
                let localNow = layer.convertTime(CACurrentMediaTime(), from: nil)
                for key in layer.animationKeys() ?? [] {
                    guard let animation = layer.animation(forKey: key) else { continue }
                    checked += 1
                    let elapsed = localNow - animation.beginTime
                    XCTAssertGreaterThanOrEqual(
                        elapsed, -0.01,
                        "\(skin.rawValue) \(layer.name ?? "?").\(key) 恢复后必须已在播放（有效时间 \(elapsed)s < 0 = 未启动=静止）")
                }
                layer.sublayers?.forEach(audit)
            }
            audit(glass.layer!)
            XCTAssertGreaterThan(checked, 3, "\(skin.rawValue) 应挂了一组动画（实际 \(checked)）")

            // 2) 首挂相位 = 规格相位（「呼出时已在途中」的官方负 delay 语义）
            let spec = skin.backdropSpec
            for (index, blob) in spec.blobs.enumerated() {
                guard let drift = layer(named: "blob-\(index)", in: glass)?.animation(forKey: "skinDrift") else { continue }
                let localNow = layer(named: "blob-\(index)", in: glass)!.convertTime(CACurrentMediaTime(), from: nil)
                XCTAssertEqual(localNow - drift.beginTime, blob.phase, accuracy: 0.5,
                               "\(skin.rawValue) blob-\(index) 公转相位必须为规格 \(blob.phase)s（实际 \(localNow - drift.beginTime)）")
            }
            for (index, ring) in spec.rings.enumerated() {
                guard let host = layer(named: "ring-\(index)", in: glass),
                      let rotate = host.animation(forKey: "ringRotate") else { continue }
                let localNow = host.convertTime(CACurrentMediaTime(), from: nil)
                XCTAssertEqual(localNow - rotate.beginTime, ring.phase, accuracy: 0.5,
                               "\(skin.rawValue) ring-\(index) 相位必须为规格 \(ring.phase)s")
            }
            if case .grid(_, _, _) = spec.decoration, let grid = layer(named: "grid", in: glass),
               let scroll = grid.animation(forKey: "gridScroll") {
                let localNow = grid.convertTime(CACurrentMediaTime(), from: nil)
                XCTAssertEqual(localNow - scroll.beginTime, 0, accuracy: 0.5,
                               "\(skin.rawValue) 网格平移必须已启动（相位 0）")
            }
        }
    }

    /// 行为级（离屏窗口 + presentation 层）：累计隐藏 12s 的面板上换肤，重开后新皮肤
    /// 必须立即在动——光斑已在公转轨道上，而不是停在模型位静止。
    func test_engine_skinSwitchOnReopenedPanel_animatesImmediately() throws {
        let panel = offscreenPanel()
        defer { panel.orderOut(nil) }
        let width: CGFloat = 600, height: CGFloat = 400
        let glass = FlowingGlassView(skin: .aurora, reduceMotion: false)
        glass.frame = NSRect(x: 0, y: 0, width: width, height: height)
        panel.contentView!.addSubview(glass)
        glass.layoutSubtreeIfNeeded()
        glass.syncPauseStateForTesting()                       // 在屏 → 恢复
        spin(0.15)
        glass.layer!.beginTime = CACurrentMediaTime() - 12     // 等价「隐藏 12s 后恢复」的时间基
        spin(0.1)
        glass.apply(skin: .calm)                               // 隐藏期间换肤
        XCTAssertEqual(glass.containerSpeedForTesting, 1, "重开前层树应处于运行态")
        spin(0.3)                                              // 重开后 0.3s

        for (index, blob) in SkinThemeID.calm.backdropSpec.blobs.enumerated() {
            let blobLayer = try XCTUnwrap(layer(named: "blob-\(index)", in: glass))
            let shown = try XCTUnwrap(blobLayer.presentation(), "离屏窗口内 presentation 层应可用")
            let moved = distance(shown.position, blobLayer.position)
            XCTAssertGreaterThan(moved, 1, "blob-\(index) 重开后必须已离开模型位（偏离 \(moved)pt = 静止）")
            let center = CGPoint(x: width * blob.center.x, y: height * blob.center.y)
            let orbit = hypot((shown.position.x - center.x) / (width * blob.orbitRadius.x),
                              (shown.position.y - center.y) / (height * blob.orbitRadius.y))
            // 游移轨道的半径在 [1−w, 1+w]（外摆线次级摆幅），纯椭圆为 1
            let tolerance = 0.1 + Double(blob.orbitWobble)
            XCTAssertEqual(orbit, 1, accuracy: tolerance,
                           "blob-\(index) 重开后必须已在公转轨道上（归一化 \(orbit)）")
        }
        glass.removeFromSuperview()
    }

    /// 回归保护（「切画面」根治不回退）：暂停/恢复不得跳相位——隐藏前后 presentation 位置连续、
    /// 暂停期间冻结、恢复后继续流动；且恢复后层树本地时间比媒体时间滞后≈隐藏时长（R1 机制前提）。
    func test_engine_pauseResume_keepsPhaseContinuous() throws {
        let panel = offscreenPanel()
        defer { panel.orderOut(nil) }
        // 合成规格（纯椭圆、小半径快轨道）：真实皮肤已接入游移/色相，位移尺度不再适合
        // 「瞬间连续」断言；小轨道保证 0.1s 正常前进量 << 3pt 容差
        // （轨道半轴 48/20pt、周期 10s → 约 1.7pt/0.1s）
        let glass = FlowingGlassView(skin: .calm, reduceMotion: false, spec: Self.makeSpec(
            blobs: [Self.makeBlob(orbitRadius: CGPoint(x: 0.08, y: 0.05), orbitPeriod: 10)]))
        glass.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
        panel.contentView!.addSubview(glass)
        glass.layoutSubtreeIfNeeded()
        glass.syncPauseStateForTesting()                       // 在屏 → 恢复
        spin(0.2)
        let blob = try XCTUnwrap(layer(named: "blob-0", in: glass))
        let running = try XCTUnwrap(blob.presentation()?.position)

        panel.orderOut(nil)
        spin(0.1)
        glass.syncPauseStateForTesting()                       // 离屏 → 暂停
        XCTAssertEqual(glass.containerSpeedForTesting, 0, "隐藏后必须暂停")
        let paused = try XCTUnwrap(blob.presentation()?.position)
        XCTAssertLessThan(distance(running, paused), 3, "暂停瞬间位置必须连续（不得跳相位）")
        spin(0.3)                                              // 隐藏 0.3s
        let frozen = try XCTUnwrap(blob.presentation()?.position)
        XCTAssertEqual(distance(paused, frozen), 0, accuracy: 0.01, "暂停期间必须冻结")

        panel.orderFrontRegardless()
        spin(0.05)
        glass.syncPauseStateForTesting()                       // 在屏 → 恢复
        XCTAssertEqual(glass.containerSpeedForTesting, 1, "重开后必须恢复")
        let resumed = try XCTUnwrap(blob.presentation()?.position)
        XCTAssertLessThan(distance(frozen, resumed), 2.5, "恢复瞬间位置必须连续（不得跳相位）")
        let lag = CACurrentMediaTime() - glass.layer!.convertTime(CACurrentMediaTime(), from: nil)
        XCTAssertGreaterThan(lag, 0.2, "恢复后层树本地时间应比媒体时间滞后≈隐藏时长（实际 \(lag)）")
        XCTAssertLessThan(lag, 2, "滞后量应约等于隐藏时长（实际 \(lag)）")
        spin(0.4)
        let later = try XCTUnwrap(blob.presentation()?.position)
        XCTAssertGreaterThan(distance(resumed, later), 0.3, "恢复后必须继续流动")
        glass.removeFromSuperview()
    }
}

// MARK: - 隐藏态换肤的交叉过渡（与 R1 同一触发链路：呼出前换肤 → 面板隐藏中 → 重开）

extension FlowLightThemeTests {

    /// 隐藏态换肤没有可见的旧画面可过渡：必须直接切换——旧内容层立即让位、新内容层不挂淡入，
    /// 重开瞬间新皮肤完整呈现。
    /// 实测缺陷：暂停期 apply 后恢复，新内容层停在 opacity 0 起点再淡入 0.25s，而旧层却按
    /// 墙钟 0.4s 后被移除（淡出被层树暂停冻结、移除计时不受暂停约束）——每次呼出前换肤
    /// （随机皮肤 rollForSummon / 设置页切皮肤后回到面板），面板出现瞬间背景闪透。
    func test_skinApply_whileHidden_switchesDirectly_withoutFadeIn() throws {
        let panel = offscreenPanel()
        defer { panel.orderOut(nil) }
        let glass = FlowingGlassView(skin: .aurora, reduceMotion: false)
        glass.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
        panel.contentView!.addSubview(glass)
        glass.layoutSubtreeIfNeeded()
        glass.syncPauseStateForTesting()                       // 在屏 → 恢复
        spin(0.15)

        panel.orderOut(nil)
        spin(0.1)
        glass.syncPauseStateForTesting()                       // 离屏 → 暂停
        XCTAssertEqual(glass.containerSpeedForTesting, 0, "隐藏后应暂停")

        glass.apply(skin: .calm)                               // 隐藏中换肤
        let named: (String) -> [CALayer] = { name in
            (glass.layer!.sublayers ?? []).filter { ($0.value(forKey: "name") as? String) == name }
        }
        XCTAssertEqual(named("skinContentOld").count, 0,
                       "隐藏态换肤不得保留淡出中的旧内容层（实际 \(named("skinContentOld").count) 个）")
        let content = try XCTUnwrap(named("skinContent").first, "应有新内容层")
        XCTAssertNil(content.animation(forKey: "skinFadeIn"), "隐藏态换肤不得挂淡入（恢复后背景从透明淡入=闪透）")
        XCTAssertEqual(content.opacity, 1)
        // 新皮肤的动画照常挂载
        XCTAssertNotNil(layer(named: "blob-0", in: glass)?.animation(forKey: "skinDrift"),
                        "隐藏态换肤后新皮肤动画必须照常挂载")

        panel.orderFrontRegardless()
        spin(0.05)
        glass.syncPauseStateForTesting()                       // 在屏 → 恢复
        spin(0.03)
        let shown = try XCTUnwrap(content.presentation())
        XCTAssertGreaterThan(shown.opacity, 0.98,
                             "重开瞬间新皮肤必须完整呈现（呈现 opacity \(shown.opacity)）")
        glass.removeFromSuperview()
    }
}

// MARK: - 隐藏期间换肤后的装饰层动画（呼出前换肤 =「每次打开随机」的标准路径）

extension FlowLightThemeTests {

    /// 隐藏期间换肤：rebuild 只挂光斑/彩环，装饰层（网格/星尘/流星）动画留待重开时由
    /// 「可见分支」补挂。测试入口 forceVisible 必须走与真实 syncPauseState 同一段逻辑——
    /// 此前钩子单独复刻了一份且漏了网格分支：离屏探针据此得出「隐藏换肤后网格静止」的假阳性。
    func test_engine_hiddenSkinSwitch_attachesDecorationAnimationsOnResume() throws {
        let cases: [(skin: SkinThemeID, layer: String, keys: [String])] = [
            (.grid, "grid", ["gridScroll", "gridPulse"]),
            (.stardust, "star-0", ["starSweep", "starTwinkle"]),
            (.meteor, "meteor-0", ["meteorFade", "meteorSweep", "meteorGrow"]),
        ]
        for target in cases {
            let glass = FlowingGlassView(skin: .calm, reduceMotion: false)              // 无窗口 = 隐藏态
            glass.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
            glass.layoutSubtreeIfNeeded()
            XCTAssertEqual(glass.containerSpeedForTesting, 0, "无窗口 glass 应为暂停态")
            glass.apply(skin: target.skin)                         // 隐藏期间换肤
            XCTAssertEqual(glass.containerSpeedForTesting, 0, "隐藏期间换肤后仍应暂停")

            glass.syncPauseStateForTesting(forceVisible: true)     // 重开 → 可见分支

            XCTAssertEqual(glass.containerSpeedForTesting, 1, "\(target.skin.rawValue) 重开后应恢复运行")
            let layer = try XCTUnwrap(layer(named: target.layer, in: glass),
                                      "\(target.skin.rawValue) 应有装饰层 \(target.layer)")
            for key in target.keys {
                XCTAssertNotNil(layer.animation(forKey: key),
                                "\(target.skin.rawValue) 重开后 \(target.layer).\(key) 必须已挂载")
            }
        }
    }
}

// MARK: - 引擎动效语言 v2（流动性第二阶段：游移轨道/呼吸解耦/色相流动/连续环/叠加装饰/原地闪烁）

extension FlowLightThemeTests {

    /// 合成规格注入：specOverride 优先于当前皮肤规格——测试用小规格验证引擎行为。
    func test_engine_specInjection_usesOverrideSpec() {
        let custom = Self.makeSpec(
            blobs: [Self.makeBlob()],
            decoration: .none)
        let glass = FlowingGlassView(skin: .calm, reduceMotion: false, spec: custom)
        glass.frame = NSRect(x: 0, y: 0, width: 300, height: 200)
        var blobs: [CALayer] = []
        func walk(_ layer: CALayer) {
            if (layer.value(forKey: "name") as? String)?.hasPrefix("blob-") == true { blobs.append(layer) }
            layer.sublayers?.forEach(walk)
        }
        walk(glass.layer!)
        XCTAssertEqual(blobs.count, 1, "应使用注入规格（1 个光斑），而非 calm 的 2 个")
    }

    /// 复合轨道（外摆线游移）：主椭圆转 2 圈 + 反向 3:2 次级小圆，145 点首尾重合、
    /// duration = 2×公转周期、采样点符合公式、归一化半径 ∈ [1−w, 1+w]、段长忽快忽慢；
    /// wobble == 0 保持 73 点匀速椭圆。
    func test_engine_orbitWobble_epicycloidKeyframes() throws {
        let blob = Self.makeBlob(orbitRadius: CGPoint(x: 0.2, y: 0.1), orbitPeriod: 10,
                                 orbitPhase: 0.5, orbitWobble: 0.4)
        let glass = Self.makeGlass(spec: Self.makeSpec(blobs: [blob]), size: CGSize(width: 600, height: 400))
        let layer = try XCTUnwrap(layer(named: "blob-0", in: glass))
        let drift = try XCTUnwrap(layer.animation(forKey: "skinDrift") as? CAKeyframeAnimation)
        let values = try XCTUnwrap(drift.values as? [NSValue])
        XCTAssertEqual(values.count, 145, "外摆线采样 144 段 + 首尾重合点")
        XCTAssertEqual(drift.duration, 20, accuracy: 0.001, "duration = 2×公转周期")
        let p0 = values[0].pointValue, pN = values[144].pointValue
        XCTAssertEqual(p0.x, pN.x, accuracy: 0.5, "首尾重合（回绕无跳变）")
        XCTAssertEqual(p0.y, pN.y, accuracy: 0.5)

        let bounds = glass.bounds
        let centerX = bounds.width * blob.center.x
        let centerY = bounds.height * blob.center.y
        let rx = bounds.width * blob.orbitRadius.x
        let ry = bounds.height * blob.orbitRadius.y
        let wobble: CGFloat = 0.4
        for step in stride(from: 0, through: 144, by: 16) {
            let u = Double(step) / 144
            let theta = Double(blob.orbitPhase) + u * 2 * .pi * 2
            let psi = Double(blob.orbitPhase) * 1.7 - u * 2 * .pi * 3
            let ex = centerX + rx * (CGFloat(cos(theta)) + wobble * CGFloat(cos(psi)))
            let ey = centerY + ry * (CGFloat(sin(theta)) + wobble * CGFloat(sin(psi)))
            let actual = values[step].pointValue
            XCTAssertEqual(actual.x, ex, accuracy: 0.5, "step \(step) x 偏离外摆线公式")
            XCTAssertEqual(actual.y, ey, accuracy: 0.5, "step \(step) y 偏离外摆线公式")
            // 归一化（椭圆坐标）半径 ∈ [1−w, 1+w]
            let nx = (actual.x - centerX) / rx
            let ny = (actual.y - centerY) / ry
            let norm = hypot(nx, ny)
            XCTAssertLessThanOrEqual(norm, 1.42, "step \(step) 归一化半径超出摆幅")
        }
        // 段长忽快忽慢（外摆线本性）：max/min > 1.3
        var lengths: [CGFloat] = []
        for step in 0..<144 {
            let a = values[step].pointValue, b = values[step + 1].pointValue
            lengths.append(hypot(b.x - a.x, b.y - a.y))
        }
        let maxLen = lengths.max()!, minLen = lengths.min()!
        XCTAssertGreaterThan(maxLen / max(minLen, 0.0001), 1.3,
                             "段长比 \(maxLen / minLen) —— 游移必须忽快忽慢（非匀速）")
    }

    /// wobble == 0：保持原匀速椭圆公转（73 点整圆、duration = 公转周期）。
    func test_engine_noWobble_keepsCircularOrbit() throws {
        let blob = Self.makeBlob(orbitRadius: CGPoint(x: 0.2, y: 0.1), orbitPeriod: 10)
        let glass = Self.makeGlass(spec: Self.makeSpec(blobs: [blob]), size: CGSize(width: 600, height: 400))
        let drift = try XCTUnwrap(layer(named: "blob-0", in: glass)?.animation(forKey: "skinDrift") as? CAKeyframeAnimation)
        XCTAssertEqual(drift.values?.count, 73)
        XCTAssertEqual(drift.duration, 10, accuracy: 0.001)
    }

    /// 呼吸解耦：透明度呼吸与缩放不再同周期同相位（同步脉冲显机械）——
    /// breathe duration = 1.5×period、初相错开半周期。
    func test_engine_breathe_decoupledFromScale() throws {
        let blob = Self.makeBlob(period: 12, phase: 3, opacityRange: 0.3...0.7)
        let glass = Self.makeGlass(spec: Self.makeSpec(blobs: [blob]), size: CGSize(width: 400, height: 300))
        let blobLayer = try XCTUnwrap(layer(named: "blob-0", in: glass))
        let scale = try XCTUnwrap(blobLayer.animation(forKey: "skinScale")) as CAAnimation
        let breathe = try XCTUnwrap(blobLayer.animation(forKey: "skinBreathe")) as CAAnimation
        XCTAssertEqual(scale.duration, 12, accuracy: 0.001)
        XCTAssertEqual(breathe.duration, 18, accuracy: 0.001, "呼吸周期 = 1.5×缩放周期（去同步）")
        let layerNow = blobLayer.convertTime(CACurrentMediaTime(), from: nil)
        XCTAssertEqual(layerNow - scale.beginTime, 3, accuracy: 0.1, "缩放相位 = phase")
        XCTAssertEqual(layerNow - breathe.beginTime, 9, accuracy: 0.1, "呼吸相位 = phase + 半周期")
    }

    /// 色相流动：hueShift ≠ 0 的光斑挂 contents 交叉动画（from/to 均为位图、
    /// 两图中心像素色相差 ≈ hueShift）；带调色板轮换的皮肤绝不挂。
    func test_engine_hueFlow_contentsAnimation() throws {
        let magenta = NSColor(srgbRed: 0.85, green: 0.15, blue: 0.55, alpha: 0.6)
        let blob = Self.makeBlob(innerColor: magenta, hueShift: 20, huePeriod: 8)
        let glass = Self.makeGlass(spec: Self.makeSpec(blobs: [blob]), size: CGSize(width: 400, height: 300))
        let blobLayer = try XCTUnwrap(layer(named: "blob-0", in: glass))
        let hue = try XCTUnwrap(blobLayer.animation(forKey: "skinHue") as? CABasicAnimation,
                                "色相流动动画必须挂载")
        let from = try XCTUnwrap(hue.fromValue) as! CGImage
        let to = try XCTUnwrap(hue.toValue) as! CGImage
        let hueDelta = try Self.centerPixelHueDelta(from: from, to: to)
        XCTAssertEqual(hueDelta, 20, accuracy: 5, "两图中心像素色相应相差 hueShift 度（实际 \(hueDelta)）")
        XCTAssertEqual(hue.duration, 8, accuracy: 0.001)

        // hueShift == 0 的合成规格不挂（真实皮肤已按流动性阶段接入色相流动）
        let plain = Self.makeGlass(
            spec: Self.makeSpec(blobs: [Self.makeBlob(hueShift: 0)]),
            size: CGSize(width: 300, height: 200))
        XCTAssertNil(layer(named: "blob-0", in: plain)?.animation(forKey: "skinHue"),
                     "hueShift = 0 不得挂色相动画")

        // 调色板轮换皮肤（幻彩流光）不挂——rotatePalette 会整体替换 contents
        let prismatic = FlowingGlassView(skin: .prismaticFlow, reduceMotion: false)
        prismatic.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        prismatic.layoutSubtreeIfNeeded()
        prismatic.layout()
        XCTAssertNil(layer(named: "blob-0", in: prismatic)?.animation(forKey: "skinHue"),
                     "调色板轮换皮肤不得挂色相动画")
    }

    /// 连续环：单向整圈线性旋转（不 autoreverse）、无逐段缓动；scale/translate 全等值
    /// 时不挂形变动画。非连续环保持官方 alternate 往返。
    func test_engine_continuousRing_unidirectionalLoop() throws {
        let ring = SkinRing(
            conicColors: [.systemRed, .systemGreen, .systemBlue, .systemRed],
            startAngleDegrees: 0, innerRadius: 0.3, outerRadius: 0.9, alpha: 0.3,
            maskStops: [0.0, 0.44, 0.58, 1.0],
            rotationDegrees: [0, 360], scaleX: [1], scaleY: [1],
            period: 40, continuous: true)
        let glass = Self.makeGlass(spec: Self.makeSpec(blobs: [Self.makeBlob()], rings: [ring]),
                                   size: CGSize(width: 400, height: 300))
        let host = try XCTUnwrap(layer(named: "ring-0", in: glass))
        let rotate = try XCTUnwrap(host.animation(forKey: "ringRotate") as? CAKeyframeAnimation)
        XCTAssertFalse(rotate.autoreverses, "连续环不得往返")
        let degrees = try XCTUnwrap(rotate.values as? [CGFloat])
        XCTAssertEqual(degrees, [0, CGFloat.pi * 2], "连续环旋转 [0, 2π]")
        XCTAssertNil(host.animation(forKey: "ringScaleX"), "等值形变不得挂动画")
        XCTAssertNil(host.animation(forKey: "ringScaleY"))
        // 对照：官方 alternate（幻彩流光谱环）保持往返
        let prismatic = FlowingGlassView(skin: .prismaticFlow, reduceMotion: false)
        prismatic.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        prismatic.layoutSubtreeIfNeeded()
        prismatic.layout()
        let official = try XCTUnwrap(layer(named: "ring-0", in: prismatic)?.animation(forKey: "ringRotate"))
        XCTAssertTrue(official.autoreverses, "官方 alternate 环必须往返")
    }

    /// 叠加装饰与主装饰并存：各自 installDecoration、各自布局、各自补挂动画（去抖）。
    func test_engine_overlayDecoration_installedAndAnimated() throws {
        let spec = Self.makeSpec(
            blobs: [Self.makeBlob()],
            decoration: .meteors([SkinMeteorStreak(startX: 0.8, startY: 0.85, length: 0.1,
                                                   angleDegrees: -22, cycle: 9, delay: 1)]),
            overlay: .stars(Self.makeStarField(travel: .zero, count: 6)))
        let glass = Self.makeGlass(spec: spec, size: CGSize(width: 400, height: 300))
        let meteor = try XCTUnwrap(layer(named: "meteor-0", in: glass))
        XCTAssertNotNil(meteor.animation(forKey: "meteorSweep"), "主装饰流星动画必须挂载")
        let star = try XCTUnwrap(layer(named: "star-0", in: glass))
        XCTAssertNotNil(star.animation(forKey: "starTwinkle"), "叠加星点动画必须挂载")
        XCTAssertNil(star.animation(forKey: "starSweep"), "travel = 0 的星点不穿越")
        // 去抖：重复可见同步不重挂
        glass.syncPauseStateForTesting(forceVisible: true)
        glass.syncPauseStateForTesting(forceVisible: true)
        let starAgain = try XCTUnwrap(layer(named: "star-1", in: glass))
        XCTAssertNotNil(starAgain.animation(forKey: "starTwinkle"), "补挂路径对叠加装饰同样生效")
    }

    /// 原地闪烁星场（travel == .zero）：只挂闪烁、不挂穿越（真实星空：恒星不漂移）。
    func test_engine_inPlaceStars_twinkleOnly() throws {
        let spec = Self.makeSpec(blobs: [Self.makeBlob()],
                                 decoration: .stars(Self.makeStarField(travel: .zero, count: 4)))
        let glass = Self.makeGlass(spec: spec, size: CGSize(width: 400, height: 300))
        let star = try XCTUnwrap(layer(named: "star-0", in: glass))
        XCTAssertNotNil(star.animation(forKey: "starTwinkle"), "原地星点必须闪烁")
        XCTAssertNil(star.animation(forKey: "starSweep"), "原地星点不得穿越")
    }

    // MARK: 合成规格与探针助手

    private static func makeGlass(spec: SkinBackdropSpec, size: CGSize) -> FlowingGlassView {
        let glass = FlowingGlassView(skin: .calm, reduceMotion: false, spec: spec)
        glass.frame = NSRect(origin: .zero, size: size)
        glass.layoutSubtreeIfNeeded()
        glass.layout()
        glass.syncPauseStateForTesting(forceVisible: true)
        return glass
    }

    /// 位图中心像素色相差（度）：radial 图中心色 = innerColor，HSB H 分量差（跨 0/1 环取最短）。
    private static func centerPixelHueDelta(from: CGImage, to: CGImage) throws -> Double {
        func centerHue(_ image: CGImage) throws -> Double {
            let w = image.width, h = image.height
            var data = [UInt8](repeating: 0, count: w * h * 4)
            let ctx = CGContext(data: &data, width: w, height: h, bitsPerComponent: 8,
                                bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            let i = (h / 2 * w + w / 2) * 4
            let r = CGFloat(data[i]) / 255, g = CGFloat(data[i + 1]) / 255, b = CGFloat(data[i + 2]) / 255
            let color = NSColor(red: r, green: g, blue: b, alpha: 1)
            var hue: CGFloat = 0, sat: CGFloat = 0, bright: CGFloat = 0, alpha: CGFloat = 0
            color.usingColorSpace(.sRGB)!.getHue(&hue, saturation: &sat, brightness: &bright, alpha: &alpha)
            return Double(hue)
        }
        let h0 = try centerHue(from), h1 = try centerHue(to)
        let delta = abs(h1 - h0)
        return min(delta, 1 - delta) * 360
    }
}

extension FlowLightThemeTests {
    // MARK: 合成规格工厂（引擎行为测试用；默认值 = 引擎消费路径的最小合法规格）

    private static func makeBlob(
        innerColor: NSColor = NSColor(srgbRed: 0.8, green: 0.2, blue: 0.5, alpha: 0.5),
        orbitRadius: CGPoint = .zero, orbitPeriod: Double = 0,
        orbitDirection: CGFloat = 1, orbitPhase: Double = 0, orbitWobble: CGFloat = 0,
        radius: CGFloat = 0.4, period: Double = 12, phase: Double = 3,
        opacityRange: ClosedRange<CGFloat> = 0.4...0.8,
        hueShift: CGFloat = 0, huePeriod: Double = 10) -> SkinBlob {
        SkinBlob(innerColor: innerColor,
                 center: CGPoint(x: 0.5, y: 0.5),
                 orbitRadius: orbitRadius, orbitPeriod: orbitPeriod,
                 orbitDirection: orbitDirection, orbitPhase: orbitPhase,
                 radius: radius, toScale: 1.1, period: period, phase: phase,
                 opacityRange: opacityRange,
                 orbitWobble: orbitWobble, hueShift: hueShift, huePeriod: huePeriod)
    }

    private static func makeStarField(travel: CGPoint, count: Int) -> SkinStarField {
        SkinStarField(count: count,
                      color: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.9),
                      glowColor: NSColor(srgbRed: 0.7, green: 0.6, blue: 1, alpha: 0.3),
                      durationRange: 24...48,
                      travel: travel,
                      sizeRange: 1.6...3.2)
    }

    private static func makeSpec(blobs: [SkinBlob],
                                 rings: [SkinRing] = [],
                                 decoration: SkinDecoration = .none,
                                 overlay: SkinDecoration? = nil) -> SkinBackdropSpec {
        SkinBackdropSpec(
            baseColors: [NSColor(srgbRed: 0.05, green: 0.04, blue: 0.09, alpha: 1),
                         NSColor(srgbRed: 0.10, green: 0.07, blue: 0.18, alpha: 1)],
            blobs: blobs, rings: rings, decoration: decoration,
            rotatingPalettes: nil, overlayDecoration: overlay)
    }
}
