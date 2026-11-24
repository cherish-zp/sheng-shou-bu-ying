import XCTest
import AppKit

final class FrameProbeTests: XCTestCase {
    func test_printFunctionRowFrames() {
        let defaults = UserDefaults(suiteName: "FrameProbe")!
        defaults.removePersistentDomain(forName: "FrameProbe")
        let registry = AppModuleRegistry(
            hotkeyManager: HotkeyManager(registrar: FakeHotkeyRegistrar()),
            configDefaults: defaults
        )
        let pane = HotkeySettingsPaneView()
        pane.frame = NSRect(x: 0, y: 0, width: 612, height: 500)
        pane.layoutSubtreeIfNeeded()

        func walk(_ view: NSView, depth: Int) {
            if let stack = view as? NSStackView, let id = stack.identifier?.rawValue,
               HotkeyPreferences.catalog.contains(where: { $0.id == id }) {
                print("PROBE row \(id): frame=\(stack.frame) in \(type(of: stack.superview!))")
            }
            if let grid = view as? NSGridView {
                print("PROBE grid frame=\(grid.frame) rows=\(grid.numberOfRows) y=\(grid.yPlacement.rawValue) x=\(grid.xPlacement.rawValue)")
                // 打印 grid 直接子视图（每行 cell 容器）几何
                for (i, sub) in grid.subviews.enumerated() {
                    print("PROBE   gridSub[\(i)] frame=\(sub.frame) hidden=\(sub.isHidden)")
                }
            }
            view.subviews.forEach { walk($0, depth: depth + 1) }
        }
        walk(pane, depth: 0)
    }
}
