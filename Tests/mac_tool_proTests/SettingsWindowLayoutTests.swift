import XCTest

/// TDD: 设置窗口布局回归 - 右侧贴图面板必须位于左侧分类栏右侧且不重叠，
/// 分类栏保持 180pt，面板内容不得溢出面板边界。
/// 背景：曾把 arrangedSubview 钉满父视图四边，与 NSSplitView 内部约束冲突，
/// Auto Layout 断链后整窗内容堆叠错乱。
final class SettingsWindowLayoutTests: XCTestCase {

    private func makeLaidOutSplitView(selectedCategory: Int? = nil) -> NSSplitView {
        let window = makeSettingsWindow()
        if let selectedCategory {
            if let tableView = findTableView(in: window.contentView!) {
                tableView.selectRowIndexes(IndexSet(integer: selectedCategory), byExtendingSelection: false)
            }
        }
        window.contentView?.layoutSubtreeIfNeeded()
        guard let split = window.contentView?.subviews.compactMap({ $0 as? NSSplitView }).first else {
            fatalError("设置窗口内应存在 NSSplitView")
        }
        XCTAssertEqual(split.arrangedSubviews.count, 7, "应有「分类栏 + 通用 + 外观 + 快捷键 + 贴图 + 录屏 + 提醒」七个子视图")
        return split
    }

    private func makeSettingsWindow() -> SettingsWindow {
        let defaults = UserDefaults(suiteName: "SettingsWindowLayoutTests")!
        defaults.removePersistentDomain(forName: "SettingsWindowLayoutTests")
        let registry = AppModuleRegistry(
            hotkeyManager: HotkeyManager(registrar: FakeHotkeyRegistrar()),
            configDefaults: defaults
        )
        return SettingsWindow(moduleRegistry: registry, onModuleStateChanged: { _, _ in })
    }

    func test_layout_pinPaneSitsRightOfSidebar() {
        let split = makeLaidOutSplitView(selectedCategory: 3)
        let sidebar = split.arrangedSubviews[0]
        let pane = split.arrangedSubviews[4]
        XCTAssertGreaterThanOrEqual(
            pane.frame.minX, sidebar.frame.maxX - 0.5,
            "贴图面板应在分类栏右侧，不得与分类栏重叠（实际 pane.minX=\(pane.frame.minX), sidebar.maxX=\(sidebar.frame.maxX)）"
        )
    }

    func test_layout_sidebarWidthIs180() {
        let split = makeLaidOutSplitView()
        let sidebar = split.arrangedSubviews[0]
        XCTAssertEqual(
            sidebar.frame.width, 180, accuracy: 0.5,
            "分类栏宽度应为 180pt（实际 \(sidebar.frame.width)）"
        )
    }

    func test_layout_paneContentFitsInsidePane() {
        let split = makeLaidOutSplitView()
        let pane = split.arrangedSubviews[4]
        guard let stack = pane.subviews.compactMap({ $0 as? NSStackView }).first else {
            return XCTFail("贴图面板内应有纵向内容栈")
        }
        XCTAssertLessThanOrEqual(
            stack.frame.maxX, pane.bounds.maxX + 0.5,
            "内容栈不得超出面板右边界"
        )
        XCTAssertLessThanOrEqual(
            stack.frame.maxY, pane.bounds.maxY + 0.5,
            "内容栈不得超出面板上边界"
        )
        // AppKit y 轴向上：纵向栈自上而下 = y 递减；相邻视图不得互相重叠
        let views = stack.arrangedSubviews
        for i in 1..<views.count {
            XCTAssertGreaterThanOrEqual(
                views[i - 1].frame.minY, views[i].frame.maxY - 0.5,
                "第 \(i - 1)、\(i) 个设置项在纵向堆叠中重叠"
            )
        }
    }

    // MARK: - 面板内部控件（用户可见的叠压回归）

    /// 收集面板内关键控件的「面板坐标系」frame：标题/说明标签 + 全部单选按钮。
    private func paneControls(in pane: NSView) -> [(name: String, frame: NSRect)] {
        var controls: [(name: String, frame: NSRect)] = []

        func walk(_ view: NSView) {
            for sub in view.subviews {
                if let button = sub as? NSButton {
                    controls.append((button.title, button.superview!.convert(button.frame, to: pane)))
                } else if let label = sub as? NSTextField, sub.superview is NSStackView {
                    controls.append((label.stringValue, label.superview!.convert(label.frame, to: pane)))
                }
                walk(sub)
            }
        }
        walk(pane)
        return controls
    }

