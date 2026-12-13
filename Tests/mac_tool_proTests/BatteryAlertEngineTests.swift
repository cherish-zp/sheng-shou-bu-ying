import XCTest
@testable import mac_tool_proTests

/// 低电量提醒引擎（BatteryAlertEngine）行为测试。
/// 语义（默认 threshold=20, consecutive=2, hysteresis=5）：
/// 连续 2 次读数 ≤ 该设备阈值才提醒；提醒一次后静默；回升 ≥ 阈值+5 重置后可再触发；
/// 电量未知（nil）/断连不参与；单设备可覆盖阈值。
final class BatteryAlertEngineTests: XCTestCase {

    private func device(_ id: String = "dev-1", name: String = "测试耳机",
                        connected: Bool = true, percent: Int?) -> BluetoothDeviceBattery {
        BluetoothDeviceBattery(id: id, name: name, connected: connected, batteryPercent: percent)
    }

    /// 单次跌破不提醒，连续第二次才提醒（防抖）。
    func test_consecutiveBelowThresholdTriggersAlert() {
        var engine = BatteryAlertEngine(defaultThreshold: 20)
        XCTAssertEqual(engine.evaluate(devices: [device(percent: 15)]).count, 0,
                       "第一次跌破不提醒（防单次抖动）")
        let alerts = engine.evaluate(devices: [device(percent: 15)])
        XCTAssertEqual(alerts.count, 1, "连续第二次跌破触发提醒")
        XCTAssertEqual(alerts.first?.device.id, "dev-1")
        XCTAssertEqual(alerts.first?.threshold, 20, "触发结果带出生效阈值")
    }

    /// 阈值边界：恰好等于阈值算跌破。
    func test_exactlyAtThresholdCountsAsBelow() {
        var engine = BatteryAlertEngine(defaultThreshold: 20)
        _ = engine.evaluate(devices: [device(percent: 20)])
        XCTAssertEqual(engine.evaluate(devices: [device(percent: 20)]).count, 1,
                       "=20 视为跌破")
    }

    /// 已提醒态不再重复提醒。
    func test_alertedOnceThenSilent() {
        var engine = BatteryAlertEngine(defaultThreshold: 20)
        _ = engine.evaluate(devices: [device(percent: 10)])
        _ = engine.evaluate(devices: [device(percent: 10)])   // 触发
        for _ in 0..<5 {
            XCTAssertEqual(engine.evaluate(devices: [device(percent: 8)]).count, 0,
                           "已提醒后持续低位不重复")
        }
    }

    /// 回升越过 阈值+滞回 才重置；仅回到阈值区间内不重置。
    func test_recoveryResetsOnlyAboveHysteresis() {
        var engine = BatteryAlertEngine(defaultThreshold: 20)
        _ = engine.evaluate(devices: [device(percent: 10)])
        _ = engine.evaluate(devices: [device(percent: 10)])   // 触发
        _ = engine.evaluate(devices: [device(percent: 22)])   // 回升但 < 25：不重置
        _ = engine.evaluate(devices: [device(percent: 18)])
        XCTAssertEqual(engine.evaluate(devices: [device(percent: 18)]).count, 0,
                       "回升未过滞回线，重新跌破仍处于已提醒态")
        _ = engine.evaluate(devices: [device(percent: 26)])   // ≥ 25：重置
        _ = engine.evaluate(devices: [device(percent: 15)])
        XCTAssertEqual(engine.evaluate(devices: [device(percent: 15)]).count, 1,
                       "回升越线后重新武装，再连续两次跌破再次提醒")
    }

    /// 电量未知（固件未上报）不参与：不累计、不触发。
    func test_unknownPercentIgnored() {
        var engine = BatteryAlertEngine(defaultThreshold: 20)
        for _ in 0..<5 {
            XCTAssertEqual(engine.evaluate(devices: [device(percent: nil)]).count, 0)
        }
        _ = engine.evaluate(devices: [device(percent: 10)])
        XCTAssertEqual(engine.evaluate(devices: [device(percent: 10)]).count, 1)
    }

