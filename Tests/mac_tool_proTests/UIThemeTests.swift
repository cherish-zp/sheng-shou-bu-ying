import XCTest
import AppKit

/// TDD: UITheme 皮肤化令牌 —— 颜色令牌动态委托当前皮肤 chrome（深色族），
/// 几何/语义色保持不变；applyDark 外观跟随皮肤深浅。
final class UIThemeTests: XCTestCase {

    func test_applyDarkWindow_flowingGlassContract() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.backgroundColor = .white

        UITheme.applyDark(window)

        XCTAssertEqual(window.appearance?.name, .darkAqua,
                       "皮肤为深色族：原生控件须渲染为 darkAqua")
        XCTAssertEqual(window.backgroundColor, UITheme.panelBackground,
                       "窗口兜底底色 = 皮肤面板底色")
        _ = window // contentView 异步注入玻璃（applyDark 内部幂等）
    }

    func test_darkScroll_disablesWhiteBackgroundAndClearsTable() {
        let scroll = NSScrollView()
        let table = NSTableView()
        table.usesAlternatingRowBackgroundColors = true
        scroll.documentView = table

        UITheme.darkScroll(scroll)

        XCTAssertFalse(scroll.drawsBackground, "滚动区白底必须关闭")
        XCTAssertEqual(scroll.backgroundColor, .clear)
        XCTAssertEqual(table.backgroundColor, .clear)
        XCTAssertFalse(table.usesAlternatingRowBackgroundColors, "交替行浅色条与深色皮肤冲突")
    }

    func test_toolbarTokens_followSkinDarkFamily() {
        // 深色族皮肤：工具条底=深玻璃（暗）、文字=亮色
        func compositedBrightness(_ c: NSColor) -> Double {
            let rgb = c.usingColorSpace(.deviceRGB)!
            let a = rgb.alphaComponent
            return (rgb.redComponent * a + rgb.greenComponent * a + rgb.blueComponent * a) / 3
        }
        XCTAssertLessThan(compositedBrightness(UITheme.toolbarBackground), 0.3, "工具条底应为深玻璃")
        XCTAssertLessThan(UITheme.toolbarControl.alphaComponent, 0.25, "控件叠加应为低透明")
        XCTAssertGreaterThan(compositedBrightness(UITheme.chromeText), 0.6, "chrome 文字应为亮色")
    }

    func test_tokenGeometryAndSemantics_stable() {
        // 几何与语义色不随皮肤变化
        XCTAssertEqual(UITheme.panelCornerRadius, 14)
        XCTAssertEqual(UITheme.accent, .systemBlue)
        XCTAssertEqual(UITheme.destructive, .systemRed)
    }

    func test_categoryColor_stableForSameKey() {
        XCTAssertEqual(UITheme.categoryColor(for: "screenshot"),
                       UITheme.categoryColor(for: "screenshot"))
        XCTAssertEqual(UITheme.categoryPalette.count, 8, "浮引 8 色分类板")
    }
}
