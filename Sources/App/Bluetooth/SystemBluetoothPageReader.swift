import AppKit
import ApplicationServices

/// 系统设置蓝牙页读取（实验性）：macOS 不向第三方 App 提供 BLE HID 电量，
/// 唯一可见来源是 Apple 自己的蓝牙设置页。本类用**辅助功能（AX）**读取该页面文本。
///
/// 为什么不用截屏 + OCR：同一页面 AX 树里已有精确字符串（「已连接 - 88%」），
/// AX 无识别误差、不需要屏幕录制权限、不接触像素（隐私面更小）、CPU 更低。
///
/// 行为与约束：
/// - 后台启动系统设置（`open -g`，不抢焦点）；已在运行则直接复用；
/// - 用 AX 点侧栏「蓝牙」并等待「我的设备」区出现；
/// - 把该窗口移到屏幕外常驻，避免遮挡视线；`stop()` 时还原位置；
/// - 只读文本，不截屏；设备名属用户数据，**不写日志**；
/// - 所有 AX 调用设 1 秒消息超时，系统无响应时快速失败而不是卡住监控队列。
final class SystemBluetoothPageReader: BluetoothPageBatteryReading {

    private let settingsBundleID = "com.apple.systempreferences"
    /// 首次移出屏幕时记录的原始位置（仅本进程会话内有效）。
    private var savedOrigin: CGPoint?
    private weak var trackedWindow: AXUIElement?
    /// 上次状态（日志去重：轮询期间只在状态变化时写一行，避免刷屏）。
    private var lastStatus: String?

    /// 读取页面上的「设备名 → 电量」。阻塞调用（AX 往返），必须在后台队列调用。
    /// 任一环节失败返回空表（调用方保持「电量未知」）。
    func readBatteries() -> [String: Int] {
        // 锁屏时 AX 对其他 App 一律返回 cannotComplete（实测 kAXErrorCannotComplete），
        // 直接跳过：不启动窗口、不刷日志，解锁后下一轮自动恢复。
        guard !isScreenLocked() else {
            report("locked")
            return [:]
        }
        guard let app = ensureSettingsRunning() else {
            report("settings app unavailable")
            return [:]
        }
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(axApp, 1.0)
        guard let window = firstWindow(of: axApp), isRealWindow(window) else {
            report("no window")
            return [:]
        }
        AXUIElementSetMessagingTimeout(window, 1.0)

        if !isBluetoothPage(window) {
            guard openBluetoothPage(window) else {
                report("navigation failed")
                return [:]
            }
        }
        moveOffscreenIfNeeded(window)
        let parsed = BluetoothPageBatteryParsing.parse(collectTexts(window))
        report("ok \(parsed.count) device(s)")
        return parsed
    }

    /// 状态日志去重（只记状态与数量，不记设备名）。
    private func report(_ status: String) {
        guard status != lastStatus else { return }
        lastStatus = status
        DiagLog.write("PageRead: \(status)")
    }

    private func isScreenLocked() -> Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return (session["CGSSessionScreenIsLocked"] as? Bool) ?? false
    }

    /// AX 在异常状态下会把应用元素本身当作窗口返回（role=AXApplication）——必须识别并拒绝。
    private func isRealWindow(_ element: AXUIElement) -> Bool {
        (attribute(element, kAXRoleAttribute) as? String) == kAXWindowRole
    }

    /// 还原窗口位置（功能关闭 / App 退出时调用）。
    func stop() {
        guard let origin = savedOrigin, let window = trackedWindow else { return }
        var point = origin
        if let value = AXValueCreate(.cgPoint, &point) {
            _ = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value)
        }
        savedOrigin = nil
        trackedWindow = nil
    }

    // MARK: - 启动与导航

    private func ensureSettingsRunning() -> NSRunningApplication? {
        if let running = NSRunningApplication.runningApplications(withBundleIdentifier: settingsBundleID).first {
            return running
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        // -g：不激活（不抢用户焦点）
        process.arguments = ["-g", "-b", settingsBundleID]
        try? process.run()
        process.waitUntilExit()
        for _ in 0..<24 {
            if let running = NSRunningApplication.runningApplications(withBundleIdentifier: settingsBundleID).first {
                return running
            }
            Thread.sleep(forTimeInterval: 0.25)
        }
        return nil
    }

    private func firstWindow(of app: AXUIElement) -> AXUIElement? {
        for _ in 0..<20 {
            if let windows = attribute(app, kAXWindowsAttribute) as? [AXUIElement],
               let window = windows.first {
                return window
            }
            Thread.sleep(forTimeInterval: 0.25)
        }
        return nil
    }

    private func isBluetoothPage(_ window: AXUIElement) -> Bool {
        find(window) { text($0).contains("我的设备") || text($0).contains("My Devices") } != nil
    }

    private func openBluetoothPage(_ window: AXUIElement) -> Bool {
        let candidates = ["蓝牙", "Bluetooth"]
        guard let button = find(window, { element in
            guard (attribute(element, kAXRoleAttribute) as? String) == kAXButtonRole else { return false }
            let label = text(element)
            return candidates.contains { label.contains($0) }
        }) else { return false }
        _ = AXUIElementPerformAction(button, kAXPressAction as CFString)
        for _ in 0..<20 {
            if isBluetoothPage(window) { return true }
            Thread.sleep(forTimeInterval: 0.25)
        }
        return false
    }

    /// 窗口移到屏幕外常驻（用户看不见，但仍渲染、AX 可读——实测最小化会让 AX 内容为空）。
    private func moveOffscreenIfNeeded(_ window: AXUIElement) {
        guard savedOrigin == nil else { return }
        var originRef: AnyObject?
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &originRef) == .success,
              let originRef else { return }
        var origin = CGPoint.zero
        guard AXValueGetValue(originRef as! AXValue, .cgPoint, &origin) else { return }
        var offscreen = CGPoint(x: -4000, y: -4000)
        guard let value = AXValueCreate(.cgPoint, &offscreen),
              AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value) == .success else {
            return
        }
        savedOrigin = origin
        trackedWindow = window
    }

    // MARK: - AX 基础

    private func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
        var value: AnyObject?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    private func children(_ element: AXUIElement) -> [AXUIElement] {
        (attribute(element, kAXChildrenAttribute) as? [AXUIElement]) ?? []
    }

    /// 元素的可读文本（标题/值/描述任一，用于导航匹配与解析）。
    private func text(_ element: AXUIElement) -> String {
        let parts = [kAXTitleAttribute, kAXValueAttribute, kAXDescriptionAttribute]
            .compactMap { attribute(element, $0) as? String }
        return parts.joined(separator: " ")
    }

    private func find(_ element: AXUIElement, depth: Int = 0,
                      _ predicate: (AXUIElement) -> Bool) -> AXUIElement? {
        if predicate(element) { return element }
        guard depth < 40 else { return nil }
        for child in children(element) {
            if let match = find(child, depth: depth + 1, predicate) { return match }
        }
        return nil
    }

    private func collectTexts(_ element: AXUIElement, depth: Int = 0, into texts: inout [String]) {
        guard depth < 40 else { return }
        let value = text(element).trimmingCharacters(in: .whitespacesAndNewlines)
        if !value.isEmpty { texts.append(value) }
        for child in children(element) { collectTexts(child, depth: depth + 1, into: &texts) }
    }

    private func collectTexts(_ element: AXUIElement) -> [String] {
        var texts: [String] = []
        collectTexts(element, into: &texts)
        return texts
    }
}
