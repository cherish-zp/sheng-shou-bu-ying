import AVFoundation
import AppKit
import UserNotifications

/// 设置窗口：左侧分类栏 + 右侧详情面板（仿系统设置布局）。
/// 现包含「通用」「外观」「快捷键」「贴图」「录屏」「提醒」六个分类。
final class SettingsWindow: NSWindow, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate {

    private var tableView: NSTableView!
    private var pinPane: PinSettingsPaneView!
    private var generalPane: GeneralSettingsPaneView!
    private var appearancePane: AppearanceSettingsPaneView!
    private var hotkeyPane: HotkeySettingsPaneView!
    private var recordingPane: RecordingSettingsPaneView!
    private var reminderPane: ReminderSettingsPaneView!
    private let moduleRegistry: AppModuleRegistry
    private let onModuleStateChanged: (String, Bool) -> Void

    private let sidebarItems = ["通用", "外观", "快捷键", "贴图", "录屏", "提醒"]
    private static let cellID = NSUserInterfaceItemIdentifier("settingsSidebarCell")

    init(moduleRegistry: AppModuleRegistry, onModuleStateChanged: @escaping (String, Bool) -> Void) {
        self.moduleRegistry = moduleRegistry
        self.onModuleStateChanged = onModuleStateChanged
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 780, height: 560),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        title = "设置"
        titlebarAppearsTransparent = true
        center()
        isReleasedWhenClosed = false
        minSize = NSSize(width: 680, height: 460)
        delegate = self
        buildUI()
    }

    func showAndFocus(category: Int = 0) {
        selectCategory(category)
        makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: - UI 构建

    private func buildUI() {
        // 流光浅色玻璃主题：contentView 透明底，玻璃由 applyDark 在窗口级注入一层
        // （对齐剪贴板/快捷键面板的窗口构建模式；pane 内不再各自注玻璃）。
        let bg = NSView()
        bg.autoresizingMask = [.width, .height]
        contentView = bg
        UITheme.applyDark(self)

        let split = NSSplitView()
        split.isVertical = true
        split.dividerStyle = .thin
        split.translatesAutoresizingMaskIntoConstraints = false
        bg.addSubview(split)

        // 设置页遮罩：流光背景保持可见，但压暗一档，让标题 / 说明 / 卡片成为前景。
        // 星尘这类亮靛紫底在全强度下会把白字和卡片名字压得发灰（实机反馈），
        // 遮罩只作用于设置窗口——其它浮层仍保留各自皮肤的亮度。
        let scrim = NSView()
        scrim.identifier = NSUserInterfaceItemIdentifier("settingsScrim")
        scrim.wantsLayer = true
        scrim.layer?.backgroundColor = NSColor(srgbRed: 0.015, green: 0.012, blue: 0.03, alpha: 0.42).cgColor
        scrim.frame = bg.bounds
        scrim.autoresizingMask = [.width, .height]
        bg.addSubview(scrim, positioned: .below, relativeTo: split)

        // 左侧分类栏：透明容器（玻璃从底层透出）+ 右缘 hairline 分隔线
        let sidebar = NSView()
        sidebar.translatesAutoresizingMaskIntoConstraints = false
        let divider = NSView()
        divider.wantsLayer = true
        divider.layer?.backgroundColor = UITheme.hairline.cgColor
        divider.translatesAutoresizingMaskIntoConstraints = false
        sidebar.addSubview(divider)

        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = false

        tableView = NSTableView()
        tableView.dataSource = self
        tableView.delegate = self
        tableView.allowsMultipleSelection = false
        // 点击列表空白处不取消选中：取消选择会让右侧详情面板被误隐藏
        tableView.allowsEmptySelection = false
        tableView.headerView = nil
        tableView.backgroundColor = .clear
        tableView.rowHeight = 44
        tableView.intercellSpacing = NSSize(width: 0, height: 2)
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("settingsSidebar"))
        tableView.addTableColumn(column)
        scroll.documentView = tableView
        sidebar.addSubview(scroll)

        // 右侧详情：分类设置面板
        generalPane = GeneralSettingsPaneView(moduleRegistry: moduleRegistry)
        generalPane.onModuleStateChanged = onModuleStateChanged
        appearancePane = AppearanceSettingsPaneView()
        hotkeyPane = HotkeySettingsPaneView()
        pinPane = PinSettingsPaneView()
        recordingPane = RecordingSettingsPaneView()
        // 提醒 pane 的设备电量快照由外部接线（运行时模块注入 deviceSnapshotProvider），
        // 设置窗口本身不依赖蓝牙采集实现
        reminderPane = ReminderSettingsPaneView()

        split.addArrangedSubview(sidebar)
        split.addArrangedSubview(generalPane)
        split.addArrangedSubview(appearancePane)
        split.addArrangedSubview(hotkeyPane)
        split.addArrangedSubview(pinPane)
        split.addArrangedSubview(recordingPane)
        split.addArrangedSubview(reminderPane)
        split.setHoldingPriority(NSLayoutConstraint.Priority(260), forSubviewAt: 0)
        sidebar.widthAnchor.constraint(equalToConstant: 180).isActive = true

        // arrangedSubview 的位置由 NSSplitView 内部约束管理；
        // 手动钉边会与其冲突（面板被拉回 x=0 盖住侧栏，整窗错乱）。
        NSLayoutConstraint.activate([
            split.leadingAnchor.constraint(equalTo: bg.leadingAnchor),
            split.trailingAnchor.constraint(equalTo: bg.trailingAnchor),
            split.topAnchor.constraint(equalTo: bg.topAnchor),
            split.bottomAnchor.constraint(equalTo: bg.bottomAnchor),

            scroll.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: sidebar.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: sidebar.bottomAnchor),

            divider.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            divider.widthAnchor.constraint(equalToConstant: 1),
            divider.topAnchor.constraint(equalTo: sidebar.topAnchor),
            divider.bottomAnchor.constraint(equalTo: sidebar.bottomAnchor),
        ])

        tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        selectCategory(0)
    }

    private func selectCategory(_ index: Int) {
        guard tableView.selectedRow == index else {
            tableView.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
            return
        }
        applySelectedCategory(index)
    }

    private func applySelectedCategory(_ index: Int) {
        generalPane?.isHidden = index != 0
        appearancePane?.isHidden = index != 1
        hotkeyPane?.isHidden = index != 2
        pinPane?.isHidden = index != 3
        recordingPane?.isHidden = index != 4
        reminderPane?.isHidden = index != 5
    }

    /// 外部接线：提醒面板的设备电量快照来源（AppDelegate 注入 BluetoothBatteryMonitor）。
    func setReminderDeviceProvider(_ provider: @escaping (@escaping ([BluetoothDeviceBattery]) -> Void) -> Void) {
        reminderPane?.deviceSnapshotProvider = provider
    }

    /// 外部接线：提醒面板的通知权限交互（AppDelegate 注入系统实现）。
    func setReminderAuthorizer(_ authorizer: ReminderNotificationAuthorizing) {
        reminderPane?.notificationAuthorization = authorizer
    }

    // MARK: - NSTableView

    func numberOfRows(in tableView: NSTableView) -> Int { sidebarItems.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = tableView.makeView(withIdentifier: Self.cellID, owner: nil) as? NSTableCellView
            ?? NSTableCellView()
        cell.identifier = Self.cellID
        let label = NSTextField(labelWithString: sidebarItems[row])
        label.font = .systemFont(ofSize: 13)
        label.textColor = UITheme.textPrimary
        label.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(label)
        cell.textField = label
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 16),
            label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }

    /// 侧栏行：自绘浅色选中态（白半透明圆角卡片），替换系统蓝底强调样式。
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        SettingsSidebarRowView()
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = tableView.selectedRow
        // 防御：空选择（row = -1，如点击列表空白/编程取消）恢复选中首项，避免右侧面板被误隐藏
        guard row >= 0 else {
            tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            return
        }
        // buildUI 早期（右侧面板尚未创建）也可能触发选中事件，容忍之
        applySelectedCategory(row)
    }
}

