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

    func test_displayRows_connectedFirstSortedByNameWithLowFlag() {
        let devices = [device("鼠标", percent: nil),
                       device("AirPods Max", percent: 15),
                       device("键盘", percent: nil),
                       device("旧鼠标", connected: false)]
        let connectedFirst = ReminderSettingsPaneView.displayRows(from: devices, threshold: 20)
        XCTAssertEqual(connectedFirst.rows.map(\.name), ["AirPods Max", "键盘", "鼠标"], "仅已连接设备，按名称排序")
        XCTAssertEqual(connectedFirst.summary, "另有 1 台已配对设备未列出", "未连接设备折叠进摘要")
        XCTAssertEqual(connectedFirst.rows[0].battery, "15%")
        XCTAssertTrue(connectedFirst.rows[0].isLow, "≤ 阈值标记为低电量")
        XCTAssertFalse(connectedFirst.rows[1].isLow, "电量未知不算低电量")

        // 全部设备都已连接且放得下：无摘要
        let allConnected = ReminderSettingsPaneView.displayRows(
            from: [device("甲", percent: 50), device("乙", percent: 60)], threshold: 20)
        XCTAssertNil(allConnected.summary)
    }

    func test_displayRows_lowFlagBoundary() {
        let atThreshold = ReminderSettingsPaneView.displayRows(from: [device("甲", percent: 20)], threshold: 20)
        XCTAssertTrue(atThreshold.rows[0].isLow, "恰好等于阈值算低")
        let above = ReminderSettingsPaneView.displayRows(from: [device("甲", percent: 21)], threshold: 20)
        XCTAssertFalse(above.rows[0].isLow)
    }

    /// 面板无滚动条：已连接设备超过上限时截断，其余折叠成一行摘要。
    func test_displayRows_capsRowsAndSummarizesRest() {
        var devices = (1...7).map { device("在线\($0)") }
        devices += (1...3).map { device("离线\($0)", connected: false) }
        let model = ReminderSettingsPaneView.displayRows(from: devices, threshold: 20)
        XCTAssertEqual(model.rows.count, ReminderSettingsPaneView.maxVisibleDevices)
        XCTAssertEqual(model.summary, "另有 5 台已配对设备未列出", "7 台在线截掉 2 台 + 3 台离线")
    }

    func test_displayRows_emptyAndAllDisconnected() {
        let empty = ReminderSettingsPaneView.displayRows(from: [], threshold: 20)
        XCTAssertTrue(empty.rows.isEmpty)
        XCTAssertNil(empty.summary)
        let offline = ReminderSettingsPaneView.displayRows(from: [device("旧鼠标", connected: false)], threshold: 20)
        XCTAssertTrue(offline.rows.isEmpty, "未连接设备不单独占行")
        XCTAssertEqual(offline.summary, "另有 1 台已配对设备未列出")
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
        XCTAssertEqual(pane.visibleDeviceRows.map(\.name), ["AirPods Max", "BT5.0 Mouse", "HyeKu KB1"])
        XCTAssertEqual(pane.visibleDeviceRows.map(\.battery), ["15%", "电量未知", "电量未知"])
        XCTAssertEqual(pane.summaryText, "另有 11 台已配对设备未列出")
    }

    /// 回归：设备多时内容不得溢出面板（面板无滚动条，逐台列出会顶出窗口底部）。
    /// 用 8 台已连接设备的拥挤数据，确保行数上限被真正触发。
    func test_layout_reminderPaneContentFits_defaultAndMinimumWindowSize() throws {
        let crowded = (1...8).map { index in
            device("已连接设备-with-a-rather-long-name-\(index)", connected: true, percent: 45)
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

            let stack = try XCTUnwrap(pane.subviews.compactMap { $0 as? NSStackView }.first)
            XCTAssertLessThanOrEqual(stack.frame.maxY, pane.bounds.maxY + 0.5,
                                     "[\(size)] 内容不得超出面板上边界")
            XCTAssertGreaterThanOrEqual(stack.frame.minY, pane.bounds.minY - 0.5,
                                        "[\(size)] 设备多时内容不得溢出面板底部")
            XCTAssertLessThanOrEqual(stack.frame.maxX, pane.bounds.maxX + 0.5,
                                     "[\(size)] 内容不得超出面板右边界")
            // 逐标签检查：超长设备名/长文案不得顶出面板（横向或纵向）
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
                XCTAssertGreaterThanOrEqual(frame.minY, pane.bounds.minY - 0.5,
                                            "[\(size)] 标签「\(label.stringValue.prefix(20))」溢出面板底部")
            }
            XCTAssertEqual(pane.visibleDeviceRows.count, ReminderSettingsPaneView.maxVisibleDevices)
        }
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
        state.batteryAlertsEnabled = true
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

    func test_turningSwitchOn_persistsNotifiesAndRequestsAuthorization() throws {
        let auth = AuthorizationStub()
        let pane = ReminderSettingsPaneView(store: store, notificationAuthorization: auth)
        let toggle = try XCTUnwrap(find(NSSwitch.self, in: pane))

        let enabled = expectation(forNotification: .reminderSettingsDidChange, object: nil)
        toggle.performClick(nil)
        wait(for: [enabled], timeout: 1)
        XCTAssertTrue(store.load().batteryAlertsEnabled)
        spin()
        XCTAssertEqual(auth.requestCount, 1, "开启时请求通知权限")

        let disabled = expectation(forNotification: .reminderSettingsDidChange, object: nil)
        toggle.performClick(nil)
        wait(for: [disabled], timeout: 1)
        XCTAssertFalse(store.load().batteryAlertsEnabled)
        spin()
        XCTAssertEqual(auth.requestCount, 1, "关闭时不再请求权限")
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
