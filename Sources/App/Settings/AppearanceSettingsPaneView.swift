import AppKit

/// 外观设置面板（皮肤）：浮引同款皮肤网格——
/// 卡片=静态缩略图+图标+名称，选中描边；hover 实时预览（移开恢复）；
/// 点击应用；「每次打开随机」开关 + 卡片勾选参与随机范围（用户定案 Q3/Q10/Q11）。
final class AppearanceSettingsPaneView: NSView {

    private var cardViews: [SkinThemeID: SkinCardView] = [:]
    private var randomSwitch = NSSwitch()
    private var randomHint = NSTextField(labelWithString: "")
    private var skinObserver: NSObjectProtocol?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        buildUI()
        refreshState()
        // 皮肤变化（含预览）时刷新选中描边与勾选态（不重建网格，保 hover 追踪）
        skinObserver = NotificationCenter.default.addObserver(
            forName: SkinStore.skinDidChange, object: nil, queue: .main) { [weak self] _ in
            self?.refreshState()
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if let observer = skinObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    // MARK: - UI

    private func buildUI() {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        let title = NSTextField(labelWithString: "皮肤")
        title.font = .systemFont(ofSize: 15, weight: .semibold)
        title.textColor = UITheme.textPrimary

        let description = NSTextField(wrappingLabelWithString:
            "全部窗口实时生效；指针悬停卡片可预览。皮肤为动态背景，面板不可见时自动暂停动画。")
        description.font = .systemFont(ofSize: 12)
        description.textColor = UITheme.textSecondary
        description.preferredMaxLayoutWidth = 560

        stack.addArrangedSubview(title)
        stack.addArrangedSubview(description)

        // 随机行：开关 + 说明
        let randomRow = NSStackView(views: [randomSwitch, makeRandomLabels()])
        randomRow.orientation = .horizontal
        randomRow.alignment = .centerY
        randomRow.spacing = 10
        randomSwitch.controlSize = .regular
        randomSwitch.target = self
        randomSwitch.action = #selector(randomToggled)
        stack.addArrangedSubview(randomRow)

        // 皮肤网格：3 列（浮引同款）
        let all = SkinThemeID.allCases
        var rows: [NSView] = []
        stride(from: 0, to: all.count, by: 3).forEach { start in
            let row = NSStackView(views: all[start..<min(start + 3, all.count)].map { card(for: $0) })
            row.orientation = .horizontal
            row.spacing = 14
            rows.append(row)
        }
        let grid = NSStackView(views: rows)
        grid.orientation = .vertical
        grid.alignment = .leading
        grid.spacing = 14
        stack.addArrangedSubview(grid)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 20),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -24),
        ])
    }

    private func makeRandomLabels() -> NSView {
        let label = NSTextField(labelWithString: "每次打开随机")
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = UITheme.textPrimary

        randomHint.font = .systemFont(ofSize: 11)
        randomHint.textColor = UITheme.textSecondary

        let column = NSStackView(views: [label, randomHint])
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 2
        return column
    }

    private func card(for skin: SkinThemeID) -> SkinCardView {
        let card = SkinCardView(skin: skin)
        card.onSelect = { [weak self] in self?.select(skin) }
        card.onHoverStart = { [weak self] in self?.preview(skin) }
        card.onHoverEnd = { [weak self] in self?.endPreview() }
        cardViews[skin] = card
        return card
    }

    // MARK: - 动作

    private func select(_ skin: SkinThemeID) {
        SkinStore.shared.select(skin)
    }

    private func preview(_ skin: SkinThemeID) {
        SkinStore.shared.beginPreview(skin)
    }

    private func endPreview() {
        SkinStore.shared.endPreview()
    }

    @objc private func randomToggled() {
        SkinStore.shared.setRandom(randomSwitch.state == .on)
        refreshState()
    }

    // MARK: - 状态刷新

    private func refreshState() {
        let store = SkinStore.shared
        let preference = store.preference
        let current = store.currentSkin
        let randomOn = preference.isRandom

        randomSwitch.state = randomOn ? .on : .off
        randomHint.stringValue = randomOn ? "打开面板时从勾选范围随机抽一张"
                                          : "关闭时使用选中的皮肤"

        let pool = Set(SkinPlan.sanitizedPool(preference.randomPool).map(\.rawValue))
        for (skin, card) in cardViews {
            card.setSelected(skin == current)
            card.setPoolMembership(randomOn && pool.contains(skin.rawValue))
            card.setCheckVisible(randomOn)
        }
    }
}