/// 侧栏分类行视图：选中态画白半透明圆角卡片（cardBackground），未选中透明——
/// 对齐流光浅色玻璃主题（系统默认蓝底强调与玻璃风格不符）。
/// interiorBackgroundStyle 恒 .normal，让 cell 文字保持主题深色不被反白。
private final class SettingsSidebarRowView: NSTableRowView {

    override func drawSelection(in dirtyRect: NSRect) {
        guard selectionHighlightStyle != .none else { return }
        let rect = bounds.insetBy(dx: 8, dy: 5)
        let path = NSBezierPath(roundedRect: rect, xRadius: 8, yRadius: 8)
        UITheme.cardBackground.setFill()
        path.fill()
        // 1pt hairline：亮皮肤（星尘）下纯白半透明底会糊成一片，描边给出清晰的边界
        UITheme.hairline.setStroke()
        path.lineWidth = 1
        path.stroke()
    }

    override var interiorBackgroundStyle: NSView.BackgroundStyle {
        get { .normal }
        set { /* 保持 normal：自绘浅色选中底，文字恒深色 */ }
    }
}

/// 贴图设置面板：呼吸灯样式与外观（高度/距顶部距离/颜色），
/// 更改立即保存并通知已打开贴图。
final class PinSettingsPaneView: NSView {

    private let topBarRadio: NSButton
    private let cornerDotRadio: NSButton
    private var heightSlider: NSSlider!
    private var topInsetSlider: NSSlider!
    private var heightValueLabel: NSTextField!
    private var topInsetValueLabel: NSTextField!
    private var swatchButtons: [NSButton] = []
    private var selectedColorHex: String = PinIndicatorColor.defaultHex

    init() {
        topBarRadio = NSButton(radioButtonWithTitle: "顶部横条呼吸灯", target: nil, action: nil)
        cornerDotRadio = NSButton(radioButtonWithTitle: "左上角圆点", target: nil, action: nil)
        super.init(frame: .zero)
        buildUI()
        syncFromStore()
    }

    required init?(coder: NSCoder) { fatalError("unsupported") }

    // MARK: - UI 构建

