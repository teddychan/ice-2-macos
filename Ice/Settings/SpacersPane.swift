import AppKit
import DragonKit
import SwiftUI

struct SpacersPane: SettingsPane {
    static let paneID = "spacers"

    let id = SpacersPane.paneID
    let title = "app.nav.spacers"
    let systemImage = "arrow.left.and.right"
    let model: SettingsModel

    var paneBody: some View { SpacersPaneView(model: model) }
}

private struct SpacersPaneView: View {
    @Bindable var model: SettingsModel
    @FocusState private var focusedSpacer: UUID?
    @State private var clickMonitor: Any?

    var body: some View {
        DragonForm {
            DragonSection {
                Text(L("app.nav.spacers"))
            } content: {
                HStack {
                    Text(L("app.general.spacers.hint"))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        model.addSpacer()
                    } label: {
                        Label(L("app.general.spacers.add"), systemImage: "plus")
                    }
                }
                if model.spacers.isEmpty {
                    Text(L("app.general.spacers.empty"))
                        .foregroundStyle(.secondary)
                }
                ForEach(model.spacers) { spacer in
                    SpacerRow(spacer: spacer, model: model, focusedSpacer: $focusedSpacer)
                }
            } footer: {
                Text(L("app.general.spacers.note"))
            }
        }
        .onAppear(perform: installClickMonitor)
        .onDisappear(perform: removeClickMonitor)
    }

    private func installClickMonitor() {
        guard clickMonitor == nil else {
            return
        }
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { event in
            guard focusedSpacer != nil else {
                return event
            }
            let hit = event.window?.contentView?.hitTest(event.locationInWindow)
            guard !Self.isTextInput(hit) else {
                return event
            }
            focusedSpacer = nil
            return event
        }
    }

    private func removeClickMonitor() {
        if let clickMonitor {
            NSEvent.removeMonitor(clickMonitor)
        }
        clickMonitor = nil
    }

    private static func isTextInput(_ view: NSView?) -> Bool {
        var current = view
        while let view = current {
            if view is NSTextField || view is NSTextView {
                return true
            }
            current = view.superview
        }
        return false
    }
}

private struct SpacerRow: View {
    let spacer: MenuBarSpacer
    let model: SettingsModel
    @FocusState.Binding var focusedSpacer: UUID?

    var body: some View {
        HStack(spacing: 10) {
            TextField("", text: name)
                .textFieldStyle(.roundedBorder)
                .labelsHidden()
                .frame(width: 130)
                .focused($focusedSpacer, equals: spacer.id)
                .accessibilityLabel(Text(L("app.spacers.name")))
            Slider(value: width, in: 0...80, step: 5)
            Text(widthLabel)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 64, alignment: .trailing)
            Button(role: .destructive) {
                model.deleteSpacer(spacer)
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(Text(L("app.general.items.remove")))
        }
    }

    private var current: MenuBarSpacer? {
        model.spacers.first { $0.id == spacer.id }
    }

    private var name: Binding<String> {
        Binding(
            get: { current?.name ?? spacer.name },
            set: { model.setSpacerName($0, for: spacer) }
        )
    }

    private var width: Binding<Double> {
        Binding(
            get: { current?.width ?? spacer.width },
            set: { model.setSpacerWidth($0, for: spacer) }
        )
    }

    private var widthLabel: String {
        let width = Int(current?.width ?? spacer.width)
        guard width > 0 else {
            return L("app.general.spacers.off")
        }
        return String(format: L("app.general.spacers.width"), width)
    }
}
