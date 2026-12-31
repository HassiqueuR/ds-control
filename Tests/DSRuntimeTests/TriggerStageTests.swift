import DSBase
import DSProtocol
import Foundation
import PAL
import VoiceCoil
import XCTest
@testable import DSConfig
@testable import DSRuntime
@testable import DSTesting

/// R8–R10 and R13: new gestures hold back only their own buttons; everything else passes untouched.
final class TriggerStageTests: XCTestCase {
    private var stage = TriggerStage()
    private func feed(_ buttons: Set<DesktopInput.Button>, l2: Float = 0, leftY: Float = 0, at t: Double,
                      _ config: Configuration) -> TriggerStage.Result {
        stage.receive(DesktopInput.Snapshot(buttons: buttons, l2: l2, leftY: leftY), configuration: config, at: t)
    }

    func testWithoutNewGesturesEveryPressPassesAtOnce() {
        let config = Configuration.builtIn
        for (t, buttons) in [(0.0, [DesktopInput.Button.cross]), (0.1, [.cross, .l1]), (0.2, [.l1]), (0.3, [])] {
            let result = feed(Set(buttons), at: t, config)
            XCTAssertEqual(result.input.buttons, Set(buttons)); XCTAssertTrue(result.fired.isEmpty); XCTAssertTrue(result.before.isEmpty)
        }
        XCTAssertTrue(stage.atRest)
    }