    private func buildUI() {
        let titleLabel = NSTextField(labelWithString: "贴图")
        titleLabel.font = .systemFont(ofSize: 20, weight: .semibold)
        titleLabel.textColor = UITheme.textPrimary

        let hintLabel = NSTextField(labelWithString: "呼吸灯提示当前存在贴图；更改立即对已打开的贴图生效。")
        hintLabel.font = .systemFont(ofSize: 12)
        hintLabel.textColor = UITheme.textSecondary

        topBarRadio.target = self
        topBarRadio.action = #selector(styleChanged(_:))
        cornerDotRadio.target = self
        cornerDotRadio.action = #selector(styleChanged(_:))

        let radioStack = NSStackView(views: [topBarRadio, cornerDotRadio])
        radioStack.orientation = .vertical
        radioStack.alignment = .leading
        radioStack.spacing = 10
        // 作为 NSBox.contentView 必须用 Auto Layout，否则 box 无法据内容计算高度，
        // 会塌缩成仅剩标题条（16pt），单选按钮溢出并与面板其他元素叠压
        radioStack.translatesAutoresizingMaskIntoConstraints = false

        let styleBox = makeGroupBox(title: "呼吸灯样式", content: radioStack)

        // 呼吸灯外观（仅顶部横条样式生效）
        heightSlider = NSSlider(value: Double(PinIndicatorAppearance.defaultHeight),
                                minValue: Double(PinIndicatorAppearance.heightRange.lowerBound),
                                maxValue: Double(PinIndicatorAppearance.heightRange.upperBound),
                                target: self, action: #selector(appearanceChanged(_:)))
        topInsetSlider = NSSlider(value: Double(PinIndicatorAppearance.defaultTopInset),
                                  minValue: Double(PinIndicatorAppearance.topInsetRange.lowerBound),
                                  maxValue: Double(PinIndicatorAppearance.topInsetRange.upperBound),
                                  target: self, action: #selector(appearanceChanged(_:)))
        heightValueLabel = NSTextField(labelWithString: "\(PinIndicatorAppearance.defaultHeight)pt")
        topInsetValueLabel = NSTextField(labelWithString: "\(PinIndicatorAppearance.defaultTopInset)pt")
        let valueLabels: [NSTextField] = [heightValueLabel, topInsetValueLabel]
        for label in valueLabels {
            label.font = .systemFont(ofSize: 12)
            label.textColor = UITheme.textSecondary
        }

        heightSlider.widthAnchor.constraint(equalToConstant: 140).isActive = true
        topInsetSlider.widthAnchor.constraint(equalToConstant: 140).isActive = true

        let heightRow = makeRow(label: "呼吸灯高度", controls: [heightSlider, heightValueLabel])
        let insetRow = makeRow(label: "距顶部距离", controls: [topInsetSlider, topInsetValueLabel])

        var swatches: [NSView] = []
        for hex in PinIndicatorColor.paletteHexes {
            swatches.append(makeSwatch(hex: hex))
        }
        let swatchStack = NSStackView(views: swatches)
        swatchStack.orientation = .horizontal
        swatchStack.spacing = 8
        let colorRow = makeRow(label: "颜色", controls: [swatchStack])

        let appearanceStack = NSStackView(views: [heightRow, insetRow, colorRow])
        appearanceStack.orientation = .vertical
        appearanceStack.alignment = .leading
        appearanceStack.spacing = 10
        appearanceStack.translatesAutoresizingMaskIntoConstraints = false

        let appearanceBox = makeGroupBox(title: "呼吸灯外观", content: appearanceStack)

        let stack = NSStackView(views: [titleLabel, hintLabel, styleBox, appearanceBox])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 28),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -28),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 24),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -24),
        ])
    }

    /// 分组框：NSBox 不会据替换后的 contentView 自动撑高（会塌缩成仅剩 16pt 标题条，
    /// 内容溢出叠压），必须启用内容 Auto Layout 并显式把边框绑定到内容。
    /// 顶部常数 = 标题区高度，其余 = 内容边距。
    /// 流光浅色主题：填充透明（玻璃从底层透出）、hairline 描边、标题次级色。
    private func makeGroupBox(title: String, content: NSView) -> NSBox {
        let box = NSBox()
        box.title = title
        box.fillColor = .clear
        box.borderColor = UITheme.hairline
        (box.titleCell as? NSTextFieldCell)?.textColor = UITheme.textSecondary
        box.contentView = content
        NSLayoutConstraint.activate([
            box.topAnchor.constraint(equalTo: content.topAnchor, constant: -26),
            box.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: 12),
            box.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: -12),
            box.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: 12),
        ])
        return box
    }

    /// 设置行：左对齐固定宽度标签 + 控件。
    private func makeRow(label title: String, controls: [NSView]) -> NSView {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 13)
        label.textColor = UITheme.textPrimary
        label.widthAnchor.constraint(equalToConstant: 76).isActive = true
        let row = NSStackView(views: [label] + controls)
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 10
        return row
    }

    /// 颜色色块：18pt 圆形按钮，选中时描边。
    private func makeSwatch(hex: String) -> NSButton {
        let button = NSButton(title: "", target: self, action: #selector(swatchClicked(_:)))
        button.isBordered = false
        button.identifier = NSUserInterfaceItemIdentifier(hex)
        button.wantsLayer = true
        button.layer?.backgroundColor = PinIndicatorColor.color(fromHex: hex)?.cgColor
        button.layer?.cornerRadius = 9
        button.layer?.borderWidth = 0
        button.widthAnchor.constraint(equalToConstant: 18).isActive = true
        button.heightAnchor.constraint(equalToConstant: 18).isActive = true
        swatchButtons.append(button)
        return button
    }

    // MARK: - 状态同步

    private func syncFromStore() {
        let state = PinSettingsStore.defaultStore().load()
        topBarRadio.state = state.indicatorStyle == .topBar ? .on : .off
        cornerDotRadio.state = state.indicatorStyle == .cornerDot ? .on : .off
        heightSlider.integerValue = Int(state.indicatorHeight)
        topInsetSlider.integerValue = Int(state.indicatorTopInset)
        heightValueLabel.stringValue = "\(Int(state.indicatorHeight))pt"
        topInsetValueLabel.stringValue = "\(Int(state.indicatorTopInset))pt"
        selectedColorHex = state.indicatorColorHex
        updateSwatchSelection()
    }

    private func updateSwatchSelection() {
        for button in swatchButtons {
            let selected = button.identifier?.rawValue == selectedColorHex
            button.layer?.borderWidth = selected ? 2 : 0
            button.layer?.borderColor = NSColor.controlAccentColor.cgColor
        }
    }

    // MARK: - 动作

    @objc private func styleChanged(_ sender: NSButton) {
        let style: PinIndicatorStyle = sender == topBarRadio ? .topBar : .cornerDot
        var state = PinSettingsStore.defaultStore().load()
        state.indicatorStyle = style
        PinSettingsStore.defaultStore().save(state)
        NotificationCenter.default.post(name: .pinIndicatorStyleDidChange, object: nil)
    }

    @objc private func swatchClicked(_ sender: NSButton) {
        guard let hex = sender.identifier?.rawValue else { return }
        selectedColorHex = hex
        updateSwatchSelection()
        persistAppearance()
    }

    /// 滑杆防抖：NSSlider continuous 每个刻度都触发 action，持久化+全局通知延迟到
    /// 停止拖动 120ms 后执行；数值标签即时更新。
    private var appearancePersistWorkItem: DispatchWorkItem?

    @objc private func appearanceChanged(_ sender: NSSlider) {
        heightValueLabel.stringValue = "\(heightSlider.integerValue)pt"
        topInsetValueLabel.stringValue = "\(topInsetSlider.integerValue)pt"
        appearancePersistWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.persistAppearance()
        }
        appearancePersistWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: item)
    }

    private func persistAppearance() {
        var state = PinSettingsStore.defaultStore().load()
        state.indicatorHeight = CGFloat(heightSlider.integerValue)
        state.indicatorTopInset = CGFloat(topInsetSlider.integerValue)
        state.indicatorColorHex = selectedColorHex
        PinSettingsStore.defaultStore().save(state)
        NotificationCenter.default.post(name: .pinIndicatorStyleDidChange, object: nil)
    }
}

/// 录屏设置面板：系统声音开关（默认开）、麦克风开关（默认关，开启时请求麦克风权限）、
/// 帧率 30/60。更改立即写入 RecordingConfigStore 持久化，下次开录即生效。
final class RecordingSettingsPaneView: NSView {

    private let systemAudioSwitch = ThemedSwitch()
    private let micSwitch = ThemedSwitch()
    private let frameRateControl = NSSegmentedControl(labels: ["30 fps", "60 fps"],
                                                      trackingMode: .selectOne, target: nil, action: nil)
    private let store = RecordingConfigStore()

    init() {
        super.init(frame: .zero)
        buildUI()
        syncFromStore()
    }

    required init?(coder: NSCoder) { fatalError("unsupported") }

    // MARK: - UI 构建

