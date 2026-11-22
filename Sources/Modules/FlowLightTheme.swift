import AppKit
import QuartzCore

/// 皮肤背景引擎（对标浮引逆向结论）：纯 Core Animation blob 渲染——
/// 底渐变（axial）+ 径向渐变 blob 编排 + 装饰层（网格/星点/流星），
/// 无图片序列、无发射器、无 Metal。规格来自 SkinBackdropPlan（每皮肤一套编排）。
///
/// 性能契约（浮引同款）：面板不可见即暂停（occlusionState + layer.speed）；
/// 尊重系统「减弱动态效果」（静态渲染）；单皮肤 blob ≤ 6 + 装饰层。
public enum FlowLightMotion {
    /// blob 调色板轮换间隔（幻彩流光）。
    public static let paletteRotationInterval: TimeInterval = 8

    /// 尊重系统「减弱动态效果」。
    public static func shouldAnimate(reduceMotion: Bool) -> Bool {
        !reduceMotion
    }
}

/// 皮肤背景视图：backing layer 为容器层（底渐变 + blob 子层 + 装饰层）。
/// 监听 skinDidChange 即时换肤（重建子层），窗口不可见即暂停动画。
public final class FlowingGlassView: NSView {

    /// 当前渲染的皮肤。
    public private(set) var skin: SkinThemeID

    private let container = CALayer()
    private let baseGradient = CAGradientLayer()
    private var blobLayers: [CAGradientLayer] = []
    private var decorationLayers: [CALayer] = []
    private var paletteTimer: Timer?
    private var paletteIndex = 0
    private var occlusionObserver: NSObjectProtocol?
    private let reduceMotion: Bool

    public init(skin: SkinThemeID = SkinStore.shared.currentSkin,
                reduceMotion: Bool = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) {
        self.skin = skin
        self.reduceMotion = reduceMotion
        super.init(frame: .zero)
        wantsLayer = true
        layer = container
        container.addSublayer(baseGradient)
        rebuild()
        installObservers()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if let observer = occlusionObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        NotificationCenter.default.removeObserver(self, name: SkinStore.skinDidChange, object: nil)
        paletteTimer?.invalidate()
    }

    // MARK: - 换肤与生命周期

