import AppKit

/// 主题化开关：替代 NSSwitch。
///
/// 为什么要自绘：NSSwitch 由 AppKit 按「窗口是否 key」绘制——设置窗口失去焦点后
/// （鼠标移到窗口外、切到别的 App）「开」状态会被画成去饱和的灰色轨道，
/// 用户看不出它是开着的。自绘保证任何焦点状态下都用主题强调色（蓝）渲染。
///
/// 外观对齐系统开关：胶囊轨道 + 白色圆钮；关闭时轨道为低透明白（深色主题）
/// 或低透明黑（浅色主题），开启时为强调蓝。禁用时整体降透明度。
public final class ThemedSwitch: NSControl {

    public enum Style {
        case mini
        case regular

        var trackSize: NSSize {
            switch self {
            case .mini: return NSSize(width: 30, height: 17)
            case .regular: return NSSize(width: 38, height: 22)
            }
        }
    }

    public var style: Style {
        didSet { invalidateIntrinsicContentSize(); needsDisplay = true }
    }

    /// 与 NSSwitch 同语义：`.on` / `.off`。
    public var state: NSControl.StateValue = .off {
        didSet {
            guard state != oldValue else { return }
            setAccessibilityValue(state == .on ? 1 : 0)
            needsDisplay = true
        }
    }

    public var isOn: Bool {
        get { state == .on }
        set { state = newValue ? .on : .off }
    }

    /// 按下且指针仍在开关内（用于视觉反馈）。
    private var isPressed = false {
        didSet { if isPressed != oldValue { needsDisplay = true } }
    }

    public init(style: Style = .regular) {
        self.style = style
        super.init(frame: .zero)
        setAccessibilityElement(true)
        // 与 NSSwitch 一致：AX 角色为 AXSwitch（NSAccessibility.Role 枚举里没有对应成员）
        setAccessibilityRole(NSAccessibility.Role(rawValue: "AXSwitch"))
        setAccessibilityValue(0)
    }

    required init?(coder: NSCoder) { fatalError("unsupported") }

    public override var intrinsicContentSize: NSSize {
        style.trackSize
    }

    public override var acceptsFirstResponder: Bool { isEnabled }

    public override func becomeFirstResponder() -> Bool {
        needsDisplay = true
        return true
    }

    public override func resignFirstResponder() -> Bool {
        needsDisplay = true
        return true
    }

    // MARK: - 绘制

    public override func draw(_ dirtyRect: NSRect) {
        let size = style.trackSize
        // 控件可被拉伸：轨道始终居中
        let rect = NSRect(x: (bounds.width - size.width) / 2,
                          y: (bounds.height - size.height) / 2,
                          width: size.width, height: size.height)
        let radius = rect.height / 2
        let enabledAlpha: CGFloat = isEnabled ? 1 : 0.4

        let trackColor: NSColor
        if isOn {
            // 固定使用主题强调蓝：不受窗口 key 状态影响（这正是替代 NSSwitch 的原因）
            trackColor = UITheme.accent.withAlphaComponent(enabledAlpha)
        } else if UITheme.prefersDark {
            trackColor = NSColor.white.withAlphaComponent(0.24 * enabledAlpha)
        } else {
            trackColor = NSColor.black.withAlphaComponent(0.16 * enabledAlpha)
        }
        trackColor.setFill()
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()

        // 焦点环（键盘操作时可见）
        if window?.firstResponder === self {
            NSColor.controlAccentColor.withAlphaComponent(0.35).setStroke()
            let ring = NSBezierPath(roundedRect: rect.insetBy(dx: -2, dy: -2),
                                    xRadius: radius + 2, yRadius: radius + 2)
            ring.lineWidth = 2
            ring.stroke()
        }

        let knobDiameter = rect.height - 4
        let knobX = isOn ? rect.maxX - 2 - knobDiameter : rect.minX + 2
        let knobRect = NSRect(x: knobX, y: rect.minY + 2, width: knobDiameter, height: knobDiameter)
        NSColor.white.withAlphaComponent(isEnabled ? 0.98 : 0.6).setFill()
        NSBezierPath(ovalIn: knobRect).fill()
    }

    // MARK: - 交互

    public override func mouseDown(with event: NSEvent) {
        guard isEnabled, let window else { return }
        isPressed = true
        // 跟随拖动：指针移出则取消，抬起时仍在开关内才切换（与系统开关一致）
        var keepTracking = true
        while keepTracking {
            guard let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) else { break }
            let point = convert(next.locationInWindow, from: nil)
            switch next.type {
            case .leftMouseUp:
                keepTracking = false
                isPressed = false
                if bounds.contains(point) { performClick(self) }
            case .leftMouseDragged:
                isPressed = bounds.contains(point)
            default:
                break
            }
        }
    }

    public override func performClick(_ sender: Any?) {
        guard isEnabled else { return }
        state = state == .on ? .off : .on
        _ = sendAction(action, to: target)
    }

    public override func keyDown(with event: NSEvent) {
        // 空格 / 回车切换
        if event.keyCode == 49 || event.keyCode == 36 {
            performClick(self)
        } else {
            super.keyDown(with: event)
        }
    }

    // MARK: - 辅助功能

    public override func accessibilityValue() -> Any? {
        NSNumber(value: isOn)
    }

    public override func accessibilityPerformPress() -> Bool {
        performClick(self)
        return true
    }
}
