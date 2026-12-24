import AppKit

@MainActor
final class MenuBarSpacerController {
    private let model: SettingsModel
    private var items: [UUID: NSStatusItem] = [:]

    init(model: SettingsModel) {
        self.model = model
    }

    func start() {
        model.onSpacersChange = { [weak self] in self?.sync() }
        sync()
    }

    func stop() {
        model.onSpacersChange = {}
        for item in items.values {
            NSStatusBar.system.removeStatusItem(item)
        }
        items.removeAll()
    }

    private func sync() {
        let spacers = model.spacers
        let ids = Set(spacers.map(\.id))
        for (id, item) in items where !ids.contains(id) {
            NSStatusBar.system.removeStatusItem(item)
            items[id] = nil
        }
        for spacer in spacers {
            if let item = items[spacer.id] {
                update(item, with: spacer)
            } else {
                let item = NSStatusBar.system.statusItem(withLength: CGFloat(spacer.width))
                item.autosaveName = spacer.autosaveName
                items[spacer.id] = item
                update(item, with: spacer)
            }
        }
    }

    private func update(_ item: NSStatusItem, with spacer: MenuBarSpacer) {
        item.length = CGFloat(spacer.width)
        item.isVisible = spacer.visibility == .show && spacer.width > 0
        item.button?.title = ""
        item.button?.image = nil
        item.button?.toolTip = spacer.name
        item.button?.setAccessibilityLabel(spacer.name)
        item.button?.setAccessibilityIdentifier(spacer.autosaveName)
    }
}
