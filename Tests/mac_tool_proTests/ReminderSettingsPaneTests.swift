import AppKit
import XCTest
@testable import mac_tool_proTests

/// 设置 →「提醒」选项卡（ReminderSettingsPaneView）测试：
/// 选项卡接线、设备区展示模型（已连接优先 / 限行 / 摘要）、多设备不溢出面板、
/// 通知权限提示、开关与阈值的持久化。副作用（通知权限）经协议注入桩。
final class ReminderSettingsPaneTests: XCTestCase {

    private final class AuthorizationStub: ReminderNotificationAuthorizing {
        var status: ReminderNotificationAuthorizationStatus = .allowed
        var requestCount = 0
        var requestResult = true
        func loadStatus(_ completion: @escaping (ReminderNotificationAuthorizationStatus) -> Void) {
            completion(status)
        }
        func requestAuthorization(_ completion: @escaping (Bool) -> Void) {
            requestCount += 1
            completion(requestResult)
        }
    }

    private var defaults: UserDefaults!
    private var suiteName: String!
    private var store: ReminderSettingsStore!

    override func setUp() {
        super.setUp()
        suiteName = "ReminderSettingsPaneTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        store = ReminderSettingsStore(defaults: defaults)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        store = nil
        super.tearDown()
    }

    /// 泵主线程 runloop，让 hop 回主线程的异步回调执行完。
    private func spin() {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }

    private func device(_ name: String, connected: Bool = true, percent: Int? = nil) -> BluetoothDeviceBattery {
        BluetoothDeviceBattery(id: name, name: name, connected: connected, batteryPercent: percent)
    }

    /// 本机真实规模：3 台已连接 + 11 台已配对未连接。
    private var manyDevices: [BluetoothDeviceBattery] {
        var devices = [device("AirPods Max", connected: true, percent: 15),
                       device("BT5.0 Mouse", connected: true),
                       device("HyeKu KB1", connected: true),
                       device("张鹏的iPad 2021 pro", connected: false)]
        devices += (1...10).map { device("离线设备\($0)", connected: false) }
        return devices
    }

    private func makeSettingsWindow() -> SettingsWindow {
        let defaults = UserDefaults(suiteName: "ReminderSettingsPaneTests.window")!
        defaults.removePersistentDomain(forName: "ReminderSettingsPaneTests.window")
        let registry = AppModuleRegistry(
            hotkeyManager: HotkeyManager(registrar: FakeHotkeyRegistrar()),
            configDefaults: defaults
        )
        return SettingsWindow(moduleRegistry: registry, onModuleStateChanged: { _, _ in })
    }

    private func findTableView(in view: NSView) -> NSTableView? {
        if let table = view as? NSTableView { return table }
        for subview in view.subviews {
            if let found = findTableView(in: subview) { return found }
        }
        return nil
    }

