import AppKit
import DragonKit
import SwiftUI

struct TriggersPane: SettingsPane {
    static let paneID = "triggers"

    let id = TriggersPane.paneID
    let title = "app.nav.triggers"
    let systemImage = "bolt.circle"
    let model: SettingsModel
    let profiles: ProfileController

    var paneBody: some View { TriggersPaneView(model: model, profiles: profiles) }
}

private struct TriggersPaneView: View {
    @Bindable var model: SettingsModel
    let profiles: ProfileController
    @State private var editing: ProfileTrigger?

    private var defaultProfileName: String? {
        model.profiles.first { $0.id == model.defaultProfileID }?.name
    }

    var body: some View {
        DragonForm {
            DragonSection {
                Text(L("app.profiles.check"))
            } content: {
                Picker(L("app.profiles.interval"), selection: Binding(
                    get: { model.triggerCheckInterval },
                    set: { model.triggerCheckInterval = $0 }
                )) {
                    ForEach(TriggerCheckInterval.allCases) { interval in
                        Text(L(interval.labelKey)).tag(interval)
                    }
                }
                Picker(L("app.profiles.fallback"), selection: Binding(
                    get: { model.fallbackBehavior },
                    set: { model.fallbackBehavior = $0 }
                )) {
                    ForEach(NoMatchBehavior.allCases) { behavior in
                        Text(L(behavior.labelKey)).tag(behavior)
                    }
                }
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("app.profiles.check.hint"))
                    Text(L("app.triggers.fallback.hint"))
                    Text("\(L("app.profiles.default")): \(defaultProfileName ?? L("app.profiles.default.none"))")
                }
            }

            DragonSection {
                HStack {
                    Text(L("app.nav.triggers"))
                    Spacer()
                    Button {
                        if let trigger = model.newTrigger() {
                            editing = trigger
                        }
                    } label: {
                        Label(L("app.triggers.add"), systemImage: "plus")
                    }
                    .disabled(model.profiles.isEmpty)
                }
            } content: {
                if model.profiles.isEmpty {
                    Text(L("app.triggers.needProfile"))
                        .foregroundStyle(.secondary)
                } else if model.triggers.isEmpty {
                    Text(L("app.triggers.empty"))
                        .foregroundStyle(.secondary)
                }
                ForEach(model.triggers) { trigger in
                    TriggerRow(
                        trigger: trigger,
                        model: model,
                        onEdit: { editing = trigger },
                        onDelete: { model.deleteTrigger(trigger) }
                    )
                }
            } footer: {
                Text(L("app.triggers.orderHint"))
            }
        }
        .sheet(item: $editing) { trigger in
            TriggerEditor(trigger: trigger, model: model, profiles: profiles)
        }
    }
}

