import XCTest
@testable import mac_tool_proTests

/// 蓝牙电量监控运行时（BluetoothBatteryMonitor）测试：
/// 轮询启停、提醒触发/静默/回升撤回、阈值变更重建、日志隐私。
/// 副作用全部用 spy/stub 注入：读取结果可控、定时器可手动触发。
final class BluetoothBatteryMonitorTests: XCTestCase {

    // MARK: - 测试替身

    private final class ReaderStub: BluetoothBatteryReading, BluetoothPageBatteryProviding {
        var snapshots: [[BluetoothDeviceBattery]] = []
        var callCount = 0
        var onSnapshot: (() -> Void)?
        /// 页面读取兜底（与生产读取器同语义：只补未知电量）
        var pageBatteryProvider: (() -> [String: Int])?
        func snapshot() -> [BluetoothDeviceBattery] {
            callCount += 1
            onSnapshot?()
            // 每次弹出下一组预设；用尽后重复最后一组
            var result = snapshots.count > 1 ? snapshots.removeFirst() : (snapshots.first ?? [])
            if let provider = pageBatteryProvider {
                result = BluetoothPageBatteryParsing.apply(pageBatteries: provider(), to: result)
            }
            return result
        }
    }

    private final class PageReaderStub: BluetoothPageBatteryReading {
        var values: [String: Int] = [:]
        var readCount = 0
        var stopCount = 0
        func readBatteries() -> [String: Int] { readCount += 1; return values }
        func stop() { stopCount += 1 }
    }

    private final class NotifierSpy: BatteryAlertNotifying {
        var posted: [(identifier: String, title: String, body: String)] = []
        var withdrawn: [[String]] = []
        func postAlert(identifier: String, title: String, body: String) {
            posted.append((identifier, title, body))
        }
        func withdrawAlerts(identifiers: [String]) {
            withdrawn.append(identifiers)
        }
    }

    private final class SchedulerStub {
        var intervals: [Double] = []
        var fires: [() -> Void] = []
        var cancelCount = 0
        func schedule(queue: DispatchQueue, interval: Double, fire: @escaping () -> Void) -> PollSchedulerHandle {
            intervals.append(interval)
            fires.append(fire)
            return Handle { [weak self] in self?.cancelCount += 1 }
        }
    }

    private final class Handle: PollSchedulerHandle {
        private let onCancel: () -> Void
        private var cancelled = false
        init(_ onCancel: @escaping () -> Void) { self.onCancel = onCancel }
        func cancel() {
            guard !cancelled else { return }
            cancelled = true
            onCancel()
        }
    }

    private var reader: ReaderStub!
    private var notifier: NotifierSpy!
    private var scheduler: SchedulerStub!
    private var logs: [String]!
    private var queue: DispatchQueue!
    private var monitor: BluetoothBatteryMonitor!
    private var pageReader: PageReaderStub!
    private var pageReaderFactoryCalls = 0

    override func setUp() {
        super.setUp()
        reader = ReaderStub()
        notifier = NotifierSpy()
        scheduler = SchedulerStub()
        logs = []
        queue = DispatchQueue(label: "BluetoothBatteryMonitorTests")
        pageReader = PageReaderStub()
        pageReaderFactoryCalls = 0
        monitor = BluetoothBatteryMonitor(
            reader: reader, notifier: notifier, queue: queue,
            scheduler: { [scheduler = scheduler!] queue, interval, fire in
                scheduler.schedule(queue: queue, interval: interval, fire: fire)
            },
            log: { [weak self] in self?.logs.append($0) },
            pageReaderFactory: { [weak self] in
                self?.pageReaderFactoryCalls += 1
                return self?.pageReader
            })
    }

    private var airpods: BluetoothDeviceBattery {
        BluetoothDeviceBattery(id: "08-FF-44-46-69-94", name: "AirPods Max", connected: true,
                              batteryPercent: 15, parts: [BluetoothBatteryPartKey.single: 15])
    }

    private func apply(_ state: ReminderSettingsState) {
        monitor.applySettings(state)
        monitor.drain()
    }

    private func poll(times: Int = 1) {
        for _ in 0..<times {
            scheduler.fires.last?()
            monitor.drain()
        }
    }

    // MARK: - 启停（性能契约：关闭时零工作）

