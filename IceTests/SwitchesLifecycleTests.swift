//
//  SwitchesLifecycleTests.swift
//  IceTests
//

import Foundation
import Testing
@testable import Ice_2

/// The life cycle of hiding, played at random on a made-up Mac, with a crash at any step.
///
/// macOS keeps the switches when Ice 2 ends, so these have to hold whatever happens:
/// 1. every switch Ice 2 turned off is in the record on disk;
/// 2. a switch the user turned off is never turned on without the user;
/// 3. after an ordinary end nothing of Ice 2's is off.
///
/// One case can't be told apart by anyone: the record names a switch, no running copy saw it on,
/// and the user turns it off again. The switch and the record then look exactly as Ice 2 left
/// them, so Ice 2 hands it back. The model knows these switches as `unknowable`.
@MainActor struct SwitchesLifecycleTests {
    private struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    @MainActor private final class Player {
        static let ids = ["bundle:a", "bundle:b", "bundle:c", "bundle:helper", "system:6", "system:1"]
        static let rows = ["bundle:a", "bundle:b", "bundle:c", "system:6", "system:1"]

        let mac = SwitchMac(apps: [])
        var dice: Dice
        var hidden: Set<String> = []
        /// Off by the user while the record named it, with nobody looking in between.
        var unknowable: Set<String> = []
        /// The row Ice 2 has open from the Ice Bar, and has seen on.
        var open: String?
        /// Off by the user while open. A copy that lives on can tell; the next one can't.
        var offWhileOpen: Set<String> = []
        var log: [String] = []
        var checkedTaken = 0
        var crashes = 0, quits = 0

        init(seed: UInt64) {
            dice = Dice(state: seed)
            log.append("seed \(seed)")
            mac.add("a", programs: ["helper"])
            mac.add("b")
            mac.add("c", on: false)
        }

        func any(_ ids: [String]) -> String { ids[Int.random(in: 0..<ids.count, using: &dice)] }
        func chance(_ percent: Int) -> Bool { Int.random(in: 0..<100, using: &dice) < percent }

        func launch() {
            log.append("launch")
            mac.launch(hiddenAnywhere: hidden)
            if mac.ice.recordNeedsAnswer { log.append("asks") }
        }

        func turn() {
            if chance(25) { mac.stepsLeft = Int.random(in: 0..<14, using: &dice) }
            switch Int.random(in: 0..<100, using: &dice) {
            case ..<25:
                let id = any(Self.ids)
                hidden.formSymmetricDifference([id])
                log.append("choose \(hidden.sorted())")
                mac.ice.apply(hidden: hidden, revealing: nil)
            case ..<35:
                let id = any(Self.ids)
                log.append("open \(id)")
                mac.ice.apply(hidden: hidden, revealing: id)
                let row = id == "bundle:helper" ? "bundle:a" : id
                if !mac.isDead, mac.isReadable, mac.isOn(row) == true, mac.recorded.contains(row) { open = row }
                if chance(50) { userTurns(open) }
                open = nil
                if chance(80) { mac.ice.apply(hidden: hidden, revealing: nil) }
            case ..<50:
                userTurns()
                if chance(50) { userTurns() }
            case ..<62:
                log.append("look")
                mac.clock += Double.random(in: 0..<4, using: &dice)
                if mac.ice.check(onScreen: Set(Self.ids.filter { _ in chance(50) })) {
                    mac.ice.apply(hidden: hidden, revealing: nil)
                }
            case ..<68:
                let id = any(Self.ids)
                log.append("hide again \(id)")
                mac.ice.hideAgain(id)
            case ..<74:
                let id = any(Self.ids)
                log.append("show by hand \(id)")
                hidden.remove(id)
                if id == "bundle:a" || id == "bundle:helper" { hidden.subtract(["bundle:a", "bundle:helper"]) }
                mac.letGo([id == "bundle:helper" ? "bundle:a" : id])
                mac.ice.setToShowByHand(id)
            case ..<80:
                let app = any(["a", "b", "c"])
                if mac.isOn("bundle:\(app)") == nil {
                    log.append("add \(app)")
                    mac.add(app, programs: app == "a" ? ["helper"] : [])
                } else {
                    log.append("remove \(app)")
                    mac.remove(app)
                }
            case ..<85:
                mac.refusal = mac.refusal != .none ? .none : chance(50) ? .ignored : .givesOwnValueBack
                log.append("refusal \(mac.refusal)")
            case ..<88:
                mac.isReadable.toggle()
                log.append("readable \(mac.isReadable)")
            case ..<90:
                log.append("damage")
                // Whose it was is lost, and only the user's click settles it.
                try? mac.damageRecord()
                end(crash: true)
            case ..<92:
                log.append("turn on unknown")
                if mac.ice.recordNeedsAnswer { mac.letGo(Self.rows) }
                mac.ice.turnOnUnknown()
            case ..<96:
                end(crash: true)
            default:
                end(crash: false)
            }
            if mac.isDead { end(crash: true) }
            mac.stepsLeft = nil
        }

        private func userTurns(_ row: String? = nil) {
            let id = row ?? any(Self.rows)
            guard let isOn = mac.isOn(id) else { return }
            // Judged by what was unknowable when Ice 2 acted, not after this turn.
            judgeTaken()
            log.append("user turns \(id) \(isOn ? "off" : "on")")
            if isOn, mac.recorded.contains(id) {
                if open == id { offWhileOpen.insert(id) } else { unknowable.insert(id) }
            }
            mac.userTurns(id, on: !isOn)
            if !isOn {
                unknowable.remove(id)
                offWhileOpen.remove(id)
            }
        }

        private func end(crash: Bool) {
            if crash {
                crashes += 1
                unknowable.formUnion(offWhileOpen)
                offWhileOpen = []
                log.append("crash")
            } else {
                log.append("quit")
                let left = mac.ice.handBackAll()
                // Without the file this copy never saw it, and it ends here.
                if !mac.isReadable || mac.isDead { unknowable.formUnion(offWhileOpen) }
                if !mac.isDead, left.isEmpty {
                    quits += 1
                    // 3.
                    #expect(!mac.offBy.values.contains(.ice), "\(log)")
                }
                if !mac.isDead, mac.refusal == .none, !mac.isMisled, mac.isReadable, !mac.ice.recordNeedsAnswer {
                    #expect(left.isEmpty, "\(left) \(log)")
                }
            }
            launchAgain()
        }

        private func launchAgain() {
            // A new process, so a refusal of the old one says nothing.
            if chance(70) { mac.refusal = .none }
            if chance(80) { mac.isReadable = true }
            if chance(30) { userTurns() }
            mac.stepsLeft = nil
            launch()
            if chance(40) { mac.stepsLeft = Int.random(in: 0..<10, using: &dice) }
            mac.ice.apply(hidden: hidden, revealing: nil)
            if mac.isDead { launchAgain() }
        }

        private(set) var hasTaken = false

        /// 2.
        private func judgeTaken() {
            let taken = mac.takenFromUser.dropFirst(checkedTaken).filter { !unknowable.contains($0) }
            checkedTaken = mac.takenFromUser.count
            #expect(taken.isEmpty, "taken from the user: \(taken) \(log)")
            if !taken.isEmpty { hasTaken = true }
        }

        func judge() -> Bool {
            let ices = Set(mac.offBy.filter { $0.value == .ice }.keys)
            // 1.
            let missing = ices.subtracting(mac.recorded)
            #expect(missing.isEmpty, "not in the record: \(missing) \(log)")
            judgeTaken()
            unknowable.formIntersection(mac.recorded)
            offWhileOpen.formIntersection(mac.recorded)
            #expect(mac.wrongWrites == 0)
            return missing.isEmpty && !hasTaken && mac.wrongWrites == 0
        }
    }

