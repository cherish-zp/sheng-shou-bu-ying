import Foundation

/// 低电量通知的标识与文案（纯逻辑，运行时只负责投递）。
public enum BatteryAlertNotification {

    public static let title = "电量提醒"

    /// 设备名最长 248 字节（蓝牙规范），通知横幅放不下——正文里截断。
    private static let maxNameLength = 20

    /// 蓝牙地址归一（大小写与分隔符统一：`08:ff:…` ≡ `08-FF-…`），
    /// 使同一设备在通知标识/状态键上稳定一致——不同来源的地址书写并不统一。
    public static func normalizedDeviceID(_ deviceID: String) -> String {
        deviceID.uppercased().replacingOccurrences(of: ":", with: "-")
    }

    /// 通知标识按设备固定：同一设备再次提醒时系统自动替换旧通知，不堆积。
    public static func identifier(for deviceID: String) -> String {
        "battery-alert-" + normalizedDeviceID(deviceID)
    }

    /// 通知正文；读不到电量的设备返回空串（调用方据此跳过投递）。
    public static func body(for device: BluetoothDeviceBattery, threshold: Int) -> String {
        guard let percent = device.batteryPercent else { return "" }
        let name = device.name.prefix(maxNameLength)
        return "「\(name)」电量 \(percent)%，已低于 \(threshold)%，请及时充电。"
    }
}
