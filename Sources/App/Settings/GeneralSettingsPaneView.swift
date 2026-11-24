import AppKit

/// 通用设置面板：Finder 工具、App 模块开关与诊断入口。
final class GeneralSettingsPaneView: NSView {

    private let moduleRegistry: AppModuleRegistry
    var onModuleStateChanged: ((String, Bool) -> Void)?

    init(moduleRegistry: AppModuleRegistry) {
        self.moduleRegistry = moduleRegistry
        super.init(frame: .zero)
        buildUI()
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
        let moduleGrid = makeGrid(views: moduleRegistry.modules.map(makeModuleRow), columns: 3)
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
        stack.orientation = .vertical
        stack.alignment = .width   // 全部子视图拉通面板宽——右边对齐、排满
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 28),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -28),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 24),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -24),
            toolBox.heightAnchor.constraint(equalTo: diagnosticBox.heightAnchor),
        ])
    }

    /// NSGridView 平铺：views 按 columns 切行，列宽均匀（xPlacement .fill 铺满）。
    private func makeGrid(views: [NSView], columns: Int) -> NSGridView {
        var rows: [[NSView]] = []
        for chunk in stride(from: 0, to: views.count, by: max(columns, 1)) {
            let slice = Array(views[chunk..<min(chunk + columns, views.count)])
            if slice.count < columns, !rows.isEmpty {
                rows[rows.count - 1].append(contentsOf: slice)   // 尾行并入末行（不留孤行）
            } else {
                rows.append(slice)
            }
        }
        let grid = NSGridView(views: rows)
        grid.xPlacement = .fill
        grid.rowSpacing = 8
        grid.columnSpacing = 8
        grid.translatesAutoresizingMaskIntoConstraints = false
        return grid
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

    /// 分组框（流光浅色主题：填充透明让玻璃透出、hairline 描边、标题次级色）；
    /// NSBox 需启用内容 Auto Layout 防塌缩（与 PinSettingsPaneView 同款约束）。
    private func makeGroupBox(title: String, content: NSView) -> NSBox {
        let box = NSBox()
        box.title = title
        box.fillColor = .clear
        box.borderColor = UITheme.hairline
        (box.titleCell as? NSTextFieldCell)?.textColor = UITheme.textSecondary
        box.contentView = content
        box.translatesAutoresizingMaskIntoConstraints = false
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