    /// 断连即清状态：重连后从零计。
    func test_disconnectResetsStreak() {
        var engine = BatteryAlertEngine(defaultThreshold: 20)
        _ = engine.evaluate(devices: [device(percent: 15)])   // streak=1
        _ = engine.evaluate(devices: [device(connected: false, percent: 15)])  // 断连清状态
        _ = engine.evaluate(devices: [device(percent: 15)])   // streak=1（重新从零）
        XCTAssertEqual(engine.evaluate(devices: [device(percent: 15)]).count, 1,
                       "重连后需重新连续两次跌破")
    }

    /// 快照里消失的设备同样清状态。
    func test_disappearedDeviceIsReset() {
        var engine = BatteryAlertEngine(defaultThreshold: 20)
        _ = engine.evaluate(devices: [device(percent: 15)])
        _ = engine.evaluate(devices: [])                     // 从快照消失
        _ = engine.evaluate(devices: [device(percent: 15)])
        XCTAssertEqual(engine.evaluate(devices: [device(percent: 15)]).count, 1)
    }

    /// 多设备互不影响（按 id 独立计数）。
    func test_multipleDevicesIndependent() {
        var engine = BatteryAlertEngine(defaultThreshold: 20)
        let low = device("a", name: "A", percent: 10)
        let ok = device("b", name: "B", percent: 80)
        _ = engine.evaluate(devices: [low, ok])
        let alerts = engine.evaluate(devices: [low, ok])
        XCTAssertEqual(alerts.map(\.device.id), ["a"], "只有低电量的 A 被提醒")
    }

    /// 手动重置后重新计数提醒。
    func test_manualResetClearsAlertedState() {
        var engine = BatteryAlertEngine(defaultThreshold: 20)
        _ = engine.evaluate(devices: [device(percent: 10)])
        _ = engine.evaluate(devices: [device(percent: 10)])   // 触发
        engine.reset(deviceID: "dev-1")
        _ = engine.evaluate(devices: [device(percent: 10)])
        XCTAssertEqual(engine.evaluate(devices: [device(percent: 10)]).count, 1)
    }

    // MARK: - 重复提醒间隔

    /// 默认 0 = 只提醒一次（持续低位不再打扰）。
    func test_repeatIntervalZeroAlertsOnce() {
        var engine = BatteryAlertEngine(defaultThreshold: 20)
        let t0 = Date()
        let d = device(percent: 10)
        _ = engine.evaluate(devices: [d], now: t0)
        XCTAssertEqual(engine.evaluate(devices: [d], now: t0).count, 1)
        for minutes in 1...60 {
            XCTAssertEqual(engine.evaluate(devices: [d],
                                           now: t0.addingTimeInterval(Double(minutes) * 60)).count, 0)
        }
    }

    /// 设置重复间隔后：到点再次提醒，未到点不打扰。
    func test_repeatIntervalRealertsAfterInterval() {
        var engine = BatteryAlertEngine(defaultThreshold: 20, alertRepeatInterval: 300)
        let t0 = Date()
        let d = device(percent: 10)
        _ = engine.evaluate(devices: [d], now: t0)                 // streak=1
        XCTAssertEqual(engine.evaluate(devices: [d], now: t0.addingTimeInterval(1)).count, 1,
                       "首次触发")
        XCTAssertEqual(engine.evaluate(devices: [d], now: t0.addingTimeInterval(100)).count, 0,
                       "未到重复间隔")
        XCTAssertEqual(engine.evaluate(devices: [d], now: t0.addingTimeInterval(302)).count, 1,
                       "到达间隔再次提醒")
        XCTAssertEqual(engine.evaluate(devices: [d], now: t0.addingTimeInterval(400)).count, 0)
        XCTAssertEqual(engine.evaluate(devices: [d], now: t0.addingTimeInterval(610)).count, 1,
                       "之后每 5 分钟一次")
    }