    /// 提醒关闭：不建定时器、不读蓝牙。
    func test_disabled_neverPolls() {
        var state = ReminderSettingsState()
        state.alertEnabledDeviceIDs = []
        apply(state)
        XCTAssertTrue(scheduler.intervals.isEmpty, "关闭时不得创建轮询")
        XCTAssertEqual(reader.callCount, 0, "关闭时不得读取蓝牙")
    }

    /// 开启：按设置间隔建一次定时器；重复应用相同设置不重建。
    func test_enabled_createsSingleTimerAndIsIdempotent() {
        var state = ReminderSettingsState()
        state.alertEnabledDeviceIDs = ["DEV-1"]
        state.pollIntervalSeconds = 60
        apply(state)
        apply(state)
        XCTAssertEqual(scheduler.intervals, [60], "相同设置重复应用不得重建定时器")
    }

    /// 开启 → 关闭：取消定时器；此后触发旧回调也不再读蓝牙。
    func test_disableCancelsTimerAndStopsReading() {
        var on = ReminderSettingsState()
        on.alertEnabledDeviceIDs = ["DEV-1"]
        apply(on)
        let callsAfterEnable = reader.callCount
        var off = on
        off.alertEnabledDeviceIDs = []
        apply(off)
        XCTAssertEqual(scheduler.cancelCount, 1, "关闭时取消定时器")
        scheduler.fires.last?()
        monitor.drain()
        XCTAssertEqual(reader.callCount, callsAfterEnable, "关闭后不得再读蓝牙")
    }

    /// 间隔变更：以新间隔重建定时器。
    func test_intervalChangeRestartsTimer() {
        var state = ReminderSettingsState()
        state.alertEnabledDeviceIDs = ["DEV-1"]
        apply(state)
        state.pollIntervalSeconds = 120
        apply(state)
        XCTAssertEqual(scheduler.intervals, [60, 120])
        XCTAssertEqual(scheduler.cancelCount, 1)
    }

    /// 非法间隔（0 / 负 / NaN）回落默认值——绝不排 0 间隔定时器空转。
    func test_invalidIntervalFallsBackToDefault() {
        for bad in [0.0, -5, Double.nan, Double.infinity] {
            XCTAssertEqual(BluetoothBatteryMonitor.effectiveInterval(bad), 60, "间隔 \(bad) 应回落默认 60s")
        }
        XCTAssertEqual(BluetoothBatteryMonitor.effectiveInterval(30), 30)
        XCTAssertEqual(BluetoothBatteryMonitor.effectiveInterval(0.001), 60, "低于下限的间隔同样回落")
    }

    // MARK: - 提醒触发

    /// 连续两次低于阈值才投递一次通知；标识按设备固定；正文含设备名/电量/阈值。
    func test_twoConsecutiveLowReadsPostOneAlert() {
        var state = ReminderSettingsState()
        state.alertEnabledDeviceIDs = ["08-FF-44-46-69-94"]
        state.batteryThreshold = 20
        apply(state)
        reader.snapshots = [[airpods]]
        poll()                       // 开启后尚未读：这是第 1 次
        poll()                       // 第 2 次 → 触发
        XCTAssertEqual(notifier.posted.count, 1)
        let alert = notifier.posted[0]
        XCTAssertEqual(alert.identifier, "battery-alert-08-FF-44-46-69-94")
        XCTAssertEqual(alert.title, BatteryAlertNotification.title)
        XCTAssertTrue(alert.body.contains("AirPods Max"))
        XCTAssertTrue(alert.body.contains("15%"))
    }

    /// 已提醒后持续低位不重复投递。
    func test_staysSilentWhileStillLow() {
        var state = ReminderSettingsState()
        state.alertEnabledDeviceIDs = ["08-FF-44-46-69-94"]
        apply(state)
        reader.snapshots = [[airpods]]
        poll(times: 2)
        XCTAssertEqual(notifier.posted.count, 1)
        poll(times: 6)
        XCTAssertEqual(notifier.posted.count, 1, "已提醒后不得重复打扰")
    }

