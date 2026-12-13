import Foundation

/// 蓝牙电量监控运行时：按设置轮询电量 → 提醒引擎 → 系统通知。
///
/// 性能：
/// - 电量提醒**关闭时完全不工作**（无线程唤醒、无蓝牙调用）——applySettings 负责启停。
/// - 开启时每 pollIntervalSeconds 在后台串行队列读一次；定时器带宽限（leeway），
///   允许系统合并唤醒以省电。
/// - 所有状态只在串行队列上读写，无锁；已停用后在途的定时器回调直接返回，不触碰蓝牙。
/// 安全：
/// - 通知标识按设备固定，系统自动替换不堆积；设备回升/改阈值/关闭时撤下旧通知。
/// - 日志只记条数/状态，**不记设备名与地址**（设备名属用户数据）。
/// 副作用（读取/通知/定时器/日志）全部经协议或闭包注入，单测用 spy/stub。
final class BluetoothBatteryMonitor {

    private let reader: BluetoothBatteryReading
    private let notifier: BatteryAlertNotifying
    private let scheduler: PollScheduler
    private let log: (String) -> Void
    private let queue: DispatchQueue
    /// 系统设置蓝牙页读取器工厂（App 注入 AX 实现；单测注入桩或 nil）。
    private let pageReaderFactory: () -> BluetoothPageBatteryReading?

    // 以下状态只在 queue 上读写。
    private var timerHandle: PollSchedulerHandle?
    private var timerInterval: Double = 0
    private var engine: BatteryAlertEngine?
    private var settings = ReminderSettingsState()
    private var notifiedIDs: Set<String> = []
    /// 实验性「系统页面读取」会话；nil = 未开启。
    private var pageReader: BluetoothPageBatteryReading?

    /// 轮询间隔下限：再小的设置也按此执行（防 0 间隔空转）。
    static let minPollIntervalSeconds: Double = 5

    init(reader: BluetoothBatteryReading,
         notifier: BatteryAlertNotifying,
         queue: DispatchQueue = DispatchQueue(label: "com.zp.shengshoubuying.battery-monitor",
                                               qos: .utility),
         scheduler: @escaping PollScheduler = DispatchPollScheduler.schedule,
         log: @escaping (String) -> Void = DiagLog.write,
         pageReaderFactory: @escaping () -> BluetoothPageBatteryReading? = { nil }) {
        self.reader = reader
        self.notifier = notifier
        self.queue = queue
        self.scheduler = scheduler
        self.log = log
        self.pageReaderFactory = pageReaderFactory
    }

    /// 应用新设置（线程安全，可反复调用）。
    /// 关 → 停止一切并撤下旧通知；开 → 立即读一次并按间隔轮询；
    /// 阈值变化 → 重建引擎（提醒状态从零计）；仅间隔变化 → 只重建定时器。
    func applySettings(_ new: ReminderSettingsState) {
        queue.async { [self] in applySettingsLocked(new) }
    }

    /// 异步取一份设备快照（采集在后台，completion 回主线程）——设置面板展示用。
    /// 不依赖提醒开关：提醒关闭时也能查看电量。
    func fetchSnapshot(_ completion: @escaping ([BluetoothDeviceBattery]) -> Void) {
        queue.async { [reader] in
            let snapshot = reader.snapshot()
            DispatchQueue.main.async { completion(snapshot) }
        }
    }

    func stop() {
        queue.async { [self] in
            stopLocked()
            disablePageReaderLocked()
            engine = nil
            settings = ReminderSettingsState()
        }
    }

    /// 同步停止（App 退出时用）：等待队列内清理完成，保证系统设置窗口位置被还原。
    func stopSynchronously() {
        queue.sync {
            stopLocked()
            disablePageReaderLocked()
            engine = nil
            settings = ReminderSettingsState()
        }
    }

    /// 等待队列上已排队的任务全部执行完（单测同步用）。
    func drain() {
        queue.sync {}
    }

    /// 生效的轮询间隔：非有限数 / 低于下限 → 默认值。
    static func effectiveInterval(_ seconds: Double) -> Double {
        (seconds.isFinite && seconds >= minPollIntervalSeconds)
            ? seconds : ReminderSettingsState().pollIntervalSeconds
    }

    /// 生效的提醒阈值：夹到 1…99（越界配置不得让引擎「永不提醒」或「全部提醒」）。
    static func effectiveThreshold(_ threshold: Int) -> Int {
        min(max(threshold, 1), 99)
    }

    /// 生效的单设备阈值表：过滤越界值并归一化键。
    static func effectiveOverrides(_ raw: [String: Int]) -> [String: Int] {
        var result: [String: Int] = [:]
        for (key, value) in raw {
            result[BatteryAlertNotification.normalizedDeviceID(key)] = min(max(value, 1), 99)
        }
        return result
    }

    // MARK: - 队列内实现