    /// 回升越线后重新武装：再次跌破需重新连续计数，并重新开始重复计时。
    func test_repeatIntervalRearmsAfterRecovery() {
        var engine = BatteryAlertEngine(defaultThreshold: 20, alertRepeatInterval: 300)
        let t0 = Date()
        let low = device(percent: 10)
        let charged = device(percent: 80)
        _ = engine.evaluate(devices: [low], now: t0)
        _ = engine.evaluate(devices: [low], now: t0.addingTimeInterval(1))     // 触发
        _ = engine.evaluate(devices: [charged], now: t0.addingTimeInterval(200)) // 回升重置
        _ = engine.evaluate(devices: [low], now: t0.addingTimeInterval(400))   // streak=1
        XCTAssertEqual(engine.evaluate(devices: [low], now: t0.addingTimeInterval(401)).count, 1,
                       "回升后重新连续两次才提醒")
        XCTAssertEqual(engine.evaluate(devices: [low], now: t0.addingTimeInterval(500)).count, 0,
                       "重复计时从新提醒时刻重新开始")
    }

    // MARK: - 单设备阈值

    /// 单设备阈值覆盖默认值：30% 的鼠标在 25% 不提醒，20% 的设备在 25% 会提醒。
    func test_perDeviceThresholdOverridesDefault() {
        var engine = BatteryAlertEngine(defaultThreshold: 20,
                                        overrides: ["AA-BB": 30])
        XCTAssertEqual(engine.threshold(for: "AA-BB"), 30)
        XCTAssertEqual(engine.threshold(for: "CC-DD"), 20, "未覆盖的设备用默认值")

        let mouse = device("AA-BB", name: "鼠标", percent: 25)
        _ = engine.evaluate(devices: [mouse])
        XCTAssertEqual(engine.evaluate(devices: [mouse]).count, 1,
                       "25% ≤ 鼠标自己的 30% 阈值 → 提醒")

        let keyboard = device("CC-DD", name: "键盘", percent: 25)
        _ = engine.evaluate(devices: [keyboard])
        XCTAssertEqual(engine.evaluate(devices: [keyboard]).count, 0,
                       "25% > 默认 20% → 不提醒")
    }

    /// 覆盖键大小写/分隔符归一：设置里的冒号写法与快照里的短横线写法等价。
    func test_perDeviceThresholdKeyNormalization() {
        var engine = BatteryAlertEngine(defaultThreshold: 20,
                                        overrides: ["aa:bb:cc": 35])
        XCTAssertEqual(engine.threshold(for: "AA-BB-CC"), 35)
        let d = device("AA-BB-CC", percent: 30)
        _ = engine.evaluate(devices: [d])
        XCTAssertEqual(engine.evaluate(devices: [d]).count, 1)
    }

    /// 单设备滞回按该设备阈值计算：阈值 40 + 滞回 5 → 回升到 45 才重置。
    func test_perDeviceHysteresisUsesOwnThreshold() {
        var engine = BatteryAlertEngine(defaultThreshold: 20, overrides: ["AA-BB": 40])
        let low = device("AA-BB", percent: 30)
        _ = engine.evaluate(devices: [low])
        _ = engine.evaluate(devices: [low])                   // 触发
        _ = engine.evaluate(devices: [device("AA-BB", percent: 44)])  // 未过 45
        _ = engine.evaluate(devices: [low])
        XCTAssertEqual(engine.evaluate(devices: [low]).count, 0, "未过该设备滞回线不重置")
        _ = engine.evaluate(devices: [device("AA-BB", percent: 45)])
        _ = engine.evaluate(devices: [low])
        XCTAssertEqual(engine.evaluate(devices: [low]).count, 1, "过 45 后重新武装")
    }

    /// 运行中更新覆盖表立即生效（不清空已提醒状态）。
    func test_setOverridesTakesEffectImmediately() {
        var engine = BatteryAlertEngine(defaultThreshold: 20)
        let d = device("AA-BB", percent: 25)
        _ = engine.evaluate(devices: [d])
        XCTAssertEqual(engine.evaluate(devices: [d]).count, 0)
        engine.setOverrides(["AA-BB": 30])
        _ = engine.evaluate(devices: [d])
        XCTAssertEqual(engine.evaluate(devices: [d]).count, 1, "新阈值 30 下 25% 触发")
    }
}

