//
//  LoginItemReconcileTests.swift
//  IceTests
//

import DragonKit
import Testing
@testable import Ice_2

/// Launch at login is reconciled from the registration's status, not from `isEnabled`, which reads
/// false while a request waits for approval and so hid a stale request from the comparison.
@MainActor
struct LoginItemReconcileTests {
    private func calls(launchAtLogin: Bool, status: LoginItem.Status) -> [Bool] {
        let (_, suite) = ScratchDefaults.make(label: "LoginItemReconcile")
        defer { ScratchDefaults.destroy(suite) }
        var saved = IceSettings()
        saved.launchAtLogin = launchAtLogin
        DragonSettingsStore(suiteName: suite, defaultValue: IceSettings(), key: "settings.v1").save(saved)
        let model = SettingsModel(suiteName: suite)
        var calls: [Bool] = []
        model.reconcileLoginItem(status: status) { calls.append($0) }
        return calls
    }

    @Test func offWithAPendingRequestCancelsIt() {
        #expect(calls(launchAtLogin: false, status: .requiresApproval) == [false])
    }

    @Test func offWhileRegisteredUnregisters() {
        #expect(calls(launchAtLogin: false, status: .enabled) == [false])
    }

    @Test func offAndNotRegisteredDoesNothing() {
        #expect(calls(launchAtLogin: false, status: .notRegistered).isEmpty)
        #expect(calls(launchAtLogin: false, status: .notFound).isEmpty)
    }

    @Test func onWithAPendingRequestDoesNotRegisterAgain() {
        #expect(calls(launchAtLogin: true, status: .requiresApproval).isEmpty)
    }

    @Test func onAndEnabledDoesNothing() {
        #expect(calls(launchAtLogin: true, status: .enabled).isEmpty)
    }

    @Test func onAndNotRegisteredRegisters() {
        #expect(calls(launchAtLogin: true, status: .notRegistered) == [true])
    }
}
