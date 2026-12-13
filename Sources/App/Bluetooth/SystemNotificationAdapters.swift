import Foundation
import UserNotifications

/// 通知副作用的生产实现：桥接 UNUserNotificationCenter。
/// 投递失败只记错误码，不记内容（正文含设备名——用户数据不入日志）。
final class SystemBatteryAlertNotifier: BatteryAlertNotifying {

    private let center = UNUserNotificationCenter.current()
    /// 授权状态只记一次（诊断「提醒没弹出来」：区分权限被拒与投递失败）。
    private var loggedAuthorization = false

    func postAlert(identifier: String, title: String, body: String) {
        logAuthorizationStatusIfNeeded()
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil)) { error in
            if let error {
                DiagLog.write("BatteryMonitor: notification failed (\((error as NSError).code))")
            }
        }
    }

    func withdrawAlerts(identifiers: [String]) {
        center.removeDeliveredNotifications(withIdentifiers: identifiers)
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
    }

    private func logAuthorizationStatusIfNeeded() {
        guard !loggedAuthorization else { return }
        loggedAuthorization = true
        center.getNotificationSettings { settings in
            DiagLog.write("BatteryMonitor: notification authorization=\(settings.authorizationStatus.rawValue)")
        }
    }
}

/// 通知权限交互的生产实现（设置面板注入）。回调统一回主线程。
final class SystemReminderNotificationAuthorizer: ReminderNotificationAuthorizing {

    func loadStatus(_ completion: @escaping (ReminderNotificationAuthorizationStatus) -> Void) {
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            let status: ReminderNotificationAuthorizationStatus
            switch settings.authorizationStatus {
            case .authorized, .provisional, .ephemeral:
                status = .allowed
            case .denied:
                status = .denied
            case .notDetermined:
                status = .notDetermined
            @unknown default:
                status = .notDetermined
            }
            DispatchQueue.main.async { completion(status) }
        }
    }

    func requestAuthorization(_ completion: @escaping (Bool) -> Void) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, _ in
            DispatchQueue.main.async { completion(granted) }
        }
    }
}