    private func buildUI() {
        let titleLabel = NSTextField(labelWithString: "录屏")
        titleLabel.font = .systemFont(ofSize: 20, weight: .semibold)
        titleLabel.textColor = UITheme.textPrimary

        let hintLabel = NSTextField(labelWithString: "\(HotkeyPreferences.load().displayLabel(for: "screen-recording") ?? "⌥R") 呼出录屏；更改立即生效于下一次录制。")
        hintLabel.font = .systemFont(ofSize: 12)
        hintLabel.textColor = UITheme.textSecondary

        for sw in [systemAudioSwitch, micSwitch] {
            sw.target = self
        }
        systemAudioSwitch.action = #selector(systemAudioChanged(_:))
        micSwitch.action = #selector(micChanged(_:))

        let systemAudioRow = makeRow(label: "系统声音", controls: [systemAudioSwitch])
        let micRow = makeRow(label: "麦克风", controls: [micSwitch])
        let audioStack = NSStackView(views: [systemAudioRow, micRow])
        audioStack.orientation = .vertical
        audioStack.alignment = .leading
        audioStack.spacing = 10
        audioStack.translatesAutoresizingMaskIntoConstraints = false
        let audioBox = makeGroupBox(title: "音频", content: audioStack)

        frameRateControl.target = self
        frameRateControl.action = #selector(frameRateChanged(_:))
        frameRateControl.selectedSegment = 0
        let frameRateRow = makeRow(label: "帧率", controls: [frameRateControl])
        let videoStack = NSStackView(views: [frameRateRow])
        videoStack.orientation = .vertical
        videoStack.alignment = .leading
        videoStack.spacing = 10
        videoStack.translatesAutoresizingMaskIntoConstraints = false
        let videoBox = makeGroupBox(title: "视频", content: videoStack)

        let savePathLabel = NSTextField(labelWithString: RecordingConfig.defaultSaveDirectory.path)
        savePathLabel.font = .systemFont(ofSize: 11)
        savePathLabel.textColor = UITheme.textSecondary
        savePathLabel.lineBreakMode = .byTruncatingMiddle
        let saveRow = makeRow(label: "保存到", controls: [savePathLabel])
        let saveStack = NSStackView(views: [saveRow])
        saveStack.orientation = .vertical
        saveStack.alignment = .leading
        saveStack.spacing = 10
        saveStack.translatesAutoresizingMaskIntoConstraints = false
        let saveBox = makeGroupBox(title: "输出", content: saveStack)

        let stack = NSStackView(views: [titleLabel, hintLabel, audioBox, videoBox, saveBox])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 28),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -28),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 24),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -24),
        ])
    }

    /// 分组框：与 PinSettingsPaneView 同款（NSBox 需启用内容 Auto Layout 防塌缩）。
    /// 流光浅色主题：填充透明（玻璃从底层透出）、hairline 描边、标题次级色。
    private func makeGroupBox(title: String, content: NSView) -> NSBox {
        let box = NSBox()
        box.title = title
        box.fillColor = .clear
        box.borderColor = UITheme.hairline
        (box.titleCell as? NSTextFieldCell)?.textColor = UITheme.textSecondary
        box.contentView = content
        NSLayoutConstraint.activate([
            box.topAnchor.constraint(equalTo: content.topAnchor, constant: -26),
            box.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: 12),
            box.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: -12),
            box.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: 12),
        ])
        return box
    }

    /// 设置行：固定宽度标签 + 控件。
    private func makeRow(label title: String, controls: [NSView]) -> NSView {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 13)
        label.textColor = UITheme.textPrimary
        label.widthAnchor.constraint(equalToConstant: 76).isActive = true
        let row = NSStackView(views: [label] + controls)
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 10
        return row
    }

    // MARK: - 状态同步与持久化

    private func syncFromStore() {
        let config = store.load()
        systemAudioSwitch.state = config.systemAudioEnabled ? .on : .off
        micSwitch.state = config.microphoneEnabled ? .on : .off
        frameRateControl.selectedSegment = config.frameRate == .fps60 ? 1 : 0
    }

    private func persist(mutate: (inout RecordingConfig) -> Void) {
        var config = store.load()
        mutate(&config)
        store.save(config)
    }

    // MARK: - 动作

    @objc private func systemAudioChanged(_ sender: ThemedSwitch) {
        persist { $0.systemAudioEnabled = sender.state == .on }
    }

    /// 麦克风开启时请求权限：拒绝则回拨开关；已拒绝过则提示去系统设置。
    @objc private func micChanged(_ sender: ThemedSwitch) {
        guard sender.state == .on else {
            persist { $0.microphoneEnabled = false }
            return
        }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            persist { $0.microphoneEnabled = true }
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    self.micSwitch.state = granted ? .on : .off
                    self.persist { $0.microphoneEnabled = granted }
                }
            }
        default:
            sender.state = .off
            persist { $0.microphoneEnabled = false }
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "无法启用麦克风"
            alert.informativeText = "麦克风权限已被拒绝，请在「系统设置 → 隐私与安全性 → 麦克风」中允许圣手捕影。"
            alert.addButton(withTitle: "好")
            alert.runModal()
        }
    }

    @objc private func frameRateChanged(_ sender: NSSegmentedControl) {
        let rate: RecordingFrameRate = sender.selectedSegment == 1 ? .fps60 : .fps30
        persist { $0.frameRate = rate }
    }
}

/// 提醒设置面板：「提醒」选项卡（可扩展其他提醒类型的容器，当前含电量提醒）。
/// 电量提醒：开关（开启时经注入的授权交互请求系统通知权限）+ 阈值滑杆，更改立即持久化；
/// 设备电量列表为只读快照，数据经 `deviceSnapshotProvider` 异步注入
/// （蓝牙采集在后台队列，不阻塞主线程；外部接线由 AppDelegate 完成）。
/// 设备多时逐台行数封顶（面板无滚动条），其余折叠成一行摘要，防内容溢出面板。
/// 提醒设置面板：「提醒」选项卡（可扩展其他提醒类型的容器，当前含电量提醒）。
/// 电量提醒：开关 + 默认阈值；设备区逐台列出**全部已配对设备**（已连接在前，
/// 未连接显示「未连接」），每台可单独设置阈值；内容超高时纵向滚动。
/// 设备数据经 `deviceSnapshotProvider` 异步注入（蓝牙采集在后台队列，不阻塞主线程）。
/// 「页面读取」为实验性兜底：从系统设置蓝牙页读取第三方 HID 设备电量（默认关闭）。
final class ReminderSettingsPaneView: NSView, NSPopoverDelegate {

    /// 设备电量快照来源：调用方传入 completion 即回调（completion 保证在主线程）。
    /// 默认空实现（未接线时设备区显示占位文案）。
    var deviceSnapshotProvider: (@escaping ([BluetoothDeviceBattery]) -> Void) -> Void = { completion in
        completion([])
    }

    /// 实验性：从系统设置蓝牙页读取第三方设备电量。
    let systemPageSwitch = ThemedSwitch()
    private let systemPageStatusLabel = NSTextField(labelWithString: "")

    /// 设备行展示模型。
    struct DeviceRowModel: Equatable {
        /// 归一化设备 id（设置里单设备阈值的键）。
        let id: String
        let name: String
        /// 列表里的紧凑电量（33% / 电量未知 / 未连接）；明细见 tooltip。
        let battery: String
        /// 悬停提示用的完整电量文案（含分部明细）。
        let batteryDetail: String
        /// 电量 ≤ 该设备阈值（电量未知/未连接不算低）。
        let isLow: Bool
        /// 该设备生效阈值。
        let threshold: Int
        /// 阈值列显示文案：`≤26%`（已连接）/ `—`（未连接，阈值无意义）。
        let thresholdDisplay: String
        /// 是否使用默认阈值（未单独设置）。
        let usesDefaultThreshold: Bool
        let connected: Bool
        /// 是否已开启该设备的电量提醒。
        let alertEnabled: Bool
    }