/// 提醒设置持久化（ReminderSettingsStore）测试。
final class ReminderSettingsStoreTests: XCTestCase {

    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUp() {
        super.setUp()
        suiteName = "ReminderSettingsStoreTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        super.tearDown()
    }

    /// 无记录时返回默认值（关 / 20% / 60s / 无单设备覆盖）。
    func test_defaultsWhenEmpty() {
        let store = ReminderSettingsStore(defaults: defaults)
        XCTAssertEqual(store.load(), ReminderSettingsState())
        XCTAssertFalse(store.load().hasAnyEnabledDevice, "默认不监控任何设备（性能：不轮询）")
        XCTAssertTrue(store.load().perDeviceThresholds.isEmpty)
    }

    /// 存取往返（含单设备阈值）。
    func test_roundTrip() {
        let store = ReminderSettingsStore(defaults: defaults)
        var state = ReminderSettingsState()
        state.setAlertEnabled(true, for: "AA-BB-CC")
        state.batteryThreshold = 30
        state.perDeviceThresholds = ["AA-BB-CC": 45]
        state.pollIntervalSeconds = 120
        state.alertRepeatIntervalSeconds = 900
        store.save(state)
        XCTAssertEqual(store.load(), state)
    }

    /// 旧版存档（无 perDeviceThresholds 字段）必须能解码，且不丢已有字段。
    func test_legacyPayloadWithoutPerDeviceThresholds() throws {
        let legacy = #"{"batteryAlertsEnabled":true,"batteryThreshold":25,"pollIntervalSeconds":90}"#
        defaults.set(Data(legacy.utf8), forKey: "reminderSettings")
        let state = ReminderSettingsStore(defaults: defaults).load()
        XCTAssertFalse(state.hasAnyEnabledDevice, "旧版全局开关不再生效：按每设备开关语义默认全关")
        XCTAssertEqual(state.batteryThreshold, 25)
        XCTAssertEqual(state.pollIntervalSeconds, 90)
        XCTAssertTrue(state.perDeviceThresholds.isEmpty, "旧存档无单设备阈值 → 空表")
        XCTAssertFalse(state.systemPageBatteryReadingEnabled, "旧存档无页面读取开关 → 默认关闭")
    }

    /// 页面读取开关存取往返。
    func test_systemPageReadingRoundTrip() {
        let store = ReminderSettingsStore(defaults: defaults)
        var state = ReminderSettingsState()
        state.systemPageBatteryReadingEnabled = true
        store.save(state)
        XCTAssertTrue(store.load().systemPageBatteryReadingEnabled)
    }

    /// 损坏数据降级为默认值（不崩溃）。
    func test_corruptedDataFallsBackToDefaults() {
        defaults.set(Data([0xFF, 0xFE]), forKey: "reminderSettings")
        let store = ReminderSettingsStore(defaults: defaults)
        XCTAssertEqual(store.load(), ReminderSettingsState(),
                       "损坏 JSON 返回默认值而非崩溃")
    }

    /// threshold(for:) 取单设备覆盖，否则默认值；键归一化。
    func test_thresholdForDeviceFallsBackAndNormalizes() {
        var state = ReminderSettingsState()
        state.batteryThreshold = 20
        state.perDeviceThresholds = ["aa:bb:cc": 35]
        XCTAssertEqual(state.threshold(for: "AA-BB-CC"), 35)
        XCTAssertEqual(state.threshold(for: "DD-EE-FF"), 20)
    }

    /// clamped 夹到 5…95。
    func test_thresholdClamp() {
        XCTAssertEqual(ReminderSettingsState.clamped(0), 5)
        XCTAssertEqual(ReminderSettingsState.clamped(200), 95)
        XCTAssertEqual(ReminderSettingsState.clamped(30), 30)
    }
}
