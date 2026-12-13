import XCTest
@testable import mac_tool_proTests

/// 低电量提醒引擎（BatteryAlertEngine）行为测试。
/// 语义（threshold=20, consecutive=2, hysteresis=5）：
/// 连续 2 次读数 ≤20 才提醒；提醒一次后静默；回升 ≥25 重置后可再触发；
/// 电量未知（nil）/断连不参与。
final class BatteryAlertEngineTests: XCTestCase {

    private func device(_ id: String = "dev-1", name: String = "测试耳机",
                        connected: Bool = true, percent: Int?) -> BluetoothDeviceBattery {
        BluetoothDeviceBattery(id: id, name: name, connected: connected, batteryPercent: percent)
    }

    /// 单次跌破不提醒，连续第二次才提醒（防抖）。
    func test_consecutiveBelowThresholdTriggersAlert() {
        var engine = BatteryAlertEngine(threshold: 20)
        XCTAssertEqual(engine.evaluate(devices: [device(percent: 15)]).count, 0,
                       "第一次跌破不提醒（防单次抖动）")
        let alerted = engine.evaluate(devices: [device(percent: 15)])
        XCTAssertEqual(alerted.count, 1, "连续第二次跌破触发提醒")
        XCTAssertEqual(alerted.first?.id, "dev-1")
    }

    /// 阈值边界：恰好等于阈值算跌破。
    func test_exactlyAtThresholdCountsAsBelow() {
        var engine = BatteryAlertEngine(threshold: 20)
        _ = engine.evaluate(devices: [device(percent: 20)])
        XCTAssertEqual(engine.evaluate(devices: [device(percent: 20)]).count, 1,
                       "=20 视为跌破")
    }

    /// 已提醒态不再重复提醒。
    func test_alertedOnceThenSilent() {
        var engine = BatteryAlertEngine(threshold: 20)
        _ = engine.evaluate(devices: [device(percent: 10)])
        _ = engine.evaluate(devices: [device(percent: 10)])   // 触发
        for _ in 0..<5 {
            XCTAssertEqual(engine.evaluate(devices: [device(percent: 8)]).count, 0,
                           "已提醒后持续低位不重复")
        }
    }

    /// 回升越过 阈值+滞回 才重置；仅回到阈值区间内不重置。
    func test_recoveryResetsOnlyAboveHysteresis() {
        var engine = BatteryAlertEngine(threshold: 20)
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
        var engine = BatteryAlertEngine(threshold: 20)
        for _ in 0..<5 {
            XCTAssertEqual(engine.evaluate(devices: [device(percent: nil)]).count, 0)
        }
        // nil 期间不累计：随后连续两次真实跌破正常触发
        _ = engine.evaluate(devices: [device(percent: 10)])
        XCTAssertEqual(engine.evaluate(devices: [device(percent: 10)]).count, 1)
    }

    /// 断连即清状态：重连后从零计。
    func test_disconnectResetsStreak() {
        var engine = BatteryAlertEngine(threshold: 20)
        _ = engine.evaluate(devices: [device(percent: 15)])   // streak=1
        _ = engine.evaluate(devices: [device(connected: false, percent: 15)])  // 断连清状态
        _ = engine.evaluate(devices: [device(percent: 15)])   // streak=1（重新从零）
        XCTAssertEqual(engine.evaluate(devices: [device(percent: 15)]).count, 1,
                       "重连后需重新连续两次跌破")
    }

    /// 快照里消失的设备同样清状态。
    func test_disappearedDeviceIsReset() {
        var engine = BatteryAlertEngine(threshold: 20)
        _ = engine.evaluate(devices: [device(percent: 15)])
        _ = engine.evaluate(devices: [])                     // 从快照消失
        _ = engine.evaluate(devices: [device(percent: 15)])
        XCTAssertEqual(engine.evaluate(devices: [device(percent: 15)]).count, 1)
    }

    /// 多设备互不影响（按 id 独立计数）。
    func test_multipleDevicesIndependent() {
        var engine = BatteryAlertEngine(threshold: 20)
        let low = device("a", name: "A", percent: 10)
        let ok = device("b", name: "B", percent: 80)
        _ = engine.evaluate(devices: [low, ok])
        let alerted = engine.evaluate(devices: [low, ok])
        XCTAssertEqual(alerted.map(\.id), ["a"], "只有低电量的 A 被提醒")
    }

    /// 已提醒后断连再重连：已提醒态也被清掉，可重新触发（换电池场景）。
    func test_manualResetClearsAlertedState() {
        var engine = BatteryAlertEngine(threshold: 20)
        _ = engine.evaluate(devices: [device(percent: 10)])
        _ = engine.evaluate(devices: [device(percent: 10)])   // 触发
        engine.reset(deviceID: "dev-1")                       // 手动重置
        _ = engine.evaluate(devices: [device(percent: 10)])
        XCTAssertEqual(engine.evaluate(devices: [device(percent: 10)]).count, 1,
                       "手动重置后重新计数提醒")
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

    /// 无记录时返回默认值（关 / 20% / 60s）。
    func test_defaultsWhenEmpty() {
        let store = ReminderSettingsStore(defaults: defaults)
        XCTAssertEqual(store.load(), ReminderSettingsState())
        XCTAssertFalse(store.load().batteryAlertsEnabled, "默认关闭（性能：不轮询）")
    }

    /// 存取往返。
    func test_roundTrip() {
        let store = ReminderSettingsStore(defaults: defaults)
        var state = ReminderSettingsState()
        state.batteryAlertsEnabled = true
        state.batteryThreshold = 30
        state.pollIntervalSeconds = 120
        store.save(state)
        XCTAssertEqual(store.load(), state)
    }

    /// 损坏数据降级为默认值（不崩溃）。
    func test_corruptedDataFallsBackToDefaults() {
        defaults.set(Data([0xFF, 0xFE]), forKey: "reminderSettings")
        let store = ReminderSettingsStore(defaults: defaults)
        XCTAssertEqual(store.load(), ReminderSettingsState(),
                       "损坏 JSON 返回默认值而非崩溃")
    }
}