    private func installObservers() {
        NotificationCenter.default.addObserver(
            self, selector: #selector(skinDidChange(_:)),
            name: SkinStore.skinDidChange, object: nil)
        // 面板不可见即停动画（浮引 viewDidHide 同款语义）
        occlusionObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification, object: nil,
            queue: .main) { [weak self] notification in
            guard let window = notification.object as? NSWindow, window === self?.window else { return }
            self?.syncPauseState()
        }
    }

    @objc private func skinDidChange(_ notification: Notification) {
        // 预览与提交都走同一广播；玻璃只关心最终生效皮肤
        let target = SkinStore.shared.currentSkin
        guard target != skin else { return }
        apply(skin: target)
    }

    /// 切换皮肤：重建全部子层（幂等，≤30 层重建成本可忽略）。
    public func apply(skin: SkinThemeID) {
        self.skin = skin
        rebuild()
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
    }

    // MARK: - 渲染

    private func rebuild() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        blobLayers.forEach { $0.removeFromSuperlayer() }
        decorationLayers.forEach { $0.removeFromSuperlayer() }
        blobLayers = []
        decorationLayers = []
        paletteTimer?.invalidate()
        paletteTimer = nil
        paletteIndex = 0

        let spec = skin.backdropSpec
        baseGradient.type = .axial
        baseGradient.colors = spec.baseColors.map(\.cgColor)
        baseGradient.startPoint = CGPoint(x: 0, y: 0)
        baseGradient.endPoint = CGPoint(x: 1, y: 1)

        for blob in spec.blobs {
            let layer = CAGradientLayer()
            layer.type = .radial
            layer.colors = [blob.color.cgColor, NSColor.clear.cgColor]
            layer.startPoint = CGPoint(x: 0.5, y: 0.5)
            layer.endPoint = CGPoint(x: 1.0, y: 0.5)
            container.addSublayer(layer)
            blobLayers.append(layer)
        }

        installDecoration(spec.decoration)

        if !reduceMotion {
            attachAnimations(spec: spec)
            schedulePaletteRotation(spec: spec)
        }
        layoutLayers()
        syncPauseState()
        CATransaction.commit()
    }

    private func installDecoration(_ decoration: SkinDecoration) {
        switch decoration {
        case .none:
            break
        case .grid(let color, let spacing):
            let grid = CAShapeLayer()
            grid.strokeColor = color.cgColor
            grid.fillColor = NSColor.clear.cgColor
            grid.lineWidth = 1
            grid.name = "grid"
            container.addSublayer(grid)
            decorationLayers.append(grid)
        case .stars(let count, let color):
            // 伪随机（黄金比例散点）：确定性布局，不闪不跳
            for index in 0..<count {
                let dot = CALayer()
                let golden = CGFloat(index) * 0.6180339887
                let x = (golden + 0.13 * CGFloat(index % 5)).truncatingRemainder(dividingBy: 1)
                let y = ((golden * 1.37) + 0.29 * CGFloat(index % 3)).truncatingRemainder(dividingBy: 1)
                let size: CGFloat = 1.2 + CGFloat(index % 3) * 0.7
                dot.backgroundColor = color.cgColor
                dot.cornerRadius = size / 2
                dot.opacity = 0.35 + Float(index % 4) * 0.15
                dot.name = "star-\(index)"
                dot.setValue(NSValue(point: NSPoint(x: x, y: y)), forKey: "skinAnchor")
                container.addSublayer(dot)
                decorationLayers.append(dot)
            }
        case .meteor(let color, let period):
            let meteor = CAGradientLayer()
            meteor.type = .axial
            meteor.colors = [NSColor.clear.cgColor, color.cgColor, NSColor.clear.cgColor]
            meteor.startPoint = CGPoint(x: 0, y: 0)
            meteor.endPoint = CGPoint(x: 1, y: 0)
            meteor.name = "meteor"
            if !reduceMotion {
                // 淡入淡出键帧；位置轨迹在 layout 后由 remountMeteorSweepIfNeeded 挂载
                let opacity = CAKeyframeAnimation(keyPath: "opacity")
                let visible = 0.18
                opacity.values = [0.0, 1.0, 0.0, 0.0]
                opacity.keyTimes = [0, NSNumber(value: visible * 0.4), NSNumber(value: visible), 1]
                opacity.duration = period
                opacity.repeatCount = .infinity
                meteor.add(opacity, forKey: "meteorFade")
            }
            container.addSublayer(meteor)
            decorationLayers.append(meteor)
        }
    }

    // MARK: - 布局（相对规格 → 视图坐标）

    private func layoutLayers() {
        let bounds = self.bounds
        guard bounds.width > 0, bounds.height > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        baseGradient.frame = bounds

        let spec = skin.backdropSpec
        let maxDim = max(bounds.width, bounds.height)
        for (index, blob) in spec.blobs.enumerated() where index < blobLayers.count {
            let layer = blobLayers[index]
            let diameter = blob.radius * 2 * maxDim
            // blob frame 以中心点为锚（position 动画只动 position）
            layer.bounds = CGRect(x: 0, y: 0, width: diameter, height: diameter)
            layer.position = point(for: blob, in: bounds)
        }

        for layer in decorationLayers {
            switch layer.name ?? "" {
            case "grid":
                guard case .grid(let color, let spacing) = spec.decoration else { break }
                let path = CGMutablePath()
                let step = max(spacing * min(bounds.width, bounds.height), 12)
                var x: CGFloat = 0
                while x <= bounds.width {
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: bounds.height))
                    x += step
                }
                var y: CGFloat = 0
                while y <= bounds.height {
                    path.move(to: CGPoint(x: 0, y: y))
                    path.addLine(to: CGPoint(x: bounds.width, y: y))
                    y += step
                }
                layer.frame = bounds
                (layer as? CAShapeLayer)?.path = path
                (layer as? CAShapeLayer)?.strokeColor = color.cgColor
            case "meteor":
                guard case .meteor = spec.decoration else { break }
                layer.bounds = CGRect(x: 0, y: 0, width: bounds.width * 0.22, height: 1.6)
                layer.position = meteorPosition(progress: 0, in: bounds)
                layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            default:
                // 星点：skinAnchor 存相对坐标
                if let anchor = layer.value(forKey: "skinAnchor") as? NSValue {
                    let p = anchor.pointValue
                    layer.frame = CGRect(x: bounds.width * CGFloat(p.x) - 1,
                                         y: bounds.height * CGFloat(p.y) - 1,
                                         width: 2.4, height: 2.4)
                }
            }
        }
        CATransaction.commit()
    }

    /// blob 当前锚点（基准中心；动画挂上后由动画驱动，模型值供无动画态使用）。
    private func point(for blob: SkinBlob, in bounds: CGRect) -> CGPoint {
        CGPoint(x: bounds.width * blob.center.x, y: bounds.height * blob.center.y)
    }

    private func meteorPosition(progress: Double, in bounds: CGRect) -> CGPoint {
        // 右上 → 左下 对角划过
        let start = CGPoint(x: bounds.width * 1.05, y: bounds.height * 1.02)
        let end = CGPoint(x: -bounds.width * 0.05, y: bounds.height * 0.15)
        let t = CGFloat(progress)
        return CGPoint(x: start.x + (end.x - start.x) * t,
                       y: start.y + (end.y - start.y) * t)
    }

    // MARK: - 动画编排

    private func attachAnimations(spec: SkinBackdropSpec) {
        let bounds = self.bounds
        for (index, blob) in spec.blobs.enumerated() where index < blobLayers.count {
            let layer = blobLayers[index]
            // 漂移：正弦轨迹关键帧（60 采样点，线性计时足够平滑）
            let samples = 60
            var positions: [NSValue] = []
            for step in 0..<samples {
                let t = Double(step) / Double(samples) * 2 * .pi
                let dx = blob.amplitude.x * CGFloat(cos(t))
                let dy = blob.amplitude.y * CGFloat(sin(t))
                positions.append(NSValue(point: NSPoint(
                    x: bounds.width * blob.center.x + bounds.width * dx,
                    y: bounds.height * blob.center.y + bounds.height * dy)))
            }
            let drift = CAKeyframeAnimation(keyPath: "position")
            drift.values = positions
            drift.duration = blob.period
            drift.repeatCount = .infinity
            drift.calculationMode = .linear
            layer.add(drift, forKey: "skinDrift")

            // 透明度呼吸
            let breathe = CABasicAnimation(keyPath: "opacity")
            breathe.fromValue = blob.opacityRange.lowerBound
            breathe.toValue = blob.opacityRange.upperBound
            breathe.duration = blob.period / 2
            breathe.autoreverses = true
            breathe.repeatCount = .infinity
            layer.add(breathe, forKey: "skinBreathe")

            // 摇摆旋转（丝带）
            if blob.rotationAmplitude != 0 {
                let rock = CABasicAnimation(keyPath: "transform.rotation.z")
                rock.fromValue = -blob.rotationAmplitude
                rock.toValue = blob.rotationAmplitude
                rock.duration = blob.period
                rock.autoreverses = true
                rock.repeatCount = .infinity
                layer.add(rock, forKey: "skinRock")
            }
        }
    }

    /// 流星位置动画需视图尺寸：layout 后补挂真实轨迹。
    private func remountMeteorSweepIfNeeded() {
        guard !reduceMotion,
              let meteor = decorationLayers.first(where: { $0.name == "meteor" }),
              case .meteor(_, let period) = skin.backdropSpec.decoration else { return }
        let bounds = self.bounds
        guard bounds.width > 0 else { return }
        let sweep = CAKeyframeAnimation(keyPath: "position")
        sweep.values = [
            NSValue(point: meteorPosition(progress: 0, in: bounds)),
            NSValue(point: meteorPosition(progress: 1, in: bounds)),
            NSValue(point: meteorPosition(progress: 1, in: bounds)),
        ]
        sweep.keyTimes = [0, 0.18, 1]
        sweep.duration = period
        sweep.repeatCount = .infinity
        sweep.calculationMode = .linear
        meteor.add(sweep, forKey: "meteorSweep")
    }

    /// 幻彩流光调色板轮换：淡入淡出换套（浮引 paletteTimer 同款语义）。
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
        for (index, layer) in blobLayers.enumerated() {
            guard !next.isEmpty else { break }
            layer.colors = [next[index % next.count].cgColor, NSColor.clear.cgColor]
        }
        CATransaction.commit()
    }

    // MARK: - 暂停/恢复（浮引 layer.speed 同款技巧）

    private func syncPauseState() {
        let visible = window?.occlusionState.contains(.visible) ?? false
        if visible && !reduceMotion {
            resumeAnimations()
            let spec = skin.backdropSpec
            schedulePaletteRotation(spec: spec)
            remountMeteorSweepIfNeeded()
        } else {
            pauseAnimations()
        }
    }

    private func pauseAnimations() {
        let pausedTime = container.convertTime(CACurrentMediaTime(), from: nil)
        container.speed = 0
        container.timeOffset = pausedTime
        paletteTimer?.invalidate()
        paletteTimer = nil
    }

    private func resumeAnimations() {
        guard container.speed == 0 else { return }
        let pausedTime = container.timeOffset
        container.speed = 1
        container.timeOffset = 0
        container.beginTime = 0
        container.beginTime = container.convertTime(CACurrentMediaTime(), from: nil) - pausedTime
    }
}
