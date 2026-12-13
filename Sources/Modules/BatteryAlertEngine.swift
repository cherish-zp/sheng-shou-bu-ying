import Foundation

/// 低电量提醒引擎（Stats checkDouble 模式）：
/// - 「连续 consecutive 次读数 ≤ threshold」才触发（防单次抖动）
/// - 触发后进入已提醒态，不再重复提醒
/// - 回升越过 threshold + hysteresis 才重新武装（避免阈值附近反复触发）
/// - 电量 nil（读不到）的设备不参与提醒
public struct BatteryAlertEngine {

    /// 每设备状态：连续跌破计数 + 已提醒标记。
    private var streaks: [String: Int] = [:]
    private var alerted: [String: Bool] = [:]

    public let threshold: Int
    public let consecutive: Int
    public let resetHysteresis: Int

    public init(threshold: Int, consecutive: Int = 2, resetHysteresis: Int = 5) {
        self.threshold = threshold
        self.consecutive = consecutive
        self.resetHysteresis = resetHysteresis
    }

    /// 输入一轮设备快照，返回本轮应发提醒的设备（0 或多个）。
    public mutating func evaluate(devices: [BluetoothDeviceBattery]) -> [BluetoothDeviceBattery] {
        var currentIDs = Set<String>()
        var toAlert: [BluetoothDeviceBattery] = []
        for device in devices {
            currentIDs.insert(device.id)
            // 断连即清状态：重连后从零计（电量再低也要重新连续跌破才提醒）
            guard device.connected, let percent = device.batteryPercent else {
                streaks[device.id] = nil
                alerted[device.id] = nil
                continue
            }
            if percent >= threshold + resetHysteresis {
                // 回升越线：重置并允许下次再触发
                streaks[device.id] = 0
                alerted[device.id] = nil
                continue
            }
            if alerted[device.id] == true { continue }   // 已提醒态：不再重复
            guard percent <= threshold else { continue } // 阈值区间内不动
            let streak = (streaks[device.id] ?? 0) + 1
            streaks[device.id] = streak
            if streak >= consecutive {
                alerted[device.id] = true
                streaks[device.id] = 0
                toAlert.append(device)
            }
        }
        // 快照里消失的设备（断开且未再出现在枚举里）同样清状态
        for id in streaks.keys where !currentIDs.contains(id) {
            streaks[id] = nil
            alerted[id] = nil
        }
        for id in alerted.keys where !currentIDs.contains(id) {
            streaks[id] = nil
            alerted[id] = nil
        }
        return toAlert
    }

    /// 设备断开后清掉它的状态（外部主动调；evaluate 内部对断连/消失设备同样清理）。
    public mutating func reset(deviceID: String) {
        streaks[deviceID] = nil
        alerted[deviceID] = nil
    }
}