    /// 回升越过「阈值 + 滞回」：撤下旧通知；再次连续跌破可重新提醒。
    func test_recoveryWithdrawsNotificationAndRearms() {
        var state = ReminderSettingsState()
        state.alertEnabledDeviceIDs = ["08-FF-44-46-69-94"]
        apply(state)
        reader.snapshots = [[airpods]]
        poll(times: 2)
        XCTAssertTrue(notifier.withdrawn.isEmpty, "低位期间不撤通知")

        let charged = BluetoothDeviceBattery(id: airpods.id, name: airpods.name, connected: true,
                                             batteryPercent: 80)
        reader.snapshots = [[charged]]
        poll()
        XCTAssertEqual(notifier.withdrawn.flatMap { $0 }, ["battery-alert-08-FF-44-46-69-94"],
                       "回升后撤下旧通知")

        reader.snapshots = [[airpods]]
        poll()
        XCTAssertEqual(notifier.posted.count, 1, "重新跌破需再连续两次")
        poll()
        XCTAssertEqual(notifier.posted.count, 2, "重新武装后再次提醒")
    }

    /// 关闭提醒：撤下仍在通知中心的本功能通知。
    func test_disableWithdrawsDeliveredAlerts() {
        var state = ReminderSettingsState()
        state.alertEnabledDeviceIDs = ["08-FF-44-46-69-94"]
        apply(state)
        reader.snapshots = [[airpods]]
        poll(times: 2)
        state.alertEnabledDeviceIDs = []
        apply(state)
        XCTAssertTrue(notifier.withdrawn.flatMap { $0 }.contains("battery-alert-08-FF-44-46-69-94"))
    }

    /// 阈值变更：引擎重建（提醒状态从零计）并撤下旧阈值下的通知。
    func test_thresholdChangeRebuildsEngine() {
        var state = ReminderSettingsState()
        state.alertEnabledDeviceIDs = ["08-FF-44-46-69-94"]
        state.batteryThreshold = 20
        apply(state)
        reader.snapshots = [[airpods]]
        poll(times: 2)
        XCTAssertEqual(notifier.posted.count, 1)
        XCTAssertTrue(notifier.withdrawn.isEmpty, "仅改阈值之外的通知不动")

        state.batteryThreshold = 10
        apply(state)
        XCTAssertEqual(notifier.withdrawn.flatMap { $0 }, ["battery-alert-08-FF-44-46-69-94"],
                       "阈值变更撤下旧通知")
        XCTAssertEqual(scheduler.intervals, [60], "只改阈值不重建定时器")
        poll(times: 2)
        XCTAssertEqual(notifier.posted.count, 1, "新阈值 10 下 15% 不再触发")
    }

    /// 电量未知的设备永不投递通知。
    func test_unknownPercentDeviceNeverNotifies() {
        var state = ReminderSettingsState()
        state.alertEnabledDeviceIDs = ["AA"]
        apply(state)
        let unknown = BluetoothDeviceBattery(id: "AA", name: "键盘", connected: true, batteryPercent: nil)
        reader.snapshots = [[unknown]]
        poll(times: 5)
        XCTAssertTrue(notifier.posted.isEmpty)
    }

    // MARK: - 真实定时器（生产行为）

    /// 生产调度器：开启后立即触发首次读取（不等一个完整间隔）。
    func test_realSchedulerFiresImmediatelyAfterEnable() {
        let firstRead = expectation(description: "首次读取")
        firstRead.assertForOverFulfill = false
        let realReader = ReaderStub()
        realReader.onSnapshot = { firstRead.fulfill() }
        let realMonitor = BluetoothBatteryMonitor(
            reader: realReader, notifier: notifier,
            queue: DispatchQueue(label: "BluetoothBatteryMonitorTests.real"),
            scheduler: DispatchPollScheduler.schedule,
            log: { _ in })
        var state = ReminderSettingsState()
        state.alertEnabledDeviceIDs = ["DEV-1"]
        realMonitor.applySettings(state)
        wait(for: [firstRead], timeout: 2)
        var off = state
        off.alertEnabledDeviceIDs = []
        realMonitor.applySettings(off)
        realMonitor.drain()
    }

    /// 真实定时器句柄：重复 cancel 不崩（关闭/重启路径可能重复触发）。
    func test_realSchedulerHandleCancelIsIdempotent() {
        let queue = DispatchQueue(label: "BluetoothBatteryMonitorTests.cancel")
        let handle = DispatchPollScheduler.schedule(queue: queue, interval: 60, fire: {})
        queue.sync {
            handle.cancel()
            handle.cancel()
        }
    }

