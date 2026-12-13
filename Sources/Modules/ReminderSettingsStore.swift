import Foundation

/// 提醒设置变更通知：设置面板保存后发出，运行时（BluetoothBatteryMonitor 的宿主）
/// 监听并重新 applySettings。
public extension Notification.Name {
    static let reminderSettingsDidChange =
        Notification.Name("com.zp.shengshoubuying.reminderSettingsDidChange")
}

/// 提醒设置（设置 →「提醒」选项卡的数据层）。
/// 电量提醒默认关闭——关闭时运行时不轮询蓝牙（性能设计：零开销直到用户开启）。
///
/// 阈值分两层：`batteryThreshold` 是默认值，`perDeviceThresholds` 按设备覆盖
/// （键 = 归一化蓝牙地址，见 `BatteryAlertNotification.normalizedDeviceID`）。
/// 解码对旧版本存档向后兼容：缺字段一律回落到默认值，不因升级丢配置。
public struct ReminderSettingsState: Codable, Equatable {

    /// 阈值合法区间（与滑杆/下拉可选值一致）。
    public static let thresholdRange = 5...95

    public var batteryAlertsEnabled: Bool = false
    /// 默认阈值（未单独设置阈值的设备使用）。
    public var batteryThreshold: Int = 20
    /// 单设备阈值覆盖：归一化设备 id → 阈值。
    public var perDeviceThresholds: [String: Int] = [:]
    /// 实验性：从系统设置蓝牙页读取第三方 HID 设备电量（macOS 未向第三方 App 开放该数据，
    /// 只能读 Apple 自己 UI 上的显示值）。默认关闭——开启后会在后台常驻一个系统设置窗口。
    public var systemPageBatteryReadingEnabled: Bool = false
    public var pollIntervalSeconds: Double = 60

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

    /// 阈值夹到合法区间（防越界配置让引擎「永不提醒」或「全部提醒」）。
    public static func clamped(_ value: Int) -> Int {
        min(max(value, thresholdRange.lowerBound), thresholdRange.upperBound)
    }

    private enum CodingKeys: String, CodingKey {
        case batteryAlertsEnabled, batteryThreshold, perDeviceThresholds,
             systemPageBatteryReadingEnabled, pollIntervalSeconds
    }

    /// 手写解码：旧存档没有 `perDeviceThresholds`/`systemPageBatteryReadingEnabled`（新增字段），
    /// 必须容忍缺省；任一字段类型异常也不得让整份配置失效（回落默认值）。
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = ReminderSettingsState()
        batteryAlertsEnabled = (try? container.decodeIfPresent(Bool.self, forKey: .batteryAlertsEnabled))
            ?? defaults.batteryAlertsEnabled
        batteryThreshold = (try? container.decodeIfPresent(Int.self, forKey: .batteryThreshold))
            ?? defaults.batteryThreshold
        perDeviceThresholds = (try? container.decodeIfPresent([String: Int].self, forKey: .perDeviceThresholds))
            ?? [:]
        systemPageBatteryReadingEnabled =
            (try? container.decodeIfPresent(Bool.self, forKey: .systemPageBatteryReadingEnabled))
            ?? defaults.systemPageBatteryReadingEnabled
        pollIntervalSeconds = (try? container.decodeIfPresent(Double.self, forKey: .pollIntervalSeconds))
            ?? defaults.pollIntervalSeconds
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
