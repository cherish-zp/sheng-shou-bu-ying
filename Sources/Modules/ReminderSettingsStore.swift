import Foundation

/// 提醒设置变更通知：设置面板保存后发出，运行时（BluetoothBatteryMonitor 的宿主）
/// 监听并重新 applySettings。
public extension Notification.Name {
    static let reminderSettingsDidChange =
        Notification.Name("com.zp.shengshoubuying.reminderSettingsDidChange")
}

/// 提醒设置（设置 →「提醒」选项卡的数据层）。
/// 提醒**按设备开启**（每台设备一个开关，默认关闭）——没有全局开关；
/// 没有任何设备开启时运行时不轮询蓝牙（性能设计：零开销）。
///
/// 阈值分两层：`batteryThreshold` 是默认值，`perDeviceThresholds` 按设备覆盖
/// （键 = 归一化蓝牙地址，见 `BatteryAlertNotification.normalizedDeviceID`）。
/// 解码对旧版本存档向后兼容：缺字段一律回落到默认值，不因升级丢配置。
public struct ReminderSettingsState: Codable, Equatable {

    /// 阈值合法区间（与滑杆/下拉可选值一致）。
    public static let thresholdRange = 5...95

    /// 已开启电量提醒的设备（归一化 id 集合）。空 = 全部关闭（不轮询）。
    public var alertEnabledDeviceIDs: Set<String> = []
    /// 默认阈值（未单独设置阈值的设备使用）。
    public var batteryThreshold: Int = 20
    /// 单设备阈值覆盖：归一化设备 id → 阈值。
    public var perDeviceThresholds: [String: Int] = [:]
    /// 实验性：从系统设置蓝牙页读取第三方 HID 设备电量（macOS 未向第三方 App 开放该数据，
    /// 只能读 Apple 自己 UI 上的显示值）。默认关闭——开启后会在后台常驻一个系统设置窗口。
    public var systemPageBatteryReadingEnabled: Bool = false
    /// 检查间隔（秒）：多久读一次设备电量。默认 60 秒。
    public var pollIntervalSeconds: Double = 60
    /// 重复提醒间隔（秒）：0 = 只提醒一次（默认）；>0 = 持续低电量时每隔该时长再提醒。
    public var alertRepeatIntervalSeconds: Double = 0

    public init() {}

    /// 归一化后的单设备阈值表（键统一为大写短横线），供运行时/界面统一比对。
    public var normalizedPerDeviceThresholds: [String: Int] {
        Dictionary(uniqueKeysWithValues: perDeviceThresholds.map {
            (BatteryAlertNotification.normalizedDeviceID($0.key), $0.value)
        })
    }

    /// 指定设备是否单独设置过阈值。
    public func hasOverride(for deviceID: String) -> Bool {
        normalizedPerDeviceThresholds[BatteryAlertNotification.normalizedDeviceID(deviceID)] != nil
    }

    /// 指定设备的生效阈值（无覆盖则用默认值）。
    /// 键两侧都归一化——设置可能由旧版本/外部写入（冒号、小写），不能假设已归一。
    public func threshold(for deviceID: String) -> Int {
        normalizedPerDeviceThresholds[BatteryAlertNotification.normalizedDeviceID(deviceID)]
            ?? batteryThreshold
    }

    /// 是否对该设备开启了电量提醒（键两侧归一化）。
    public func isAlertEnabled(for deviceID: String) -> Bool {
        alertEnabledDeviceIDs.contains(BatteryAlertNotification.normalizedDeviceID(deviceID))
    }

    /// 设置某设备是否开启电量提醒（归一化后写入）。
    public mutating func setAlertEnabled(_ enabled: Bool, for deviceID: String) {
        let key = BatteryAlertNotification.normalizedDeviceID(deviceID)
        if enabled {
            alertEnabledDeviceIDs.insert(key)
        } else {
            alertEnabledDeviceIDs.remove(key)
        }
    }

    /// 是否有任何设备开启了提醒（决定运行时是否轮询）。
    public var hasAnyEnabledDevice: Bool { !alertEnabledDeviceIDs.isEmpty }

    /// 阈值夹到合法区间（防越界配置让引擎「永不提醒」或「全部提醒」）。
    public static func clamped(_ value: Int) -> Int {
        min(max(value, thresholdRange.lowerBound), thresholdRange.upperBound)
    }

    private enum CodingKeys: String, CodingKey {
        case alertEnabledDeviceIDs, batteryThreshold, perDeviceThresholds,
             systemPageBatteryReadingEnabled, pollIntervalSeconds, alertRepeatIntervalSeconds
        /// 旧版全局开关：仅用于解码兼容（升级后按「每设备开关」语义，默认全关）。
        case batteryAlertsEnabled
    }

    /// 手写编码：`batteryAlertsEnabled` 仅为解码兼容键，不再写出。
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(alertEnabledDeviceIDs, forKey: .alertEnabledDeviceIDs)
        try container.encode(batteryThreshold, forKey: .batteryThreshold)
        try container.encode(perDeviceThresholds, forKey: .perDeviceThresholds)
        try container.encode(systemPageBatteryReadingEnabled, forKey: .systemPageBatteryReadingEnabled)
        try container.encode(pollIntervalSeconds, forKey: .pollIntervalSeconds)
        try container.encode(alertRepeatIntervalSeconds, forKey: .alertRepeatIntervalSeconds)
    }

    /// 手写解码：旧存档没有 `perDeviceThresholds`/`systemPageBatteryReadingEnabled`（新增字段），
    /// 必须容忍缺省；任一字段类型异常也不得让整份配置失效（回落默认值）。
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = ReminderSettingsState()
        // 旧版的全局开关不再生效（改为每设备开关）：解码后忽略，默认全关。
        alertEnabledDeviceIDs =
            (try? container.decodeIfPresent(Set<String>.self, forKey: .alertEnabledDeviceIDs))
            ?? defaults.alertEnabledDeviceIDs
        batteryThreshold = (try? container.decodeIfPresent(Int.self, forKey: .batteryThreshold))
            ?? defaults.batteryThreshold
        perDeviceThresholds = (try? container.decodeIfPresent([String: Int].self, forKey: .perDeviceThresholds))
            ?? [:]
        systemPageBatteryReadingEnabled =
            (try? container.decodeIfPresent(Bool.self, forKey: .systemPageBatteryReadingEnabled))
            ?? defaults.systemPageBatteryReadingEnabled
        pollIntervalSeconds = (try? container.decodeIfPresent(Double.self, forKey: .pollIntervalSeconds))
            ?? defaults.pollIntervalSeconds
        alertRepeatIntervalSeconds =
            (try? container.decodeIfPresent(Double.self, forKey: .alertRepeatIntervalSeconds))
            ?? defaults.alertRepeatIntervalSeconds
    }
}

/// 提醒设置持久化（UserDefaults，键 "reminderSettings"，值编码为 JSON Data）。
/// defaults 可注入，便于测试用独立临时域。
public final class ReminderSettingsStore {

    private let defaults: UserDefaults
    private static let key = "reminderSettings"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func load() -> ReminderSettingsState {
        guard let data = defaults.data(forKey: Self.key) else { return ReminderSettingsState() }
        let decoder = JSONDecoder()
        return (try? decoder.decode(ReminderSettingsState.self, from: data)) ?? ReminderSettingsState()
    }

    public func save(_ state: ReminderSettingsState) {
        let encoder = JSONEncoder()
        guard let data = try? encoder.encode(state) else { return }
        defaults.set(data, forKey: Self.key)
    }
}