    private func find<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
        if let match = view as? T { return match }
        for subview in view.subviews {
            if let found = find(type, in: subview) { return found }
        }
        return nil
    }

    // MARK: - 选项卡接线

    func test_settingsWindow_sidebarListsReminderLast() throws {
        let window = makeSettingsWindow()
        let table = try XCTUnwrap(findTableView(in: window.contentView!))
        XCTAssertEqual(table.numberOfRows, 6, "侧栏应有六个分类")
        let last = try XCTUnwrap(table.view(atColumn: 0, row: 5, makeIfNecessary: true) as? NSTableCellView)
        XCTAssertEqual(last.textField?.stringValue, "提醒", "「提醒」应排在末位")
    }

    func test_settingsWindow_selectingReminderShowsOnlyReminderPane() throws {
        let window = makeSettingsWindow()
        let table = try XCTUnwrap(findTableView(in: window.contentView!))
        table.selectRowIndexes(IndexSet(integer: 5), byExtendingSelection: false)
        window.contentView?.layoutSubtreeIfNeeded()
        let split = try XCTUnwrap(window.contentView?.subviews.compactMap { $0 as? NSSplitView }.first)
        let panes = Array(split.arrangedSubviews.dropFirst())
        XCTAssertTrue(panes[5] is ReminderSettingsPaneView, "index 5 应为提醒面板")
        for (index, pane) in panes.enumerated() {
            XCTAssertEqual(pane.isHidden, index != 5, "仅提醒面板可见（分类 \(index)）")
        }
    }

    // MARK: - 设备区展示模型（纯逻辑）

    private func settings(threshold: Int = 20, overrides: [String: Int] = [:]) -> ReminderSettingsState {
        var state = ReminderSettingsState()
        state.batteryThreshold = threshold
        state.perDeviceThresholds = overrides
        return state
    }

    /// 全部已配对设备都列出：已连接在前，未连接显示「未连接」，不再折叠成摘要。
    func test_displayRows_listsAllDevicesConnectedFirst() {
        let devices = [device("鼠标", percent: nil),
                       device("AirPods Max", percent: 15),
                       device("键盘", percent: nil),
                       device("旧鼠标", connected: false)]
        let model = ReminderSettingsPaneView.displayRows(from: devices, settings: settings())
        XCTAssertEqual(model.rows.map(\.name), ["AirPods Max", "键盘", "鼠标", "旧鼠标"],
                       "全部列出，已连接在前、按名称排序")
        XCTAssertNil(model.summary, "不再折叠摘要")
        XCTAssertEqual(model.rows[0].battery, "15%")
        XCTAssertTrue(model.rows[0].isLow, "≤ 阈值标记为低电量")
        XCTAssertFalse(model.rows[1].isLow, "电量未知不算低电量")
        XCTAssertEqual(model.rows[3].battery, "未连接")
        XCTAssertFalse(model.rows[3].connected)
        XCTAssertFalse(model.rows[3].isLow, "未连接不算低电量")
        XCTAssertTrue(model.rows.allSatisfy(\.usesDefaultThreshold), "未单独设置 → 都使用默认阈值")
    }

    func test_displayRows_lowFlagBoundary() {
        let atThreshold = ReminderSettingsPaneView.displayRows(from: [device("甲", percent: 20)], settings: settings())
        XCTAssertTrue(atThreshold.rows[0].isLow, "恰好等于阈值算低")
        let above = ReminderSettingsPaneView.displayRows(from: [device("甲", percent: 21)], settings: settings())
        XCTAssertFalse(above.rows[0].isLow)
    }

    /// 设备再多也不截断（面板改为滚动承载）。
    func test_displayRows_listsEveryDeviceWithoutCap() {
        var devices = (1...7).map { device("在线\($0)") }
        devices += (1...3).map { device("离线\($0)", connected: false) }
        let model = ReminderSettingsPaneView.displayRows(from: devices, settings: settings())
        XCTAssertEqual(model.rows.count, 10, "全部列出，不截断")
        XCTAssertNil(model.summary)
        XCTAssertTrue(model.rows.prefix(7).allSatisfy(\.connected), "已连接在前")
        XCTAssertTrue(model.rows.suffix(3).allSatisfy { !$0.connected && $0.battery == "未连接" })
    }

    func test_displayRows_emptyAndAllDisconnected() {
        let empty = ReminderSettingsPaneView.displayRows(from: [], settings: settings())
        XCTAssertTrue(empty.rows.isEmpty)
        XCTAssertNil(empty.summary)
        let offline = ReminderSettingsPaneView.displayRows(
            from: [device("旧鼠标", connected: false)], settings: settings())
        XCTAssertEqual(offline.rows.count, 1, "未连接设备同样列出")
        XCTAssertEqual(offline.rows[0].battery, "未连接")
        XCTAssertNil(offline.summary)
    }

    /// 单设备阈值：行内生效阈值/是否覆盖/低电量判定都按该设备自己的阈值。
    func test_displayRows_perDeviceThresholdAppliedToRow() {
        var devices = [device("键盘", percent: 25), device("鼠标", percent: 25)]
        // 设备 id 用名称（测试夹具），覆盖键按归一化 id 匹配
        devices[0] = BluetoothDeviceBattery(id: "KB-01", name: "键盘", connected: true, batteryPercent: 25)
        devices[1] = BluetoothDeviceBattery(id: "MS-01", name: "鼠标", connected: true, batteryPercent: 25)
        let model = ReminderSettingsPaneView.displayRows(
            from: devices, settings: settings(threshold: 20, overrides: ["ms:01": 30]))
        let mouse = model.rows.first { $0.name == "鼠标" }!
        let keyboard = model.rows.first { $0.name == "键盘" }!
        XCTAssertEqual(mouse.id, "MS-01", "行 id 归一化")
        XCTAssertEqual(mouse.threshold, 30)
        XCTAssertFalse(mouse.usesDefaultThreshold)
        XCTAssertTrue(mouse.isLow, "25% ≤ 鼠标阈值 30%")
        XCTAssertEqual(keyboard.threshold, 20)
        XCTAssertTrue(keyboard.usesDefaultThreshold)
        XCTAssertFalse(keyboard.isLow, "25% > 默认 20%")
    }

    /// 单设备阈值不在预设列表（旧配置 12%）时也要正确生效。
    func test_displayRows_nonPresetThresholdStillApplied() {
        let d = BluetoothDeviceBattery(id: "X-01", name: "旧设备", connected: true, batteryPercent: 10)
        let model = ReminderSettingsPaneView.displayRows(
            from: [d], settings: settings(threshold: 20, overrides: ["X-01": 12]))
        XCTAssertEqual(model.rows[0].threshold, 12)
        XCTAssertTrue(model.rows[0].isLow)
    }

