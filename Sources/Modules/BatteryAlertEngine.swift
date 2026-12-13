import Foundation

/// 低电量提醒引擎（Stats checkDouble 模式）：
/// - 「连续 consecutive 次读数 ≤ 该设备阈值」才触发（防单次抖动）
/// - 触发后按 `alertRepeatInterval` 决定重复提醒：
///   0 = 只提醒一次（默认）；>0 = 持续低位时每隔该时长再提醒
/// - 回升越过「该设备阈值 + hysteresis」才重新武装（避免阈值附近反复触发）
/// - 电量 nil（读不到）的设备不参与提醒
/// - 阈值分默认值与单设备覆盖两层（每种设备可单独设置）
public struct BatteryAlertEngine {

    /// 本轮触发的提醒：设备 + 该设备生效阈值（通知正文按它显示）。
    public struct Trigger: Equatable {
        public let device: BluetoothDeviceBattery
        public let threshold: Int
        public init(device: BluetoothDeviceBattery, threshold: Int) {
            self.device = device
            self.threshold = threshold
        }
    }

    /// 每设备状态：连续跌破计数 + 最近一次提醒时刻（nil = 未提醒）。
    private var streaks: [String: Int] = [:]
    private var lastAlertAt: [String: Date] = [:]

    public let defaultThreshold: Int
    public let consecutive: Int
    public let resetHysteresis: Int
    /// 重复提醒间隔（秒）；0 = 只提醒一次。
    public let alertRepeatInterval: TimeInterval
    /// 单设备阈值覆盖（键已归一化）。
    private var overrides: [String: Int]

    public init(defaultThreshold: Int, consecutive: Int = 2, resetHysteresis: Int = 5,
                alertRepeatInterval: TimeInterval = 0, overrides: [String: Int] = [:]) {
        self.defaultThreshold = defaultThreshold
        self.consecutive = consecutive
        self.resetHysteresis = resetHysteresis
        self.alertRepeatInterval = max(0, alertRepeatInterval)
        self.overrides = Dictionary(uniqueKeysWithValues: overrides.map {
            (BatteryAlertNotification.normalizedDeviceID($0.key), $0.value)
        })
    }

    /// 指定设备的生效阈值（无覆盖则用默认值）。
    public func threshold(for deviceID: String) -> Int {
        overrides[BatteryAlertNotification.normalizedDeviceID(deviceID)] ?? defaultThreshold
    }

    /// 当前单设备阈值覆盖（归一化键），供运行时比对设置是否变化。
    public var overridesSnapshot: [String: Int] { overrides }

    /// 更新单设备阈值覆盖。已提醒/计数状态保留：阈值一变，下一轮立即按新阈值判定。
    public mutating func setOverrides(_ map: [String: Int]) {
        overrides = Dictionary(uniqueKeysWithValues: map.map {
            (BatteryAlertNotification.normalizedDeviceID($0.key), $0.value)
        })
    }

    /// 输入一轮设备快照（`now` 用于判定重复提醒间隔，测试可注入固定时间），
    /// 返回本轮应发提醒（0 或多个）。
    public mutating func evaluate(devices: [BluetoothDeviceBattery], now: Date = Date()) -> [Trigger] {
        var currentIDs = Set<String>()
        var toAlert: [Trigger] = []
        for device in devices {
            let key = BatteryAlertNotification.normalizedDeviceID(device.id)
            currentIDs.insert(key)
            // 断连即清状态：重连后从零计（电量再低也要重新连续跌破才提醒）
            guard device.connected, let percent = device.batteryPercent else {
                clearState(key)
                continue
            }
            let threshold = overrides[key] ?? defaultThreshold
            if percent >= threshold + resetHysteresis {
                // 回升越线：重置并允许下次再触发
                streaks[key] = 0
                lastAlertAt[key] = nil
                continue
            }
            guard percent <= threshold else { continue } // 阈值区间内不动

            // 已提醒过：仅当设置了重复间隔且已到时间，才再次提醒
            if let last = lastAlertAt[key] {
                guard alertRepeatInterval > 0,
                      now.timeIntervalSince(last) >= alertRepeatInterval else { continue }
                lastAlertAt[key] = now
                toAlert.append(Trigger(device: device, threshold: threshold))
                continue
            }
            let streak = (streaks[key] ?? 0) + 1
            streaks[key] = streak
            if streak >= consecutive {
                lastAlertAt[key] = now
                streaks[key] = 0
                toAlert.append(Trigger(device: device, threshold: threshold))
            }
        }
        // 快照里消失的设备同样清状态
        for key in streaks.keys where !currentIDs.contains(key) { clearState(key) }
        for key in lastAlertAt.keys where !currentIDs.contains(key) { clearState(key) }
        return toAlert
    }

    /// 设备断开后清掉它的状态（外部主动调；evaluate 内部对断连/消失设备同样清理）。
    public mutating func reset(deviceID: String) {
        clearState(BatteryAlertNotification.normalizedDeviceID(deviceID))
    }

    private mutating func clearState(_ key: String) {
        streaks[key] = nil
        lastAlertAt[key] = nil
    }
}
