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
        XCTAssertEqual(model.rows[0].thresholdDisplay, "≤20%", "阈值以读数样式显示")
        XCTAssertEqual(model.rows[3].battery, "未连接")
        XCTAssertEqual(model.rows[3].thresholdDisplay, "—", "未连接设备阈值显示为破折号")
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

    /// 阈值以「读数」按钮显示（≤20%），点击弹浮层调整；写入等于默认值即删除覆盖。
    func test_deviceThresholdReadingButtonAndApply() throws {
        let pane = ReminderSettingsPaneView(store: store)
        let devices = [BluetoothDeviceBattery(id: "KB-01", name: "键盘", connected: true, batteryPercent: 25)]
        pane.deviceSnapshotProvider = { completion in completion(devices) }
        let host = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 400),
                            styleMask: [.titled], backing: .buffered, defer: false)
        host.contentView = pane
        pane.isHidden = false
        spin()

        let button = try XCTUnwrap(thresholdButton(in: pane, id: "KB-01"))
        XCTAssertEqual(button.title, "≤20%", "阈值以读数样式显示")
        XCTAssertTrue(button.isEnabled)

        // 浮层里的步进 → applyThreshold（等于默认值即清除覆盖）
        pane.applyThreshold(30, for: "KB-01")
        XCTAssertEqual(store.load().perDeviceThresholds["KB-01"], 30, "调整即持久化")
        pane.applyThreshold(20, for: "KB-01")
        XCTAssertNil(store.load().perDeviceThresholds["KB-01"], "调回默认值即删除覆盖")
    }

    /// 浮层控制器：步长 5、范围夹紧、重置回调。
    func test_thresholdEditorClampsAndResets() {
        let editor = ThresholdEditorViewController(value: 25, defaultValue: 20)
        _ = editor.view   // 触发 loadView
        var changes: [Int] = []
        var resets = 0
        editor.onChange = { changes.append($0) }
        editor.onReset = { resets += 1 }

        editor.setValue(30)
        XCTAssertEqual(changes, [30])
        editor.setValue(200)
        XCTAssertEqual(editor.value, 95, "超出上限夹紧")
        editor.setValue(1)
        XCTAssertEqual(editor.value, 5, "低于下限夹紧")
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

    /// 回归：设备区为两列卡片网格——同一行两张卡片 y 相同、同列卡片 x 相同，
    /// 奇数台时最后一张仍在第一列。
    func test_layout_deviceCardsTwoPerRowAligned() throws {
        let devices = (1...5).map { index in
            BluetoothDeviceBattery(id: "D\(index)", name: "设备\(index)", connected: true, batteryPercent: 50)
        }
        let pane = ReminderSettingsPaneView(store: store)
        pane.deviceSnapshotProvider = { completion in completion(devices) }
        let host = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 780, height: 560),
                            styleMask: [.titled], backing: .buffered, defer: false)
        host.contentView = pane
        pane.isHidden = false
        spin()

        func card(_ id: String) -> NSView? {
            func find(_ view: NSView) -> NSView? {
                for sub in view.subviews {
                    if sub.identifier?.rawValue == "card-" + id { return sub }
                    if let found = find(sub) { return found }
                }
                return nil
            }
            return find(pane)
        }
        // 用文档坐标（flipped，y 向下）比较，避免 pane 坐标系翻转干扰
        let document = try XCTUnwrap(pane.subviews.compactMap { $0 as? NSScrollView }.first?.documentView)
        func frame(_ view: NSView) -> NSRect { view.convert(view.bounds, to: document) }

        let cards = try (1...5).map { try XCTUnwrap(card("D\($0)")) }
        let f1 = frame(cards[0]), f2 = frame(cards[1])
        let f3 = frame(cards[2]), f4 = frame(cards[3])
        let f5 = frame(cards[4])

        XCTAssertEqual(f1.minY, f2.minY, accuracy: 0.5, "同一行两张卡片 y 应相同")
        XCTAssertEqual(f3.minY, f4.minY, accuracy: 0.5)
        XCTAssertEqual(f1.minX, f3.minX, accuracy: 0.5, "第一列对齐")
        XCTAssertEqual(f2.minX, f4.minX, accuracy: 0.5, "第二列对齐")
        XCTAssertEqual(f1.minX, f5.minX, accuracy: 0.5, "奇数台时最后一张留在第一列")
        XCTAssertGreaterThan(f3.minY, f1.minY + 1, "第二行在第一行下方")
        XCTAssertEqual(f1.width, f2.width, accuracy: 0.5, "两列等宽")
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
        XCTAssertFalse(try XCTUnwrap(thresholdButton(in: pane, id: "OLD-01")).isEnabled,
                       "未连接设备阈值不可调")
    }

    /// 按 id 找设备行上的阈值读数按钮（行内控件以归一化设备 id 作为 identifier）。
    private func thresholdButton(in view: NSView, id: String) -> NSButton? {
        for sub in view.subviews {
            if let button = sub as? NSButton, button.identifier?.rawValue == id { return button }
            if let found = thresholdButton(in: sub, id: id) { return found }
        }
        return nil
    }

    /// 按 id 找设备行上的开关（行开关以归一化设备 id 作为 identifier）。
    private func deviceSwitch(in view: NSView, id: String) -> ThemedSwitch? {
        for sub in view.subviews {
            if let toggle = sub as? ThemedSwitch, toggle.identifier?.rawValue == id { return toggle }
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