    func testHoldDoubleAndChordEachDecideOnlyTheirButtons() {
        let config = ConfigFixture.value(#""triggers":{"hold:triangle":"copy","double:circle":"cut","chord:square+cross":"paste"}"#)
        // Long-press fires after 0.4 s; the engine never sees △.
        XCTAssertTrue(feed([.triangle], at: 0, config).input.buttons.isEmpty)
        XCTAssertEqual(feed([.triangle], at: 0.41, config).fired, [.copy])
        XCTAssertTrue(feed([], at: 0.5, config).before.isEmpty)
        // A short press is handed back as a plain press.
        _ = feed([.triangle], at: 1, config)
        XCTAssertEqual(feed([], at: 1.1, config).before.map(\.buttons), [[.triangle]])
        // Double-tap fires on the second press; a single tap comes back after the window.
        _ = feed([.circle], at: 2, config); _ = feed([], at: 2.05, config)
        XCTAssertEqual(feed([.circle], at: 2.1, config).fired, [.cut]); _ = feed([], at: 2.15, config)
        _ = feed([.circle], at: 3, config); _ = feed([], at: 3.05, config)
        XCTAssertEqual(feed([], at: 3.31, config).before.map(\.buttons), [[.circle]])
        // Design 15: a chord within the 0.15 s window; one member alone passes through after it (a drag still works).
        _ = feed([.square], at: 4, config)
        let chord = feed([.square, .cross], at: 4.1, config)
        XCTAssertEqual(chord.fired, [.paste]); XCTAssertTrue(chord.input.buttons.isEmpty)
        _ = feed([], at: 4.1, config)
        XCTAssertTrue(feed([.cross], at: 5, config).input.buttons.isEmpty)
        XCTAssertTrue(feed([.cross], at: 5.1, config).input.buttons.isEmpty)
        XCTAssertEqual(feed([.cross], at: 5.16, config).input.buttons, [.cross])
        _ = feed([], at: 5.3, config)
        XCTAssertTrue(stage.atRest)
    }

    func testL1L2LayerFiresAtOnceAndRepeatsWithNothingReachingTheEngine() {
        let config = ConfigFixture.value(#""triggers":{"combo:down,down":"copy"}"#)
        XCTAssertEqual(feed([.l1], at: 0, config).input.buttons, [.l1])
        let enter = feed([.l1], l2: 0.8, at: 0.05, config)
        XCTAssertTrue(enter.reset); XCTAssertTrue(enter.input.buttons.isEmpty); XCTAssertEqual(enter.input.l2, 0)
        XCTAssertEqual(feed([.l1, .up], l2: 0.8, at: 0.1, config).fired, [.volume_up])     // nothing longer starts with ↑
        _ = feed([.l1], l2: 0.8, at: 0.15, config)
        XCTAssertEqual(feed([.l1, .up], l2: 0.8, at: 0.2, config).fired, [.volume_up])     // held: press again repeats
        _ = feed([.l1], l2: 0.8, at: 0.25, config)
        XCTAssertTrue(feed([.l1, .down], l2: 0.8, at: 0.3, config).fired.isEmpty)          // ↓ could become ↓↓: wait
        _ = feed([.l1], l2: 0.8, at: 0.35, config)
        XCTAssertEqual(feed([.l1, .down], l2: 0.8, at: 0.4, config).fired, [.copy])
        _ = feed([.l1], l2: 0.8, at: 0.45, config)
        XCTAssertTrue(feed([.l1, .down], l2: 0.8, at: 0.5, config).fired.isEmpty)
        XCTAssertEqual(feed([.l1, .down], at: 0.55, config).fired, [.volume_down])         // released: ↓ alone
        XCTAssertTrue(feed([.l1, .down], at: 0.6, config).input.buttons.isEmpty)          // still hidden until let go
        _ = feed([], at: 0.7, config)
        XCTAssertEqual(feed([.l1], leftY: 0.9, at: 1, config).input.leftY, 0.9)           // L2 first, then L1: no combo
        _ = feed([], at: 1.1, config); _ = feed([], l2: 0.8, at: 1.2, config)
        XCTAssertFalse(feed([.l1], l2: 0.8, at: 1.3, config).reset)
        XCTAssertNotNil(try? Configuration.validated(Data(#"{"schemaVersion":1,"triggers":{"combo:leftStickUp":"copy"}}"#.utf8)))
        XCTAssertNil(try? Configuration.validated(Data(#"{"schemaVersion":1,"triggers":{"hold:r2":"copy"}}"#.utf8)))
    }

    /// TSK-TEACH R2: each step, a fire, a wrong step, a reversed prefix and a shallow L2 are reported for the tutorial.
    func testComboEventsTellTheTutorialEachStepAndWhyATryFailed() {
        let config = ConfigFixture.value(#""triggers":{"seq:l1+l2>right,left,right,left":"copy"}"#)
        let mine = "seq:l1+l2>right,left,right,left", prefix = ["l1", "l2"]
        _ = feed([.l1], at: 0, config)
        XCTAssertEqual(feed([.l1], l2: 0.3, at: 0.05, config).events, [])
        XCTAssertEqual(feed([.l1], l2: 0.8, at: 0.1, config).events, [.step(prefix: prefix, steps: [])])
        XCTAssertEqual(feed([.l1, .right], l2: 0.8, at: 0.2, config).events, [.step(prefix: prefix, steps: ["right"])])
        _ = feed([.l1], l2: 0.8, at: 0.25, config)
        XCTAssertEqual(feed([.l1, .right], l2: 0.8, at: 0.3, config).events,
                       [.wrong(prefix: prefix, steps: ["right", "right"]), .step(prefix: prefix, steps: ["right"])])
        for (i, step) in [DesktopInput.Button.left, .right, .left].enumerated() {
            _ = feed([.l1], l2: 0.8, at: 0.4 + Double(i) * 0.1, config)
            let result = feed([.l1, step], l2: 0.8, at: 0.45 + Double(i) * 0.1, config)
            if i == 2 { XCTAssertEqual(result.events.last, .fired(mine)); XCTAssertEqual(result.fired, [.copy]) }
        }
        _ = feed([], at: 1, config)
        // L2 first, then L1: said, and nothing starts.
        _ = feed([], l2: 0.8, at: 1.1, config)
        XCTAssertEqual(feed([.l1], l2: 0.8, at: 1.2, config).events, [.reversed(prefix)])
        _ = feed([],at:1.3,config)
        _ = feed([.l1],l2:0.3,at:1.4,config)
        XCTAssertEqual(feed([.l1],l2:0.3,at:1.81,config).events,[.shallow])
    }

    /// L2 aims (`gyroCursor`): the keys bound after it are taken, and it, a click, a drag begun before it and the sticks are not.
    func testL2ThatAimsTakesOnlyTheKeysBoundAfterIt() {
        func config(_ aims: Bool) -> Configuration {
            ConfigFixture.value(#""parameters":{"gyroCursor":\#(aims)},"triggers":{"seq:l2>square":"copy"}"#)
        }
        for held in [[], [.cross]] as [Set<DesktopInput.Button>] {
            stage = TriggerStage()
            let on = config(true)
            _ = feed(held, at: 0, on)
            _ = feed(held, l2: 1, at: 0.1, on)
            let drag = feed([.cross], l2: 1, leftY: 1, at: 0.4, on)
            XCTAssertEqual(drag.input.l2, 1); XCTAssertEqual(drag.input.buttons, [.cross]); XCTAssertEqual(drag.input.leftY, 1)
            _ = feed([], l2: 1, at: 0.5, on)
            let copy = feed([.square], l2: 1, at: 0.6, on)
            XCTAssertEqual(copy.fired, [.copy]); XCTAssertEqual(copy.input.buttons, []); XCTAssertEqual(copy.input.l2, 1)
            XCTAssertEqual(feed([], l2: 1, at: 0.7, on).fired, [])
            XCTAssertEqual(feed([.square], l2: 1, at: 0.8, on).fired, [.copy])
            XCTAssertEqual(feed([], at: 0.9, on).before.count, 0)
            let late = feed([.square], at: 1, on)
            XCTAssertEqual(late.fired, [.copy], "a moment after L2 it is still L2's"); XCTAssertEqual(late.input.buttons, [])
            XCTAssertEqual(feed([.square], at: 1.2, on).input.buttons, [], "and so until it is let go")
            _ = feed([], at: 1.3, on)
            let alone = feed([.square], at: 1.5, on)
            XCTAssertEqual(alone.input.buttons, [.square], "alone it is what it was"); XCTAssertEqual(alone.fired, [])
        }
        stage = TriggerStage()
        let on = config(true)
        _ = feed([], at: 0, on); _ = feed([], l2: 0.25, at: 0.1, on)
        let light = feed([.square], l2: 0.15, at: 0.4, on)
        XCTAssertEqual(light.fired, [.copy], "lightly pulled it already aims"); XCTAssertEqual(light.input.buttons, [])
        _ = feed([], at: 0.5, on)
        XCTAssertEqual(feed([.l1], at: 0.55, on).input.buttons, [.l1])
        XCTAssertTrue(feed([.l1], l2: 0.8, at: 0.6, on).reset, "L1 right after it, then L2: the L1 + L2 layer")
        stage = TriggerStage()
        let off = config(false)
        _ = feed([], at: 0, off); _ = feed([], l2: 1, at: 0.1, off)
        XCTAssertEqual(feed([.cross], l2: 1, at: 0.4, off).input.buttons, [], "it holds everything back when it does not aim")
    }
    func testAnyKeyCanBeAPrefixAndTogetherStillMeansChord() {
        let config = ConfigFixture.value(#""triggers":{"seq:cross>circle":"copy","chord:circle+cross":"cut"}"#)
        let held = feed([.cross], at: 0, config)
        XCTAssertTrue(held.input.buttons.isEmpty); XCTAssertFalse(held.reset)
        XCTAssertEqual(feed([.cross, .circle], at: 0.2, config).fired, [.copy])               // held, then pressed
        _ = feed([.cross], at: 0.3, config)
        XCTAssertEqual(feed([.cross, .circle], at: 0.4, config).fired, [.copy])               // again while held
        XCTAssertTrue(feed([], at: 0.5, config).before.isEmpty)                               // used: no ✕ tap
        _ = feed([.cross], at: 1, config)
        XCTAssertEqual(feed([], at: 1.2, config).before.map(\.buttons), [[.cross]])         // alone: a plain ✕ on release
        _ = feed([.cross], at: 2, config)
        XCTAssertEqual(feed([.cross, .circle], at: 2.02, config).fired, [.cut])               // within the window: the chord
        _ = feed([], at: 2.1, config)
        XCTAssertTrue(stage.atRest)
    }

    /// AIDA: L1 in a chord (and nothing else) goes through at once, so L1 and a key right after it is still the L1 layer.
    func testL1OfAChordIsNeverHeldBack() {
        let config = ConfigFixture.value(#""triggers":{"chord:l1+r1":"aida_toggle"},"parameters":{"comboWindow":0.1}"#)
        XCTAssertEqual(feed([.l1], at: 0, config).input.buttons, [.l1])
        XCTAssertEqual(feed([.l1, .cross], at: 0.04, config).input.buttons, [.l1, .cross])   // the layer's ✕, not a plain one
        let up = feed([], at: 0.08, config)
        XCTAssertTrue(up.before.isEmpty); XCTAssertTrue(up.fired.isEmpty)                    // nothing given back twice
        _ = feed([.l1], at: 1, config)
        let chord = feed([.l1, .r1], at: 1.05, config)                                       // together: the engine starts over
        XCTAssertEqual(chord.fired, [.aida_toggle]); XCTAssertTrue(chord.reset); XCTAssertTrue(chord.input.buttons.isEmpty)
        XCTAssertTrue(feed([.r1], at: 1.2, config).input.buttons.isEmpty)
        _ = feed([], at: 1.3, config)
        _ = feed([.r1], at: 2, config)
        XCTAssertEqual(feed([.l1, .r1], at: 2.05, config).fired, [.aida_toggle])             // R1 first is the same
        _ = feed([], at: 2.3, config)
        _ = feed([.l1], at: 3, config)
        XCTAssertTrue(feed([.l1, .r1], at: 3.2, config).fired.isEmpty)                       // L1 held, R1 later: the layer's R1
        XCTAssertEqual(feed([.l1, .r1], at: 3.31, config).input.buttons, [.l1, .r1])
        // The web layer shows L1 late; the time it really went down counts.
        _ = feed([], at: 3.5, config)
        XCTAssertTrue(stage.receive(.init(buttons: [.l1, .r1]), configuration: config, at: 4, l1Since: 3.8).fired.isEmpty)
    }

    /// Design 15: R1 in a chord is decided before the engine sees it, so R1+□ no longer becomes the switcher.
    func testR1ChordIsDecidedBeforeTheEngineAndTheWindowIsAdjustable() {
        let config = ConfigFixture.value(#""triggers":{"chord:r1+square":"copy"}"#)
        XCTAssertTrue(feed([.r1], at: 0, config).input.buttons.isEmpty)
        let chord = feed([.r1, .square], at: 0.12, config)
        XCTAssertEqual(chord.fired, [.copy]); XCTAssertTrue(chord.notes.contains { $0.contains("copy") })
        _ = feed([], at: 0.3, config)
        let quick = ConfigFixture.value(#""triggers":{"chord:r1+square":"copy"},"parameters":{"comboWindow":0.05}"#)
        _ = feed([.r1], at: 1, quick)
        XCTAssertEqual(feed([.r1], at: 1.06, quick).input.buttons, [.r1])                     // past the shorter window: plain R1
        _ = feed([], at: 1.3, quick)
    }
}

/// TSK-INPUT R3: holding PS for 0.6 s summons the app; a shorter press comes back as a plain PS on release.
final class AppHoldTests: XCTestCase {
    private var stage = TriggerStage()
    private func feed(_ buttons: Set<DesktopInput.Button>, at t: Double, _ config: Configuration = .builtIn) -> TriggerStage.Result {
        stage.receive(DesktopInput.Snapshot(buttons: buttons), configuration: config, at: t)
    }

    func testHoldingPSSummonsOnceAndAShortPressComesBackOnRelease() {
        XCTAssertTrue(feed([.home], at: 0).input.buttons.isEmpty)
        let tap = feed([], at: 0.3)
        XCTAssertEqual(tap.before.map(\.buttons), [[.home]]); XCTAssertFalse(tap.showApp)
        _ = feed([.home], at: 1)
        XCTAssertFalse(feed([.home], at: 1.59).showApp)
        let held = feed([.home], at: 1.6)
        XCTAssertTrue(held.showApp); XCTAssertTrue(held.fired.isEmpty); XCTAssertEqual(held.events, [.fired("hold:home@0.6")])
        XCTAssertFalse(feed([.home], at: 3).showApp)
        let up = feed([], at: 3.1)
        XCTAssertTrue(up.before.isEmpty); XCTAssertFalse(up.showApp)
        XCTAssertTrue(stage.atRest)
    }

    func testOtherButtonsAndAPSDoubleTapAreUnchanged() {
        XCTAssertEqual(feed([.cross], at: 0).input.buttons, [.cross]); _ = feed([], at: 0.1)
        let config = ConfigFixture.value(#""triggers":{"double:home":"copy"}"#)
        _ = feed([.home], at: 1, config); _ = feed([], at: 1.05, config)
        let second = feed([.home], at: 1.1, config)
        XCTAssertEqual(second.fired, [.copy]); XCTAssertFalse(second.showApp)
        XCTAssertFalse(feed([.home], at: 1.8, config).showApp)   // the second press was the double-tap, not a hold
    }
}
