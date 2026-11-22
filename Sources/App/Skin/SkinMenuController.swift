import AppKit

/// 皮肤右键菜单（切换入口之二，用户定案 Q4）：面板空白处右键 →「皮肤」列表
/// + 「每次打开随机」开关。menuNeedsUpdate 每次弹出重建（状态实时）。
final class SkinMenuController: NSObject, NSMenuDelegate {

    static let shared = SkinMenuController()

    /// 构建挂到面板 contentView.menu 的皮肤菜单（弹出时动态刷新条目）。
    func build() -> NSMenu {
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        populate(menu)
        return menu
    }

    private func populate(_ menu: NSMenu) {
        menu.removeAllItems()
        let store = SkinStore.shared
        let randomOn = store.preference.isRandom
        for skin in SkinThemeID.allCases {
            let item = NSMenuItem(title: skin.displayName,
                                  action: #selector(selectSkin(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = skin.rawValue
            item.state = (!randomOn && skin == store.currentSkin) ? .on : .off
            item.image = NSImage(systemSymbolName: skin.symbolName,
                                 accessibilityDescription: skin.displayName)
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let random = NSMenuItem(title: "每次打开随机",
                                action: #selector(toggleRandom), keyEquivalent: "")
        random.target = self
        random.state = randomOn ? .on : .off
        menu.addItem(random)
    }

    // MARK: - NSMenuDelegate

    func menuNeedsUpdate(_ menu: NSMenu) {
        populate(menu)
    }

    // MARK: - 动作

    @objc private func selectSkin(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let skin = SkinThemeID(rawValue: raw) else { return }
        SkinStore.shared.select(skin)
    }

    @objc private func toggleRandom() {
        SkinStore.shared.setRandom(!SkinStore.shared.preference.isRandom)
    }
}