// MARK: - 皮肤卡片

/// 皮肤卡片：静态缩略图（底渐变+blob 一次成像，无动画）+ 居中图标 + 底部名称；
/// 选中描边；随机勾选角标；hover 预览（tracking area）。
final class SkinCardView: NSView {

    var onSelect: (() -> Void)?
    var onHoverStart: (() -> Void)?
    var onHoverEnd: (() -> Void)?

    private static let size = NSSize(width: 168, height: 96)
    private var trackingArea: NSTrackingArea?
    private let checkButton = NSButton(title: "✓", target: nil, action: nil)

    init(skin: SkinThemeID) {
        super.init(frame: NSRect(origin: .zero, size: Self.size))
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.masksToBounds = false

        // 缩略图：静态渲染皮肤规格
        let thumb = SkinThumbView(skin: skin)
        thumb.translatesAutoresizingMaskIntoConstraints = false
        thumb.layer?.cornerRadius = 8
        thumb.layer?.masksToBounds = true
        addSubview(thumb)

        let symbol = NSTextField(labelWithString: "")
        let icon = NSImageView(image: NSImage(
            systemSymbolName: skin.symbolName,
            accessibilityDescription: skin.displayName) ?? NSImage())
        icon.contentTintColor = NSColor.white.withAlphaComponent(0.9)
        icon.translatesAutoresizingMaskIntoConstraints = false
        thumb.addSubview(icon)

        let name = NSTextField(labelWithString: skin.displayName)
        name.font = .systemFont(ofSize: 12, weight: .medium)
        name.textColor = UITheme.textPrimary
        name.alignment = .center
        name.translatesAutoresizingMaskIntoConstraints = false
        addSubview(name)

        // 随机范围角标
        checkButton.isBordered = false
        checkButton.font = .systemFont(ofSize: 11, weight: .bold)
        checkButton.target = self
        checkButton.action = #selector(checkToggled)
        checkButton.translatesAutoresizingMaskIntoConstraints = false
        checkButton.isHidden = true
        addSubview(checkButton)

        NSLayoutConstraint.activate([
            thumb.topAnchor.constraint(equalTo: topAnchor),
            thumb.leadingAnchor.constraint(equalTo: leadingAnchor),
            thumb.trailingAnchor.constraint(equalTo: trailingAnchor),
            thumb.heightAnchor.constraint(equalToConstant: 64),

            icon.centerXAnchor.constraint(equalTo: thumb.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: thumb.centerYAnchor),

            name.topAnchor.constraint(equalTo: thumb.bottomAnchor, constant: 5),
            name.centerXAnchor.constraint(equalTo: centerXAnchor),

            checkButton.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            checkButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
        ])

        let click = NSClickGestureRecognizer(target: self, action: #selector(clicked))
        addGestureRecognizer(click)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: NSSize { Self.size }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea { removeTrackingArea(existing) }
        let area = NSTrackingArea(rect: bounds,
                                  options: [.mouseEnteredAndExited, .activeInKeyWindow, .activeInActiveApp],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) { onHoverStart?() }
    override func mouseExited(with event: NSEvent) { onHoverEnd?() }

    @objc private func clicked() { onSelect?() }

    @objc private func checkToggled() {
        onSelect?()   // 勾选角标点击 = 选中该皮肤并纳入随机范围（ pool 由 pane 统一刷新）
    }

    func setSelected(_ selected: Bool) {
        layer?.borderWidth = selected ? 2 : 0
        layer?.borderColor = UITheme.accent.cgColor
    }

    func setPoolMembership(_ member: Bool) {
        checkButton.contentTintColor = member ? UITheme.success : UITheme.textSecondary
        checkButton.alphaValue = member ? 1 : 0.35
    }

    func setCheckVisible(_ visible: Bool) {
        checkButton.isHidden = !visible
    }
}

// MARK: - 静态缩略图

/// 皮肤规格静态成像：底渐变 + blob 一次性摆位（无动画，省电——Q10 定案）。
final class SkinThumbView: NSView {

    private let skin: SkinThemeID

    init(skin: SkinThemeID) {
        self.skin = skin
        super.init(frame: .zero)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        layer?.sublayers?.forEach { $0.removeFromSuperlayer() }
        let spec = skin.backdropSpec
        let bounds = self.bounds
        guard bounds.width > 0 else { return }

        let base = CAGradientLayer()
        base.type = .axial
        base.colors = spec.baseColors.map(\.cgColor)
        base.startPoint = CGPoint(x: 0, y: 0)
        base.endPoint = CGPoint(x: 1, y: 1)
        base.frame = bounds
        layer?.addSublayer(base)

        let maxDim = max(bounds.width, bounds.height)
        for blob in spec.blobs {
            let blobLayer = CAGradientLayer()
            blobLayer.type = .radial
            blobLayer.colors = [blob.color.cgColor, NSColor.clear.cgColor]
            blobLayer.startPoint = CGPoint(x: 0.5, y: 0.5)
            blobLayer.endPoint = CGPoint(x: 1.0, y: 0.5)
            let d = blob.radius * 2 * maxDim
            blobLayer.bounds = CGRect(x: 0, y: 0, width: d, height: d)
            blobLayer.position = CGPoint(x: bounds.width * blob.center.x,
                                         y: bounds.height * blob.center.y)
            blobLayer.opacity = Float(blob.opacityRange.upperBound)
            layer?.addSublayer(blobLayer)
        }

        // 装饰层静态示意
        switch spec.decoration {
        case .grid(let color, let spacing):
            let grid = CAShapeLayer()
            grid.strokeColor = color.cgColor
            grid.fillColor = NSColor.clear.cgColor
            grid.lineWidth = 1
            let path = CGMutablePath()
            let step = max(spacing * min(bounds.width, bounds.height), 8)
            var x: CGFloat = 0
            while x <= bounds.width {
                path.move(to: CGPoint(x: x, y: 0)); path.addLine(to: CGPoint(x: x, y: bounds.height))
                x += step
            }
            var y: CGFloat = 0
            while y <= bounds.height {
                path.move(to: CGPoint(x: 0, y: y)); path.addLine(to: CGPoint(x: bounds.width, y: y))
                y += step
            }
            grid.path = path
            grid.frame = bounds
            layer?.addSublayer(grid)
        case .stars(let count, let color):
            for index in 0..<count {
                let dot = CALayer()
                let golden = CGFloat(index) * 0.6180339887
                let x = (golden + 0.13 * CGFloat(index % 5)).truncatingRemainder(dividingBy: 1)
                let y = ((golden * 1.37) + 0.29 * CGFloat(index % 3)).truncatingRemainder(dividingBy: 1)
                dot.backgroundColor = color.cgColor
                dot.cornerRadius = 1
                dot.frame = CGRect(x: bounds.width * x - 1, y: bounds.height * y - 1, width: 2, height: 2)
                layer?.addSublayer(dot)
            }
        case .meteor(let color, _):
            let streak = CAGradientLayer()
            streak.type = .axial
            streak.colors = [NSColor.clear.cgColor, color.cgColor, NSColor.clear.cgColor]
            streak.startPoint = CGPoint(x: 0, y: 0)
            streak.endPoint = CGPoint(x: 1, y: 0)
            streak.bounds = CGRect(x: 0, y: 0, width: bounds.width * 0.35, height: 1.4)
            streak.position = CGPoint(x: bounds.width * 0.55, y: bounds.height * 0.62)
            streak.setAffineTransform(CGAffineTransform(rotationAngle: -0.55))
            layer?.addSublayer(streak)
        case .none:
            break
        }
    }
}
