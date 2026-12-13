import Foundation

/// 蓝牙设备电量快照（纯数据）。id 用蓝牙地址（稳定标识）。
public struct BluetoothDeviceBattery: Equatable {
    /// 蓝牙地址，如 "08-FF-44-46-69-94"（IOBluetooth 格式，冒号分隔会归一为短横线）。
    public let id: String
    /// 设备名（无名字时为地址）。
    public let name: String
    public let connected: Bool
    /// 综合电量：多电池（左右耳/仓）取最低；单电池直读；读不到 = nil（固件未上报）。
    public let batteryPercent: Int?
    /// 分部电量（AirPods 类：左耳/右耳/充电仓）；单电池设备为空。
    public let parts: [String: Int]

    public init(id: String, name: String, connected: Bool,
                batteryPercent: Int?, parts: [String: Int] = [:]) {
        self.id = id
        self.name = name
        self.connected = connected
        self.batteryPercent = batteryPercent
        self.parts = parts
    }
}

/// 分部电量键名（渲染层共用，值用于 UI 展示）。
public enum BluetoothBatteryPartKey {
    public static let left = "左耳"
    public static let right = "右耳"
    public static let case_ = "充电仓"
    public static let single = "电量"
}

/// 从系统读数解析「综合电量 + 分部」（纯逻辑，便于单测）。
/// 读数语义（真机实证）：注入 selector 对「不存在/未上报」的电池返回 0——0 不是合法电量
/// （AirPods Max 只有 single；单电池鼠标若能读也只有 single；真无线耳机有左/右/仓）。
/// 综合电量取「最先耗尽的那个」：有左/右耳时取耳塞最低值（充电仓不参与——
/// 仓没电不影响继续使用）；否则单电池；最后才轮到充电仓。
public enum BluetoothBatteryResolve {

    /// 合法电量区间（闭区间）；0 与越界读数一律视为无效。
    private static let validRange = 1...100

    public static func resolve(single: Int?, left: Int?, right: Int?,
                               casePercent: Int?) -> (percent: Int?, parts: [String: Int]) {
        func valid(_ value: Int?) -> Int? {
            value.flatMap { validRange.contains($0) ? $0 : nil }
        }
        let singleValue = valid(single)
        let leftValue = valid(left)
        let rightValue = valid(right)
        let caseValue = valid(casePercent)

        var parts: [String: Int] = [:]
        if let leftValue { parts[BluetoothBatteryPartKey.left] = leftValue }
        if let rightValue { parts[BluetoothBatteryPartKey.right] = rightValue }
        if let caseValue { parts[BluetoothBatteryPartKey.case_] = caseValue }
        // 单电池设备：分部只记「电量」，展示层据此决定是否展开括号明细
        if parts.isEmpty, let singleValue { parts[BluetoothBatteryPartKey.single] = singleValue }

        let earbuds = [leftValue, rightValue].compactMap { $0 }
        let percent = earbuds.min() ?? singleValue ?? caseValue
        return (percent, parts)
    }
}

public extension BluetoothDeviceBattery {

    /// 电量展示文案：「80%」「74%（左耳 80 · 右耳 74 · 充电仓 15）」「电量未知」。
    /// 多电池明细按「左耳 · 右耳 · 充电仓」固定顺序（字典无序，不能直接遍历）。
    var batteryDisplay: String {
        guard let percent = batteryPercent else { return "电量未知" }
        let order = [BluetoothBatteryPartKey.left, BluetoothBatteryPartKey.right,
                     BluetoothBatteryPartKey.case_]
        let detail = order.compactMap { key in parts[key].map { "\(key) \($0)" } }
        guard !detail.isEmpty else { return "\(percent)%" }
        return "\(percent)%（\(detail.joined(separator: " · "))）"
    }
}