    func test_layout_paneControlsDoNotOverlapEachOther() {
        let split = makeLaidOutSplitView()
        let pane = split.arrangedSubviews[4]
        let controls = paneControls(in: pane)

        XCTAssertGreaterThanOrEqual(
            controls.count, 4,
            "面板内应找到标题、说明与两个单选按钮（实际 \(controls.count) 个）"
        )

        for i in 0..<controls.count {
            for j in (i + 1)..<controls.count {
                let a = controls[i].frame.insetBy(dx: 1, dy: 1)
                let b = controls[j].frame.insetBy(dx: 1, dy: 1)
                XCTAssertFalse(
                    a.intersects(b),
                    "「\(controls[i].name)」与「\(controls[j].name)」在面板内重叠：\(controls[i].frame) vs \(controls[j].frame)"
                )
            }
        }
    }

    func test_layout_groupBoxContainsBothRadios() {
        let split = makeLaidOutSplitView()
        let pane = split.arrangedSubviews[4]

        guard let box = findGroupBox(in: pane) else {
            return XCTFail("面板内应存在「呼吸灯样式」分组框")
        }
        let radios = paneControls(in: pane).filter { $0.name == "顶部横条呼吸灯" || $0.name == "左上角圆点" }
        XCTAssertEqual(radios.count, 2, "应有两个呼吸灯样式单选按钮")

        for radio in radios {
            let frameInBox = box.convert(radio.frame, from: pane)
            XCTAssertTrue(
                box.bounds.insetBy(dx: 2, dy: 2).contains(frameInBox),
                "单选按钮「\(radio.name)」溢出分组框：box.bounds=\(box.bounds) radio=\(frameInBox)"
            )
        }
    }

    private func findGroupBox(in view: NSView) -> NSBox? {
        if let box = view as? NSBox { return box }
        for sub in view.subviews {
            if let found = findGroupBox(in: sub) { return found }
        }
        return nil
    }

    // MARK: - 侧栏空白点击（回归：右侧面板被误隐藏）

    private func findTableView(in view: NSView) -> NSTableView? {
        if let table = view as? NSTableView { return table }
        for sub in view.subviews {
            if let found = findTableView(in: sub) { return found }
        }
        return nil
    }

    func test_sidebar_disallowEmptySelection() {
        let window = makeSettingsWindow()
        window.contentView?.layoutSubtreeIfNeeded()
        let tableView = findTableView(in: window.contentView!)
        XCTAssertNotNil(tableView, "设置窗口内应有分类列表")
        XCTAssertFalse(
            tableView!.allowsEmptySelection,
            "分类列表不允许空选择：点击列表空白处不应取消选中"
        )
    }

    func test_sidebar_deselectKeepsPaneVisible() {
        let window = makeSettingsWindow()
        window.contentView?.layoutSubtreeIfNeeded()
        let split = window.contentView!.subviews.compactMap({ $0 as? NSSplitView }).first!
        let pane = split.arrangedSubviews[0]
        guard let tableView = findTableView(in: window.contentView!) else {
            return XCTFail("设置窗口内应有分类列表")
        }

        // 模拟点击列表空白处导致的取消选择（selectedRow → -1）
        tableView.selectRowIndexes(IndexSet(), byExtendingSelection: false)

        XCTAssertFalse(pane.isHidden, "取消选择时右侧详情面板不得消失")
        XCTAssertEqual(tableView.selectedRow, 0, "取消选择后应恢复选中首项（通用）")
    }

    func test_sidebar_cellsKeepLabelsVisible() {
        let window = makeSettingsWindow()
        window.contentView?.layoutSubtreeIfNeeded()
        guard let tableView = findTableView(in: window.contentView!) else {
            return XCTFail("设置窗口内应有分类列表")
        }

        for row in 0..<tableView.numberOfRows {
            let cell = tableView.view(atColumn: 0, row: row, makeIfNecessary: true) as? NSTableCellView
            XCTAssertNotNil(cell?.textField, "分类单元格 \(row) 的标签必须保持存活")
        }
    }

