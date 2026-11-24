import XCTest
import AppKit

/// TDD: 通用页排版（用户验收：功能不能一行一个竖排到底——右侧全空、整体太高。
/// 要求平铺成网格、右边对齐、排满面板宽度）。
final class GeneralPaneLayoutTests: XCTestCase {

    private func makePane() -> GeneralSettingsPaneView {
        let defaults = UserDefaults(suiteName: "GeneralPaneLayoutTests.\(UUID().uuidString)")!
        defaults.removePersistentDomain(forName: "GeneralPaneLayoutTests.\(UUID().uuidString)")
        let registry = AppModuleRegistry(
            hotkeyManager: HotkeyManager(registrar: FakeHotkeyRegistrar()),
            configDefaults: defaults
        )
        let pane = GeneralSettingsPaneView(moduleRegistry: registry)
        pane.frame = NSRect(x: 0, y: 0, width: 640, height: 600)
        pane.layoutSubtreeIfNeeded()
        return pane
    }

    private func allCheckboxes(in view: NSView) -> [NSButton] {
        var result: [NSButton] = []
        func walk(_ v: NSView) {
            if let b = v as? NSButton, b.identifier != nil, b.title.count > 0 {
                result.append(b)   // 模块/工具 checkbox 都带 identifier（诊断按钮无）
            }
            v.subviews.forEach(walk)
        }
        walk(view)
        return result
    }

    /// 平铺：同一水平线上（±3pt）至少有 3 个功能 checkbox——多列网格而非单列竖排。
    func test_moduleControls_tiledInMultipleColumns() {
        let pane = makePane()
        let boxes = allCheckboxes(in: pane)
        XCTAssertGreaterThanOrEqual(boxes.count, 13, "应有 13 个功能模块开关")

        let frames = boxes.map { pane.convert($0.frame, from: $0.superview) }
        // 分行（按 y 聚类）
        var rows: [[CGRect]] = []
        for f in frames.sorted(by: { $0.maxY > $1.maxY }) {
            if var row = rows.last, abs(row[0].maxY - f.maxY) < 3 {
                row.append(f); rows[rows.count - 1] = row
            } else {
                rows.append([f])
            }
        }
        let maxRowWidth = rows.map(\.count).max() ?? 0
        XCTAssertGreaterThanOrEqual(maxRowWidth, 3,
            "同一行至少平铺 3 个开关（实际最多 \(maxRowWidth) 个/行）——单列竖排已废弃")
    }

    /// 排满 + 右边对齐：内容 trailing 必须恒等于右边界 -28（不得再用 ≤ 留白）。
    func test_content_fillsWidthWithEqualConstraint() {
        let pane = makePane()
        // 找主内容栈（leading 28 的 NSStackView）
        let stacks = pane.subviews.compactMap { $0 as? NSStackView }
        guard let stack = stacks.first else { return XCTFail("应有主内容栈") }
        // 铺满：内容栈宽度恒等于 pane 宽 - 56（28 左右边距）——由恒等约束保证，
        // ≤ 留白约束下（旧布局）宽度不会铺满
        pane.layoutSubtreeIfNeeded()
        let stackFrame = stack.frame
        XCTAssertEqual(stackFrame.width, pane.bounds.width - 56, accuracy: 3,
                       "内容宽必须铺满（实际 \(stackFrame.width) vs \(pane.bounds.width - 56)）")
    }

    /// 排满高度收益：网格化后 pane 内容总高度明显低于「每项一行」
    /// （13 项 × 行高 + 组间距 ≈ 竖排时 >420pt；网格 6 行应 ≤340pt）。
    func test_content_compactHeight() {
        let pane = makePane()
        let stacks = pane.subviews.compactMap { $0 as? NSStackView }
        guard let stack = stacks.first else { return XCTFail("应有主内容栈") }
        pane.layoutSubtreeIfNeeded()
        XCTAssertLessThanOrEqual(stack.frame.height, 360,
            "网格平铺后内容高度应 ≤360pt（实际 \(stack.frame.height)）——竖排旧布局约 >420pt")
    }
}