private struct TriggerRow: View {
    let trigger: ProfileTrigger
    let model: SettingsModel
    let onEdit: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(.tertiary)
                .frame(width: 18, height: 24)
                .contentShape(Rectangle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(trigger.name)
                Text(summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .opacity(trigger.isEnabled ? 1 : 0.55)
            Spacer()
            Toggle("", isOn: Binding(
                get: { trigger.isEnabled },
                set: { isOn in
                    var next = trigger
                    next.isEnabled = isOn
                    model.updateTrigger(next)
                }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            .accessibilityLabel(L("app.triggers.enabled"))
            Button(L("app.profiles.edit"), action: onEdit)
            Button(L("app.profiles.delete"), action: onDelete)
        }
        .contentShape(Rectangle())
        .draggable(trigger.id.uuidString) {
            TriggerDragPreview(trigger: trigger, summary: summary)
        }
        .dropDestination(for: String.self) { ids, _ in
            guard
                let raw = ids.first,
                let id = UUID(uuidString: raw),
                let dragged = model.triggers.first(where: { $0.id == id })
            else {
                return false
            }
            model.moveTrigger(dragged, onto: trigger)
            return true
        }
    }

    private var summary: String {
        let targetName = model.profiles.first { $0.id == trigger.profileID }?.name
            ?? L("app.triggers.summary.missingProfile")
        let conditions = trigger.conditions.isEmpty
            ? L("app.triggers.summary.empty")
            : trigger.conditions.map(conditionTitle).joined(separator: " · ")
        return String(format: L("app.triggers.summary.target"), targetName) + " · " + conditions
    }
}

private struct TriggerDragPreview: View {
    let trigger: ProfileTrigger
    let summary: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(.tertiary)
                .frame(width: 18, height: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(trigger.name)
                Text(summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .opacity(trigger.isEnabled ? 1 : 0.55)
            Spacer()
            Toggle("", isOn: .constant(trigger.isEnabled))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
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

private struct TriggerEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: ProfileTrigger
    let model: SettingsModel
    let profiles: ProfileController

    init(trigger: ProfileTrigger, model: SettingsModel, profiles: ProfileController) {
        _draft = State(initialValue: trigger)
        self.model = model
        self.profiles = profiles
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(L("app.triggers.edit.title"))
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
                    Text(L("app.triggers.profile"))
                } content: {
                    Picker(L("app.triggers.profile"), selection: $draft.profileID) {
                        ForEach(model.profiles) { profile in
                            Text(profile.name).tag(profile.id)
                        }
                    }
                } footer: {
                    Text(L("app.triggers.profile.hint"))
                }

                DragonSection {
                    HStack {
                        Text(L("app.profiles.conditions"))
                        Spacer()
                        addConditionMenu
                    }
                } content: {
                    Picker(L("app.profiles.match"), selection: $draft.matchMode) {
                        ForEach(ConditionMatchMode.allCases) { mode in
                            Text(L(mode.labelKey)).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    if draft.conditions.isEmpty {
                        Text(L("app.triggers.conditions.empty"))
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach($draft.conditions) { $condition in
                            ConditionRow(condition: $condition, profiles: profiles) {
                                draft.conditions.removeAll { $0.id == condition.id }
                            }
                        }
                    }
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L("app.profiles.match.hint"))
                        Text(L("app.profiles.conditions.hint"))
                    }
                }
            }
            Divider()
            HStack {
                Spacer()
                Button(L("DragonKit.cancel")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(L("app.profiles.save")) {
                    model.updateTrigger(draft)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(
                    draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        || !model.profiles.contains { $0.id == draft.profileID }
                )
            }
            .padding()
        }
        .frame(width: 580, height: 720)
        .dismissFocusOnClick()
    }

    private var addConditionMenu: some View {
        Menu(L("app.profiles.condition.add")) {
            Button(L("app.profiles.condition.location")) {
                draft.conditions.append(ProfileCondition(
                    kind: .location(ProfileLocation(latitude: 0, longitude: 0))
                ))
            }
            Button(L("app.profiles.condition.schedule")) {
                draft.conditions.append(ProfileCondition(kind: .schedule(WeeklySchedule())))
            }
            Divider()
            Button(L("app.profiles.condition.batteryLevel")) {
                draft.conditions.append(ProfileCondition(kind: .batteryLevel(.below, 20)))
            }
            Button(L("app.profiles.condition.powerSource")) {
                draft.conditions.append(ProfileCondition(kind: .powerSource(.wall)))
            }
            Button(L("app.profiles.condition.wifi")) {
                draft.conditions.append(ProfileCondition(kind: .wifi(ssid: "")))
            }
            Divider()
            Button(L("app.profiles.condition.appRunning")) {
                draft.conditions.append(ProfileCondition(kind: .appRunning(bundleIdentifier: "")))
            }
            Button(L("app.profiles.condition.appFocused")) {
                draft.conditions.append(ProfileCondition(kind: .appFocused(bundleIdentifier: "", delaySeconds: 0)))
            }
        }
    }
}

private struct ConditionRow: View {
    @Binding var condition: ProfileCondition
    let profiles: ProfileController
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(conditionTitle(condition))
                Spacer()
                accessory
                Button(role: .destructive, action: onDelete) {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
            }
            switch condition.kind {
            case .location:
                LocationEditor(
                    location: Binding(
                        get: {
                            if case .location(let location) = condition.kind {
                                return location
                            }
                            return ProfileLocation(latitude: 0, longitude: 0)
                        },
                        set: { condition.kind = .location($0) }
                    ),
                    profiles: profiles
                )
            case .schedule:
                ScheduleEditor(schedule: Binding(
                    get: {
                        if case .schedule(let schedule) = condition.kind {
                            return schedule
                        }
                        return WeeklySchedule()
                    },
                    set: { condition.kind = .schedule($0) }
                ))
            case .batteryLevel:
                BatteryLevelEditor(level: Binding(
                    get: {
                        if case .batteryLevel(_, let level) = condition.kind {
                            return level
                        }
                        return 20
                    },
                    set: { level in
                        if case .batteryLevel(let comparison, _) = condition.kind {
                            condition.kind = .batteryLevel(comparison, level)
                        }
                    }
                ))
            case .powerSource:
                EmptyView()
            case .wifi:
                NetworkEditor(
                    ssid: Binding(
                        get: {
                            if case .wifi(let ssid) = condition.kind {
                                return ssid
                            }
                            return ""
                        },
                        set: { condition.kind = .wifi(ssid: $0) }
                    ),
                    profiles: profiles
                )
            case .appRunning:
                AppRunningEditor(
                    bundle: Binding(
                        get: {
                            if case .appRunning(let bundle) = condition.kind {
                                return bundle
                            }
                            return ""
                        },
                        set: { condition.kind = .appRunning(bundleIdentifier: $0) }
                    ),
                    profiles: profiles
                )
            case .appFocused:
                AppFocusedEditor(
                    bundle: Binding(
                        get: {
                            if case .appFocused(let bundle, _) = condition.kind {
                                return bundle
                            }
                            return ""
                        },
                        set: { bundle in
                            if case .appFocused(_, let delay) = condition.kind {
                                condition.kind = .appFocused(bundleIdentifier: bundle, delaySeconds: delay)
                            }
                        }
                    ),
                    delaySeconds: Binding(
                        get: {
                            if case .appFocused(_, let delay) = condition.kind {
                                return delay
                            }
                            return 0
                        },
                        set: { delay in
                            if case .appFocused(let bundle, _) = condition.kind {
                                condition.kind = .appFocused(bundleIdentifier: bundle, delaySeconds: delay)
                            }
                        }
                    ),
                    profiles: profiles
                )
            }
        }
    }

    @ViewBuilder
    private var accessory: some View {
        switch condition.kind {
        case .batteryLevel:
            Picker("", selection: Binding(
                get: {
                    if case .batteryLevel(let comparison, _) = condition.kind {
                        return comparison
                    }
                    return .below
                },
                set: { comparison in
                    if case .batteryLevel(_, let level) = condition.kind {
                        condition.kind = .batteryLevel(comparison, level)
                    }
                }
            )) {
                ForEach(BatteryComparison.allCases) { comparison in
                    Text(L(comparison.labelKey)).tag(comparison)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 170)
        case .powerSource:
            Picker("", selection: Binding(
                get: {
                    if case .powerSource(let source) = condition.kind {
                        return source
                    }
                    return .wall
                },
                set: { condition.kind = .powerSource($0) }
            )) {
                ForEach(PowerSourceKind.allCases) { source in
                    Text(L(source.labelKey)).tag(source)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
        default:
            EmptyView()
        }
    }
}

@MainActor
private func conditionTitle(_ condition: ProfileCondition) -> String {
    switch condition.kind {
    case .location:
        return L("app.profiles.condition.location")
    case .schedule:
        return L("app.profiles.condition.schedule")
    case .batteryLevel:
        return L("app.profiles.condition.batteryLevel")
    case .powerSource:
        return L("app.profiles.condition.powerSource")
    case .wifi:
        return L("app.profiles.condition.wifi")
    case .appRunning:
        return L("app.profiles.condition.appRunning")
    case .appFocused:
        return L("app.profiles.condition.appFocused")
    }
}

private struct BatteryLevelEditor: View {
    @Binding var level: Int

    var body: some View {
        HStack(spacing: 8) {
            Slider(
                value: Binding(
                    get: { Double(level) },
                    set: { level = Int($0.rounded()) }
                ),
                in: 0...100,
                step: 5
            )
            Text("\(level)%")
                .monospacedDigit()
                .frame(width: 44, alignment: .trailing)
        }
    }
}

private struct NetworkEditor: View {
    @Binding var ssid: String
    let profiles: ProfileController
    @State private var networks: [String] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(L("app.profiles.condition.wifi.is"))
                Spacer(minLength: 0)
                Picker("", selection: $ssid) {
                    if ssid.isEmpty {
                        Text(L("app.profiles.condition.wifi.none")).tag("")
                    }
                    ForEach(options, id: \.self) { name in
                        Text(name).tag(name)
                    }
                }
                .labelsHidden()
                .frame(width: 145, alignment: .trailing)
            }
            if !profiles.isLocationAuthorized {
                LocationPermissionHint(profiles: profiles)
            }
        }
        .task {
            networks = await profiles.availableWiFiNetworks()
            if ssid.isEmpty {
                ssid = profiles.power.wifiSSID ?? networks.first ?? ""
            }
        }
        .onChange(of: profiles.authorizationStatus) { _, _ in
            Task {
                networks = await profiles.availableWiFiNetworks()
                if ssid.isEmpty, let current = profiles.power.wifiSSID {
                    ssid = current
                }
            }
        }
    }

    private var options: [String] {
        guard !ssid.isEmpty else {
            return networks
        }
        return [ssid] + networks.filter { $0 != ssid }
    }
}

private struct AppRunningEditor: View {
    @Binding var bundle: String
    let profiles: ProfileController