    /// 单设备阈值：通知正文按该设备自己的阈值显示，且只有它触发。
    func test_perDeviceThresholdDrivesNotificationBody() {
        var state = ReminderSettingsState()
        state.alertEnabledDeviceIDs = ["AA-BB", "CC-DD"]
        state.batteryThreshold = 20
        state.perDeviceThresholds = ["AA-BB": 30]
        apply(state)
        let mouse = BluetoothDeviceBattery(id: "AA-BB", name: "鼠标", connected: true, batteryPercent: 25)
        let keyboard = BluetoothDeviceBattery(id: "CC-DD", name: "键盘", connected: true, batteryPercent: 25)
        reader.snapshots = [[mouse, keyboard]]
        poll(times: 2)
        XCTAssertEqual(notifier.posted.count, 1, "只有 25% ≤ 自身阈值 30% 的鼠标提醒")
        XCTAssertTrue(notifier.posted[0].body.contains("30%"), "正文用该设备阈值 30%")
        XCTAssertTrue(notifier.posted[0].identifier.contains("AA-BB"))
    }

    /// 只改单设备阈值：撤下该设备旧通知并重建引擎（其余定时器不动）。
    func test_perDeviceThresholdChangeWithdrawsAndRebuilds() {
        var state = ReminderSettingsState()
        state.alertEnabledDeviceIDs = ["AA-BB"]
        state.batteryThreshold = 20
        apply(state)
        let mouse = BluetoothDeviceBattery(id: "AA-BB", name: "鼠标", connected: true, batteryPercent: 15)
        reader.snapshots = [[mouse]]
        poll(times: 2)
        XCTAssertEqual(notifier.posted.count, 1)
        XCTAssertTrue(notifier.withdrawn.isEmpty)

        state.perDeviceThresholds = ["AA-BB": 40]
        apply(state)
        XCTAssertEqual(notifier.withdrawn.flatMap { $0 }, ["battery-alert-AA-BB"],
                       "单设备阈值变化撤下旧通知")
        XCTAssertEqual(scheduler.intervals, [60], "只改阈值不重建定时器")
    }

    // MARK: - 系统设置蓝牙页读取（实验性）

    /// 默认关闭：不创建页面读取器（零开销）。
    func test_pageReadingDisabledByDefault_neverCreatesReader() {
        var state = ReminderSettingsState()
        state.alertEnabledDeviceIDs = ["DEV-1"]
        apply(state)
        XCTAssertEqual(pageReaderFactoryCalls, 0)
        XCTAssertNil(reader.pageBatteryProvider)
    }

    /// 开启：创建一次并挂上兜底来源；页面值能让「电量未知」的设备触发提醒。
    func test_pageReadingEnabledSuppliesBatteryForUnknownDevice() {
        var state = ReminderSettingsState()
        state.alertEnabledDeviceIDs = ["KB-01"]
        state.batteryThreshold = 20
        state.systemPageBatteryReadingEnabled = true
        pageReader.values = ["HyeKu KB1": 15]
        apply(state)
        XCTAssertEqual(pageReaderFactoryCalls, 1)
        XCTAssertNotNil(reader.pageBatteryProvider, "provider 已挂上")

        let unknown = BluetoothDeviceBattery(id: "KB-01", name: "HyeKu KB1",
                                             connected: true, batteryPercent: nil)
        reader.snapshots = [[unknown]]
        poll(times: 2)
        XCTAssertGreaterThanOrEqual(pageReader.readCount, 1, "读取了系统页面")
        XCTAssertEqual(notifier.posted.count, 1, "页面电量 15% 触发低电量提醒")
        XCTAssertTrue(notifier.posted[0].body.contains("15%"))
    }

    /// 重复应用相同设置不重复创建；关闭时摘除来源并还原窗口（stop 一次）。
    func test_pageReadingToggleCreatesOnceAndRestoresOnDisable() {
        var state = ReminderSettingsState()
        state.alertEnabledDeviceIDs = ["DEV-1"]
        state.systemPageBatteryReadingEnabled = true
        apply(state)
        apply(state)
        XCTAssertEqual(pageReaderFactoryCalls, 1, "相同设置不重复创建")

        state.systemPageBatteryReadingEnabled = false
        apply(state)
        XCTAssertEqual(pageReader.stopCount, 1, "关闭时还原窗口位置")
        XCTAssertNil(reader.pageBatteryProvider)
    }