    /// 设备区展示模型。全部设备都会列出，故 summary 恒为 nil（保留字段便于将来分组提示）。
    struct DeviceListModel: Equatable {
        let rows: [DeviceRowModel]
        let summary: String?
    }

    /// 检查间隔可选值（秒）：多久读一次设备电量。
    static let pollIntervalChoices: [(title: String, seconds: Double)] = [
        ("30 秒", 30), ("1 分钟", 60), ("2 分钟", 120), ("5 分钟", 300), ("10 分钟", 600),
    ]
    /// 重复提醒间隔可选值（秒）：0 = 只提醒一次。
    static let repeatIntervalChoices: [(title: String, seconds: Double)] = [
        ("只提醒一次", 0), ("每 5 分钟", 300), ("每 15 分钟", 900),
        ("每 30 分钟", 1800), ("每 1 小时", 3600),
    ]

    /// 从设备快照构建展示模型（纯逻辑，便于单测）：
    /// 列出全部已配对设备——已连接优先，其余按名称排序；未连接设备显示「未连接」。
    /// 每行的低电量判定与显示阈值都取该设备自己的生效阈值（可单独覆盖默认值）。
    static func displayRows(from devices: [BluetoothDeviceBattery],
                            settings: ReminderSettingsState) -> DeviceListModel {
        let sorted = devices.sorted { lhs, rhs in
            if lhs.connected != rhs.connected { return lhs.connected }
            return lhs.name < rhs.name
        }
        let rows = sorted.map { device -> DeviceRowModel in
            let id = BatteryAlertNotification.normalizedDeviceID(device.id)
            let threshold = settings.threshold(for: id)
            let compact = device.connected
                ? (device.batteryPercent.map { "\($0)%" } ?? "电量未知")
                : "未连接"
            return DeviceRowModel(
                id: id,
                name: device.name,
                battery: compact,
                batteryDetail: device.connected ? device.batteryDisplay : "未连接",
                isLow: device.connected && (device.batteryPercent.map { $0 <= threshold } ?? false),
                threshold: threshold,
                thresholdDisplay: device.connected ? "≤\(threshold)%" : "—",
                usesDefaultThreshold: !settings.hasOverride(for: id),
                connected: device.connected,
                alertEnabled: settings.isAlertEnabled(for: id))
        }
        return DeviceListModel(rows: rows, summary: nil)
    }

    private let thresholdSlider: NSSlider
    private let thresholdValueLabel = NSTextField(labelWithString: "")
    private let pollIntervalPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let repeatIntervalPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private var authHintLabel: NSTextField!
    private var deviceListStack: NSStackView!
    private var devicePlaceholder: NSTextField!
    private let store: ReminderSettingsStore
    /// 通知权限交互（生产由 AppDelegate 注入系统实现；未注入时跳过权限逻辑，测试无 App 上下文也不崩）。
    var notificationAuthorization: ReminderNotificationAuthorizing?
    /// 滑杆防抖（对齐 PinSettingsPaneView 的 appearancePersistWorkItem 模式）
    private var thresholdPersistWorkItem: DispatchWorkItem?
    /// 设备区刷新定时器：仅面板可见时运行（隐藏即停，性能设计）
    private var refreshTimer: Timer?
    /// 最近一次渲染的展示模型（测试断言用）
    private(set) var visibleDeviceRows: [DeviceRowModel] = []
    private(set) var summaryText: String?
    /// 阈值编辑浮层（transient，点外部即关）。
    private var thresholdPopover: NSPopover?
    private(set) var thresholdEditor: ThresholdEditorViewController?

    init(store: ReminderSettingsStore = ReminderSettingsStore(),
         notificationAuthorization: ReminderNotificationAuthorizing? = nil) {
        self.store = store
        self.notificationAuthorization = notificationAuthorization
        let clamped = max(10, min(50, store.load().batteryThreshold))
        thresholdSlider = NSSlider(value: Double(clamped), minValue: 10, maxValue: 50,
                                   target: nil, action: nil)
        super.init(frame: .zero)
        buildUI()
        syncFromStore()
    }

    required init?(coder: NSCoder) { fatalError("unsupported") }

    /// 面板显隐由 SettingsWindow.applySelectedCategory 切换——借此启停刷新定时器。
    override var isHidden: Bool {
        get { super.isHidden }
        set {
            super.isHidden = newValue
            if newValue {
                refreshTimer?.invalidate()
                refreshTimer = nil
            } else {
                startRefreshTimer()
                refreshDevices()
                showAuthorizationStatusIfNeeded()
            }
        }
    }

    // MARK: - UI 构建

