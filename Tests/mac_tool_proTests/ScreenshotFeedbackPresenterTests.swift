import XCTest
import AppKit

/// TDD: 截图反馈 Toast 必须自动消失（真机实证：「已复制到剪贴板」面板弹出后
/// 永驻桌面不消失）。根因有二：
/// 1. dismiss 的 completion 读 `alphaValue == 0` 做守卫——macOS 26 上动画可能
///    被系统跳过、alpha 停在 1，orderOut 永不执行（同族 bug 已在 CopyToastPresenter
///    修复过、真机实证屏上堆积 alpha=1 面板；本类独立实现漏掉了该修复）；
/// 2. 每次重建面板：连续两次复制时（diag.log 06:13:29/06:13:37 相隔 8s）旧面板
///    的 hideWorkItem 被取消、引用被覆盖，成为 alpha=1 的孤儿永驻屏幕。
final class ScreenshotFeedbackPresenterTests: XCTestCase {

    /// 屏上所有 Toast 面板（borderless NSPanel、高 44、level=screenSaver+3）。
    private func toastPanels() -> [NSPanel] {
        let level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 3)
        return NSApp.windows.compactMap { window in
            guard let panel = window as? NSPanel,
                  panel.styleMask.contains(.borderless),
                  abs(panel.frame.height - 44) < 0.5,
                  panel.level == level else { return nil }
            return panel
        }
    }

    private func residualToasts() -> [NSPanel] {
        toastPanels().filter { $0.isVisible || $0.alphaValue > 0.01 }
    }

    override func tearDown() {
        super.tearDown()
        // 关闭残留面板，避免污染后续测试（已 orderOut 的窗口仍挂在 NSApp.windows）
        for panel in toastPanels() { panel.close() }
    }

    /// 单次展示：淡入 0.18 + 停留 1.6 + 淡出 0.28 ≈ 2.06s 后必须消失。
    func test_toast_autoDismissesAfterVisibleDuration() {
        let presenter = ScreenshotFeedbackPresenter()
        presenter.showCopied()

        let done = expectation(description: "toast 完整淡出")
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) { done.fulfill() }
        wait(for: [done], timeout: 6)

        let residual = residualToasts()
        XCTAssertTrue(residual.isEmpty,
                      "Toast 必须自动消失（残留 \(residual.count) 个可见/半透明面板）")
    }

    /// 连续展示：第一个 Toast 不得成为孤儿永驻屏幕（真机场景：连续两次复制）。
    func test_consecutiveShows_noOrphanPanelRemains() {
        let presenter = ScreenshotFeedbackPresenter()
        presenter.showCopied()

        let done = expectation(description: "第二次展示 + 完整淡出")
        // 0.3s（首个 Toast 已淡入完成）后再次复制——旧面板此刻应被顶替退场
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { presenter.showCopied() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { done.fulfill() }
        wait(for: [done], timeout: 6)

        let residual = residualToasts()
        XCTAssertTrue(residual.isEmpty,
                      "连续展示后不得残留任何 Toast 面板（实际残留 \(residual.count) 个）")
    }
}