// MARK: - 单设备阈值（UI）

    /// 每行都有阈值下拉，默认项在首位；改选后立即写入单设备阈值。
    func test_deviceRowThresholdPopupPersistsOverride() throws {
        let pane = ReminderSettingsPaneView(store: store)
        let devices = [BluetoothDeviceBattery(id: "KB-01", name: "键盘", connected: true, batteryPercent: 25)]
        pane.deviceSnapshotProvider = { completion in completion(devices) }
        let host = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 400),
                            styleMask: [.titled], backing: .buffered, defer: false)
        host.contentView = pane
        pane.isHidden = false
        spin()

        let popup = try XCTUnwrap(deviceThresholdPopup(in: pane, id: "KB-01"))
        XCTAssertEqual(popup.item(at: 0)?.title, "默认 20%", "首项为默认阈值")
        XCTAssertTrue(popup.item(at: 0)?.tag == 0)

        // 选 30%
        let index = try XCTUnwrap(popup.itemArray.firstIndex { $0.tag == 30 })
        popup.selectItem(at: index)
        popup.sendAction(popup.action, to: popup.target)
        XCTAssertEqual(store.load().perDeviceThresholds["KB-01"], 30, "选中即持久化")
        XCTAssertTrue(pane.visibleDeviceRows.first?.usesDefaultThreshold == false)

        // 选回「默认」：清除覆盖
        popup.selectItem(at: 0)
        popup.sendAction(popup.action, to: popup.target)
        XCTAssertNil(store.load().perDeviceThresholds["KB-01"], "选默认项即删除覆盖")
    }

    /// 单设备阈值影响低电量标红：同一 25% 电量，鼠标阈值 30 标红、键盘默认 20 不标红。
    func test_deviceRowLowFlagFollowsPerDeviceThreshold() throws {
        var state = ReminderSettingsState()
        state.batteryThreshold = 20
        state.perDeviceThresholds = ["MS-01": 30]
        store.save(state)
        let pane = ReminderSettingsPaneView(store: store)
        let devices = [BluetoothDeviceBattery(id: "MS-01", name: "鼠标", connected: true, batteryPercent: 25),
                       BluetoothDeviceBattery(id: "KB-01", name: "键盘", connected: true, batteryPercent: 25)]
        pane.deviceSnapshotProvider = { completion in completion(devices) }
        let host = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 400),
                            styleMask: [.titled], backing: .buffered, defer: false)
        host.contentView = pane
        pane.isHidden = false
        spin()
        let rows = pane.visibleDeviceRows
        XCTAssertEqual(rows.first { $0.name == "鼠标" }?.isLow, true)
        XCTAssertEqual(rows.first { $0.name == "键盘" }?.isLow, false)
    }

