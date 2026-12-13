import XCTest
@testable import mac_tool_proTests

/// 系统设置蓝牙页电量解析（纯逻辑）测试。
/// 页面文本序列形如：设备名 → 「已连接 - 88%」→ 按钮文案。
final class BluetoothPageBatteryParsingTests: XCTestCase {

    // MARK: - 单行解析

    func test_percent_chineseAndEnglish() {
        XCTAssertEqual(BluetoothPageBatteryParsing.percent(from: "已连接 - 88%"), 88)
        XCTAssertEqual(BluetoothPageBatteryParsing.percent(from: "Connected - 88%"), 88)
        XCTAssertEqual(BluetoothPageBatteryParsing.percent(from: "已连接 — 92%"), 92, "兼容长破折号")
        XCTAssertEqual(BluetoothPageBatteryParsing.percent(from: "已连接 - 0%"), 0)
        XCTAssertEqual(BluetoothPageBatteryParsing.percent(from: "已连接 - 100%"), 100)
    }

    func test_percent_rejectsInvalid() {
        XCTAssertNil(BluetoothPageBatteryParsing.percent(from: "未连接"), "未连接无电量")
        XCTAssertNil(BluetoothPageBatteryParsing.percent(from: "已连接 - 101%"), "越界")
        XCTAssertNil(BluetoothPageBatteryParsing.percent(from: "已连接 - 88"), "缺百分号")
        XCTAssertNil(BluetoothPageBatteryParsing.percent(from: "已连接"), "缺数值")
        XCTAssertNil(BluetoothPageBatteryParsing.percent(from: "88%"), "缺前缀")
        XCTAssertNil(BluetoothPageBatteryParsing.percent(from: "BT5.0 Mouse"), "设备名不是电量行")
    }

    // MARK: - 页面解析

    func test_parse_pageTextSequence() {
        let texts = [
            "我的设备",
            "BT5.0 Mouse", "已连接 - 88%", "显示细节",
            "HyeKu KB1", "已连接 - 92%", "显示细节",
            "鹏的AirPods Max", "已连接 - 34%", "显示细节",
            "BOW5.0 BT1", "未连接", "显示细节",
            "附近设备", "客厅的小米电视",
        ]
        let result = BluetoothPageBatteryParsing.parse(texts)
        XCTAssertEqual(result, ["BT5.0 Mouse": 88, "HyeKu KB1": 92, "鹏的AirPods Max": 34])
    }

    func test_parse_englishPage() {
        let texts = ["My Devices", "HyeKu KB1", "Connected - 92%", "Details"]
        XCTAssertEqual(BluetoothPageBatteryParsing.parse(texts), ["HyeKu KB1": 92])
    }

    /// 区块标题/按钮文案不能当设备名；首行即电量行时丢弃。
    func test_parse_rejectsHeadingAndButtonsAsNames() {
        let texts = ["我的设备", "已连接 - 88%", "显示细节", "键盘", "已连接 - 40%"]
        let result = BluetoothPageBatteryParsing.parse(texts)
        XCTAssertNil(result["我的设备"], "标题不能当设备名")
        XCTAssertNil(result["显示细节"])
        XCTAssertEqual(result["键盘"], 40)
    }

    // MARK: - 合并进快照

    private func device(_ id: String, _ name: String, percent: Int?) -> BluetoothDeviceBattery {
        BluetoothDeviceBattery(id: id, name: name, connected: true, batteryPercent: percent)
    }

    /// 只填补「读不到电量」的设备；已有值不被页面值覆盖。
    func test_apply_fillsOnlyUnknownAndNeverOverrides() {
        let devices = [device("A", "BT5.0 Mouse", percent: nil),
                       device("B", "AirPods Max", percent: 34)]
        let merged = BluetoothPageBatteryParsing.apply(
            pageBatteries: ["BT5.0 Mouse": 88, "AirPods Max": 50], to: devices)
        XCTAssertEqual(merged[0].batteryPercent, 88, "未知电量被页面值补齐")
        XCTAssertEqual(merged[0].parts[BluetoothBatteryPartKey.single], 88)
        XCTAssertEqual(merged[1].batteryPercent, 34, "已有电量不被页面值覆盖")
    }

    /// 名称匹配忽略大小写与首尾空白；未连接设备不补齐。
    func test_apply_matchesByNameCaseInsensitively() {
        let devices = [device("A", " hyeku kb1 ", percent: nil),
                       BluetoothDeviceBattery(id: "B", name: "HyeKu KB1", connected: false, batteryPercent: nil)]
        let merged = BluetoothPageBatteryParsing.apply(pageBatteries: ["HyeKu KB1": 92], to: devices)
        XCTAssertEqual(merged[0].batteryPercent, 92)
        XCTAssertNil(merged[1].batteryPercent, "未连接设备不参与")
    }

    func test_apply_emptyPageIsNoOp() {
        let devices = [device("A", "鼠标", percent: nil)]
        XCTAssertEqual(BluetoothPageBatteryParsing.apply(pageBatteries: [:], to: devices), devices)
    }
}

/// 页面电量缓存（PageBatteryCache）：AX 读取昂贵，TTL 内复用、过期重读、关闭清空。
final class PageBatteryCacheTests: XCTestCase {

    func test_reusesValuesWithinTTL() {
        var cache = PageBatteryCache(ttl: 60)
        var loads = 0
        let t0 = Date()
        _ = cache.values(now: t0) { loads += 1; return ["A": 1] }
        let second = cache.values(now: t0.addingTimeInterval(30)) { loads += 1; return ["A": 2] }
        XCTAssertEqual(loads, 1, "TTL 内不重复读取")
        XCTAssertEqual(second["A"], 1)
    }

    func test_reloadsAfterTTL() {
        var cache = PageBatteryCache(ttl: 60)
        var loads = 0
        let t0 = Date()
        _ = cache.values(now: t0) { loads += 1; return ["A": 1] }
        let later = cache.values(now: t0.addingTimeInterval(61)) { loads += 1; return ["A": 2] }
        XCTAssertEqual(loads, 2, "过期后重新读取")
        XCTAssertEqual(later["A"], 2)
    }

    func test_clearForcesReload() {
        var cache = PageBatteryCache(ttl: 60)
        var loads = 0
        let t0 = Date()
        _ = cache.values(now: t0) { loads += 1; return ["A": 1] }
        cache.clear()
        _ = cache.values(now: t0.addingTimeInterval(1)) { loads += 1; return ["A": 3] }
        XCTAssertEqual(loads, 2)
    }
}
