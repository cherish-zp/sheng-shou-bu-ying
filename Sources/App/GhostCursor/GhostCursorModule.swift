import AppKit
import QuartzCore

/// 幽灵光标运行时：overlay 面板 60Hz 轮询跟随真实指针（NSEvent.mouseLocation，
/// 无需任何权限），点击时扩散涟漪环；鼠标位于本 App 窗口内时隐藏系统指针
/// （NSCursor.hide/unhide——其他进程的指针不可隐藏，见 GhostCursorModel 头注）。
/// 纯逻辑（几何/渲染/涟漪/平滑）在 Sources/Modules/GhostCursor.swift。
final class GhostCursorModule: NSObject, AppModule {

    let id = "ghost-cursor"
    let title = "幽灵光标"
    let defaultHotkey: Hotkey? = nil

    /// overlay 面板（幽灵 + 涟漪共用）。
    private var panel: NSPanel?
    private let ghostLayer = CALayer()
    private var pollTimer: Timer?
    private var lastMouseLocation: NSPoint = .zero
    /// 上次读取到的左键按下时刻（CGEventSource 秒）；变新 = 新点击 → 涟漪。
    private var lastMouseDownAt: Double = -1
    /// 幽灵热点在面板内的位置（面板 frame 原点 = 鼠标 − 本值，尖端即对齐真实指针）。
    private var hotspotInPanel = CGPoint.zero
    /// 系统指针当前是否被本模块隐藏（幂等 unhide 用）。
    private var systemCursorHidden = false
    /// 零延迟（滞后 = 真实箭头从头侧露出；见 GhostCursorModel.followFactor）
    private let smoothing = GhostCursorModel.followFactor
    /// 幽灵图逻辑尺寸（与系统箭头同比例画布；轮廓放大 1.5×覆盖真实箭头）
    private let ghostSize = CGSize(width: 28, height: 40)
    /// 面板 = 幽灵图 + 四周留白（描边/辉光/涟漪）
    private let panelSize: CGFloat = 64

    func perform() {
        if panel?.isVisible == true { stop() } else { start() }
    }

    func start() {
        guard pollTimer == nil else { return }
        installPanel()
        lastMouseLocation = NSEvent.mouseLocation
        placePanel(at: lastMouseLocation)
        panel?.orderFrontRegardless()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            self?.poll()
        }
        SkinDiag.write("GhostCursor start")
    }

    func stop() {
        pollTimer?.invalidate()
        pollTimer = nil
        panel?.orderOut(nil)
        panel = nil
        unhideSystemCursor()
        SkinDiag.write("GhostCursor stop")
    }

    // MARK: - Overlay 面板

    private func installPanel() {
        let size = panelSize
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: size, height: size),
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .ignoresCycle, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false

        let content = NSView(frame: NSRect(x: 0, y: 0, width: size, height: size))
        content.wantsLayer = true
        panel.contentView = content
        ghostLayer.frame = content.bounds
        content.layer?.addSublayer(ghostLayer)

        let (image, hotspot) = GhostCursorRenderer.image(size: ghostSize)!
        let ghost = CALayer()
        // contents 显示位图时垂直翻转：必须挂预翻转图（定标实证，见 GhostCursorLayout）
        ghost.contents = GhostCursorLayout.layerReadyImage(image)
        ghost.bounds = CGRect(x: 0, y: 0, width: ghostSize.width, height: ghostSize.height)
        let offset = (size - ghostSize.width) / 2
        let inPanel = GhostCursorLayout.positionInPanel(hotspot: hotspot, offset: offset)
        ghost.anchorPoint = GhostCursorLayout.anchorPoint(hotspot: hotspot, ghostSize: ghostSize)
        ghost.position = inPanel
        hotspotInPanel = inPanel
        ghostLayer.addSublayer(ghost)
        self.panel = panel


    }

    private func placePanel(at mouse: NSPoint) {
        // NSEvent.mouseLocation / setFrameOrigin 都是 AppKit 坐标（y 向上）——
        // 热点在面板内是视觉坐标（距顶），必须走 AppKit 换算版
        panel?.setFrameOrigin(GhostCursorLayout.appKitPanelOrigin(
            mouse: mouse, hotspotInPanel: hotspotInPanel, panelSize: panelSize))
    }

    // MARK: - 轮询：跟随 + 涟漪 + App 内隐藏系统指针

    private func poll() {
        let target = NSEvent.mouseLocation

        // 涟漪：左键按下时刻变新 = 新点击（CGEventSource 无需权限）
        let downAt = CGEventSource.secondsSinceLastEventType(.combinedSessionState,
                                                             eventType: .leftMouseDown)
        if lastMouseDownAt > 0, downAt.isFinite, downAt < lastMouseDownAt - 0.001 {
            spawnRipple()
        }
        if downAt.isFinite { lastMouseDownAt = downAt }

        // App 内隐藏系统指针；离开本 App 窗口即恢复
        if isMouseOverOwnWindow(target) {
            hideSystemCursor()
        } else {
            unhideSystemCursor()
        }

        // 跟随：指数平滑（屏幕坐标原点左下，与面板 frame 一致）
        let ghostPoint = GhostCursorModel.smoothed(lastMouseLocation, toward: target, factor: smoothing)
        lastMouseLocation = ghostPoint
        if panel?.isVisible == true {
            placePanel(at: ghostPoint)
        }
    }

    /// 鼠标是否悬在本 App 的可见窗口上（overlay 自身排除）。
    private func isMouseOverOwnWindow(_ location: NSPoint) -> Bool {
        NSApp.windows.contains { window in
            window !== panel
                && window.isVisible
                && !window.ignoresMouseEvents
                && window.frame.contains(location)
        }
    }

    private func hideSystemCursor() {
        guard !systemCursorHidden else { return }
        NSCursor.hide()
        systemCursorHidden = true
    }

    private func unhideSystemCursor() {
        guard systemCursorHidden else { return }
        NSCursor.unhide()
        systemCursorHidden = false
    }

    // MARK: - 点击涟漪（参考样式：细白圈在指针处扩散后消失）

    private func spawnRipple() {
        guard let panel = panel, panel.isVisible else { return }
        let spec = GhostRippleSpec.default
        // 点击点 = 热点（鼠标所在处）在 ghostLayer 内的坐标
        let center = hotspotInPanel
        let ring = CAShapeLayer()
        ring.strokeColor = NSColor.white.cgColor
        ring.fillColor = NSColor.clear.cgColor
        ring.lineWidth = 2.2
        ring.opacity = 0
        ring.bounds = CGRect(x: 0, y: 0, width: spec.endRadius * 2 + 8, height: spec.endRadius * 2 + 8)
        ring.position = center
        ghostLayer.addSublayer(ring)
        let arc = CGFloat.pi * 2
        func path(_ radius: CGFloat) -> CGPath {
            let p = CGMutablePath()
            p.addArc(center: CGPoint(x: ring.bounds.midX, y: ring.bounds.midY),
                     radius: radius, startAngle: 0, endAngle: arc, clockwise: false)
            return p
        }
        let grow = CABasicAnimation(keyPath: "path")
        grow.fromValue = path(spec.startRadius)
        grow.toValue = path(spec.endRadius)
        grow.duration = spec.duration
        ring.add(grow, forKey: "rippleGrow")
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = (0...10).map { Float(spec.opacity(at: Double($0) / 10)) }
        fade.duration = spec.duration
        ring.add(fade, forKey: "rippleFade")
        DispatchQueue.main.asyncAfter(deadline: .now() + spec.duration + 0.05) {
            ring.removeFromSuperlayer()
        }
    }
}