    private func applySettingsLocked(_ new: ReminderSettingsState) {
        // 按设备开启：没有任何设备开启时完全不工作
        let wasEnabled = settings.hasAnyEnabledDevice
        let threshold = Self.effectiveThreshold(new.batteryThreshold)
        let overrides = Self.effectiveOverrides(new.perDeviceThresholds)
        let repeatInterval = max(0, new.alertRepeatIntervalSeconds)
        let thresholdChanged = engine != nil
            && (engine?.defaultThreshold != threshold
                || engine?.overridesSnapshot != overrides
                || engine?.alertRepeatInterval != repeatInterval)
        let enabledSetChanged = new.alertEnabledDeviceIDs != settings.alertEnabledDeviceIDs
        settings = new
        // 页面读取是「设备列表的数据来源」，独立于提醒开关：
        // 即使没有任何设备开启提醒，面板也要能显示第三方设备电量。
        updatePageReaderLocked(enabled: new.systemPageBatteryReadingEnabled)

        guard new.hasAnyEnabledDevice else {
            if wasEnabled {
                stopLocked()
                withdrawAllLocked()
                log("BatteryMonitor: stopped")
            }
            engine = nil
            return
        }

        if !wasEnabled || thresholdChanged || enabledSetChanged {
            // 阈值/启用集合变化：撤下旧通知并按新配置重建（提醒状态从零计）
            if thresholdChanged || enabledSetChanged { withdrawAllLocked() }
            engine = BatteryAlertEngine(defaultThreshold: threshold,
                                        alertRepeatInterval: repeatInterval,
                                        overrides: overrides)
            if !wasEnabled { log("BatteryMonitor: started") }
        }

        let interval = Self.effectiveInterval(new.pollIntervalSeconds)
        if timerHandle == nil || timerInterval != interval {
            startTimerLocked(interval: interval)
        }
    }

    /// 启停「系统设置蓝牙页读取」（实验性）：开启时挂上 AX 兜底来源，
    /// 关闭时摘除并还原系统设置窗口位置。读取器只在开启期间存在。
    private func updatePageReaderLocked(enabled: Bool) {
        guard let provider = reader as? BluetoothPageBatteryProviding else { return }
        if enabled {
            guard pageReader == nil else { return }
            guard let made = pageReaderFactory() else { return }
            pageReader = made
            provider.pageBatteryProvider = { [weak self] in
                self?.pageReader?.readBatteries() ?? [:]
            }
            log("BatteryMonitor: system page reading enabled")
        } else {
            guard pageReader != nil else { return }
            provider.pageBatteryProvider = nil
            pageReader?.stop()
            pageReader = nil
            log("BatteryMonitor: system page reading disabled")
        }
    }

    private func disablePageReaderLocked() {
        (reader as? BluetoothPageBatteryProviding)?.pageBatteryProvider = nil
        pageReader?.stop()
        pageReader = nil
    }

    private func startTimerLocked(interval: Double) {        stopLocked()
        // fire 再跳回 queue：状态机只在队列上跑（生产中定时器本就在 queue 上，此跳转零成本）
        timerHandle = scheduler(queue, interval) { [weak self] in
            self?.queue.async { self?.pollLocked() }
        }
        timerInterval = interval
    }

    private func stopLocked() {
        timerHandle?.cancel()
        timerHandle = nil
        timerInterval = 0
    }

    private func pollLocked() {
        // 已停用（定时器已取消但仍有在途回调）：不触碰蓝牙
        guard var current = engine else { return }
        let devices = reader.snapshot()
        // 只评估该设备已开启提醒的项；未开启设备的引擎状态会被自动清空
        let monitored = devices.filter { settings.isAlertEnabled(for: $0.id) }
        let triggers = current.evaluate(devices: monitored, now: Date())
        engine = current

        for trigger in triggers {
            postAlertLocked(for: trigger.device, threshold: trigger.threshold)
        }
        if !triggers.isEmpty {
            log("BatteryMonitor: alerted \(triggers.count) device(s)")
        }
        withdrawRecoveredLocked(devices: monitored, engine: current)
    }

    private func postAlertLocked(for device: BluetoothDeviceBattery, threshold: Int) {
        let body = BatteryAlertNotification.body(for: device, threshold: threshold)
        guard !body.isEmpty else { return }
        let identifier = BatteryAlertNotification.identifier(for: device.id)
        notifier.postAlert(identifier: identifier,
                           title: BatteryAlertNotification.title, body: body)
        notifiedIDs.insert(identifier)
    }

    /// 设备回升到「自身阈值 + 滞回」以上：撤下它的旧通知并解除已提醒记录。
    private func withdrawRecoveredLocked(devices: [BluetoothDeviceBattery], engine: BatteryAlertEngine) {
        guard !notifiedIDs.isEmpty else { return }
        let recovered = Set(devices.filter { device in
            guard let percent = device.batteryPercent else { return false }
            return percent >= engine.threshold(for: device.id) + engine.resetHysteresis
        }.map { BatteryAlertNotification.identifier(for: $0.id) })
        withdraw(recovered)
    }

    private func withdrawAllLocked() {
        withdraw(notifiedIDs)
    }

    private func withdraw(_ identifiers: Set<String>) {
        let targets = notifiedIDs.intersection(identifiers)
        guard !targets.isEmpty else { return }
        notifier.withdrawAlerts(identifiers: Array(targets))
        notifiedIDs.subtract(targets)
    }
}

// MARK: - 生产定时器（GCD）

enum DispatchPollScheduler {

    static func schedule(queue: DispatchQueue, interval: Double,
                         fire: @escaping () -> Void) -> PollSchedulerHandle {
        let source = DispatchSource.makeTimerSource(queue: queue)
        // 立即触发一次，之后按间隔重复；宽限 = 间隔的 10%，允许系统合并唤醒（省电）。
        let leeway = Int(max(1, interval * 0.1))
        source.schedule(deadline: .now(), repeating: interval, leeway: .seconds(leeway))
        source.setEventHandler(handler: fire)
        source.resume()
        return DispatchPollHandle(source: source)
    }
}

/// GCD 定时源句柄：cancel 幂等（关闭/重启路径可能重复触发）；取消前先摘掉事件处理器断开引用。
private final class DispatchPollHandle: PollSchedulerHandle {

    private let source: DispatchSourceTimer
    private var cancelled = false

    init(source: DispatchSourceTimer) {
        self.source = source
    }

    func cancel() {
        guard !cancelled else { return }
        cancelled = true
        source.setEventHandler {}
        source.cancel()
    }
}
