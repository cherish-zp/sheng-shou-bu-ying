import Foundation

/// 从系统设置蓝牙页的文本序列中解析电量（纯逻辑，便于单测）。
///
/// 页面结构（AX 树遍历顺序，macOS 26/27 实测）：
/// ```
/// 我的设备
///   BT5.0 Mouse
///   已连接 - 88%
///   显示细节
///   HyeKu KB1
///   已连接 - 92%
/// 附近设备
/// ```
/// 电量行形如「已连接 - 88%」（中文）或「Connected - 88%」（英文）；
/// 设备名取该行**紧邻的前一条非空文本**（跳过标题/按钮文案）。
public enum BluetoothPageBatteryParsing {

    /// 电量行的合法前缀（本地化文案）。
    static let connectedPrefixes = ["已连接", "Connected"]

    /// 区块标题（不能当作设备名）。
    static let sectionTitles: Set<String> = [
        "我的设备", "My Devices", "附近设备", "Nearby Devices", "设备", "Devices",
    ]

    /// 解析单行电量；不是电量行返回 nil。越界（>100）视为无效。
    public static func percent(from line: String) -> Int? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let prefix = connectedPrefixes.first(where: { trimmed.hasPrefix($0) }) else { return nil }
        let rest = trimmed.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
        guard rest.hasPrefix("-") || rest.hasPrefix("–") || rest.hasPrefix("—") else { return nil }
        let numberPart = rest.dropFirst().trimmingCharacters(in: .whitespaces)
        guard numberPart.hasSuffix("%") else { return nil }
        let digits = numberPart.dropLast().trimmingCharacters(in: .whitespaces)
        guard let value = Int(digits), (0...100).contains(value) else { return nil }
        return value
    }

    /// 从页面文本序列解析「设备名 → 电量」。
    /// 电量行的前一条非空文本若为区块标题/按钮文案/另一条电量行，则丢弃该条（避免错配）。
    public static func parse(_ texts: [String]) -> [String: Int] {
        let cleaned = texts
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        var result: [String: Int] = [:]
        for (index, line) in cleaned.enumerated() where index > 0 {
            guard let value = percent(from: line) else { continue }
            let candidate = cleaned[index - 1]
            guard !sectionTitles.contains(candidate),
                  percent(from: candidate) == nil,
                  candidate != "显示细节", candidate != "Details" else { continue }
            // 同名设备重复出现时保留首次（页面只列已连接设备，重复极少）
            if result[candidate] == nil {
                result[candidate] = value
            }
        }
        return result
    }

    /// 名称归一（忽略大小写与首尾空白）——AX 文本与 IOBluetooth 名称的细微差异在此抹平。
    public static func normalizedName(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// 把页面电量合并进设备快照：只填补**读不到电量**的已连接设备（按名称匹配）。
    /// 其他来源（IOBluetooth/IOKit）已有值时不覆盖——页面值只是兜底。
    public static func apply(pageBatteries: [String: Int],
                             to devices: [BluetoothDeviceBattery]) -> [BluetoothDeviceBattery] {
        guard !pageBatteries.isEmpty else { return devices }
        var byName: [String: Int] = [:]
        for (name, percent) in pageBatteries {
            byName[normalizedName(name)] = percent
        }
        return devices.map { device in
            guard device.connected, device.batteryPercent == nil,
                  let percent = byName[normalizedName(device.name)] else { return device }
            return BluetoothDeviceBattery(id: device.id, name: device.name, connected: true,
                                          batteryPercent: percent,
                                          parts: [BluetoothBatteryPartKey.single: percent])
        }
    }
}