    private func buildUI() {
        let titleLabel = NSTextField(labelWithString: "提醒")
        titleLabel.font = .systemFont(ofSize: 20, weight: .semibold)
        titleLabel.textColor = UITheme.textPrimary

        let hintLabel = NSTextField(labelWithString: "低于阈值时弹出系统通知")
        hintLabel.font = .systemFont(ofSize: 12)
        hintLabel.textColor = UITheme.textSecondary

        // —— 电量提醒组：三个设置放同一行（默认阈值 / 检查间隔 / 提醒间隔） ——
        thresholdSlider.target = self
        thresholdSlider.action = #selector(thresholdChanged(_:))
        thresholdSlider.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let sliderPreferred = thresholdSlider.widthAnchor.constraint(equalToConstant: 96)
        sliderPreferred.priority = .defaultHigh
        sliderPreferred.isActive = true
        thresholdSlider.widthAnchor.constraint(greaterThanOrEqualToConstant: 60).isActive = true

        thresholdValueLabel.font = .systemFont(ofSize: 12)
        thresholdValueLabel.textColor = UITheme.textSecondary
        thresholdValueLabel.widthAnchor.constraint(equalToConstant: 34).isActive = true

        pollIntervalPopup.font = .systemFont(ofSize: 12)
        pollIntervalPopup.target = self
        pollIntervalPopup.action = #selector(intervalSettingChanged(_:))
        pollIntervalPopup.toolTip = "检查间隔：多久读取一次设备电量"
        for choice in Self.pollIntervalChoices {
            pollIntervalPopup.addItem(withTitle: choice.title)
            pollIntervalPopup.lastItem?.tag = Int(choice.seconds)
        }
        pollIntervalPopup.widthAnchor.constraint(equalToConstant: 80).isActive = true

        repeatIntervalPopup.font = .systemFont(ofSize: 12)
        repeatIntervalPopup.target = self
        repeatIntervalPopup.action = #selector(intervalSettingChanged(_:))
        repeatIntervalPopup.toolTip = "提醒间隔：低电量持续时隔多久再提醒（可设为只提醒一次）"
        for choice in Self.repeatIntervalChoices {
            repeatIntervalPopup.addItem(withTitle: choice.title)
            repeatIntervalPopup.lastItem?.tag = Int(choice.seconds)
        }
        repeatIntervalPopup.widthAnchor.constraint(equalToConstant: 100).isActive = true

        // 一行放三个设置：标签用短词 + tooltip 说明，最小窗口 680 也能放下
        func caption(_ text: String, tip: String) -> NSTextField {
            let label = NSTextField(labelWithString: text)
            label.font = .systemFont(ofSize: 13)
            label.textColor = UITheme.textPrimary
            label.toolTip = tip
            return label
        }
        let settingsRow = NSStackView(views: [
            caption("默认阈值", tip: "未单独设置阈值的设备使用该阈值"),
            thresholdSlider,
            thresholdValueLabel,
            caption("检查", tip: "检查间隔：多久读取一次设备电量"),
            pollIntervalPopup,
            caption("提醒", tip: "提醒间隔：低电量持续时隔多久再提醒"),
            repeatIntervalPopup,
        ])
        settingsRow.orientation = .horizontal
        settingsRow.alignment = .centerY
        settingsRow.spacing = 6
        let alertBox = makeGroupBox(title: "电量提醒", content: settingsRow)

        let alertHint = NSTextField(labelWithString: "连续两次低于阈值才提醒，回升 5% 后恢复")
        alertHint.font = .systemFont(ofSize: 11)
        alertHint.textColor = UITheme.textSecondary

        // 通知权限提示：默认隐藏，仅在「提醒已开 + 权限未授予」时显示
        authHintLabel = NSTextField(labelWithString: "系统通知权限未开启，提醒将无法弹出；可关闭后重新打开开关以授权。")
        authHintLabel.font = .systemFont(ofSize: 11)
        authHintLabel.textColor = .systemOrange
        authHintLabel.isHidden = true

        // —— 设备电量组（全部设备，可滚动） ——
        deviceListStack = NSStackView(views: [])
        deviceListStack.orientation = .vertical
        deviceListStack.alignment = .leading
        deviceListStack.spacing = 6
        deviceListStack.translatesAutoresizingMaskIntoConstraints = false
        devicePlaceholder = NSTextField(labelWithString: "正在读取设备电量…")
        devicePlaceholder.font = .systemFont(ofSize: 12)
        devicePlaceholder.textColor = UITheme.textSecondary
        deviceListStack.addArrangedSubview(devicePlaceholder)

        // 页面读取（实验性）：放在设备区底部——它只影响第三方设备电量的来源
        systemPageSwitch.target = self
        systemPageSwitch.action = #selector(systemPageReadingChanged(_:))
        systemPageStatusLabel.font = .systemFont(ofSize: 12)
        let pageRow = makeRow(label: "页面读取", controls: [systemPageSwitch, systemPageStatusLabel])
        // 说明收进 tooltip：页面少一行，开关与设备列表都在首屏内
        let pageTip = "实验性：从系统蓝牙页读取第三方设备电量，需常驻一个隐藏的系统设置窗口（仅读文本，不截屏）"
        systemPageSwitch.toolTip = pageTip
        systemPageStatusLabel.toolTip = pageTip
        pageRow.toolTip = pageTip

        // 设备区：两列卡片网格。容器撑满面板宽度，卡片按列均分（逐行对齐）。
        let deviceContainer = NSView()
        deviceContainer.translatesAutoresizingMaskIntoConstraints = false
        deviceContainer.addSubview(deviceListStack)
        NSLayoutConstraint.activate([
            deviceListStack.leadingAnchor.constraint(equalTo: deviceContainer.leadingAnchor),
            deviceListStack.trailingAnchor.constraint(equalTo: deviceContainer.trailingAnchor),
            deviceListStack.topAnchor.constraint(equalTo: deviceContainer.topAnchor),
            deviceListStack.bottomAnchor.constraint(equalTo: deviceContainer.bottomAnchor),
        ])
        let deviceBox = makeGroupBox(title: "设备电量", content: deviceContainer)

        let stack = NSStackView(views: [titleLabel, hintLabel, alertBox, alertHint,
                                        authHintLabel, pageRow, deviceBox])
        stack.orientation = .vertical
        stack.alignment = .leading
        // 组间 16 / 组内 8：分组关系比同组元素关系更松
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false

        // 设备多时（实测本机 14 台）内容必然超过面板高度：整体放进滚动视图，
        // 只允许纵向滚动，宽度始终贴合面板（避免横向滚动条）。
        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        addSubview(scroll)

        // 文档视图必须 flipped：NSScrollView 对非翻转文档会锚定到底部，
        // 实测面板一打开就停在设备列表末尾，看不到开关和默认阈值。
        let document = FlippedDocumentView()
        document.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = document
        document.addSubview(stack)

        NSLayoutConstraint.activate([
            // 分组框撑满内容宽度：设备卡片网格按面板宽度两列均分
            alertBox.widthAnchor.constraint(equalTo: stack.widthAnchor),
            deviceBox.widthAnchor.constraint(equalTo: stack.widthAnchor),

            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),

            document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),

            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 28),
            stack.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -28),
            stack.topAnchor.constraint(equalTo: document.topAnchor, constant: 24),
            stack.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -24),
        ])
    }

    /// 分组：纯标题 + 间距（不用 NSBox——玻璃主题上框线几乎不可见，
    /// 反而多一层噪音；层级由 13pt semibold 标题与组间距承担）。
    private func makeGroupBox(title: String, content: NSView) -> NSView {
        let heading = NSTextField(labelWithString: title)
        heading.font = .systemFont(ofSize: 13, weight: .semibold)
        heading.textColor = UITheme.textSecondary
        let section = NSStackView(views: [heading, content])
        section.orientation = .vertical
        section.alignment = .leading
        section.spacing = 8
        section.translatesAutoresizingMaskIntoConstraints = false
        content.widthAnchor.constraint(equalTo: section.widthAnchor).isActive = true
        return section
    }

    private func makeRow(label title: String, controls: [NSView]) -> NSView {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 13)
        label.textColor = UITheme.textPrimary
        label.widthAnchor.constraint(equalToConstant: 76).isActive = true
        let row = NSStackView(views: [label] + controls)
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 10
        return row
    }

    // MARK: - 状态同步

    private func syncFromStore() {
        let state = store.load()
        systemPageSwitch.state = state.systemPageBatteryReadingEnabled ? .on : .off
        updateSystemPageStatusLabel()
        thresholdSlider.integerValue = max(10, min(50, state.batteryThreshold))
        thresholdValueLabel.stringValue = "\(thresholdSlider.integerValue)%"
        pollIntervalPopup.selectItem(withTag: Int(state.pollIntervalSeconds))
        repeatIntervalPopup.selectItem(withTag: Int(state.alertRepeatIntervalSeconds))
    }

    /// 开关旁的文字状态：即使自绘开关颜色已不随焦点变化，也给出明确的
    /// 「已开启 / 未开启」文案，避免用户仅凭颜色判断。
    private func updateSystemPageStatusLabel() {
        let on = systemPageSwitch.state == .on
        systemPageStatusLabel.stringValue = on ? "已开启" : "未开启"
        // 强调蓝只留给开关本身；状态文字保持次级灰（避免同屏多个蓝色焦点）
        systemPageStatusLabel.textColor = UITheme.textSecondary
    }

    private func persist(mutate: (inout ReminderSettingsState) -> Void) {
        var state = store.load()
        mutate(&state)
        store.save(state)
        // 运行时监听此通知重建/停启监控（AppDelegate 接线）
        NotificationCenter.default.post(name: .reminderSettingsDidChange, object: nil)
    }

    // MARK: - 动作

    /// 单设备提醒开关：写入按设备启用集合；首次开启时才请求通知权限
    /// （Apple 建议：在能解释用途的上下文中请求，避免首启即弹）。
    @objc private func deviceAlertToggled(_ sender: ThemedSwitch) {
        guard let id = sender.identifier?.rawValue else { return }
        let on = sender.state == .on
        persist { $0.setAlertEnabled(on, for: id) }
        guard on else {
            refreshDevices()
            return
        }
        notificationAuthorization?.requestAuthorization { [weak self] _ in
            DispatchQueue.main.async { self?.showAuthorizationStatusIfNeeded() }
        }
    }

    /// 页面读取开关：立即持久化（运行时据此启停 AX 读取与窗口还原）。
    @objc private func systemPageReadingChanged(_ sender: ThemedSwitch) {
        let on = sender.state == .on
        updateSystemPageStatusLabel()
        persist { $0.systemPageBatteryReadingEnabled = on }
        refreshDevices()
    }

    /// 检查间隔 / 提醒间隔下拉：立即持久化（运行时会重建引擎并调整定时器）。
    @objc private func intervalSettingChanged(_ sender: NSPopUpButton) {
        let seconds = Double(sender.selectedItem?.tag ?? 0)
        if sender === pollIntervalPopup {
            persist { $0.pollIntervalSeconds = seconds }
        } else {
            persist { $0.alertRepeatIntervalSeconds = seconds }
        }
    }

    /// 滑杆防抖：拖动即时更新数值标签，持久化+全局通知延迟到停止拖动 120ms 后。
    @objc private func thresholdChanged(_ sender: NSSlider) {
        thresholdValueLabel.stringValue = "\(sender.integerValue)%"
        thresholdPersistWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.persist { $0.batteryThreshold = self.thresholdSlider.integerValue }
            // 默认阈值变了：各设备低电量标红需按新阈值重绘
            self.refreshDevices()
        }
        thresholdPersistWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: item)
    }

    // MARK: - 通知权限提示

    /// 按当前状态刷新权限提示：仅「提醒已开 + 权限未授予」时显示——否则提醒静默失败、
    /// 用户无从得知。未注入授权交互（如纯测试环境）时直接隐藏。
    func showAuthorizationStatusIfNeeded() {
        guard let authorization = notificationAuthorization,
              store.load().hasAnyEnabledDevice else {
            authHintLabel.isHidden = true
            return
        }
        authorization.loadStatus { [weak self] status in
            DispatchQueue.main.async {
                self?.authHintLabel.isHidden = status == .allowed
            }
        }
    }

    var isAuthorizationHintVisible: Bool {
        !authHintLabel.isHidden
    }

    // MARK: - 设备电量快照

    private func startRefreshTimer() {
        guard refreshTimer == nil else { return }
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            self?.refreshDevices()
        }
    }

    private func refreshDevices() {
        guard window != nil, !isHidden else { return }
        deviceSnapshotProvider { [weak self] devices in
            self?.rebuildDeviceRows(devices)
        }
    }

    private func rebuildDeviceRows(_ devices: [BluetoothDeviceBattery]) {
        guard !isHidden else { return }
        for subview in deviceListStack.arrangedSubviews {
            deviceListStack.removeArrangedSubview(subview)
            subview.removeFromSuperview()
        }
        let settings = store.load()
        let model = Self.displayRows(from: devices, settings: settings)
        visibleDeviceRows = model.rows
        summaryText = model.summary

        guard !devices.isEmpty else {
            deviceListStack.addArrangedSubview(devicePlaceholder)
            // 空列表有两种成因：确实没有配对设备 / 蓝牙权限被拒（IOBluetooth 静默返回空）
            devicePlaceholder.stringValue = "未发现已配对的蓝牙设备（若已拒绝蓝牙权限，请在「系统设置 → 隐私与安全性 → 蓝牙」中允许圣手捕影）"
            return
        }
        // 两列卡片：每行 2 台，列宽均分（逐行对齐）
        var index = 0
        while index < model.rows.count {
            let pair = Array(model.rows[index..<min(index + 2, model.rows.count)])
            var cards = pair.map { makeDeviceCard($0, defaultThreshold: settings.batteryThreshold) }
            if cards.count == 1 {
                // 奇数台时补一个等宽空位，保证与上一行同列
                let spacer = NSView()
                spacer.translatesAutoresizingMaskIntoConstraints = false
                cards.append(spacer)
            }
            let rowStack = NSStackView(views: cards)
            rowStack.orientation = .horizontal
            rowStack.alignment = .top
            rowStack.distribution = .fillEqually
            rowStack.spacing = 10
            // 先加入层级再激活宽度约束（跨层级激活会抛「no common ancestor」）
            deviceListStack.addArrangedSubview(rowStack)
            rowStack.widthAnchor.constraint(equalTo: deviceListStack.widthAnchor).isActive = true
            index += 2
        }
    }

    /// 单台设备卡片（两列网格的一格）：单行「名称 | 电量 | 阈值 | 步进器 | 提醒开关」。
    /// 背景使用皮肤卡片色（SkinStore 驱动）——不要叠加 alpha，否则在彩色主题上发白。
    private func makeDeviceCard(_ row: DeviceRowModel, defaultThreshold: Int) -> NSView {
        let nameLabel = NSTextField(labelWithString: row.name)
        nameLabel.font = .systemFont(ofSize: 12)
        nameLabel.textColor = row.connected ? UITheme.textPrimary : UITheme.textSecondary
        nameLabel.lineBreakMode = .byTruncatingMiddle
        nameLabel.toolTip = row.name
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        // 读数样式：等宽数字，右对齐成一列；低于阈值用琥珀（语义色收敛，不用纯红）
        let batteryLabel = NSTextField(labelWithString: row.battery)
        batteryLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        batteryLabel.textColor = row.isLow ? UITheme.warning
            : (row.connected ? UITheme.textPrimary : UITheme.textSecondary)
        batteryLabel.alignment = .right
        batteryLabel.toolTip = row.batteryDetail
        batteryLabel.widthAnchor.constraint(equalToConstant: 40).isActive = true

        // 阈值显示为「读数 / 门槛」（≤26%）；点击弹小浮层调整，行内不再常驻步进器
        let thresholdButton = NSButton(title: row.thresholdDisplay, target: self,
                                       action: #selector(thresholdTapped(_:)))
        thresholdButton.isBordered = false
        thresholdButton.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        thresholdButton.contentTintColor = UITheme.textSecondary
        thresholdButton.alignment = .right
        thresholdButton.identifier = NSUserInterfaceItemIdentifier(row.id)
        thresholdButton.isEnabled = row.connected
        thresholdButton.toolTip = row.connected
            ? "点击调整该设备阈值（默认 \(defaultThreshold)%）"
            : "设备未连接，连接后可调整阈值"
        thresholdButton.widthAnchor.constraint(equalToConstant: 40).isActive = true

        // 每台设备独立的提醒开关（默认关）；未连接设备无法监控，禁用并说明原因
        // 用 mini 尺寸：两列网格里要给设备名留出宽度（780 窗口下名称列仅 ~100pt）
        let alertSwitch = ThemedSwitch(style: .mini)
        alertSwitch.state = row.alertEnabled ? .on : .off
        alertSwitch.identifier = NSUserInterfaceItemIdentifier(row.id)
        alertSwitch.target = self
        alertSwitch.action = #selector(deviceAlertToggled(_:))
        alertSwitch.isEnabled = row.connected
        alertSwitch.toolTip = row.connected ? "开启后该设备电量低于阈值时通知" : "设备未连接，连接后可开启提醒"
        alertSwitch.widthAnchor.constraint(equalToConstant: 30).isActive = true

        let card = NSStackView(views: [nameLabel, batteryLabel, thresholdButton, alertSwitch])
        card.orientation = .horizontal
        card.alignment = .centerY
        card.spacing = 4
        card.edgeInsets = NSEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)
        card.identifier = NSUserInterfaceItemIdentifier("card-" + row.id)
        card.wantsLayer = true
        // 亮紫背景上白 12% 读不出网格：改为压暗表面 + hairline 描边，深度靠表面层级
        card.layer?.backgroundColor = (UITheme.prefersDark
            ? NSColor.black.withAlphaComponent(0.16)
            : NSColor.white.withAlphaComponent(0.72)).cgColor
        card.layer?.cornerRadius = 10
        card.layer?.borderWidth = 1
        card.layer?.borderColor = UITheme.hairline.cgColor
        return card
    }

    func popoverDidClose(_ notification: Notification) {
        thresholdPopover = nil
        thresholdEditor = nil
        // 阈值变化会影响低电量标红，关闭后按新设置重绘
        refreshDevices()
    }

    // MARK: - 单设备阈值

    /// 点阈值读数：弹出小浮层调整（步长 5，可一键跟随默认）。
    @objc private func thresholdTapped(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue,
              let row = visibleDeviceRows.first(where: { $0.id == id }), row.connected else { return }
        let editor = ThresholdEditorViewController(value: row.threshold,
                                                   defaultValue: store.load().batteryThreshold)
        editor.onChange = { [weak self] value in
            self?.applyThreshold(value, for: id)
            self?.updateThresholdButton(id: id, value: value)
        }
        editor.onReset = { [weak self] in
            guard let self else { return }
            let fallback = self.store.load().batteryThreshold
            self.applyThreshold(fallback, for: id)
            self.updateThresholdButton(id: id, value: fallback)
            self.thresholdPopover?.close()
        }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.delegate = self
        popover.contentViewController = editor
        popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .maxY)
        thresholdPopover = popover
        thresholdEditor = editor
    }

    /// 写入单设备阈值：等于默认阈值即删除覆盖（恢复跟随默认）。内部接口便于测试。
    func applyThreshold(_ value: Int, for id: String) {
        let clamped = ReminderSettingsState.clamped(value)
        let defaultThreshold = store.load().batteryThreshold
        persist { state in
            if clamped == defaultThreshold {
                state.perDeviceThresholds[id] = nil
            } else {
                state.perDeviceThresholds[id] = clamped
            }
        }
    }

    private func updateThresholdButton(id: String, value: Int) {
        func findButton(_ view: NSView) -> NSButton? {
            for sub in view.subviews {
                if let button = sub as? NSButton, button.identifier?.rawValue == id { return button }
                if let found = findButton(sub) { return found }
            }
            return nil
        }
        findButton(deviceListStack)?.title = "≤\(value)%"
    }
}


