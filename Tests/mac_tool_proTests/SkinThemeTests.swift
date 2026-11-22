import XCTest
import AppKit

/// TDD: 皮肤目录（对标浮引 9 种背景动效）——目录完整性、默认皮肤、
/// 前景调色板对比度（皮肤=背景动画+前景调色板的组合包，用户定案 Q6）。
final class SkinThemeTests: XCTestCase {

    // MARK: - 目录

    /// 9 种皮肤与浮引一致：calm/aurora/prismaticFlow/gradient/ribbon/wave/grid/stardust/meteor。
    func test_catalog_nineSkinsMatchingFuyin() {
        let expected = ["calm", "aurora", "prismaticFlow", "gradient",
                        "ribbon", "wave", "grid", "stardust", "meteor"]
        XCTAssertEqual(SkinThemeID.allCases.map(\.rawValue), expected,
                       "皮肤目录必须与浮引 9 种背景动效一致")
    }

    func test_catalog_displayNamesNonEmptyAndUnique() {
        let names = SkinThemeID.allCases.map(\.displayName)
        XCTAssertEqual(Set(names).count, names.count, "展示名不得重复")
        XCTAssertTrue(names.contains("极光"))
        XCTAssertTrue(names.contains("幻彩流光"))
    }

    func test_catalog_symbolsNonEmpty() {
        for skin in SkinThemeID.allCases {
            XCTAssertFalse(skin.symbolName.isEmpty, "\(skin) 缺少卡片图标")
        }
    }

    /// 默认皮肤 = 极光（用户定案 Q2）。
    func test_default_isAurora() {
        XCTAssertEqual(SkinThemeID.default, .aurora)
    }

    // MARK: - 前景调色板（深色族：白字深玻璃）

    /// 皮肤均为深色族：文字必须亮、底必须暗，合成亮度差 ≥ 0.35 保证可读。
    func test_chrome_darkFamilyContrast() {
        func luminance(_ c: NSColor) -> Double {
            let rgb = c.usingColorSpace(.deviceRGB)!
            let a = rgb.alphaComponent
            return (rgb.redComponent * a + rgb.greenComponent * a + rgb.blueComponent * a) / 3
        }
        for skin in SkinThemeID.allCases {
            let chrome = skin.chrome
            XCTAssertTrue(chrome.prefersDark, "\(skin) 应为深色族")
            let delta = luminance(chrome.textPrimary) - luminance(chrome.panelBackground)
            XCTAssertGreaterThan(delta, 0.35, "\(skin) 主文字与面板底对比度不足：\(delta)")
            XCTAssertGreaterThan(luminance(chrome.textSecondary) - luminance(chrome.panelBackground), 0.15,
                                 "\(skin) 次级文字对比度不足")
        }
    }

    /// chrome 必须覆盖工具条三件套（皮肤化后工具条跟随皮肤，Q1 全部接入）。
    func test_chrome_coversToolbarTokens() {
        let chrome = SkinThemeID.aurora.chrome
        _ = chrome.toolbarBackground
        _ = chrome.toolbarControl
        _ = chrome.toolbarSeparator
    }
}