// MARK: - 渲染与布局

    func test_pane_rendersRowsFromProvider() throws {
        let pane = ReminderSettingsPaneView(store: store)
        pane.deviceSnapshotProvider = { completion in completion(self.manyDevices) }
        // 面板刷新有 window 守卫（窗口关闭后不轮询蓝牙）——测试用真实窗口承载
        let host = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 400),
                            styleMask: [.titled], backing: .buffered, defer: false)
        host.contentView = pane
        pane.isHidden = false
        spin()
        // 全部 14 台都列出：3 台已连接在前，11 台未连接在后
        XCTAssertEqual(pane.visibleDeviceRows.count, 14)
        XCTAssertEqual(pane.visibleDeviceRows.prefix(3).map(\.name), ["AirPods Max", "BT5.0 Mouse", "HyeKu KB1"])
        XCTAssertEqual(pane.visibleDeviceRows.prefix(3).map(\.battery), ["15%", "电量未知", "电量未知"])
        XCTAssertTrue(pane.visibleDeviceRows.dropFirst(3).allSatisfy { !$0.connected && $0.battery == "未连接" })
        XCTAssertNil(pane.summaryText, "不再有折叠摘要")
    }

    /// 回归：设备多时（本机实测 14 台）内容必然超出面板高度——面板改为纵向滚动承载。
    /// 断言：全部设备都渲染、纵向可滚动、任何标签不得横向顶出面板。
    func test_layout_reminderPaneScrollsAndNeverOverflowsHorizontally() throws {
        let crowded = (1...8).map { index in
            device("已连接设备-with-a-rather-long-name-\(index)", connected: true, percent: 45)
        } + (1...6).map { index in
            device("未连接设备-with-a-rather-long-name-\(index)", connected: false, percent: nil)
        }
        for size in [NSSize(width: 780, height: 560), NSSize(width: 680, height: 460)] {
            let window = makeSettingsWindow()
            window.setContentSize(size)
            let split = try XCTUnwrap(window.contentView?.subviews.compactMap { $0 as? NSSplitView }.first)
            let pane = try XCTUnwrap(split.arrangedSubviews[6] as? ReminderSettingsPaneView)
            pane.deviceSnapshotProvider = { completion in completion(crowded) }
            let table = try XCTUnwrap(findTableView(in: window.contentView!))
            table.selectRowIndexes(IndexSet(integer: 5), byExtendingSelection: false)
            window.contentView?.layoutSubtreeIfNeeded()

            XCTAssertEqual(pane.visibleDeviceRows.count, crowded.count, "全部设备都渲染")

            let scroll = try XCTUnwrap(pane.subviews.compactMap { $0 as? NSScrollView }.first)
            XCTAssertTrue(scroll.hasVerticalScroller, "纵向可滚动")
            let document = try XCTUnwrap(scroll.documentView)
            let stack = try XCTUnwrap(document.subviews.compactMap { $0 as? NSStackView }.first)
            XCTAssertLessThanOrEqual(stack.frame.maxX, document.bounds.maxX + 0.5,
                                     "[\(size)] 内容不得超出文档宽度")

            // 逐标签检查：超长设备名/长文案不得横向顶出面板
            var labels: [NSTextField] = []
            func collect(_ view: NSView) {
                for sub in view.subviews {
                    if let label = sub as? NSTextField { labels.append(label) }
                    collect(sub)
                }
            }
            collect(pane)
            XCTAssertFalse(labels.isEmpty)
            for label in labels {
                let frame = label.convert(label.bounds, to: pane)
                XCTAssertLessThanOrEqual(frame.maxX, pane.bounds.maxX + 0.5,
                                         "[\(size)] 标签「\(label.stringValue.prefix(20))」超出面板右边界")
            }
        }
    }

    /// 回归：14 台设备时页面读取开关必须位于可视区内（曾放在设备列表底部、被滚动埋没）。
    func test_layout_pageReadingSwitchStaysVisibleWithManyDevices() throws {
        let crowded = (1...8).map { device("在线设备-\($0)", connected: true, percent: 45) }
            + (1...6).map { device("离线设备-\($0)", connected: false) }
        for size in [NSSize(width: 780, height: 560), NSSize(width: 680, height: 460)] {
            let window = makeSettingsWindow()
            window.setContentSize(size)
            let split = try XCTUnwrap(window.contentView?.subviews.compactMap { $0 as? NSSplitView }.first)
            let pane = try XCTUnwrap(split.arrangedSubviews[6] as? ReminderSettingsPaneView)
            pane.deviceSnapshotProvider = { completion in completion(crowded) }
            let table = try XCTUnwrap(findTableView(in: window.contentView!))
            table.selectRowIndexes(IndexSet(integer: 5), byExtendingSelection: false)
            window.contentView?.layoutSubtreeIfNeeded()
            XCTAssertEqual(pane.visibleDeviceRows.count, 14)

            // 文档已翻转：距顶部距离 = 元素在文档内的 y
            let document = try XCTUnwrap(pane.subviews.compactMap { $0 as? NSScrollView }.first?.documentView)
            let inDoc = pane.systemPageSwitch.convert(pane.systemPageSwitch.bounds, to: document)
            XCTAssertGreaterThanOrEqual(inDoc.minY, -0.5,
                                        "[\(size)] 页面读取开关不得位于文档顶部之上")
            XCTAssertLessThanOrEqual(inDoc.maxY, pane.bounds.height,
                                     "[\(size)] 页面读取开关应在首屏可见（不被设备列表埋没）")
            // 初始滚动位置在顶部（而非列表末尾）
            let scroll = try XCTUnwrap(pane.subviews.compactMap { $0 as? NSScrollView }.first)
            XCTAssertLessThanOrEqual(scroll.contentView.bounds.minY, 0.5,
                                     "[\(size)] 面板初始应停在顶部")
        }
    }

    /// 回归：表头与数据行四列必须逐列对齐（曾因下拉宽度与表头列宽不一致错位 12pt）。
    /// 说明：控件按对齐矩形排版，frame 与列起点可差 ~2pt（AppKit 边框内边距），故控件列容差 2.5。
    func test_layout_deviceColumnsAlignWithHeader() throws {
        let pane = ReminderSettingsPaneView(store: store)
        let devices = [BluetoothDeviceBattery(id: "KB-01", name: "键盘", connected: true, batteryPercent: 50)]
        pane.deviceSnapshotProvider = { completion in completion(devices) }
        let host = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 500),
                            styleMask: [.titled], backing: .buffered, defer: false)
        host.contentView = pane
        pane.isHidden = false
        spin()

        // 收集面板内所有文本标签及其面板坐标（用于按行定位表头）
        var fields: [(text: String, frame: NSRect)] = []
        func walk(_ view: NSView) {
            for sub in view.subviews {
                if let field = sub as? NSTextField {
                    fields.append((field.stringValue, field.convert(field.bounds, to: pane)))
                }
                walk(sub)
            }
        }
        walk(pane)

        func header(_ text: String, sameRowAs anchorY: CGFloat? = nil) -> NSRect? {
            fields.first { item in
                guard item.text == text else { return false }
                guard let anchorY else { return true }
                return abs(item.frame.midY - anchorY) < 1
            }?.frame
        }
        let headerName = try XCTUnwrap(header("设备"))
        let headerBattery = try XCTUnwrap(header("电量", sameRowAs: headerName.midY))
        let headerThreshold = try XCTUnwrap(header("阈值", sameRowAs: headerName.midY))
        let headerAlert = try XCTUnwrap(header("提醒", sameRowAs: headerName.midY))

        let nameCell = try XCTUnwrap(header("键盘"))
        let batteryCell = try XCTUnwrap(header("50%"))
        let popup = try XCTUnwrap(deviceThresholdPopup(in: pane, id: "KB-01"))
        let toggle = try XCTUnwrap(deviceSwitch(in: pane, id: "KB-01"))

        func x(_ view: NSView) -> CGFloat { view.convert(view.bounds, to: pane).minX }

        XCTAssertEqual(headerName.minX, nameCell.minX, accuracy: 0.5, "设备列未对齐")
        XCTAssertEqual(headerBattery.minX, batteryCell.minX, accuracy: 0.5, "电量列未对齐")
        XCTAssertEqual(headerThreshold.minX, x(popup), accuracy: 2.5, "阈值列未对齐")
        XCTAssertEqual(headerAlert.minX, x(toggle), accuracy: 2.5, "提醒列未对齐")
    }

    // MARK: - 检查/提醒间隔

    /// 检查间隔下拉：选择即持久化。
    func test_pollIntervalPopupPersists() throws {
        let pane = ReminderSettingsPaneView(store: store)
        let popups = allPopUps(in: pane)
        XCTAssertEqual(popups.count, 2, "无设备时只有检查间隔与提醒间隔两个下拉")
        let poll = popups[0]
        let item = try XCTUnwrap(poll.itemArray.first { $0.tag == 300 })
        poll.select(item)
        poll.sendAction(poll.action, to: poll.target)
        XCTAssertEqual(store.load().pollIntervalSeconds, 300)
    }

    /// 提醒间隔下拉：选择「每 15 分钟」写入 900 秒；默认「只提醒一次」= 0。
    func test_repeatIntervalPopupPersists() throws {
        let pane = ReminderSettingsPaneView(store: store)
        let popups = allPopUps(in: pane)
        XCTAssertEqual(popups[1].selectedItem?.tag, 0, "默认只提醒一次")
        let item = try XCTUnwrap(popups[1].itemArray.first { $0.tag == 900 })
        popups[1].select(item)
        popups[1].sendAction(popups[1].action, to: popups[1].target)
        XCTAssertEqual(store.load().alertRepeatIntervalSeconds, 900)
    }

    /// 打开面板时从持久化设置回填两个下拉。
    func test_intervalPopupsReflectStoredValues() {
        var state = ReminderSettingsState()
        state.pollIntervalSeconds = 120
        state.alertRepeatIntervalSeconds = 1800
        store.save(state)
        let pane = ReminderSettingsPaneView(store: store)
        let popups = allPopUps(in: pane)
        XCTAssertEqual(popups[0].selectedItem?.tag, 120)
        XCTAssertEqual(popups[1].selectedItem?.tag, 1800)
    }

    /// 按视图顺序收集下拉（无设备时顺序为：检查间隔、提醒间隔）。
    private func allPopUps(in view: NSView) -> [NSPopUpButton] {
        var result: [NSPopUpButton] = []
        func walk(_ v: NSView) {
            for sub in v.subviews {
                if let popup = sub as? NSPopUpButton { result.append(popup) }
                walk(sub)
            }
        }
        walk(view)
        return result
    }

    // MARK: - 通知权限提示

    /// 已开启提醒但通知权限被拒：面板给出可见提示（否则提醒静默失败、用户无从得知）。
    func test_authorizationHint_visibleOnlyWhenEnabledAndDenied() {
        let auth = AuthorizationStub()

        let disabled = ReminderSettingsPaneView(store: store, notificationAuthorization: auth)
        auth.status = .denied
        disabled.showAuthorizationStatusIfNeeded()
        spin()
        XCTAssertFalse(disabled.isAuthorizationHintVisible, "提醒关闭时不应提示权限")

        var state = ReminderSettingsState()
        state.setAlertEnabled(true, for: "AA-BB")
        store.save(state)
        let denied = ReminderSettingsPaneView(store: store, notificationAuthorization: auth)
        denied.showAuthorizationStatusIfNeeded()
        spin()
        XCTAssertTrue(denied.isAuthorizationHintVisible, "已开启但通知被拒应提示")

        auth.status = .allowed
        let allowed = ReminderSettingsPaneView(store: store, notificationAuthorization: auth)
        allowed.showAuthorizationStatusIfNeeded()
        spin()
        XCTAssertFalse(allowed.isAuthorizationHintVisible, "权限正常时无提示")
    }

    /// 未注入权限交互（单测/未接线）：不崩溃、不提示。
    func test_authorizationHint_noAuthorizerIsNoOp() {
        let pane = ReminderSettingsPaneView(store: store)
        pane.showAuthorizationStatusIfNeeded()
        spin()
        XCTAssertFalse(pane.isAuthorizationHintVisible)
    }

    // MARK: - 持久化

    /// 单设备开关：默认关；开启即持久化到该设备并请求通知权限；再点关闭。
    func test_deviceAlertSwitch_persistsNotifiesAndRequestsAuthorization() throws {
        let auth = AuthorizationStub()
        let pane = ReminderSettingsPaneView(store: store, notificationAuthorization: auth)
        let devices = [BluetoothDeviceBattery(id: "KB-01", name: "键盘", connected: true, batteryPercent: 50)]
        pane.deviceSnapshotProvider = { completion in completion(devices) }
        let host = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 400),
                            styleMask: [.titled], backing: .buffered, defer: false)
        host.contentView = pane
        pane.isHidden = false
        spin()

        let toggle = try XCTUnwrap(deviceSwitch(in: pane, id: "KB-01"))
        XCTAssertEqual(toggle.state, .off, "每台设备默认关闭")

        let enabled = expectation(forNotification: .reminderSettingsDidChange, object: nil)
        toggle.performClick(nil)
        wait(for: [enabled], timeout: 1)
        XCTAssertTrue(store.load().isAlertEnabled(for: "KB-01"), "开启后写入该设备")
        spin()
        XCTAssertEqual(auth.requestCount, 1, "首次开启时请求通知权限")

        let disabled = expectation(forNotification: .reminderSettingsDidChange, object: nil)
        toggle.performClick(nil)
        wait(for: [disabled], timeout: 1)
        XCTAssertFalse(store.load().isAlertEnabled(for: "KB-01"), "再次点击关闭")
        spin()
        XCTAssertEqual(auth.requestCount, 1, "关闭时不再请求权限")
    }

    /// 未连接设备的提醒开关禁用（无法监控），并给出说明。
    func test_unconnectedDeviceSwitchIsDisabled() throws {
        let pane = ReminderSettingsPaneView(store: store)
        let devices = [BluetoothDeviceBattery(id: "OLD-01", name: "旧鼠标", connected: false, batteryPercent: nil)]
        pane.deviceSnapshotProvider = { completion in completion(devices) }
        let host = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 400),
                            styleMask: [.titled], backing: .buffered, defer: false)
        host.contentView = pane
        pane.isHidden = false
        spin()
        let toggle = try XCTUnwrap(deviceSwitch(in: pane, id: "OLD-01"))
        XCTAssertFalse(toggle.isEnabled, "未连接设备不能开启提醒")
        XCTAssertEqual(toggle.state, .off)
    }

    /// 按 id 找设备行上的阈值下拉（行内控件以归一化设备 id 作为 identifier）。
    private func deviceThresholdPopup(in view: NSView, id: String) -> NSPopUpButton? {
        for sub in view.subviews {
            if let popup = sub as? NSPopUpButton, popup.identifier?.rawValue == id { return popup }
            if let found = deviceThresholdPopup(in: sub, id: id) { return found }
        }
        return nil
    }

    /// 按 id 找设备行上的开关（行开关以归一化设备 id 作为 identifier）。
    private func deviceSwitch(in view: NSView, id: String) -> NSSwitch? {
        for sub in view.subviews {
            if let toggle = sub as? NSSwitch, toggle.identifier?.rawValue == id { return toggle }
            if let found = deviceSwitch(in: sub, id: id) { return found }
        }
        return nil
    }

    func test_thresholdSlider_persistsAfterDebounce() throws {
        let pane = ReminderSettingsPaneView(store: store)
        let slider = try XCTUnwrap(find(NSSlider.self, in: pane))
        slider.integerValue = 35
        slider.sendAction(slider.action, to: slider.target)
        XCTAssertEqual(store.load().batteryThreshold, 20, "拖动过程中不立即写盘")
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertEqual(store.load().batteryThreshold, 35)
    }

    /// 越界的持久化阈值在界面上被夹回滑杆范围。
    func test_outOfRangeThresholdIsClampedInUI() throws {
        var state = ReminderSettingsState()
        state.batteryThreshold = 95
        store.save(state)
        let pane = ReminderSettingsPaneView(store: store)
        let slider = try XCTUnwrap(find(NSSlider.self, in: pane))
        XCTAssertEqual(slider.integerValue, 50, "越界阈值在滑杆上夹到上限")
    }
}

// MARK: - 页面读取开关（实验性）

extension ReminderSettingsPaneTests {

    /// 页面读取开关：点击即持久化，再次点击关闭。
    func test_systemPageSwitchPersists() {
        let pane = ReminderSettingsPaneView(store: store)
        XCTAssertEqual(pane.systemPageSwitch.state, .off, "默认关闭")

        let enabled = expectation(forNotification: .reminderSettingsDidChange, object: nil)
        pane.systemPageSwitch.performClick(nil)
        wait(for: [enabled], timeout: 1)
        XCTAssertTrue(store.load().systemPageBatteryReadingEnabled)

        let disabled = expectation(forNotification: .reminderSettingsDidChange, object: nil)
        pane.systemPageSwitch.performClick(nil)
        wait(for: [disabled], timeout: 1)
        XCTAssertFalse(store.load().systemPageBatteryReadingEnabled)
    }

    /// 开关状态从持久化设置回填。
    func test_systemPageSwitchReflectsStoredState() {
        var state = ReminderSettingsState()
        state.systemPageBatteryReadingEnabled = true
        store.save(state)
        let pane = ReminderSettingsPaneView(store: store)
        XCTAssertEqual(pane.systemPageSwitch.state, .on)
    }
}