    @Test func holdsInRandomLives() {
        var crashes = 0, quits = 0, writes = 0
        // ICE_LIVES plays more of them by hand.
        let lives = ProcessInfo.processInfo.environment["ICE_LIVES"].flatMap(UInt64.init) ?? 400
        for seed in 0..<lives {
            let player = Player(seed: seed)
            player.launch()
            for _ in 0..<60 {
                player.turn()
                guard player.judge() else { return }
            }
            crashes += player.crashes
            quits += player.quits
            writes += player.mac.listWrites + player.mac.settingWrites
        }
        // The lives have to be eventful enough to prove anything.
        #expect(crashes > 1000 && quits > 300 && writes > 5000, "\(crashes) \(quits) \(writes)")
    }

    /// One life with everything in it, ended at each of its steps in turn.
    @Test func survivesCrashAtEveryStep() {
        let mine: Set<String> = ["bundle:a", "bundle:b", "system:6"]
        func live(_ mac: SwitchMac) {
            mac.ice.apply(hidden: mine, revealing: nil)
            mac.ice.apply(hidden: mine, revealing: "bundle:a")
            mac.ice.apply(hidden: mine, revealing: nil)
            mac.ice.apply(hidden: ["bundle:b", "bundle:d"], revealing: nil)
            mac.ice.handBackAll()
        }
        func newMac() -> SwitchMac {
            let mac = SwitchMac(apps: ["a", "b", "d"])
            mac.add("users", on: false)
            return mac
        }
        let whole = newMac()
        whole.launch(hiddenAnywhere: mine)
        let first = whole.steps
        live(whole)
        let steps = whole.steps - first
        #expect(steps > 15 && whole.offBy.count == 1)

        for step in 0..<steps {
            let mac = newMac()
            mac.launch(hiddenAnywhere: mine)
            mac.stepsLeft = step
            live(mac)
            #expect(mac.isDead)
            let ices = Set(mac.offBy.filter { $0.value == .ice }.keys)
            #expect(ices.isSubset(of: mac.recorded), "step \(step)")
            let ice = mac.launch(hiddenAnywhere: mine)
            #expect(!ice.recordNeedsAnswer, "step \(step)")
            ice.apply(hidden: mine, revealing: nil)
            #expect(mine.allSatisfy { mac.isOn($0) == false }, "step \(step)")
            #expect(ice.handBackAll().isEmpty)
            #expect(mac.offBy == ["bundle:users": .user], "step \(step)")
        }
    }

    /// The same for the first launch, and for the launch that finds a damaged record.
    @Test func survivesCrashWhileTheRecordIsMade() throws {
        for step in 0..<12 {
            let mac = SwitchMac()
            mac.launch(hiddenAnywhere: [])
            mac.ice.apply(hidden: ["bundle:a"], revealing: nil)
            try mac.damageRecord()
            mac.launch(hiddenAnywhere: ["bundle:a"], dyingAfter: step)
            let ice = mac.launch(hiddenAnywhere: ["bundle:a"])
            #expect(ice.recordNeedsAnswer, "step \(step)")
            #expect(try Data(contentsOf: mac.unreadableURL) == Data("damaged".utf8))

            let fresh = SwitchMac()
            fresh.userTurns("bundle:a", on: false)
            fresh.launch(hiddenAnywhere: ["bundle:a"], dyingAfter: step)
            #expect(!fresh.launch(hiddenAnywhere: ["bundle:a"]).recordNeedsAnswer, "step \(step)")
        }
    }
}
