import XCTest
@testable import mac_tool_proTests

/// 蓝牙电量解析与展示（纯逻辑）测试。
/// 读数语义：注入 selector 对「不存在/未上报」的电池返回 0——0 不是合法电量。
final class BluetoothDeviceBatteryTests: XCTestCase {

    // MARK: - 综合电量解析（BluetoothBatteryResolve）

    /// 单电池设备（AirPods Max / 鼠标）：综合电量 = single，分部只记「电量」。
    func test_resolve_singleBattery() {
        let result = BluetoothBatteryResolve.resolve(single: 46, left: 0, right: 0, casePercent: 0)
        XCTAssertEqual(result.percent, 46)
        XCTAssertEqual(result.parts, [BluetoothBatteryPartKey.single: 46])
    }

    /// 左右耳设备：综合电量取耳塞最低值，充电仓不参与（仓没电不影响继续使用）。
    func test_resolve_earbudsTakeLowestAndIgnoreCase() {
        let result = BluetoothBatteryResolve.resolve(single: 0, left: 80, right: 74, casePercent: 15)
        XCTAssertEqual(result.percent, 74, "取左右耳最低值，不被更低的充电仓拉低")
        XCTAssertEqual(result.parts, [BluetoothBatteryPartKey.left: 80,
                                      BluetoothBatteryPartKey.right: 74,
                                      BluetoothBatteryPartKey.case_: 15])
    }

    /// 只上报充电仓时才轮到充电仓。
    func test_resolve_caseOnlyFallsBackToCase() {
        let result = BluetoothBatteryResolve.resolve(single: 0, left: 0, right: 0, casePercent: 30)
        XCTAssertEqual(result.percent, 30)
        XCTAssertEqual(result.parts.keys.sorted(), [BluetoothBatteryPartKey.case_])
    }

    /// 全部无效（0 / 越界 / nil）= 读不到电量。
    func test_resolve_noValidReadingIsUnknown() {
        XCTAssertNil(BluetoothBatteryResolve.resolve(single: 0, left: 0, right: 0, casePercent: 0).percent)
        XCTAssertNil(BluetoothBatteryResolve.resolve(single: nil, left: nil, right: nil, casePercent: nil).percent)
        XCTAssertNil(BluetoothBatteryResolve.resolve(single: 101, left: 0, right: -1, casePercent: 0).percent)
    }

    /// 越界读数（>100）不得进入分部（防异常固件/脏读数污染展示）。
    func test_resolve_outOfRangeReadingIsDropped() {
        let result = BluetoothBatteryResolve.resolve(single: 50, left: 130, right: 0, casePercent: 0)
        XCTAssertEqual(result.percent, 50)
        XCTAssertEqual(result.parts, [BluetoothBatteryPartKey.single: 50])
    }

    // MARK: - 展示文案

    func test_display_singleBattery() {
        let device = BluetoothDeviceBattery(id: "a", name: "鼠标", connected: true,
                                            batteryPercent: 80, parts: [BluetoothBatteryPartKey.single: 80])
        XCTAssertEqual(device.batteryDisplay, "80%")
    }

    /// 多电池：括号内按「左耳 · 右耳 · 充电仓」固定顺序列出。
    func test_display_multiBatteryFixedOrder() {
        let device = BluetoothDeviceBattery(id: "a", name: "耳机", connected: true,
                                            batteryPercent: 74,
                                            parts: [BluetoothBatteryPartKey.case_: 15,
                                                    BluetoothBatteryPartKey.right: 74,
                                                    BluetoothBatteryPartKey.left: 80])
        XCTAssertEqual(device.batteryDisplay, "74%（左耳 80 · 右耳 74 · 充电仓 15）")
    }

    func test_display_unknown() {
        let device = BluetoothDeviceBattery(id: "a", name: "键盘", connected: true,
                                            batteryPercent: nil)
        XCTAssertEqual(device.batteryDisplay, "电量未知")
    }

    // MARK: - 通知文案（BatteryAlertNotification）

    /// 标识按设备固定：同一设备重复提醒时系统自动替换旧通知，不堆积。
    func test_notificationIdentifier_isStablePerDevice() {
        let a = BatteryAlertNotification.identifier(for: "08-FF-44-46-69-94")
        XCTAssertEqual(a, BatteryAlertNotification.identifier(for: "08-FF-44-46-69-94"))
        XCTAssertNotEqual(a, BatteryAlertNotification.identifier(for: "AA-BB-CC-DD-EE-FF"))
    }

    func test_notificationBody_mentionsDevicePercentAndThreshold() {
        let device = BluetoothDeviceBattery(id: "a", name: "AirPods Max", connected: true,
                                            batteryPercent: 15, parts: [BluetoothBatteryPartKey.single: 15])
        let body = BatteryAlertNotification.body(for: device, threshold: 20)
        XCTAssertTrue(body.contains("AirPods Max"))
        XCTAssertTrue(body.contains("15%"))
        XCTAssertTrue(body.contains("20%"))
    }

    /// 超长设备名截断（蓝牙设备名最长 248 字节，通知横幅放不下）。
    func test_notificationBody_truncatesLongName() {
        let longName = String(repeating: "长", count: 80)
        let device = BluetoothDeviceBattery(id: "a", name: longName, connected: true,
                                            batteryPercent: 10, parts: [:])
        let body = BatteryAlertNotification.body(for: device, threshold: 20)
        XCTAssertLessThan(body.count, 60, "设备名应被截断")
    }

    /// 读不到电量的设备不应产生通知正文（调用方据此跳过）。
    func test_notificationBody_isEmptyForUnknownPercent() {
        let device = BluetoothDeviceBattery(id: "a", name: "键盘", connected: true, batteryPercent: nil)
        XCTAssertEqual(BatteryAlertNotification.body(for: device, threshold: 20), "")
    }
}
