import AppKit
import XCTest
@testable import mac_tool_proTests

/// 主题化开关（ThemedSwitch）行为测试：
/// 语义与 NSSwitch 对齐（state / performClick / target-action / 禁用），
/// 并保证绘制不依赖窗口 key 状态（颜色固定取主题强调色）。
final class ThemedSwitchTests: XCTestCase {

    private final class Target: NSObject {
        var calls = 0
        @objc func toggled(_ sender: Any?) { calls += 1 }
    }

    func test_performClickTogglesAndSendsAction() {
        let toggle = ThemedSwitch()
        let target = Target()
        toggle.target = target
        toggle.action = #selector(Target.toggled(_:))
        XCTAssertEqual(toggle.state, .off, "默认关闭")

        toggle.performClick(nil)
        XCTAssertEqual(toggle.state, .on)
        XCTAssertTrue(toggle.isOn)
        XCTAssertEqual(target.calls, 1, "切换后发送一次 action")

        toggle.performClick(nil)
        XCTAssertEqual(toggle.state, .off)
        XCTAssertEqual(target.calls, 2)
    }

    func test_disabledSwitchIgnoresClick() {
        let toggle = ThemedSwitch()
        let target = Target()
        toggle.target = target
        toggle.action = #selector(Target.toggled(_:))
        toggle.isEnabled = false
        toggle.performClick(nil)
        XCTAssertEqual(toggle.state, .off, "禁用时不切换")
        XCTAssertEqual(target.calls, 0)
    }

    /// 程序设置 state 不应触发 action（与 NSSwitch 一致）。
    func test_settingStateProgrammaticallyDoesNotFireAction() {
        let toggle = ThemedSwitch()
        let target = Target()
        toggle.target = target
        toggle.action = #selector(Target.toggled(_:))
        toggle.state = .on
        XCTAssertEqual(target.calls, 0)
        XCTAssertTrue(toggle.isOn)
    }

    func test_intrinsicSizeFollowsStyle() {
        XCTAssertEqual(ThemedSwitch(style: .regular).intrinsicContentSize, NSSize(width: 38, height: 22))
        XCTAssertEqual(ThemedSwitch(style: .mini).intrinsicContentSize, NSSize(width: 30, height: 17))
    }

    /// 辅助功能：角色为开关、值随状态变化（AX 读屏与自动化依赖）。
    func test_accessibilityRoleAndValue() {
        let toggle = ThemedSwitch()
        XCTAssertEqual(toggle.accessibilityRole()?.rawValue, "AXSwitch")
        XCTAssertEqual(toggle.accessibilityValue() as? Int, 0)
        toggle.state = .on
        XCTAssertEqual(toggle.accessibilityValue() as? Int, 1)
    }

    /// 关键回归：绘制颜色只取决于开/关与主题，不读取窗口 key 状态。
    /// 用一个非 key 的窗口承载开关，绘制到离屏位图后检查开启态仍为强调蓝。
    func test_onStateRendersAccentBlueEvenWhenWindowNotKey() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 80, height: 40),
                              styleMask: [.titled], backing: .buffered, defer: false)
        let toggle = ThemedSwitch()
        toggle.frame = NSRect(x: 20, y: 10, width: 38, height: 22)
        toggle.state = .on
        window.contentView = NSView(frame: window.contentRect(forFrameRect: window.frame))
        window.contentView?.addSubview(toggle)
        XCTAssertFalse(window.isKeyWindow, "测试窗口不应是 key")

        let image = try XCTUnwrap(toggle.bitmapImageRepForCachingDisplay(in: toggle.bounds))
        toggle.cacheDisplay(in: toggle.bounds, to: image)
        let cgImage = try XCTUnwrap(image.cgImage)
        let w = cgImage.width, h = cgImage.height
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = try XCTUnwrap(CGContext(data: &pixels, width: w, height: h, bitsPerComponent: 8,
                                          bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))

        var bluePixels = 0
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let r = Int(pixels[i]), g = Int(pixels[i + 1]), b = Int(pixels[i + 2])
            if b > 140 && b > r + 40 { bluePixels += 1 }
        }
        XCTAssertGreaterThan(bluePixels, 100, "非 key 窗口下开启态仍应绘制为蓝色轨道")
    }
}