    // MARK: - 外观页可读性（星尘皮肤下的实机反馈）

    /// 设置窗口必须在流光玻璃之上压一层遮罩：星尘这类亮靛紫底全强度铺底时，
    /// 白字与卡片名字会被背景压得发灰。顺序：玻璃 → 遮罩 → 内容，且遮罩足够不透明。
    func test_appearance_scrimSitsAboveGlassBelowContent() {
        let window = makeSettingsWindow()
        let bg = window.contentView!
        guard let glass = bg.subviews.first(where: { $0 is FlowingGlassView }),
              let split = bg.subviews.compactMap({ $0 as? NSSplitView }).first,
              let scrim = bg.subviews.first(where: { $0.identifier?.rawValue == "settingsScrim" }) else {
            return XCTFail("设置窗口应有玻璃 / 遮罩 / 内容三层")
        }
        let order = { (v: NSView) in bg.subviews.firstIndex(of: v)! }
        XCTAssertLessThan(order(glass), order(scrim), "遮罩必须在流光玻璃之上")
        XCTAssertLessThan(order(scrim), order(split), "遮罩必须在内容之下")
        XCTAssertEqual(scrim.frame.width, bg.bounds.width, accuracy: 0.5,
                       "遮罩需铺满窗口（含标题栏区域）")
        XCTAssertEqual(scrim.frame.height, bg.bounds.height, accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(scrim.layer?.backgroundColor?.alpha ?? 0, 0.35,
                                    "遮罩须足够压暗亮皮肤背景")
    }

    /// 皮肤卡片：自带浅玻璃底 + hairline（否则深色缩略图会与深色流光背景融在一起）；
    /// 选中为蓝调浅底 + 2pt 蓝描边；尺寸 168×104。
    func test_appearance_skinCardSurfaceAndSelection() {
        let card = SkinCardView(skin: .stardust)
        XCTAssertEqual(card.intrinsicContentSize, NSSize(width: 168, height: 104))
        guard let layer = card.layer else { return XCTFail("卡片需 layer-backed") }
        XCTAssertEqual(layer.cornerRadius, 12)
        XCTAssertEqual(layer.borderWidth, 1)
        XCTAssertEqual(layer.borderColor, UITheme.hairline.cgColor)
        XCTAssertEqual(layer.backgroundColor?.alpha ?? 0, 0.12, accuracy: 0.01,
                       "未选中卡片底 = cardBackground（白 12%）")

        card.setSelected(true)
        XCTAssertEqual(layer.borderWidth, 2)
        XCTAssertEqual(layer.borderColor, UITheme.accent.cgColor)
        let fill = layer.backgroundColor.flatMap { NSColor(cgColor: $0) }?.usingColorSpace(.sRGB)
        let accent = UITheme.accent.usingColorSpace(.sRGB)
        XCTAssertEqual(fill?.alphaComponent ?? 0, 0.14, accuracy: 0.01, "选中底为 14% 强调色")
        XCTAssertEqual(fill?.redComponent ?? -1, accent?.redComponent ?? -2, accuracy: 0.01)

        card.setSelected(false)
        XCTAssertEqual(layer.borderWidth, 1)
        XCTAssertEqual(layer.borderColor, UITheme.hairline.cgColor)
    }

    /// 外观网格：9 张卡片全部落在面板内（3 列 × 168 + 2 × 16，左缘 24）。
    func test_appearance_gridFitsPaneWidth() {
        let pane = AppearanceSettingsPaneView()
        pane.frame = NSRect(x: 0, y: 0, width: 600, height: 560)
        pane.layoutSubtreeIfNeeded()

        var cards: [SkinCardView] = []
        func walk(_ view: NSView) {
            if let card = view as? SkinCardView { cards.append(card) }
            view.subviews.forEach(walk)
        }
        walk(pane)
        XCTAssertEqual(cards.count, SkinThemeID.allCases.count, "9 张皮肤卡片全部就位")

        for card in cards {
            guard let superview = card.superview else { continue }
            let frame = superview.convert(card.frame, to: pane)
            XCTAssertGreaterThanOrEqual(frame.minX, 23.5, "卡片左缘越出面板")
            XCTAssertLessThanOrEqual(frame.maxX, pane.bounds.maxX - 23.5,
                                     "卡片右缘越出面板：\(frame)")
        }
    }
}