    var body: some View {
        HStack(spacing: 8) {
            Text(L("app.profiles.condition.app.application"))
            Spacer(minLength: 0)
            AppPicker(bundle: $bundle, profiles: profiles)
        }
    }
}

private struct AppFocusedEditor: View {
    @Binding var bundle: String
    @Binding var delaySeconds: Int
    let profiles: ProfileController

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(L("app.profiles.condition.app.application"))
                Spacer(minLength: 0)
                AppPicker(bundle: $bundle, profiles: profiles)
            }
            HStack(spacing: 8) {
                Text(L("app.profiles.condition.app.delay"))
                Slider(
                    value: Binding(
                        get: { Double(delaySeconds) },
                        set: { delaySeconds = Int($0.rounded()) }
                    ),
                    in: 0...20,
                    step: 1
                )
                Text(delaySeconds == 0 ? L("app.profiles.condition.app.off") : "\(delaySeconds) s")
                    .monospacedDigit()
                    .frame(width: 44, alignment: .trailing)
            }
        }
    }
}

private struct AppPicker: View {
    @Binding var bundle: String
    let profiles: ProfileController
    @State private var apps: [AppChoice] = []

    var body: some View {
        Picker("", selection: $bundle) {
            if bundle.isEmpty {
                Text(L("app.profiles.condition.app.none")).tag("")
            }
            ForEach(options) { app in
                Label {
                    Text(app.name)
                } icon: {
                    Image(nsImage: AppIconCache.icon(for: app.bundle) ?? NSWorkspace.shared.icon(for: .application))
                }
                .tag(app.bundle)
            }
        }
        .labelsHidden()
        .frame(width: 145, alignment: .trailing)
        .task {
            apps = await profiles.availableApplications()
        }
    }

