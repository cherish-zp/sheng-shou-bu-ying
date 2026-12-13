import Foundation

/// 提醒设置变更通知：设置面板保存后发出，运行时（BluetoothBatteryMonitor 的宿主）
/// 监听并重新 applySettings。
public extension Notification.Name {
    static let reminderSettingsDidChange =
        Notification.Name("com.zp.shengshoubuying.reminderSettingsDidChange")
}

/// 提醒设置（设置 →「提醒」选项卡的数据层）。
/// 电量提醒默认关闭——关闭时运行时不轮询蓝牙（性能设计：零开销直到用户开启）。
public struct ReminderSettingsState: Codable, Equatable {
    public var batteryAlertsEnabled: Bool = false
    public var batteryThreshold: Int = 20
    public var pollIntervalSeconds: Double = 60

    public init() {}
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
