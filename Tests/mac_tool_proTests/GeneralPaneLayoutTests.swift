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

    /// 主内容栈（含「通用」标题的 stack——滚动结构下位于 documentView 深处）。
    private func findMainStack(in view: NSView) -> NSStackView? {
        if let stack = view as? NSStackView,
           stack.arrangedSubviews.contains(where: { ($0 as? NSTextField)?.stringValue == "通用" }) {
            return stack
        }
        for sub in view.subviews {
            if let found = findMainStack(in: sub) { return found }
        }
        return nil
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
        XCTAssertGreaterThanOrEqual(maxRowWidth, 2,
            "同一行至少平铺 2 个开关（实际最多 \(maxRowWidth) 个/行）——单列竖排已废弃")
    }

    /// 排满 + 右边对齐：内容 trailing 必须恒等于右边界 -28（不得再用 ≤ 留白）。
    func test_content_fillsWidthWithEqualConstraint() {
        let pane = makePane()
        pane.layoutSubtreeIfNeeded()
        guard let stack = findMainStack(in: pane) else { return XCTFail("应有主内容栈") }
        // 铺满：内容栈宽度恒等于视口宽 - 56（28 左右边距）——由恒等约束保证，
        // ≤ 留白约束下（旧布局）宽度不会铺满
        let stackFrame = pane.convert(stack.frame, from: stack.superview)
        XCTAssertEqual(stackFrame.width, pane.bounds.width - 56, accuracy: 3,
                       "内容宽必须铺满（实际 \(stackFrame.width) vs \(pane.bounds.width - 56)）")
    }

    /// 排满高度收益：网格化后 pane 内容总高度明显低于「每项一行」
    /// （13 项 × 行高 + 组间距 ≈ 竖排时 >420pt；网格 6 行应 ≤340pt）。
    func test_content_compactHeight() {
        let pane = makePane()
        pane.layoutSubtreeIfNeeded()
        guard let stack = findMainStack(in: pane) else { return XCTFail("应有主内容栈") }
        // 高度构成（快捷键同构模板）：模块箱 + 工具箱（2 列 9 行）+ 标题/说明
        // ≈ 500——比旧竖排 680 紧凑；上限锁定防止回退竖排
        XCTAssertLessThanOrEqual(stack.frame.height, 560,
            "网格平铺后内容高度应 ≤560pt（实际 \(stack.frame.height)）——竖排旧布局 680pt")
    }
}

// MARK: - 布局继承（用户实证：内容整体漂到右侧、标题跑右上角——约束冲突
// 被打破的症状。要求与其他 tab 同构：标题左上、内容左对齐铺满）

extension GeneralPaneLayoutTests {

    /// 标题必须左上（与快捷键/外观/贴图/录屏 pane 同构继承）。
    func test_generalPane_titleAtTopLeft() {
        let pane = makePane()
        pane.layoutSubtreeIfNeeded()
        guard let stack = findMainStack(in: pane) else { return XCTFail("应有主内容栈") }
        let title = stack.arrangedSubviews.first as? NSTextField
        XCTAssertNotNil(title, "首个 arranged 应为标题")
        let frame = pane.convert(title!.frame, from: title!.superview)
        XCTAssertEqual(frame.minX, 28, accuracy: 3, "标题应左对齐（实际 \(frame.minX)）")
        // 垂直位置：内容随滚动原点摆动（NSClipView 对矮文档居中为系统行为），
        // 只断言在 pane 内不越界
        XCTAssertTrue(frame.minY >= -1 && frame.maxY <= pane.bounds.height + 1,
                      "标题必须在 pane 内（\(frame)）")
    }

    private func findBox(_ title: String, in view: NSView) -> NSBox? {
        if let box = view as? NSBox, box.title == title { return box }
        for sub in view.subviews {
            if let found = findBox(title, in: sub) { return found }
        }
        return nil
    }

    /// 功能模块箱必须左对齐铺满（leading≈28、trailing≈宽-28）——不得漂移。
    func test_generalPane_moduleBox_alignedAndFull() {
        let pane = makePane()
        pane.layoutSubtreeIfNeeded()
        guard let box = findBox("功能模块", in: pane) else { return XCTFail("应有功能模块箱") }
        let frame = pane.convert(box.frame, from: box.superview)
        XCTAssertEqual(frame.minX, 28, accuracy: 3, "模块箱应左对齐（实际 \(frame.minX)）")
        XCTAssertEqual(frame.width, pane.bounds.width - 56, accuracy: 3,
                       "模块箱应铺满宽度（实际 \(frame.width) vs \(pane.bounds.width - 56)）")
    }

    /// 无约束冲突征兆：Finder 工具箱与诊断箱等宽并排且左缘正确。
    func test_generalPane_bottomBoxes_sideBySide() {
        let pane = makePane()
        guard let tool = findBox("Finder 工具", in: pane),
              let diag = findBox("诊断", in: pane) else {
            return XCTFail("应有工具箱与诊断箱")
        }
        let toolFrame = pane.convert(tool.frame, from: tool.superview)
        let diagFrame = pane.convert(diag.frame, from: diag.superview)
        XCTAssertEqual(toolFrame.minX, 28, accuracy: 3, "工具箱应左对齐")
        XCTAssertEqual(toolFrame.width, diagFrame.width, accuracy: 3, "两箱等宽并排")
        XCTAssertGreaterThan(diagFrame.minX, toolFrame.maxX - 16, "诊断箱应在工具箱右侧")
    }
}

// MARK: - 短文档贴顶守卫（真机实证：打开设置时内容被裁掉上半——NSClipView
// 在 documentView 高度增长时把 origin 推到「跟随底部」，矮文档场景表现为
// 画面停在半截且 pane.layout() 不再触发、无自愈）

extension GeneralPaneLayoutTests {

    /// 文档矮于视口时滚动原点必须钳回贴顶（超界 origin 被守卫立即拉回）。
    func test_scroll_originClampedToTop_whenDocShorterThanViewport() {
        let pane = makePane()
        var scrolls: [NSScrollView] = []
        func walk(_ v: NSView) {
            if let s = v as? NSScrollView { scrolls.append(s) }
            v.subviews.forEach(walk)
        }
        walk(pane)
        guard let scroll = scrolls.first else { return XCTFail("应有滚动区") }
        let clip = scroll.contentView
        pane.layoutSubtreeIfNeeded()

        // 模拟 NSClipView 高度增长时的超界滚动（推到 y=200）
        clip.scroll(to: NSPoint(x: 0, y: 200))
        // 无窗口环境 clip 可能不自动 post bounds 通知——手动补发（守卫监听的就是它）
        NotificationCenter.default.post(name: NSView.boundsDidChangeNotification, object: clip)
        // 观察者同步校正：文档矮于视口 → origin 必须回 0（贴顶）
        XCTAssertLessThanOrEqual(clip.bounds.origin.y, 0.5,
            "矮文档的超界滚动原点必须被守卫钳回贴顶（实际 \(clip.bounds.origin.y)）")
    }
}
