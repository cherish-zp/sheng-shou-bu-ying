import AppKit

/// 通用设置面板：Finder 工具、App 模块开关与诊断入口。
final class GeneralSettingsPaneView: NSView {

    private let moduleRegistry: AppModuleRegistry
    var onModuleStateChanged: ((String, Bool) -> Void)?
    /// 内容滚动区：与快捷键/贴图/录屏 pane 同构（继承布局——split 高度分配
    /// 不稳定时 scroll 恒等钉满 pane，内容不压扁；窗口拉大后夹持滚动原点）
    private var scrollArea: NSScrollView?
    private var mainStack: NSStackView?

    init(moduleRegistry: AppModuleRegistry) {
        self.moduleRegistry = moduleRegistry
        super.init(frame: .zero)
        SkinDiag.write("generalPane init")
        buildUI()
        SkinDiag.write("generalPane buildUI done")
    }

    required init?(coder: NSCoder) { fatalError("unsupported") }

    private func buildUI() {
        let titleLabel = NSTextField(labelWithString: "通用")
        titleLabel.font = .systemFont(ofSize: 20, weight: .semibold)
        titleLabel.textColor = UITheme.textPrimary

        let hintLabel = NSTextField(labelWithString: "控制 Finder 右键工具与全局功能模块；关闭后热键和菜单入口同步停用。")
        hintLabel.font = .systemFont(ofSize: 12)
        hintLabel.textColor = UITheme.textSecondary
        hintLabel.lineBreakMode = .byWordWrapping
        hintLabel.maximumNumberOfLines = 2

        // 网格平铺（用户定案：不能一行一个竖排到底——右侧全空、整体太高）：
        // 3 列 NSGridView，列宽均匀铺满面板宽度
        let moduleGrid = makeGrid(views: moduleRegistry.modules.map(makeModuleRow), columns: 2)
        let moduleBox = makeGroupBox(title: "功能模块", content: moduleGrid)

        var toolViews: [NSView] = ToolRegistry.shared.tools.map(makeToolRow)
        if toolViews.isEmpty {
            toolViews = [NSTextField(labelWithString: "暂无可用工具")]
        }
        let toolGrid = makeGrid(views: toolViews, columns: 2)
        let toolBox = makeGroupBox(title: "Finder 工具", content: toolGrid)

        let logButton = NSButton(title: "查看热键日志", target: self, action: #selector(showHotkeyLog))
        logButton.bezelStyle = .rounded
        let diagnosticBox = makeGroupBox(title: "诊断", content: logButton)

        // 工具箱与诊断箱并排（各占一半），右侧不再留白
        let bottomRow = NSStackView(views: [toolBox, diagnosticBox])
        bottomRow.orientation = .horizontal
        bottomRow.distribution = .fillEqually
        bottomRow.alignment = .top
        bottomRow.spacing = 14

        let stack = NSStackView(views: [titleLabel, hintLabel, moduleBox, bottomRow])
        mainStack = stack
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        // 铺满：各子视图宽度恒等栈宽（alignment=.width 是非法对齐语义，
        // 会被解释成 trailing 导致整栈右漂——真机实证内容漂到右侧）
        for view in stack.arrangedSubviews {
            view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }

        // flipped 文档容器：NSClipView 对 flipped documentView 默认顶部对齐——
        // 矮文档不会被摆到垂直居中/底部（非 flipped 的自动摆位即漂移根源）
        let padding = FlippedDocumentView()
        padding.translatesAutoresizingMaskIntoConstraints = false
        padding.addSubview(stack)

        // 滚动区（继承快捷键/贴图/录屏 pane 的结构）：恒等钉满 pane 四边，
        // split 高度分配不稳定时内容不压扁；内容超出时可滚动
        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder
        UITheme.darkScroll(scroll)
        addSubview(scroll)
        scrollArea = scroll
        scroll.documentView = padding
        installTopClampGuard(on: scroll.contentView)

        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),

            // 文档 0 常量钉 clip view：leading/top 恒等（矮文档贴顶——缺这两条
            // 时 NSClipView 自动把矮文档垂直居中，内容「漂」到窗口中部，真机实证）
            padding.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            padding.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            padding.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            // padding 高 ≥ 视口（快捷键同款）：文档高 ≥ 视口后 NSClipView 无从
            // 底部对齐（真机实证缺此条时 padding 被摆到视口底 origin.y=409、高 151）
            padding.bottomAnchor.constraint(greaterThanOrEqualTo: scroll.contentView.bottomAnchor),

            // 视觉边距由内层承担（与快捷键 pane 同款）
            stack.leadingAnchor.constraint(equalTo: padding.leadingAnchor, constant: 28),
            stack.topAnchor.constraint(equalTo: padding.topAnchor, constant: 24),
            // stack.bottom 必须松弛（≤）：padding 高被 bottom ≥ 视口约束拉到视口高时，
            // 恒等 bottom 会把栈强行拉高（真机实证 stack 552 > 内容 300、元素堆叠重叠）
            stack.bottomAnchor.constraint(lessThanOrEqualTo: padding.bottomAnchor, constant: -24),
            // 铺满：各子视图宽度恒等栈宽（alignment=.width 是非法对齐语义，
            // 会被解释成 trailing 导致整栈右漂——真机实证内容漂到右侧）
            stack.widthAnchor.constraint(equalTo: padding.widthAnchor, constant: -56),
            // 注意：不得加 padding.height ≥ 视口——与 stack 上下恒等约束组合会把
            // 栈拉高（真机实证 stack 552 > 内容 300）；矮文档贴顶由
            // installTopClampGuard（bounds 观察者）钳制
            toolBox.heightAnchor.constraint(equalTo: diagnosticBox.heightAnchor),
        ])
    }

    /// 短文档贴顶守卫：NSClipView 在 documentView 高度增长时会把 origin 推到
    /// 「跟随底部」，矮文档场景表现为画面停在半截且 pane.layout() 不再触发
    /// （无自愈）——bounds 变化守卫立即钳回贴顶
    private var clipBoundsObserver: NSObjectProtocol?

    /// clip origin 超出文档可滚动范围（文档矮于视口时 maxOriginY=0）即钳回贴顶。
    /// 正常滚动（origin ≤ maxOriginY）不干预。
    private func installTopClampGuard(on clip: NSClipView) {
        clip.postsBoundsChangedNotifications = true
        clipBoundsObserver = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification, object: clip, queue: .main
        ) { [weak self] _ in
            guard let self, let scroll = self.scrollArea, let doc = scroll.documentView else { return }
            let maxOriginY = max(0, doc.bounds.height - clip.bounds.height)
            let y = clip.bounds.origin.y
            guard y > maxOriginY + 0.5 else { return }
            clip.scroll(to: NSPoint(x: 0, y: maxOriginY))
            scroll.reflectScrolledClipView(clip)
        }
    }

    deinit {
        if let observer = clipBoundsObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    /// 窗口尺寸变化时夹持滚动原点（继承快捷键 pane：文档变矮后旧原点超界
    /// 会把内容推出去，AppKit 不自动回落）。
    override func layout() {
        super.layout()
        guard let scroll = scrollArea, let doc = scroll.documentView else { return }
        let viewportHeight = scroll.contentView.bounds.height
        let maxOriginY = max(0, doc.bounds.height - viewportHeight)
        var origin = scroll.contentView.bounds.origin
        let clampedY = min(max(0, origin.y), maxOriginY)
        let padFrame = doc.frame
        var arranged: String = ""
        for v in mainStack?.arrangedSubviews ?? [] {
            let f = v.convert(v.bounds, to: self)
            arranged += "[\(String(format: "%.0f,%.0f,%.0fx%.0f", f.minX, f.minY, f.width, f.height))]"
        }
        SkinDiag.write("generalPane layout: originY=\(origin.y) docFrame=\(padFrame) stack=\(mainStack.map { self.convert($0.frame, to: self) } ?? .zero) arranged=\(arranged)")
        guard clampedY != origin.y else { return }
        origin.y = clampedY
        scroll.contentView.scroll(to: origin)
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    /// 网格平铺（公共 GridBuilder：与快捷键页统一「多列平铺铺满」语言）。
    private func makeGrid(views: [NSView], columns: Int) -> NSView {
        GridBuilder.make(views: views, columns: columns)
    }

    private func makeModuleRow(module: AppModule) -> NSView {
        // 快捷键标注与设置页同源：⌥A 等（旧 functionKeyLabel 对 ⌥ 体系返回 nil 导致后缀消失）
        let suffix = HotkeyPreferences.load().displayLabel(for: module.id).map { " (\($0))" } ?? ""
        let button = NSButton(
            checkboxWithTitle: module.title + suffix,
            target: self,
            action: #selector(moduleStateChanged(_:))
        )
        button.identifier = NSUserInterfaceItemIdentifier(module.id)
        button.state = moduleRegistry.isEnabled(module.id) ? .on : .off
        return button
    }

    private func makeToolRow(tool: Tool) -> NSView {
        let button = NSButton(
            checkboxWithTitle: tool.title,
            target: self,
            action: #selector(toolStateChanged(_:))
        )
        button.identifier = NSUserInterfaceItemIdentifier(tool.id)
        button.state = ToolConfig.isEnabled(tool.id) ? .on : .off
        return button
    }

    /// 分组框（与快捷键 pane 完全同构模板）：box 尺寸由内容四边恒等约束驱动，
    /// 无显式高度/translates 设置。
    private func makeGroupBox(title: String, content: NSView) -> NSBox {
        let box = NSBox()
        box.title = title
        box.titleFont = .systemFont(ofSize: 13, weight: .medium)
        box.fillColor = .clear
        box.contentView = content
        NSLayoutConstraint.activate([
            box.topAnchor.constraint(equalTo: content.topAnchor, constant: -26),
            box.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: 12),
            box.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: -12),
            box.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: 12),
        ])
        return box
    }

    @objc private func moduleStateChanged(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue else { return }
        let enabled = sender.state == .on
        moduleRegistry.setEnabled(id, enabled)
        onModuleStateChanged?(id, enabled)
    }

    @objc private func toolStateChanged(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue else { return }
        ToolConfig.setEnabled(id, sender.state == .on)
    }

    @objc private func showHotkeyLog() {
        NSWorkspace.shared.open(DiagLog.logURL)
    }
}


/// flipped 文档容器（y 向下）：NSClipView 对 flipped documentView 顶部对齐，
/// 矮文档不被自动摆到居中/底部。
final class FlippedDocumentView: NSView {
    override var isFlipped: Bool { true }
}
