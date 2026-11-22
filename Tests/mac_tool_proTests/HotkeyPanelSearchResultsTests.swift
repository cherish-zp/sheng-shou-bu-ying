import XCTest
import AppKit

/// TDD: F1 面板搜索结果浮层（用户实证：浮层出现在左下角、白底刺眼）。
/// 根因：浮层只钉了宽度、没有任何位置约束（translatesAuto=false →
/// Auto Layout 随意放置在 (0,0)=左下角），且背景硬编码白 0.96（浅色时代残留）。
final class HotkeyPanelSearchResultsTests: XCTestCase {

    private var module: HotkeyPanelModule!

    override func setUp() {
        super.setUp()
        module = HotkeyPanelModule()
        module.showPanel()   // 触发 buildWindow + 布局
        module.layoutSubtreeIfNeededForTesting()
    }

    override func tearDown() {
        module.hidePanelForTesting()
        module = nil
        super.tearDown()
    }

    /// 浮层必须锚定在搜索框正下方（相对约束），且完整落在面板内。
    func test_searchResults_anchoredBelowSearchField() throws {
        let container = try XCTUnwrap(module.searchResultsContainerForTesting, "结果浮层必须存在")
        let field = try XCTUnwrap(module.searchFieldForTesting, "搜索框必须存在")
        let content = try XCTUnwrap(field.superview)

        container.isHidden = false   // 布局断言：手动解除隐藏（正常由搜索流程驱动）
        content.layoutSubtreeIfNeeded()

        let containerFrame = content.convert(container.frame, from: container.superview)
        let fieldFrame = content.convert(field.frame, from: field.superview)

        XCTAssertEqual(containerFrame.minX, fieldFrame.minX, accuracy: 2,
                       "浮层左缘应与搜索框对齐（实际 \(containerFrame.minX) vs \(fieldFrame.minX)）")
        // AppKit y 向上：视觉「搜索框下方」= 浮层顶(maxY) 在搜索框底(minY) 之下
        XCTAssertEqual(containerFrame.maxY, fieldFrame.minY - 6, accuracy: 3,
                       "浮层顶应紧贴搜索框下方（实际 \(containerFrame.maxY) vs \(fieldFrame.minY)）")
        XCTAssertLessThanOrEqual(containerFrame.maxY, content.bounds.maxY + 0.5,
                                 "浮层不得超出面板底部（实际 maxY=\(containerFrame.maxY)）")
    }

    /// 浮层必须是主题深色玻璃，不得硬编码白底（皮肤系统统一）。
    func test_searchResults_themedDarkNotWhite() throws {
        let container = try XCTUnwrap(module.searchResultsContainerForTesting)
        let bg = container.layer?.backgroundColor
        XCTAssertNotNil(bg)
        let color = NSColor(cgColor: bg!)!.usingColorSpace(.deviceRGB)!
        let brightness = (color.redComponent + color.greenComponent + color.blueComponent) / 3
        XCTAssertLessThan(brightness * color.alphaComponent, 0.5,
                          "浮层底色必须为深色主题（实际 \(color)）")
        XCTAssertNotEqual(color, NSColor.white.withAlphaComponent(0.96).usingColorSpace(.deviceRGB)!,
                          "不得为旧白底")
    }
}
