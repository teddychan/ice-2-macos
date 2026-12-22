import DragonKit
import SwiftUI

struct ProfilesPane: SettingsPane {
    static let paneID = "profiles"

    let id = ProfilesPane.paneID
    let title = "app.nav.profiles"
    let systemImage = "square.stack.3d.up"
    let model: SettingsModel
    let profiles: ProfileController

    var paneBody: some View { ProfilesPaneView(model: model, profiles: profiles) }
}

private struct ProfilesPaneView: View {
    @Bindable var model: SettingsModel
    let profiles: ProfileController
    @State private var editing: IceProfile?
    @State private var deleting: IceProfile?

    var body: some View {
        DragonForm {
            DragonSection {
                Text(L("app.profiles.default"))
            } content: {
                Picker(L("app.profiles.default"), selection: Binding(
                    get: { model.defaultProfileID },
                    set: { model.setDefaultProfile($0) }
                )) {
                    Text(L("app.profiles.default.none")).tag(UUID?.none)
                    ForEach(model.profiles) { profile in
                        Text(profile.name).tag(Optional(profile.id))
                    }
                }
            } footer: {
                Text(L("app.profiles.default.hint"))
            }

            DragonSection {
                Text(L("app.profiles.reordering"))
            } content: {
                HStack {
                    Text(L("app.profiles.reordering.allow"))
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { model.settings.allowsMenuBarReordering },
                        set: { model.setAllowsMenuBarReordering($0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .accessibilityLabel(Text(L("app.profiles.reordering.allow")))
                }
            } footer: {
                Text(L("app.profiles.reordering.hint"))
            }

            DragonSection {
                HStack {
                    Text(L("app.nav.profiles"))
                    Spacer()
                    if model.manualProfileID != nil {
                        Button(L("app.profiles.returnToAutomatic")) {
                            model.clearManualProfile()
                            profiles.resolveNow()
                        }
                    }
                    Button {
                        editing = model.newProfile()
                    } label: {
                        Label(L("app.profiles.add"), systemImage: "plus")
                    }
                }
            } content: {
                if model.profiles.isEmpty {
                    Text(L("app.profiles.empty"))
                        .foregroundStyle(.secondary)
                }
                ForEach(model.profiles) { profile in
                    ProfileRow(
                        profile: profile,
                        model: model,
                        onEdit: { editing = profile },
                        onDelete: { deleting = profile }
                    )
                }
            } footer: {
                Text(L("app.profiles.orderHint"))
            }
        }
        .sheet(item: $editing) { profile in
            ProfileEditor(profile: profile, model: model)
        }
        .confirmationDialog(
            Text(String(format: L("app.profiles.delete.title"), deleting?.name ?? "")),
            isPresented: Binding(
                get: { deleting != nil },
                set: { if !$0 { deleting = nil } }
            ),
            presenting: deleting
        ) { profile in
            Button(L("app.profiles.delete"), role: .destructive) {
                model.deleteProfile(profile)
            }
        } message: { _ in
            Text(L("app.profiles.delete.message"))
        }
    }
}

private struct ProfileRow: View {
    let profile: IceProfile
    let model: SettingsModel
    let onEdit: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(profile.name)
                    if model.activeProfileID == profile.id {
                        Text(model.manualProfileID == profile.id
                             ? L("app.profiles.manual")
                             : L("app.profiles.active"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if model.defaultProfileID == profile.id {
                        Text(L("app.profiles.default"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Text(summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button(L("app.profiles.apply")) {
                model.applyManually(profile)
            }
            Button(L("app.profiles.edit"), action: onEdit)
            Button(L("app.profiles.delete"), action: onDelete)
        }
        .contentShape(Rectangle())
        .draggable(profile.id.uuidString) {
            ProfileDragPreview(profile: profile, model: model, summary: summary)
        }
        .dropDestination(for: String.self) { ids, _ in
            guard
                let raw = ids.first,
                let id = UUID(uuidString: raw),
                let dragged = model.profiles.first(where: { $0.id == id })
            else {
                return false
            }
            model.moveProfile(dragged, onto: profile)
            return true
        }
    }

    private var summary: String {
        let hidden = profile.hidden.subtracting(profile.invisible).count
        let layout = String(format: L("app.profiles.summary.layout"), hidden, profile.invisible.count)
        let triggerCount = model.triggers(for: profile.id).count
        guard triggerCount > 0 else {
            return layout
        }
        return layout + " · " + String(format: L("app.profiles.summary.triggers"), triggerCount)
    }
}

private struct ProfileDragPreview: View {
    let profile: IceProfile
    let model: SettingsModel
    let summary: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(.tertiary)
                .frame(width: 18, height: 24)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(profile.name)
                    if model.activeProfileID == profile.id {
                        Text(model.manualProfileID == profile.id
                             ? L("app.profiles.manual")
                             : L("app.profiles.active"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if model.defaultProfileID == profile.id {
                        Text(L("app.profiles.default"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Text(summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button(L("app.profiles.apply")) {}
            Button(L("app.profiles.edit")) {}
            Button(L("app.profiles.delete")) {}
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(width: 620, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(.quaternary, lineWidth: 0.5)
        }
        .shadow(radius: 4, y: 2)
        .allowsHitTesting(false)
    }
}

private struct ProfileEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: IceProfile
    let model: SettingsModel

    init(profile: IceProfile, model: SettingsModel) {
        _draft = State(initialValue: profile)
        self.model = model
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(L("app.profiles.edit.title"))
                    .font(.title3)
                    .fontWeight(.semibold)
                Spacer()
            }
            .padding()
            Divider()
            DragonForm {
                DragonSection {
                    HStack(spacing: 8) {
                        Text(L("app.profiles.name"))
                        Spacer(minLength: 0)
                        TextField("", text: $draft.name)
                            .textFieldStyle(.roundedBorder)
                            .labelsHidden()
                            .frame(width: 145)
                    }
                }

                DragonSection {
                    Text(L("app.general.items"))
                } content: {
                    ForEach(allItems) { item in
                        ProfileItemRow(item: item, draft: $draft)
                    }
                } footer: {
                    Text(L("app.profiles.items.hint"))
                }
            }
            Divider()
            HStack {
                Spacer()
                Button(L("DragonKit.cancel")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(L("app.profiles.save")) {
                    draft.order = allItems.map(\.id)
                    model.updateProfile(draft)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding()
        }
        .frame(width: 580, height: 720)
        .dismissFocusOnClick()
        .onAppear {
            syncOrder()
        }
        .onChange(of: allItems.map(\.id)) { _, _ in
            syncOrder()
        }
    }

    private func syncOrder() {
        var order = draft.order
        var seen = Set(order)
        for item in allItems where seen.insert(item.id).inserted {
            order.append(item.id)
        }
        if order != draft.order {
            draft.order = order
        }
    }

    private var allItems: [MenuBarItem] {
        var byID: [String: MenuBarItem] = [:]
        for id in model.settings.order {
            if let item = MenuBarItem(id: id, name: model.settings.names[id] ?? "") {
                byID[id] = item
            }
        }
        for item in model.listedItems where byID[item.id] == nil {
            byID[item.id] = item
        }
        var seen = Set<String>()
        var items: [MenuBarItem] = []
        for id in draft.order where seen.insert(id).inserted {
            if let item = byID[id] {
                items.append(item)
            }
        }
        for id in model.settings.order where seen.insert(id).inserted {
            if let item = byID[id] {
                items.append(item)
            }
        }
        for item in model.listedItems where seen.insert(item.id).inserted {
            items.append(item)
        }
        return items
    }
}

private struct ProfileItemRow: View {
    let item: MenuBarItem
    @Binding var draft: IceProfile

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            ItemIcon(item: item, size: 20)
            Text(ItemAppearance.name(for: item))
            Spacer()
            VisibilityPicker(visibility: Binding(
                get: { visibility },
                set: { setVisibility($0) }
            ))
        }
        .contentShape(Rectangle())
        .draggable(item.id) {
            ProfileItemDragPreview(item: item, visibility: visibility)
        }
        .dropDestination(for: String.self) { ids, _ in
            guard let id = ids.first, id != item.id else {
                return false
            }
            draft.moveItem(id, onto: item.id)
            return true
        }
    }

    private var visibility: ItemVisibility {
        if draft.invisible.contains(item.id) {
            return .invisible
        }
        return draft.hidden.contains(item.id) ? .hide : .show
    }

    private func setVisibility(_ visibility: ItemVisibility) {
        switch visibility {
        case .show:
            draft.hidden.remove(item.id)
            draft.invisible.remove(item.id)
        case .hide:
            draft.hidden.insert(item.id)
            draft.invisible.remove(item.id)
        case .invisible:
            draft.hidden.insert(item.id)
            draft.invisible.insert(item.id)
        }
    }
}

private struct ProfileItemDragPreview: View {
    let item: MenuBarItem
    let visibility: ItemVisibility

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(.tertiary)
                .frame(width: 18, height: 24)
            ItemIcon(item: item, size: 20)
            Text(ItemAppearance.name(for: item))
            Spacer(minLength: 0)
            VisibilityPicker(visibility: .constant(visibility))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(width: 520, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(.quaternary, lineWidth: 0.5)
        }
        .shadow(radius: 4, y: 2)
        .allowsHitTesting(false)
    }
}
