import AppKit
import QuartzCore

/// 皮肤引擎诊断：切画面类问题定位（生命周期事件落 diag.log）。
enum SkinDiag {
    static func write(_ line: String) {
        let fm = FileManager.default
        guard let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return }
        let dir = base.appendingPathComponent("圣手捕影", isDirectory: true)
        let path = dir.appendingPathComponent("diag.log").path
        let formatter = ISO8601DateFormatter()
        let stamped = "[\(formatter.string(from: Date()))] SkinDiag: \(line)\n"
        if let handle = FileHandle(forWritingAtPath: path) {
            handle.seekToEndOfFile()
            handle.write(stamped.data(using: .utf8)!)
            handle.closeFile()
        } else {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try? stamped.write(toFile: path, atomically: true, encoding: .utf8)
        }
    }
}

/// 皮肤背景引擎（1:1 对标浮引官网 fg.vkr.me 动效语言）：
/// 底渐变 + 径向 blob（ease-in-out 往返漂移/缩放，负相位起始）+
/// conic 彩环（径向羽化遮罩成环，旋转+形变 morph）+
/// 装饰层（网格 / 闪烁星尘（紫晕辉光）/ 流星群（白头紫尾+生长））。
/// 纯 Core Animation，无图片/无发射器/无 Metal（浮引同款约束）。
///
/// 性能契约：面板不可见即暂停（occlusionState + layer.speed）；尊重系统
/// 「减弱动态效果」（静态渲染）；blob ≤6、环 ≤2、流星 ≤6、星点 ≤24。
public enum FlowLightMotion {
    /// blob 调色板轮换间隔（幻彩流光）。
    public static let paletteRotationInterval: TimeInterval = 8

    /// 尊重系统「减弱动态效果」。
    public static func shouldAnimate(reduceMotion: Bool) -> Bool {
        !reduceMotion
    }
}

/// 皮肤背景视图：backing layer 为容器层。监听 skinDidChange 即时换肤，
/// 窗口不可见即暂停动画（浮引 viewDidHide/layer.speed 同款语义）。
public final class FlowingGlassView: NSView {

    /// 当前渲染的皮肤。
    public private(set) var skin: SkinThemeID

    private let container = CALayer()
    /// 内容容器：底渐变+blob+环+装饰+暗角全部在内——换肤时整容器交叉过渡
    /// （旧容器冻结淡出、新容器淡入），杜绝「全层销毁重建=画面瞬切」
    /// （设置外观卡片 hover 预览连续换肤时的跳跃感根源）
    private var contentLayer: CALayer?
    private let baseGradient = CAGradientLayer()
    private var blobLayers: [CALayer] = []
    private var ringContainers: [CALayer] = []
    private var decorationLayers: [CALayer] = []
    /// field 渐隐遮罩容器（官方 colorflow-field：环+光斑整体边缘消融）
    private var fieldContainer: CALayer?
    /// 上下暗角层（官方 art:after）
    private var vignetteLayer: CAGradientLayer?
    private var paletteTimer: Timer?
    private var paletteIndex = 0
    private var occlusionObserver: NSObjectProtocol?
    private var surgeWorkItem: DispatchWorkItem?
    private var speedBeforeSurge: Float = 1
    /// 动画挂载时的尺寸（blob/环/流星轨迹依赖 bounds，尺寸变化必须重挂）
    private var attachedBounds: CGSize = .zero
    private let reduceMotion: Bool

    // MARK: 悬停涌动（官方文案「悬停时流光涌动」）：共享鼠标监听驱动全部活玻璃
    private static let surgeLock = NSLock()
    private static var liveGlasses: [WeakGlassBox] = []
    private static var mouseMonitor: Any?

    private struct WeakGlassBox {
        weak var glass: FlowingGlassView?
    }

    /// 涌动强度与回落（官方：掠过时流光加速，随后衰减回原速）。
    private static let surgeIntensity: Float = 1.6
    private static let surgeDecay: TimeInterval = 0.9

    public init(skin: SkinThemeID = SkinStore.shared.currentSkin,
                reduceMotion: Bool = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) {
        self.skin = skin
        self.reduceMotion = reduceMotion
        super.init(frame: .zero)
        SkinDiag.write("init glass=\(ObjectIdentifier(self).hashValue) skin=\(skin.rawValue)")
        wantsLayer = true
        layer = container
        let content = CALayer()
        content.name = "skinContent"
        content.frame = CGRect(origin: .zero, size: frame.size)
        contentLayer = content
        container.addSublayer(content)
        content.addSublayer(baseGradient)
        rebuild()
        installObservers()
        Self.registerLiveGlass(self)
        installHeartbeat()
    }

    /// 可见性校正器：occlusion 通知可能缺失/误报——每 2s 校正一次暂停态
    /// （仅 paused 且实际在屏时唤醒，正常态零动作；诊断日志保留便于回归）。
    private var heartbeatTimer: Timer?
    private func installHeartbeat() {
        heartbeatTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            let onScreen = self.window?.isVisible ?? false
            if self.container.speed == 0, onScreen, !self.reduceMotion {
                SkinDiag.write("corrector glass=\(ObjectIdentifier(self).hashValue) resuming (occlusion missed)")
                self.syncPauseState()
            }
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        heartbeatTimer?.invalidate()
        if let observer = occlusionObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        NotificationCenter.default.removeObserver(self, name: SkinStore.skinDidChange, object: nil)
        paletteTimer?.invalidate()
        Self.surgeLock.lock()
        Self.liveGlasses.removeAll { $0.glass === nil || $0.glass === self }
        let empty = Self.liveGlasses.isEmpty
        Self.surgeLock.unlock()
        if empty { Self.teardownSharedMonitor() }
    }

    // MARK: - 换肤与生命周期