/// 阈值编辑浮层（点设备行的「≤26%」弹出）：
/// 步长 5、范围 5–95；调回默认阈值即恢复跟随默认，故提供「跟随默认」一键。
/// 行内不再常驻步进器——14 行设备时那些小控件是噪音。
final class ThresholdEditorViewController: NSViewController {

    var onChange: ((Int) -> Void)?
    var onReset: (() -> Void)?

    private let valueLabel = NSTextField(labelWithString: "")
    private let stepper = NSStepper()
    private let resetButton = NSButton(title: "跟随默认", target: nil, action: nil)
    private let defaultValue: Int
    private(set) var value: Int

    init(value: Int, defaultValue: Int) {
        self.value = value
        self.defaultValue = defaultValue
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("unsupported") }

    override func loadView() {
        let caption = NSTextField(labelWithString: "阈值")
        caption.font = .systemFont(ofSize: 12)
        caption.textColor = UITheme.textPrimary

        valueLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        valueLabel.textColor = UITheme.textSecondary
        valueLabel.alignment = .right
        valueLabel.widthAnchor.constraint(equalToConstant: 40).isActive = true

        stepper.minValue = Double(ReminderSettingsState.thresholdRange.lowerBound)
        stepper.maxValue = Double(ReminderSettingsState.thresholdRange.upperBound)
        stepper.increment = 5
        stepper.integerValue = value
        stepper.target = self
        stepper.action = #selector(stepperChanged)

        resetButton.isBordered = false
        resetButton.font = .systemFont(ofSize: 11)
        resetButton.contentTintColor = UITheme.textSecondary
        resetButton.target = self
        resetButton.action = #selector(resetTapped)

        let row = NSStackView(views: [caption, valueLabel, stepper])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        let stack = NSStackView(views: [row, resetButton])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 12)
        view = stack
        updateLabel()
    }

    /// 设置数值并回调（浮层内步进器 / 测试共用）。
    func setValue(_ newValue: Int) {
        value = ReminderSettingsState.clamped(newValue)
        stepper.integerValue = value
        updateLabel()
        onChange?(value)
    }

    private func updateLabel() {
        valueLabel.stringValue = "≤\(value)%"
        resetButton.isEnabled = value != defaultValue
        resetButton.toolTip = "恢复为默认阈值 \(defaultValue)%"
    }

    @objc private func stepperChanged() {
        setValue(stepper.integerValue)
    }

    @objc private func resetTapped() {
        onReset?()
    }
}
