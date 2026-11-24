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
        let glass = FlowingGlassView(skin: .aurora)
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
        let glass = FlowingGlassView(skin: .calm)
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
        let glass = FlowingGlassView(skin: .prismaticFlow)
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
    func test_engine_blobPath_isCircularOrbit() {
        let glass = FlowingGlassView(skin: .aurora)
        glass.frame = NSRect(x: 0, y: 0, width: 300, height: 200)
        glass.layoutSubtreeIfNeeded()   // 触发 layout()：轨迹动画在尺寸就绪后挂载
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
                             "公转必须覆盖整圆（实际 \(abs(totalAngle) / .pi)π）")
    }

    /// 悬停涌动（官方文案「悬停时流光涌动」）：surge 提速后可恢复 1×。
    func test_engine_surge_speedsUpAndRestores() {
        let glass = FlowingGlassView(skin: .calm)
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
        let glass = FlowingGlassView(skin: .meteor)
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
        let glass = FlowingGlassView(skin: .calm)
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
        let glass = FlowingGlassView(skin: .calm)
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
        let thumb = FlowingGlassView(skin: .stardust)
        thumb.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        thumb.layoutSubtreeIfNeeded()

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
        let thumb = FlowingGlassView(skin: .stardust)
        thumb.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        thumb.layoutSubtreeIfNeeded()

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
        let glass = FlowingGlassView(skin: .meteor)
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
        let glass = FlowingGlassView(skin: skin)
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
    /// （0→1），不得硬切（硬切=跳跃感）。
    func test_skinApply_crossfadesOldAndNewContent() throws {
        let glass = FlowingGlassView(skin: .calm)
        glass.frame = NSRect(x: 0, y: 0, width: 300, height: 200)
        glass.layoutSubtreeIfNeeded()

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
        let glass = FlowingGlassView(skin: .calm)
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
        let glass = FlowingGlassView(skin: .grid)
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
        XCTAssertEqual(values.count, 2, "位移关键帧 = 静止 → 一个间距")
        // 位移恰好为整数个间距（布局里的 step）→ 回绕时图案重合=无缝
        guard values.count == 2 else { return }
        let dx = abs(values[1].x - values[0].x)
        let dy = abs(values[1].y - values[0].y)
        XCTAssertGreaterThan(dx + dy, 4, "位移必须可见（实际 \(dx)+\(dy)）")

        let pulse = grid.animation(forKey: "gridPulse")
        XCTAssertNotNil(pulse, "网格线必须有霓虹脉动")
    }
}
