import Foundation

/// 提醒运行时的副作用边界：逻辑保持纯函数并通过协议注入，副作用（蓝牙、通知、定时器）
/// 藏在这些抽象之后——运行时注入系统实现，单测用 spy/stub。

/// 蓝牙电量读取。
public protocol BluetoothBatteryReading: AnyObject {
    /// 一轮快照：全部已配对设备（含未连接）。
    func snapshot() -> [BluetoothDeviceBattery]
}

/// 可挂载「系统设置蓝牙页电量」兜底来源的读取器（实验性通道）。
public protocol BluetoothPageBatteryProviding: AnyObject {
    /// 设备名 → 电量；nil 表示关闭（零开销）。
    var pageBatteryProvider: (() -> [String: Int])? { get set }
}

/// 系统设置蓝牙页读取器（App 层 AX 实现；单测用桩）。
public protocol BluetoothPageBatteryReading: AnyObject {
    /// 读取页面上的「设备名 → 电量」。阻塞调用，需在后台队列。
    func readBatteries() -> [String: Int]
    /// 还原窗口位置 / 释放资源（功能关闭或 App 退出时）。
    func stop()
}

/// 低电量通知投递。
public protocol BatteryAlertNotifying: AnyObject {
    /// 投递通知（同标识已存在时由系统替换）。
    func postAlert(identifier: String, title: String, body: String)
    /// 撤下已投递的通知。
    func withdrawAlerts(identifiers: [String])
}

/// 轮询定时器句柄（cancel 幂等）。
public protocol PollSchedulerHandle: AnyObject {
    func cancel()
}

/// 轮询调度工厂：在 queue 上立即触发一次，之后每 interval 秒触发 fire。
public typealias PollScheduler = (_ queue: DispatchQueue, _ interval: Double,
                                  _ fire: @escaping () -> Void) -> PollSchedulerHandle

public enum ReminderNotificationAuthorizationStatus {
    case notDetermined
    case allowed
    case denied
}

/// 通知权限交互（设置面板用）。单测进程不是 App bundle，直接调
/// `UNUserNotificationCenter.current()` 会崩——故不设默认系统实现，由 AppDelegate 注入；
/// 未注入时面板跳过权限相关逻辑。
public protocol ReminderNotificationAuthorizing: AnyObject {
    /// 查询当前授权状态（回调线程不限）。
    func loadStatus(_ completion: @escaping (ReminderNotificationAuthorizationStatus) -> Void)
    /// 请求授权（状态未决定时弹系统授权框）；granted = 最终是否允许（回调线程不限）。
    func requestAuthorization(_ completion: @escaping (Bool) -> Void)
}
