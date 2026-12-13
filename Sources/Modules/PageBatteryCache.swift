import Foundation

/// 系统设置蓝牙页电量的缓存：AX 读取单次约 175ms，而设备列表每 5 秒刷新一次，
/// 必须限频——同一份页面数据在 TTL 内复用，过期才重新读取。
public struct PageBatteryCache {

    public let ttl: TimeInterval
    private var values: [String: Int] = [:]
    private var loadedAt: Date?

    public init(ttl: TimeInterval = 60) {
        self.ttl = ttl
    }

    /// 取页面电量：未加载或已过期时调用 `load` 重新读取，否则直接返回缓存。
    public mutating func values(now: Date, load: () -> [String: Int]) -> [String: Int] {
        if let loadedAt, now.timeIntervalSince(loadedAt) < ttl {
            return values
        }
        values = load()
        loadedAt = now
        return values
    }

    /// 关闭页面读取时清空（避免下次开启沿用旧值）。
    public mutating func clear() {
        values = [:]
        loadedAt = nil
    }
}