    private var options: [AppChoice] {
        guard !bundle.isEmpty, !apps.contains(where: { $0.bundle == bundle }) else {
            return apps
        }
        return [AppChoice(bundle: bundle, name: bundle)] + apps
    }
}

private struct LocationPermissionHint: View {
    let profiles: ProfileController

    var body: some View {
        HStack(spacing: 8) {
            Text(profiles.authorizationStatus == .denied
                 ? L("app.profiles.locations.denied")
                 : L("app.profiles.locations.permissionHint"))
                .font(.caption)
                .foregroundStyle(.secondary)
            Button(L(profiles.authorizationStatus == .denied
                     ? "app.profiles.locations.openSettings"
                     : "app.profiles.locations.enable")) {
                if profiles.authorizationStatus == .denied {
                    openLocationSettings()
                } else {
                    profiles.requestLocationAuthorization()
                }
            }
            .controlSize(.small)
        }
    }

    private func openLocationSettings() {
        guard let url = URL(
            string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_LocationServices"
        ) else {
            return
        }
        NSWorkspace.shared.open(url)
    }
}

private struct LocationEditor: View {
    @Binding var location: ProfileLocation
    let profiles: ProfileController
    @State private var isLocating = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(String(format: "%.5f, %.5f", location.latitude, location.longitude))
                .font(.system(.body, design: .monospaced))
            HStack {
                Button(L("app.profiles.locations.current")) {
                    Task { await locate() }
                }
                .disabled(isLocating)
                Slider(value: $location.radius, in: 250...2000, step: 250)
                Text(L("app.profiles.locations.radius"))
                Text(String(format: "%.0f m", location.radius))
                    .monospacedDigit()
                    .frame(width: 60, alignment: .trailing)
            }
            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            if !profiles.isLocationAuthorized {
                LocationPermissionHint(profiles: profiles)
            }
        }
    }

    private func locate() async {
        isLocating = true
        defer { isLocating = false }
        do {
            let coordinate = try await profiles.requestCurrentLocation()
            location.latitude = coordinate.latitude
            location.longitude = coordinate.longitude
            errorMessage = nil
        } catch {
            errorMessage = L("app.profiles.locations.error")
        }
    }
}