    private func installObservers() {
        NotificationCenter.default.addObserver(
            self, selector: #selector(skinDidChange(_:)),
            name: SkinStore.skinDidChange, object: nil)
        // 面板不可见即停动画（浮引 viewDidHide 同款语义）。
        // 判定一律用 window.isVisible（我们自己的 orderOut 语义）——
        // macOS 26 实测对 nonactivatingPanel 的 occlusionState.visible 误报
        // false（面板在屏却判不可见），信它 = 面板动画 1-2s 冻死（星尘实证）。
        // 三路触发：遮挡变化 + 成为 key（呼出必发）+ 即将离屏。
        occlusionObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification, object: nil,
            queue: .main) { [weak self] notification in
            guard let window = notification.object as? NSWindow, window === self?.window else { return }
            self?.syncPauseState()
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(windowBecameKey(_:)),
            name: NSWindow.didBecomeKeyNotification, object: nil)
    }

    @objc private func windowBecameKey(_ notification: Notification) {
        guard (notification.object as? NSWindow) === window else { return }
        syncPauseState()
    }

    @objc private func skinDidChange(_ notification: Notification) {
        let target = SkinStore.shared.currentSkin
        guard target != skin else { return }
        apply(skin: target)
    }

    /// 切换皮肤：交叉过渡——旧内容容器冻结在当前呈现状态后整层淡出，
    /// 新容器淡入。禁止「销毁重建=瞬切」（设置 hover 预览的跳跃感根源）。
    public func apply(skin: SkinThemeID) {
        SkinDiag.write("apply glass=\(ObjectIdentifier(self).hashValue) \(self.skin.rawValue) -> \(skin.rawValue)")
        self.skin = skin

        let old = contentLayer
        if let old {
            freezeToPresentation(old)
            old.name = "skinContentOld"
            container.addSublayer(old)   // 保持在最上（淡出期间可见）
            let fadeOut = CABasicAnimation(keyPath: "opacity")
            fadeOut.fromValue = old.presentation()?.opacity ?? old.opacity
            fadeOut.toValue = 0
            fadeOut.duration = 0.35
            fadeOut.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            old.add(fadeOut, forKey: "skinFadeOut")
            // 过渡结束移除旧容器
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                old.removeFromSuperlayer()
                _ = self
            }
        }

        let content = CALayer()
        content.name = "skinContent"
        content.frame = bounds
        contentLayer = content
        container.addSublayer(content)
        content.addSublayer(baseGradient)
        rebuild()

        if old != nil {
            let fadeIn = CABasicAnimation(keyPath: "opacity")
            fadeIn.fromValue = 0
            fadeIn.toValue = 1
            fadeIn.duration = 0.25
            fadeIn.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            content.add(fadeIn, forKey: "skinFadeIn")
        }
    }

    /// 把层树全部属性冻结到当前呈现值并移除动画（淡出期间停在原地不闪回）。
    private func freezeToPresentation(_ root: CALayer) {
        func freeze(_ layer: CALayer) {
            if let p = layer.presentation() {
                layer.opacity = p.opacity
                layer.position = p.position
                layer.bounds = p.bounds
                layer.transform = p.transform
            }
            layer.removeAllAnimations()
            layer.sublayers?.forEach(freeze)
        }
        freeze(root)
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else {
            pauseAnimations()
            return
        }
        syncPauseState()
    }

    public override func layout() {
        super.layout()
        layoutLayers()
        // 轨迹动画的绝对坐标依赖 bounds：创建时视图常为零尺寸，
        // 尺寸就绪/变化后必须重挂（否则光斑钉在原点=呆板根因之一）
        if bounds.width > 0, bounds.size != attachedBounds, !reduceMotion {
            SkinDiag.write("layout-reattach glass=\(ObjectIdentifier(self).hashValue) skin=\(skin.rawValue) bounds=\(bounds.size) prev=\(attachedBounds)")
            attachedBounds = bounds.size
            attachBlobAnimations(spec: skin.backdropSpec)
            attachRingAnimations(spec: skin.backdropSpec)
            attachMeteorAnimations()
            attachStarAnimations()
            attachGridAnimations()
        }
    }

    // MARK: - 渲染

    private func rebuild() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        (blobLayers + ringContainers + decorationLayers).forEach { $0.removeFromSuperlayer() }
        fieldContainer?.removeFromSuperlayer()
        vignetteLayer?.removeFromSuperlayer()
        blobLayers = []; ringContainers = []; decorationLayers = []
        fieldContainer = nil; vignetteLayer = nil
        paletteTimer?.invalidate()
        paletteTimer = nil
        paletteIndex = 0

        let spec = skin.backdropSpec
        baseGradient.type = .axial
        baseGradient.colors = spec.baseColors.map(\.cgColor)
        // 轴向：vertical = 下(亮)→上(暗)——夜空地平线渐变（CALayer y 向上）
        switch spec.baseAxis {
        case .diagonal:
            baseGradient.startPoint = CGPoint(x: 0, y: 0)
            baseGradient.endPoint = CGPoint(x: 1, y: 1)
        case .vertical:
            baseGradient.startPoint = CGPoint(x: 0.5, y: 0)   // colors[0] 在底部
            baseGradient.endPoint = CGPoint(x: 0.5, y: 1)
        }
        // 底色颜色流动（丝绸感灵魂）：缓慢往返（15s 级）
        if let shift = spec.baseColorShift, !reduceMotion {
            let shiftAnim = CABasicAnimation(keyPath: "colors")
            shiftAnim.fromValue = spec.baseColors.map(\.cgColor)
            shiftAnim.toValue = shift.toColors.map(\.cgColor)
            shiftAnim.duration = shift.period
            shiftAnim.autoreverses = true
            shiftAnim.repeatCount = .infinity
            shiftAnim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            shiftAnim.beginTime = CACurrentMediaTime() - shift.period * 0.3
            baseGradient.add(shiftAnim, forKey: "baseColorShift")
        }

        // field 渐隐遮罩容器（官方 colorflow-field）：环+inField 光斑归入，边缘消融
        if let field = spec.fieldMask {
            let fieldLayer = CALayer()
            let mask = CAGradientLayer()
            mask.type = .radial
            mask.colors = [NSColor.black.cgColor, NSColor.black.cgColor, NSColor.clear.cgColor]
            mask.locations = [0, NSNumber(value: Double(field.inner + field.fade * 0.4)),
                              NSNumber(value: Double(field.inner + field.fade))]
            mask.startPoint = CGPoint(x: 0.5, y: 0.5)
            mask.endPoint = CGPoint(x: 1.0, y: 0.5)
            fieldLayer.mask = mask
            fieldLayer.name = "field"
            contentLayer?.addSublayer(fieldLayer)
            fieldContainer = fieldLayer
        } else {
            fieldContainer = nil
        }

        for (index, blob) in spec.blobs.enumerated() {
            // macOS 26 实测：CAGradientLayer .radial 子层不渲染 → CGImage 预渲染挂载
            let blobLayer = CALayer()
            blobLayer.contents = SkinBackdropImageFactory.radialImage(
                inner: blob.innerColor, mid: blob.midColor, midLocation: blob.midLocation)
            blobLayer.contentsGravity = .resize
            if blob.blendScreen {
                blobLayer.compositingFilter = "screenBlendMode"   // 官方 screen 加色
            }
            blobLayer.name = "blob-\(index)"
            let blobHost = blob.inField ? (fieldContainer ?? contentLayer) : contentLayer
            blobHost?.addSublayer(blobLayer)
            blobLayers.append(blobLayer)
        }

        for (index, ring) in spec.rings.enumerated() {
            // macOS 26 实测：.conic 子层同样不渲染 → conic+环带遮罩烘进单张位图。
            // 官方形变作用在整环元素：旋转/形变/平移动画挂在容器上，环形状随缩放呼吸
            guard let ringHost = fieldContainer ?? contentLayer else { break }
            let ringContainer = CALayer()
            ringContainer.name = "ring-\(index)"
            ringContainer.opacity = Float(ring.alpha)
            if ring.blendScreen {
                ringContainer.compositingFilter = "screenBlendMode"   // 官方 mix-blend-mode: screen
            }
            ringContainer.contents = SkinBackdropImageFactory.conicRingImage(
                conicColors: ring.conicColors, startAngleDegrees: ring.startAngleDegrees,
                maskStops: ring.maskStops)
            ringContainer.contentsGravity = .resize
            ringHost.addSublayer(ringContainer)
            ringContainers.append(ringContainer)
        }

        installDecoration(spec.decoration)

        // 上下暗角（官方 art:after：顶部/底部压暗，层次感与文字可读性）
        if let vignetteColors = spec.vignette {
            let vignette = CAGradientLayer()
            vignette.type = .axial
            vignette.colors = vignetteColors.map(\.cgColor)
            vignette.locations = [0, 0.24, 0.48, 0.64, 1]
            vignette.startPoint = CGPoint(x: 0.5, y: 1)   // 顶部起
            vignette.endPoint = CGPoint(x: 0.5, y: 0)
            vignette.name = "vignette"
            contentLayer?.addSublayer(vignette)
            vignetteLayer = vignette
        } else {
            vignetteLayer = nil
        }

        if !reduceMotion, bounds.width > 0 {
            attachedBounds = bounds.size
            attachBlobAnimations(spec: spec)
            attachRingAnimations(spec: spec)
        }
        layoutLayers()
        syncPauseState()
        CATransaction.commit()
    }

    private func installDecoration(_ decoration: SkinDecoration) {
        switch decoration {
        case .none:
            break
        case .grid(let color, let spacing, let scrollPeriod):
            let grid = CAShapeLayer()
            grid.strokeColor = color.cgColor
            grid.fillColor = NSColor.clear.cgColor
            grid.lineWidth = 1
            grid.name = "grid"
            contentLayer?.addSublayer(grid)
            decorationLayers.append(grid)
            grid.setValue(NSNumber(value: scrollPeriod), forKey: "gridScrollPeriod")
        case .stars(let field):
            // 星等分层（视星等共识：少数醒目亮星+多数暗星，每等亮度 2.512×）：
            // bright = index%5==0（20%）；尺寸沿 sizeRange 内插（黄金比例确定性散点）
            for index in 0..<field.count {
                let dot = CALayer()
                let golden = CGFloat(index) * 0.6180339887
                let x = (golden + 0.13 * CGFloat(index % 5)).truncatingRemainder(dividingBy: 1)
                let y = ((golden * 1.37) + 0.29 * CGFloat(index % 3)).truncatingRemainder(dividingBy: 1)
                let isBright = index % 5 == 0
                let spread = CGFloat(index % 6) / 5
                var size = field.sizeRange.lowerBound
                    + (field.sizeRange.upperBound - field.sizeRange.lowerBound) * spread
                if isBright { size = field.sizeRange.upperBound }
                dot.backgroundColor = field.color.cgColor
                dot.cornerRadius = size / 2
                // 辉光分层：亮星强光晕撑存在感，暗星弱光晕
                dot.shadowColor = field.glowColor.cgColor
                dot.shadowRadius = isBright ? 10 : 5
                dot.shadowOpacity = 0.8
                dot.shadowOffset = .zero
                dot.opacity = 0.45   // 闪烁区间中值：重挂空窗不闪暗
                dot.name = "star-\(index)"
                dot.setValue(NSValue(point: NSPoint(x: x, y: y)), forKey: "skinAnchor")
                dot.setValue(NSNumber(value: Double(size)), forKey: "starSize")
                contentLayer?.addSublayer(dot)
                decorationLayers.append(dot)
            }
        case .meteors(let streaks):
            for (index, streak) in streaks.enumerated() {
                let meteor = CAGradientLayer()
                meteor.type = .axial
                // 官方流星渐变：白头 → 淡蓝 38% → 淡紫 66% → 透明尾
                meteor.colors = [
                    NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.85).cgColor,
                    NSColor(srgbRed: 0.878, green: 0.922, blue: 1.0, alpha: 0.36).cgColor,
                    NSColor(srgbRed: 0.867, green: 0.6, blue: 1.0, alpha: 0.12).cgColor,
                    NSColor.clear.cgColor,
                ]
                meteor.startPoint = CGPoint(x: 0, y: 0.5)
                meteor.endPoint = CGPoint(x: 1, y: 0.5)
                meteor.cornerRadius = 1
                // 双层辉光
                meteor.shadowColor = NSColor(srgbRed: 0.678, green: 0.588, blue: 1.0, alpha: 1).cgColor
                meteor.shadowRadius = 7
                meteor.shadowOpacity = 0.35
                meteor.shadowOffset = .zero
                meteor.opacity = 0
                meteor.name = "meteor-\(index)"
                meteor.setValue(NSValue(point: NSPoint(x: streak.startX, y: streak.startY)),
                                forKey: "skinAnchor")
                contentLayer?.addSublayer(meteor)
                decorationLayers.append(meteor)
            }
        }
    }

    // MARK: - 布局（相对规格 → 视图坐标）

    private func layoutLayers() {
        let bounds = self.bounds
        guard bounds.width > 0, bounds.height > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        contentLayer?.frame = bounds
        baseGradient.frame = bounds
        fieldContainer?.frame = bounds
        (fieldContainer?.mask as? CAGradientLayer)?.frame = bounds
        vignetteLayer?.frame = bounds

        let spec = skin.backdropSpec
        let maxDim = max(bounds.width, bounds.height)

        // blob：frame 以 position 为锚（动画只动 position/scale）
        for (index, blob) in spec.blobs.enumerated() where index < blobLayers.count {
            let blobLayer = blobLayers[index]
            let diameter = blob.radius * 2 * maxDim
            blobLayer.bounds = CGRect(x: 0, y: 0, width: diameter,
                                      height: diameter * blob.squash)
            blobLayer.position = point(for: blob.center, in: bounds)
        }

        // 彩环：容器方形（外径为边长一半），环位图铺满容器
        for (index, ring) in spec.rings.enumerated() where index < ringContainers.count {
            let ringContainer = ringContainers[index]
            let diameter = ring.outerRadius * 2 * maxDim
            ringContainer.bounds = CGRect(x: 0, y: 0, width: diameter, height: diameter)
            ringContainer.position = CGPoint(x: bounds.midX, y: bounds.midY)
        }

        for layer in decorationLayers {
            let name = layer.name ?? ""
            if name == "grid" {
                guard case .grid(let color, let spacing, let scrollPeriod) = spec.decoration else { break }
                let step = max(spacing * min(bounds.width, bounds.height), 12)
                // 网格线外扩 2 个间距：匀速平移 ±1 间距时无露白（无缝回绕的前提）
                let path = CGMutablePath()
                var x = -step * 2
                while x <= bounds.width + step * 2 {
                    path.move(to: CGPoint(x: x, y: -step * 2))
                    path.addLine(to: CGPoint(x: x, y: bounds.height + step * 2))
                    x += step
                }
                var y = -step * 2
                while y <= bounds.height + step * 2 {
                    path.move(to: CGPoint(x: -step * 2, y: y))
                    path.addLine(to: CGPoint(x: bounds.width + step * 2, y: y))
                    y += step
                }
                layer.frame = bounds
                (layer as? CAShapeLayer)?.path = path
                (layer as? CAShapeLayer)?.strokeColor = color.cgColor
                layer.setValue(NSNumber(value: scrollPeriod), forKey: "gridScrollPeriod")
                layer.setValue(NSNumber(value: Double(step)), forKey: "gridStep")
            } else if name.hasPrefix("star-") {
                guard case .stars = spec.decoration else { break }
                if let anchor = layer.value(forKey: "skinAnchor") as? NSValue {
                    let p = anchor.pointValue
                    let size = (layer.value(forKey: "starSize") as? NSNumber)?.doubleValue ?? 2.4
                    layer.bounds = CGRect(x: 0, y: 0, width: size, height: size)
                    layer.position = CGPoint(x: bounds.width * CGFloat(p.x),
                                             y: bounds.height * CGFloat(p.y))
                }
            } else if name.hasPrefix("meteor-") {
                guard case .meteors(let streaks) = spec.decoration else { break }
                let index = Int(name.dropFirst("meteor-".count)) ?? 0
                guard index < streaks.count else { break }
                let streak = streaks[index]
                layer.bounds = CGRect(x: 0, y: 0,
                                      width: streak.length * bounds.width, height: 2)
                layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
                layer.position = meteorPosition(for: streak, progress: 0, in: bounds)
                layer.setAffineTransform(CGAffineTransform(
                    rotationAngle: CGFloat(streak.angleDegrees) * .pi / 180 * -1))
            }
        }
        CATransaction.commit()
    }

    private func point(for center: CGPoint, in bounds: CGRect) -> CGPoint {
        CGPoint(x: bounds.width * center.x, y: bounds.height * center.y)
    }

    /// 流星飞行轨迹：起点沿 -22° 方向（视觉左下）移动 length×3。
    private func meteorPosition(for streak: SkinMeteorStreak, progress: Double,
                                in bounds: CGRect) -> CGPoint {
        let start = point(for: CGPoint(x: streak.startX, y: streak.startY), in: bounds)
        let radians = CGFloat(streak.angleDegrees) * .pi / 180
        let travel = streak.length * bounds.width * 3
        // angleDegrees=-22：视觉上向左下飞行（x 减小、y 减小——AppKit y 向上）
        let dx = -cos(radians) * travel
        let dy = sin(radians) * travel
        let t = CGFloat(progress)
        return CGPoint(x: start.x + dx * t, y: start.y + dy * t)
    }

    // MARK: - 动画编排（官方语言：ease-in-out alternate + 负相位）

    /// blob 动画（官方流场语言）：**绕轨道中心连续公转**（永不回头）+
    /// 呼吸缩放往返 + 透明度呼吸 + 摇摆。公转 = 72 采样整圆关键帧线性循环。
    private func attachBlobAnimations(spec: SkinBackdropSpec) {
        let bounds = self.bounds
        let now = CACurrentMediaTime()
        for (index, blob) in spec.blobs.enumerated() where index < blobLayers.count {
            let blobLayer = blobLayers[index]

            // 公转：圆周采样（官方 flow()：椭圆光斑绕画布中心转过 angle）
            if blob.orbitPeriod > 0, blob.orbitRadius != .zero {
                let orbitCenter = point(for: blob.center, in: bounds)
                let samples = 72
                var positions: [NSValue] = []
                let baseAngle = CGFloat(blob.orbitPhase)
                let direction = blob.orbitDirection >= 0 ? 1.0 : -1.0
                for step in 0..<samples {
                    let t = CGFloat(step) / CGFloat(samples)
                    let angle = baseAngle + direction * t * 2 * .pi
                    positions.append(NSValue(point: CGPoint(
                        x: orbitCenter.x + bounds.width * blob.orbitRadius.x * cos(angle),
                        y: orbitCenter.y + bounds.height * blob.orbitRadius.y * sin(angle))))
                }
                let orbit = CAKeyframeAnimation(keyPath: "position")
                orbit.values = positions
                orbit.duration = blob.orbitPeriod
                orbit.repeatCount = .infinity
                orbit.calculationMode = .linear
                orbit.beginTime = now - blob.phase
                Self.reattachPreservingPhase(blobLayer, key: "skinDrift",
                                             initialBeginTime: orbit.beginTime) { orbit }
            }

            let scale = CABasicAnimation(keyPath: "transform.scale")
            scale.fromValue = blob.fromScale
            scale.toValue = blob.toScale
            scale.duration = blob.period
            scale.autoreverses = true
            scale.repeatCount = .infinity
            scale.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            scale.beginTime = now - blob.phase
            Self.reattachPreservingPhase(blobLayer, key: "skinScale",
                                         initialBeginTime: scale.beginTime) { scale }

            // 官方 cyan/coral 透明度恒定：上下相等不挂呼吸动画
            if blob.opacityRange.lowerBound != blob.opacityRange.upperBound {
                let breathe = CABasicAnimation(keyPath: "opacity")
                breathe.fromValue = blob.opacityRange.lowerBound
                breathe.toValue = blob.opacityRange.upperBound
                breathe.duration = blob.period
                breathe.autoreverses = true
                breathe.repeatCount = .infinity
                breathe.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                breathe.beginTime = now - blob.phase
                Self.reattachPreservingPhase(blobLayer, key: "skinBreathe",
                                             initialBeginTime: breathe.beginTime) { breathe }
            }

            if blob.rotationAmplitude != 0 {
                let rock = CABasicAnimation(keyPath: "transform.rotation.z")
                rock.fromValue = -blob.rotationAmplitude
                rock.toValue = blob.rotationAmplitude
                rock.duration = blob.period * 1.4
                rock.autoreverses = true
                rock.repeatCount = .infinity
                rock.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                rock.beginTime = now - blob.phase
                Self.reattachPreservingPhase(blobLayer, key: "skinRock",
                                             initialBeginTime: rock.beginTime) { rock }
            }
        }
    }

    /// 彩环动画（官方 colorflow-spectrum/ribbon 1:1）：旋转+形变+平移关键帧
    /// 全部挂在**环容器**上（遮罩随动，环形状随缩放呼吸），alternate 往返。
    private func attachRingAnimations(spec: SkinBackdropSpec) {
        let bounds = self.bounds
        let now = CACurrentMediaTime()
        for (index, ring) in spec.rings.enumerated() where index < ringContainers.count {
            let ringHost = ringContainers[index]
            let keyTimes = ring.rotationDegrees.indices.map {
                NSNumber(value: Double($0) / Double(max(1, ring.rotationDegrees.count - 1)))
            }
            // 逐段 ease-in-out（官方 morph 缓动；CAKeyframeAnimation 无全局 easeIn 模式）
            let easings = (0..<max(1, ring.rotationDegrees.count - 1)).map { _ in
                CAMediaTimingFunction(name: .easeInEaseOut)
            }

            let rotate = CAKeyframeAnimation(keyPath: "transform.rotation.z")
            rotate.values = ring.rotationDegrees.map { CGFloat($0) * .pi / 180 }
            rotate.keyTimes = keyTimes
            rotate.duration = ring.period
            rotate.autoreverses = true                    // 官方 infinite alternate
            rotate.repeatCount = .infinity
            rotate.calculationMode = .linear
            rotate.timingFunctions = easings
            rotate.beginTime = now - ring.phase
            Self.reattachPreservingPhase(ringHost, key: "ringRotate",
                                         initialBeginTime: rotate.beginTime) { rotate }

            let scaleX = CAKeyframeAnimation(keyPath: "transform.scale.x")
            scaleX.values = ring.scaleX
            scaleX.keyTimes = keyTimes
            scaleX.duration = ring.period
            scaleX.autoreverses = true
            scaleX.repeatCount = .infinity
            scaleX.calculationMode = .linear
            scaleX.timingFunctions = easings
            scaleX.beginTime = now - ring.phase
            Self.reattachPreservingPhase(ringHost, key: "ringScaleX",
                                         initialBeginTime: scaleX.beginTime) { scaleX }

            let scaleY = CAKeyframeAnimation(keyPath: "transform.scale.y")
            scaleY.values = ring.scaleY
            scaleY.keyTimes = keyTimes
            scaleY.duration = ring.period
            scaleY.autoreverses = true
            scaleY.repeatCount = .infinity
            scaleY.calculationMode = .linear
            scaleY.timingFunctions = easings
            scaleY.beginTime = now - ring.phase
            Self.reattachPreservingPhase(ringHost, key: "ringScaleY",
                                         initialBeginTime: scaleY.beginTime) { scaleY }

            // 平移关键帧（官方 translate3d(-2%,3%)→(1%,-2%)）
            if ring.translations.contains(where: { $0 != .zero }) {
                let center = CGPoint(x: bounds.midX, y: bounds.midY)
                let drift = CAKeyframeAnimation(keyPath: "position")
                drift.values = ring.translations.map {
                    NSValue(point: CGPoint(x: center.x + bounds.width * $0.x,
                                           y: center.y + bounds.height * $0.y))
                }
                drift.keyTimes = keyTimes
                drift.duration = ring.period
                drift.autoreverses = true
                drift.repeatCount = .infinity
                drift.calculationMode = .linear
                drift.timingFunctions = easings
                drift.beginTime = now - ring.phase
                Self.reattachPreservingPhase(ringHost, key: "ringDrift",
                                             initialBeginTime: drift.beginTime) { drift }
            }
        }
    }

    /// 流星群动画：一个循环内只在飞行窗口划过（opacity + 位置 + 生长三重键帧）。
    private func attachMeteorAnimations() {
        guard case .meteors(let streaks) = skin.backdropSpec.decoration else { return }
        let bounds = self.bounds
        guard bounds.width > 0 else { return }
        let now = CACurrentMediaTime()
        for (index, streak) in streaks.enumerated() {
            guard let meteor = decorationLayers.first(where: { $0.name == "meteor-\(index)" }) else { continue }
            let fs = streak.flightStart, fe = streak.flightEnd
            let peak = fs + (fe - fs) * 0.35

            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [0.0, 0.0, 0.72, 0.6, 0.0, 0.0]
            fade.keyTimes = [0, NSNumber(value: fs), NSNumber(value: peak),
                             NSNumber(value: (fs + fe) / 2), NSNumber(value: fe), 1]
            fade.duration = streak.cycle
            fade.repeatCount = .infinity
            fade.beginTime = now - streak.delay
            Self.reattachPreservingPhase(meteor, key: "meteorFade",
                                         initialBeginTime: fade.beginTime) { fade }

            let sweep = CAKeyframeAnimation(keyPath: "position")
            sweep.values = [
                NSValue(point: meteorPosition(for: streak, progress: 0, in: bounds)),
                NSValue(point: meteorPosition(for: streak, progress: 0, in: bounds)),
                NSValue(point: meteorPosition(for: streak, progress: 1, in: bounds)),
                NSValue(point: meteorPosition(for: streak, progress: 1, in: bounds)),
            ]
            sweep.keyTimes = [0, NSNumber(value: fs), NSNumber(value: fe), 1]
            sweep.duration = streak.cycle
            sweep.repeatCount = .infinity
            sweep.calculationMode = .linear
            sweep.beginTime = now - streak.delay
            Self.reattachPreservingPhase(meteor, key: "meteorSweep",
                                         initialBeginTime: sweep.beginTime) { sweep }

            let grow = CAKeyframeAnimation(keyPath: "transform.scale.x")
            grow.values = [0.28, 0.28, 1.0, 0.44, 0.28]
            grow.keyTimes = [0, NSNumber(value: fs), NSNumber(value: peak),
                             NSNumber(value: fe), 1]
            grow.duration = streak.cycle
            grow.repeatCount = .infinity
            grow.beginTime = now - streak.delay
            Self.reattachPreservingPhase(meteor, key: "meteorGrow",
                                         initialBeginTime: grow.beginTime) { grow }

            let twinkle = CAKeyframeAnimation(keyPath: "transform.scale.y")
            twinkle.values = [1.0]
            twinkle.duration = streak.cycle
            twinkle.repeatCount = .infinity
            meteor.add(twinkle, forKey: "meteorKeepY")
        }
    }

    /// 星尘动画（真实星空）：**单向匀速穿越**——每颗星从画布边缘外各自的
    /// 进入点匀速流到对侧外出（canvas starfield reset 模式：出界重生、
    /// 回绕发生在画布外不可见），时长 per-star 分层（视差）；
    /// 闪烁（opacity 呼吸）独立于移动；进入点 per-index 互不相同。
    private func attachStarAnimations() {
        guard case .stars(let field) = skin.backdropSpec.decoration else { return }
        let bounds = self.bounds
        let now = CACurrentMediaTime()
        let travelLength = hypot(field.travel.x, field.travel.y)
        guard travelLength > 0.01, bounds.width > 0 else { return }
        // 单位方向 × 穿越全程 = 画布对角线 × 2：散点任意位置时起终点都必然出画布
        let sweepLength = hypot(bounds.width, bounds.height) * 2
        let sweepX = field.travel.x / travelLength * sweepLength
        let sweepY = field.travel.y / travelLength * sweepLength
        for layer in decorationLayers where (layer.name ?? "").hasPrefix("star-") {
            let index = Int(layer.name!.dropFirst("star-".count)) ?? 0
            // 视差：时长分层 + per-star 错相
            let duration = field.durationRange.lowerBound
                + Double(index % 7) * (field.durationRange.upperBound - field.durationRange.lowerBound) / 7
            let offset = Double(index % 11) * duration / 11

            // 进入点：黄金比例散点沿 travel 反向退到画布外（互不相同）
            if let anchor = layer.value(forKey: "skinAnchor") as? NSValue {
                let p = anchor.pointValue
                let entry = CGPoint(x: bounds.width * CGFloat(p.x) - sweepX * 0.5,
                                    y: bounds.height * CGFloat(p.y) - sweepY * 0.5)
                let path = CAKeyframeAnimation(keyPath: "position")
                path.values = [NSValue(point: entry),
                               NSValue(point: CGPoint(x: entry.x + sweepX, y: entry.y + sweepY))]
                path.duration = duration
                path.repeatCount = .infinity
                path.calculationMode = .linear            // 匀速（真实星空视差，非 ease 钟摆）
                path.autoreverses = false                 // 单向穿越
                path.beginTime = now - offset             // 负相位：呼出时已在途中
                Self.reattachPreservingPhase(layer, key: "starSweep",
                                             initialBeginTime: path.beginTime) { path }
            }

            // 闪烁：独立 opacity 呼吸（与移动解耦）；星等分层亮度
            // ——亮星呼吸到满亮（一等星观感），暗星弱呼吸
            let isBright = index % 5 == 0
            let twinkle = CABasicAnimation(keyPath: "opacity")
            twinkle.fromValue = isBright ? 0.55 : 0.25
            twinkle.toValue = isBright ? 1.0 : 0.7
            twinkle.duration = duration / 8
            twinkle.autoreverses = true
            twinkle.repeatCount = .infinity
            twinkle.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            twinkle.beginTime = now - Double(index % 7) * 1.1
            Self.reattachPreservingPhase(layer, key: "starTwinkle",
                                         initialBeginTime: twinkle.beginTime) { twinkle }
        }
    }

    /// 网格流动（synthwave 手法）：网格层匀速平移恰好一个间距后无缝回绕
    /// （均匀图案周期性→回绕不可见），恒速单向；线亮度霓虹脉动。
    private func attachGridAnimations() {
        guard case .grid(_, _, let scrollPeriod) = skin.backdropSpec.decoration else { return }
        guard let grid = decorationLayers.first(where: { $0.name == "grid" }) else { return }
        let now = CACurrentMediaTime()
        let step = (layer?.value(forKey: "gridStep") as? NSNumber)?.doubleValue ?? 48

        let scroll = CAKeyframeAnimation(keyPath: "position")
        scroll.values = [NSValue(point: NSPoint(x: 0, y: 0)),
                         NSValue(point: NSPoint(x: step, y: step * 0.6))]   // 45° 斜向流动
        scroll.duration = scrollPeriod
        scroll.calculationMode = .linear
        scroll.autoreverses = false
        scroll.repeatCount = .infinity
        scroll.beginTime = now
        Self.reattachPreservingPhase(grid, key: "gridScroll",
                                     initialBeginTime: scroll.beginTime) { scroll }

        let pulse = CABasicAnimation(keyPath: "opacity")
        pulse.fromValue = 0.55
        pulse.toValue = 1.0
        pulse.duration = max(scrollPeriod / 2, 2)
        pulse.autoreverses = true
        pulse.repeatCount = .infinity
        pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        pulse.beginTime = now
        Self.reattachPreservingPhase(grid, key: "gridPulse",
                                     initialBeginTime: pulse.beginTime) { pulse }
    }

    /// 幻彩流光调色板轮换：淡入淡出换套（浮引 prismatic.palette 语义）。
    private func schedulePaletteRotation(spec: SkinBackdropSpec) {
        guard let palettes = spec.rotatingPalettes, palettes.count > 1, !reduceMotion else { return }
        paletteTimer = Timer.scheduledTimer(withTimeInterval: FlowLightMotion.paletteRotationInterval,
                                            repeats: true) { [weak self] _ in
            self?.rotatePalette(palettes: palettes)
        }
    }

    private func rotatePalette(palettes: [[NSColor]]) {
        paletteIndex = (paletteIndex + 1) % palettes.count
        let next = palettes[paletteIndex]
        CATransaction.begin()
        CATransaction.setAnimationDuration(1.2)
        for (index, blobLayer) in blobLayers.enumerated() {
            let color = next[index % max(1, next.count)]
            blobLayer.contents = SkinBackdropImageFactory.radialImage(
                inner: color, mid: nil, midLocation: 0.4)
        }
        CATransaction.commit()
    }

    // MARK: - 相位连续重挂（「切画面」根治）

    /// 同 key 动画重挂时**沿用旧相位**：亮度/位置不得瞬跳。
    /// layout 尺寸变化 / 遮挡同步 / 换肤重建都会重挂——任何一次相位重置
    /// 都表现为「切画面」（星尘实证）。旧动画不存在时用 initialBeginTime
    /// （负 delay = 已在途中的官方语义）。
    static func reattachPreservingPhase(_ layer: CALayer, key: String,
                                        initialBeginTime: CFTimeInterval? = nil,
                                        make: () -> CAAnimation) {
        let old = layer.animation(forKey: key)
        let anim = make()
        let now = layer.convertTime(CACurrentMediaTime(), from: nil)
        if let old, old.duration > 0 {
            let cycle = old.autoreverses ? old.duration * 2 : old.duration
            var elapsed = now - old.beginTime
            if elapsed < 0 { elapsed = 0 }
            if cycle > 0 { elapsed = elapsed.truncatingRemainder(dividingBy: cycle) }
            anim.beginTime = now - elapsed
        } else {
            anim.beginTime = initialBeginTime ?? now
        }
        layer.add(anim, forKey: key)
    }

    // MARK: - 悬停涌动（官方「悬停时流光涌动」）

    /// 鼠标掠过面板时流光加速，随后衰减回原速（可重入，连续掠过刷新计时）。
    private var lastSurgeAt: CFTimeInterval = -10
    private(set) var surgeCountForTesting = 0

    public func surge() {
        guard !reduceMotion else { return }
        let now = CACurrentMediaTime()
        let isNewSurge = now - lastSurgeAt >= 0.25   // 节流：连续 mouseMove 不反复重置
        lastSurgeAt = now
        surgeWorkItem?.cancel()
        if container.speed != Self.surgeIntensity {
            speedBeforeSurge = container.speed   // 涌动前状态（可能为暂停 0）
        }
        container.speed = Self.surgeIntensity
        if isNewSurge { surgeCountForTesting += 1 }
        let restore = DispatchWorkItem { [weak self] in
            self?.restoreSurge()
        }
        surgeWorkItem = restore
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.surgeDecay, execute: restore)
    }

    /// 回到涌动前的速度（暂停态保持暂停）。
    public func restoreSurge() {
        surgeWorkItem?.cancel()
        surgeWorkItem = nil
        container.speed = speedBeforeSurge
    }

    /// 测试钩子：当前容器速度。
    var containerSpeedForTesting: Float { container.speed }

    /// 测试钩子：装饰动画挂载次数（遮挡去抖断言用）。
    private(set) var decorationAttachCountForTesting = 0

    /// 测试钩子：手动触发遮挡同步（无窗口环境下强制走可见分支）。
    func syncPauseStateForTesting(forceVisible: Bool = false) {
        if forceVisible {
            resumeAnimations()
            let meteorsAttached = decorationLayers.contains {
                ($0.name ?? "").hasPrefix("meteor-") && $0.animation(forKey: "meteorSweep") != nil
            }
            if !meteorsAttached {
                attachMeteorAnimations()
                decorationAttachCountForTesting += 1
            }
            let starsAttached = decorationLayers.contains {
                ($0.name ?? "").hasPrefix("star-") && $0.animation(forKey: "starTwinkle") != nil
            }
            if !starsAttached {
                attachStarAnimations()
            }
        } else {
            syncPauseState()
        }
    }

    private static func registerLiveGlass(_ glass: FlowingGlassView) {
        surgeLock.lock()
        liveGlasses.append(WeakGlassBox(glass: glass))
        let needMonitor = mouseMonitor == nil
        surgeLock.unlock()
        guard needMonitor else { return }
        // 单一共享监听：鼠标在本 app 窗口内移动 → 该窗口下的玻璃涌动
        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { event in
            Self.processMouseEvent(event)
            return event   // 只观察不改流：必须放行，吞掉会破坏面板悬停链路
        }
    }

    /// 监听体：只触发涌动，事件本身照常派发（契约：永不吞事件）。
    static func shouldForwardMouseEvent(_ event: NSEvent) -> Bool { true }

    private static func processMouseEvent(_ event: NSEvent) {
        let location = NSEvent.mouseLocation
        surgeLock.lock()
        let glasses = liveGlasses.compactMap(\.glass)
        surgeLock.unlock()
        for glass in glasses {
            if let window = glass.window,
               window.frame.contains(location),
               window.isVisible {
                glass.surge()
            }
        }
    }

    private static func teardownSharedMonitor() {
        surgeLock.lock()
        if let monitor = mouseMonitor {
            NSEvent.removeMonitor(monitor)
            mouseMonitor = nil
        }
        liveGlasses.removeAll()
        surgeLock.unlock()
    }

    // MARK: - 暂停/恢复（浮引 layer.speed 同款技巧）

    private func syncPauseState() {
        let visible = window?.isVisible ?? false   // 不信 occlusion（26 误报，见上）
        if visible && !reduceMotion {
            resumeAnimations()
            // 去抖：动画已在位则不重挂（反复重挂会重置相位=抖动/呆板感）
            let meteorsAttached = decorationLayers.contains {
                ($0.name ?? "").hasPrefix("meteor-") && $0.animation(forKey: "meteorSweep") != nil
            }
            if !meteorsAttached {
                attachMeteorAnimations()
                decorationAttachCountForTesting += 1
            }
            let starsAttached = decorationLayers.contains {
                ($0.name ?? "").hasPrefix("star-") && $0.animation(forKey: "starTwinkle") != nil
            }
            if !starsAttached {
                attachStarAnimations()
            }
            let gridAttached = decorationLayers.contains {
                ($0.name ?? "") == "grid" && $0.animation(forKey: "gridScroll") != nil
            }
            if !gridAttached {
                attachGridAnimations()
                decorationAttachCountForTesting += 1
            }
            schedulePaletteRotation(spec: skin.backdropSpec)
        } else {
            pauseAnimations()
        }
    }

    private func pauseAnimations() {
        SkinDiag.write("pause glass=\(ObjectIdentifier(self).hashValue) skin=\(skin.rawValue)")
        let pausedTime = container.convertTime(CACurrentMediaTime(), from: nil)
        container.speed = 0
        container.timeOffset = pausedTime
        paletteTimer?.invalidate()
        paletteTimer = nil
    }

    private func resumeAnimations() {
        guard container.speed == 0 else { return }
        SkinDiag.write("resume glass=\(ObjectIdentifier(self).hashValue) skin=\(skin.rawValue)")
        let pausedTime = container.timeOffset
        container.speed = 1
        container.timeOffset = 0
        container.beginTime = 0
        container.beginTime = container.convertTime(CACurrentMediaTime(), from: nil) - pausedTime
    }
}