    /// 页面读取独立于提醒开关：关闭全部设备提醒后仍为列表提供数据（不结束会话）。
    func test_disablingAlertsKeepsPageReadingForDeviceList() {
        var state = ReminderSettingsState()
        state.alertEnabledDeviceIDs = ["DEV-1"]
        state.systemPageBatteryReadingEnabled = true
        apply(state)
        var off = state
        off.alertEnabledDeviceIDs = []
        apply(off)
        XCTAssertEqual(pageReader.stopCount, 0, "页面读取仍在为设备列表供数")
        XCTAssertNotNil(reader.pageBatteryProvider)
        XCTAssertEqual(scheduler.cancelCount, 1, "没有设备开启提醒 → 停止轮询定时器")
    }

    /// 没有任何设备开启提醒时，页面读取也能单独开启（供设备列表显示电量）。
    func test_pageReadingWorksWithoutAnyDeviceAlertsEnabled() {
        var state = ReminderSettingsState()
        state.systemPageBatteryReadingEnabled = true
        apply(state)
        XCTAssertEqual(pageReaderFactoryCalls, 1)
        XCTAssertNotNil(reader.pageBatteryProvider, "页面读取独立挂载")
        XCTAssertTrue(scheduler.intervals.isEmpty, "无设备提醒 → 不轮询")
    }

    /// 关闭页面读取设置：结束会话并还原窗口。
    func test_disablingPageReadingRestoresWindow() {
        var state = ReminderSettingsState()
        state.alertEnabledDeviceIDs = ["DEV-1"]
        state.systemPageBatteryReadingEnabled = true
        apply(state)
        state.systemPageBatteryReadingEnabled = false
        apply(state)
        XCTAssertEqual(pageReader.stopCount, 1)
        XCTAssertNil(reader.pageBatteryProvider)
    }

    /// App 退出（stop）：结束页面读取会话。
    func test_monitorStopRestoresPageWindow() {
        var state = ReminderSettingsState()
        state.alertEnabledDeviceIDs = ["DEV-1"]
        state.systemPageBatteryReadingEnabled = true
        apply(state)
        monitor.stop()
        monitor.drain()
        XCTAssertEqual(pageReader.stopCount, 1)
    }

    // MARK: - 设置面板数据源 / 隐私

    /// 设置面板取快照：返回读取结果（回调主线程），且不依赖提醒开关。
    func test_fetchSnapshotReturnsReaderResultOnMainQueue() {
        let expected = [airpods]
        reader.snapshots = [expected]
        let done = expectation(description: "completion")
        monitor.fetchSnapshot { devices in
            XCTAssertTrue(Thread.isMainThread, "completion 必须回主线程")
            XCTAssertEqual(devices, expected)
            done.fulfill()
        }
        monitor.drain()
        wait(for: [done], timeout: 2)
    }

    /// 日志隐私：任何日志行都不得包含设备名或设备地址（用户数据不入日志）。
    func test_logsNeverContainDeviceNameOrAddress() {
        var state = ReminderSettingsState()
        state.alertEnabledDeviceIDs = ["08-FF-44-46-69-94"]
        apply(state)
        reader.snapshots = [[airpods]]
        poll(times: 2)                       // 触发提醒
        let charged = BluetoothDeviceBattery(id: airpods.id, name: airpods.name, connected: true,
                                             batteryPercent: 80)
        reader.snapshots = [[charged]]
        poll()                               // 回升撤回
        state.alertEnabledDeviceIDs = []
        apply(state)                         // 关闭
        state.alertEnabledDeviceIDs = ["08-FF-44-46-69-94"]
        apply(state)                         // 再开启
        XCTAssertFalse(logs.isEmpty, "运行时应产生日志（用于验证隐私）")
        for line in logs {
            XCTAssertFalse(line.contains("AirPods"), "日志泄漏设备名：\(line)")
            XCTAssertFalse(line.contains("08-FF"), "日志泄漏设备地址：\(line)")
        }
    }
}