private struct ScheduleEditor: View {
    @Binding var schedule: WeeklySchedule

    private let weekdays = [2, 3, 4, 5, 6, 7, 1]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                ForEach(weekdays, id: \.self) { day in
                    Toggle(weekdayName(day), isOn: Binding(
                        get: { schedule.weekdays.contains(day) },
                        set: { isOn in
                            if isOn {
                                schedule.weekdays.insert(day)
                            } else {
                                schedule.weekdays.remove(day)
                            }
                        }
                    ))
                    .toggleStyle(.button)
                    .controlSize(.small)
                }
            }
            Toggle(L("app.profiles.schedule.allDay"), isOn: $schedule.isAllDay)
            if !schedule.isAllDay {
                HStack(spacing: 6) {
                    Text(L("app.profiles.schedule.from"))
                    DatePicker(
                        "",
                        selection: timeBinding($schedule.startMinutes),
                        displayedComponents: .hourAndMinute
                    )
                    .labelsHidden()
                    Spacer(minLength: 12)
                    Text(L("app.profiles.schedule.to"))
                    DatePicker(
                        "",
                        selection: timeBinding($schedule.endMinutes),
                        displayedComponents: .hourAndMinute
                    )
                    .labelsHidden()
                }
            }
        }
    }

    private func timeBinding(_ minutes: Binding<Int>) -> Binding<Date> {
        Binding(
            get: {
                let calendar = Calendar.current
                let start = calendar.startOfDay(for: Date())
                return calendar.date(byAdding: .minute, value: minutes.wrappedValue, to: start) ?? start
            },
            set: { date in
                let calendar = Calendar.current
                let components = calendar.dateComponents([.hour, .minute], from: date)
                minutes.wrappedValue = (components.hour ?? 0) * 60 + (components.minute ?? 0)
            }
        )
    }

    private func weekdayName(_ weekday: Int) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: LocalizationManager.shared.localeIdentifier)
        let symbols = formatter.shortWeekdaySymbols ?? []
        let index = weekday - 1
        return symbols.indices.contains(index) ? symbols[index] : ""
    }
}

