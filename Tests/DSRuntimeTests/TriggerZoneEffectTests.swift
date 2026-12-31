import DSConfig
import XCTest
@testable import DSRuntime
@testable import DSTesting

/// CFG-TRIGGER: the effect model ported from the VoiceCoil lab, the library / uses / per-App tables, the travel
/// calibration in Local and the zone re-send.
final class TriggerZoneEffectTests: XCTestCase {
    private func effect(_ object: Any) throws -> TriggerZoneEffect {
        try TriggerZoneEffect.parse(try XCTUnwrap(PageBridge.triggerJSON(object)), "$")
    }
    private func preset(_ name: String) throws -> [UInt8] { try XCTUnwrap(try HapticPresets.builtIn.preset(named: name).triggerBytes()) }

    // MARK: the model (lab effects.test.ts / dsControl.test.ts)

    func testEveryBuiltInPresetKeepsItsBytesThroughTheNewModel() throws {
        XCTAssertEqual(TriggerUse.builtIn.count, 25)
        for name in TriggerUse.builtIn {
            let old = try XCTUnwrap(try HapticPresets.builtIn.preset(named: name).trigger, name)
            let converted = TriggerZoneEffect(old)
            XCTAssertEqual(converted.bytes(), try preset(name), name)
            // And through the JSON the page and the library use.
            XCTAssertEqual(try effect(converted.json).bytes(), try preset(name), name)
        }
    }
    func testDefaultUsesPlayWhatTheyPlayedBefore() throws {
        let c = Configuration.builtIn
        for side in ["safety-wall-left", "safety-wall-right", "safety-wall", "press-confirm"] {
            XCTAssertEqual(TriggerUse.bytes(side, in: c), try preset("confirm-wall"), side)
        }
        XCTAssertNil(TriggerUse.sound("wheel-approach", in: c))
        XCTAssertNil(TriggerUse.sound("macro-layer", in: c))
    }
    func testLabEncodings() {
        XCTAssertEqual(TriggerZoneEffect.off.bytes(), [0x05, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0])
        XCTAssertNil(TriggerZoneEffect.off.playedBytes)
        XCTAssertNil(TriggerZoneEffect.raw(Array(repeating: 0, count: 11)).playedBytes)
        XCTAssertEqual(TriggerZoneEffect.weapon(start: 2, end: 5, strength: 8).bytes(), [0x25, 0x24, 0x00, 7, 0, 0, 0, 0, 0, 0, 0])
        XCTAssertEqual(TriggerZoneEffect.bow(start: 1, end: 6, strength: 6, snapForce: 8).bytes(), [0x22, 0x42, 0x00, 5 | (7 << 3), 0, 0, 0, 0, 0, 0, 0])
        XCTAssertEqual(TriggerZoneEffect.galloping(start: 1, end: 9, firstFoot: 2, secondFoot: 5, frequency: 4).bytes(),
                       [0x23, 0x02, 0x02, 5 | (2 << 3), 4, 0, 0, 0, 0, 0, 0])
        XCTAssertEqual(TriggerZoneEffect.machine(start: 1, end: 9, amplitudeA: 4, amplitudeB: 7, frequency: 20, period: 8).bytes(),
                       [0x27, 0x02, 0x02, 4 | (7 << 3), 20, 8, 0, 0, 0, 0, 0])
        // Strength 0 is 「关」, as in the lab.
        XCTAssertNil(TriggerZoneEffect.feedback(position: 3, strength: 0).playedBytes)
        XCTAssertEqual(TriggerZoneEffect.slopeStrengths(0, 9, 1, 8), (0..<10).map { Int((1 + 7 * Double($0) / 9 + 0.5).rounded(.down)) })
    }
    func testVibrationCurveSendsTheFrequencyOfItsZone() {
        let curve = TriggerZoneEffect.vibrationCurve([.init(x: 0, y: 4, f: 20), .init(x: 5, y: 4, f: 20), .init(x: 5, y: 8, f: 80), .init(x: 10, y: 8, f: 80)],
                                                     frequency: 40)
        let freqs = curve.zoneFrequencies!
        XCTAssertEqual(freqs.count, 10)
        XCTAssertEqual(freqs[0], 20); XCTAssertEqual(freqs[9], 80)
        let sound = curve.sound!
        XCTAssertEqual(sound.bytes(zone: 0)[9], 20); XCTAssertEqual(sound.bytes(zone: 9)[9], 80)
        XCTAssertEqual(sound.bytes(zone: 0)[0], 0x26)
    }
    func testJSONRoundTripsAndRejectsOutOfRange() throws {
        let samples: [TriggerZoneEffect] = [
            .off, .feedback(position: 2, strength: 6), .weapon(start: 2, end: 6, strength: 5),
            .vibration(position: 1, amplitude: 4, frequency: 30), .multiFeedback([0, 1, 2, 3, 4, 5, 6, 7, 8, 8]),
            .slope(start: 1, end: 8, startStrength: 1, endStrength: 8, down: false), .slope(start: 1, end: 8, startStrength: 8, endStrength: 1, down: true),
            .multiVibration(frequency: 40, amplitudes: [1, 2, 3, 4, 5, 6, 7, 8, 8, 8]), .bow(start: 1, end: 6, strength: 6, snapForce: 8),
            .galloping(start: 1, end: 9, firstFoot: 2, secondFoot: 5, frequency: 4),
            .machine(start: 1, end: 9, amplitudeA: 4, amplitudeB: 7, frequency: 20, period: 8),
            .forceCurve([.init(x: 0, y: 0, f: nil), .init(x: 10, y: 8, f: nil)]),
            .vibrationCurve([.init(x: 0, y: 2, f: 30), .init(x: 10, y: 6, f: 90)], frequency: 40),
            .raw([0x21, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10]),
        ]
        for sample in samples { XCTAssertEqual(try effect(sample.json), sample, sample.type) }
        for bad: [String: Any] in [
            ["type": "feedback", "position": 2, "strength": 9],
            ["type": "feedback", "position": 2, "strength": 2.5],
            ["type": "feedback", "position": 2, "strength": 2, "extra": 1],
            ["type": "weapon", "start": 6, "end": 4, "strength": 3],
            ["type": "forceCurve", "points": [["x": 11, "y": 0]]],
            ["type": "forceCurve", "points": [["x": 5, "y": 0], ["x": 2, "y": 0]]],
            ["type": "forceCurve", "points": Array(repeating: ["x": 1, "y": 1], count: 33)],
            ["type": "raw", "bytes": [0x99, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]],
            ["type": "raw", "bytes": [0x21, 300, 0, 0, 0, 0, 0, 0, 0, 0, 0]],
            ["type": "sparkle"],
        ] {
            XCTAssertThrowsError(try effect(bad), "\(bad)")
        }
        // The old `{"kind": …}` form is still read.
        XCTAssertEqual(try effect(["kind": "feedback", "position": 3, "strength": 5]).bytes(), TriggerZoneEffect.feedback(position: 3, strength: 5).bytes())
    }

    // MARK: the configuration

    func testLibraryUsesAndAppsResolve() throws {
        let c = ConfigFixture.value(#""triggerEffects":{"library":{"soft-stop":{"label":"软停","trigger":"R2","effect":{"type":"feedback","position":4,"strength":3}}},"#
            + #""apps":{"com.example.game":{"r2":"soft-stop","l2":"damped-wall"}}},"#
            + #""triggerUses":{"safety-wall-left":"off","safety-wall-right":"soft-stop","wheel-approach":"soft-stop"}"#)
        XCTAssertEqual(c.triggerEffects.library["soft-stop"]?.label, "软停")
        XCTAssertEqual(TriggerUse.bytes("safety-wall-right", in: c), TriggerZoneEffect.feedback(position: 4, strength: 3).bytes())
        XCTAssertNil(TriggerUse.sound("safety-wall-left", in: c))
        XCTAssertNotNil(TriggerUse.sound("wheel-approach", in: c))
        XCTAssertEqual(c.triggerEffects.apps["com.example.game"], .init(l2: "damped-wall", r2: "soft-stop"))
        // Written back and read again, the same.
        let again = Configuration.resolve(data: try c.encoded(), arguments: [])
        XCTAssertEqual(again.diagnostics, [])
        XCTAssertEqual(again.configuration.triggerEffects, c.triggerEffects)
        XCTAssertEqual(again.configuration.triggerUses, c.triggerUses)
    }
    func testTheOldOneWallStillSetsBothSides() {
        let c = ConfigFixture.value(#""triggerUses":{"safety-wall":"damped-wall"}"#)
        XCTAssertEqual(TriggerUse.effect("safety-wall-left", in: c), "damped-wall")
        XCTAssertEqual(TriggerUse.effect("safety-wall-right", in: c), "damped-wall")
    }
    func testBadReferencesAreRejected() {
        for body in [
            #""triggerUses":{"recording":"soft-stop"}"#,
            #""triggerEffects":{"apps":{"com.example.game":{"r2":"soft-stop"}}}"#,
            #""triggerEffects":{"library":{"confirm-wall":{"effect":{"type":"off"}}}}"#,
            #""triggerEffects":{"library":{"off":{"effect":{"type":"off"}}}}"#,
            #""triggerEffects":{"library":{"Soft":{"effect":{"type":"off"}}}}"#,
            #""triggerEffects":{"library":{"soft":{"trigger":"L3","effect":{"type":"off"}}}}"#,
            #""triggerEffects":{"library":{"soft":{"effect":{"type":"feedback","position":2,"strength":12}}}}"#,
            #""triggerEffects":{"apps":{"not a bundle":{}}}"#,
        ] {
            let r = ConfigFixture.resolve("{\"schemaVersion\":1," + body + "}")
            XCTAssertFalse(r.diagnostics.isEmpty, body)
        }
    }

    // MARK: calibration (Local only)

    func testCalibrationIsCheckedAndStaysInLocal() throws {
        let zones = [0, 0.05, 0.1, 0.2, 0.3, 0.4, 0.5, 0.6, 0.7, 0.8]
        XCTAssertNotNil(TriggerCalibration.checked(["l2": zones, "measuredAt": "2026-11-24T10:00:00Z",
                                                    "holds": [["zone": 3, "side": "L2", "value": 0.25]]]))
        XCTAssertNil(TriggerCalibration.checked(["l2": Array(zones.reversed())]))
        XCTAssertNil(TriggerCalibration.checked(["l2": Array(zones.prefix(9))]))
        XCTAssertNil(TriggerCalibration.checked(["l2": zones, "secret": 1]))
        XCTAssertNil(TriggerCalibration.checked(["holds": [["zone": 12, "side": "L2", "value": 0.2]]]))

        let dir = try ConfigFixture.directory()
        let store = LocalStore(); store.use(directory: dir.path)
        store.set(TriggerCalibration.section, "l2", zones)
        let file = try Data(contentsOf: dir.appendingPathComponent("local.json"))
        XCTAssertNoThrow(try Configuration.localRoot(file))
        let again = LocalStore(); again.use(directory: dir.path)
        XCTAssertEqual(TriggerCalibration.zones(again.value(TriggerCalibration.section, "l2")), zones)
        // Never in the shareable configuration.
        XCTAssertFalse(String(decoding: try Configuration.builtIn.encoded(local: false), as: UTF8.self).contains("triggerCalibration"))
        // A bad section in local.json is refused.
        XCTAssertThrowsError(try Configuration.localRoot(Data(#"{"schemaVersion":1,"triggerCalibration":{"l2":[1,0,0,0,0,0,0,0,0,0]}}"#.utf8)))
    }

    // MARK: zones and the re-send

    func testTravelToZone() {
        XCTAssertEqual(TriggerTravel.zoneIndex(at: 0), 0)
        XCTAssertEqual(TriggerTravel.zoneIndex(at: 0.35), 3)
        XCTAssertEqual(TriggerTravel.zoneIndex(at: 1), 9)
        // The wall further forward: the same travel is a later zone.
        let early = [0, 0.02, 0.04, 0.06, 0.08, 0.1, 0.12, 0.14, 0.16, 0.18]
        XCTAssertEqual(TriggerTravel.zoneIndex(at: 0.15, zones: early), 7)
    }
    func testZoneResendThrottlesAndSendsTheLastChange() {
        var r = ZoneResend()
        XCTAssertEqual(r.check(20, now: 0), .now); r.wrote(20, now: 0)
        XCTAssertEqual(r.check(20, now: 0.001), .none, "same frequency: nothing")
        XCTAssertEqual(r.check(40, now: 0.004), .after(0.012))
        XCTAssertEqual(r.check(60, now: 0.008), .none, "already waiting")
        r.wrote(60, now: 0.016)
        XCTAssertEqual(r.check(80, now: 0.040), .now)
        XCTAssertEqual(r.check(nil, now: 0.041), .none)
        XCTAssertNil(r.sent)
    }
}

/// CFG-TRIGGER: what `HapticPlayback` sends for the new uses.
final class TriggerPlaybackTests: XCTestCase {
    private var clock: ConnectionClock!, frames: [HapticFrame] = [], playback: HapticPlayback!
    private let off = [UInt8](repeating: 0, count: 11)
    override func setUp() {
        clock = ConnectionClock(); frames = []
        playback = HapticPlayback(scheduler: clock.scheduler, gapMS: 60, sendDelayMS: 900, startDelayMS: 0, stopDelayMS: 0,
                                  motorPlayer: nil, rumbleScale: 1, write: { [weak self] in self?.frames.append($0); return true })
        playback.resume(enabled: true)
    }
    override func tearDown() {
        playback.suspend(); Configuration.live = .builtIn; TriggerCalibration.save([:])
    }
    private var last: HapticFrame { frames.last! }
    private func preset(_ name: String) throws -> [UInt8] { try XCTUnwrap(try HapticPresets.builtIn.preset(named: name).triggerBytes()) }
    private let curve = TriggerZoneEffect.vibrationCurve([.init(x: 0, y: 4, f: 20), .init(x: 5, y: 4, f: 20), .init(x: 5, y: 4, f: 80), .init(x: 10, y: 4, f: 80)],
                                                         frequency: 40)

    func testEachWallPlaysItsOwnSideAndOffIsNoWall() throws {
        Configuration.live = ConfigFixture.value(#""triggerUses":{"safety-wall-left":"off","safety-wall-right":"damped-wall"}"#)
        try playback.setWall(named: TriggerUse.effect("safety-wall"), side: .left, on: true)
        try playback.setWall(named: TriggerUse.effect("safety-wall"), side: .right, on: true)
        XCTAssertEqual(last.left, off)
        XCTAssertEqual(last.right, try preset("damped-wall"))
        try playback.setWall(named: TriggerUse.effect("safety-wall"), side: .right, on: false)
        XCTAssertEqual(last.right, off)
    }
    func testAuditionSitsBelowTheWallAndGoesOnToggle() throws {
        playback.audition(left: .some(.feedback(position: 2, strength: 4)), right: .none)
        XCTAssertEqual(last.left, TriggerZoneEffect.feedback(position: 2, strength: 4).bytes())
        XCTAssertTrue(playback.auditioning)
        try playback.setWall(named: "confirm-wall", side: .left, on: true)
        XCTAssertEqual(last.left, try preset("confirm-wall"))
        try playback.setWall(named: "confirm-wall", side: .left, on: false)
        XCTAssertEqual(last.left, TriggerZoneEffect.feedback(position: 2, strength: 4).bytes())
        // Turning the controller's desktop mode off lets go of every trigger, the new slots too.
        playback.setEnabled(false, announce: false)
        XCTAssertEqual(last.left, off)
        playback.setEnabled(true, announce: false)
        XCTAssertFalse(playback.auditioning)
        XCTAssertEqual(last.left, off)
    }
    func testTheFrontAppsRestingEffect() throws {
        let c = ConfigFixture.value(#""triggerEffects":{"apps":{"com.example.game":{"r2":"damped-wall"}}}"#)
        let before = frames.count
        playback.front(app: "com.example.other", in: c)
        XCTAssertEqual(frames.count, before, "nothing changes: nothing sent")
        playback.front(app: "com.example.game", in: c)
        XCTAssertEqual(last.right, try preset("damped-wall"))
        // It does not push the triggers up while they hold the loadout open.
        playback.wheelHeld(true); XCTAssertEqual(last.right, off)
        playback.wheelHeld(false); XCTAssertEqual(last.right, try preset("damped-wall"))
        // Anything else on that trigger wins.
        try playback.setWall(named: "confirm-wall", side: .right, on: true)
        XCTAssertEqual(last.right, try preset("confirm-wall"))
        try playback.setWall(named: "confirm-wall", side: .right, on: false)
        playback.front(app: nil, in: c)
        XCTAssertEqual(last.right, off)
    }
    func testTogglingOffReleasesEveryTriggerSlot() throws {
        let c = ConfigFixture.value(#""triggerUses":{"wheel-approach":"damped-wall","macro-layer":"light-feedback"},"#
            + #""triggerEffects":{"apps":{"com.example.game":{"l2":"damped-wall","r2":"damped-wall"}}}"#)
        Configuration.live = c
        playback.front(app: "com.example.game", in: c)
        playback.layerEntered(.macro)
        playback.wheelApproach(true)
        playback.audition(left: .some(.feedback(position: 1, strength: 2)), right: .some(curve))
        try playback.setWall(named: "confirm-wall", side: .right, on: true)
        XCTAssertNotEqual(last.left, off); XCTAssertNotEqual(last.right, off)
        playback.setEnabled(false, announce: false)
        XCTAssertEqual(last.left, off); XCTAssertEqual(last.right, off)
        // Back on: the walls, the audition, the approach and the macro layer are gone; the app's resting effect is the
        // front app's, so it comes back.
        playback.setEnabled(true, announce: false)
        XCTAssertFalse(playback.auditioning)
        XCTAssertEqual(last.right, try preset("damped-wall"))
    }
    func testWheelApproachAndMacroLayerAreSilentByDefault() {
        let before = frames.count
        playback.wheelApproach(true); playback.wheelApproach(false)
        XCTAssertEqual(frames.count, before)
        Configuration.live = ConfigFixture.value(#""triggerUses":{"wheel-approach":"damped-wall"}"#)
        playback.wheelApproach(true)
        XCTAssertEqual(last.left, last.right)
        XCTAssertNotEqual(last.left, off)
    }
    func testAVibrationCurveFollowsTheZoneOverTime() {
        playback.audition(left: .none, right: .some(curve))
        XCTAssertEqual(last.right[9], 20)
        let start = frames.count
        playback.travel(l2: 0, r2: 0.2)
        XCTAssertEqual(frames.count, start, "same frequency: not re-sent")
        clock.advance(0.1)
        playback.travel(l2: 0, r2: 0.8)
        XCTAssertEqual(last.right[9], 80)
        // Inside the gap: held, then sent once the gap ends with where the trigger is then.
        playback.travel(l2: 0, r2: 0.1)
        XCTAssertEqual(last.right[9], 80)
        clock.advance(ZoneResend.gap)
        XCTAssertEqual(last.right[9], 20)
    }
    func testTheCalibrationMovesTheZones() {
        // The calibration is kept in LocalStore, as the App wires it.
        let stored = TriggerCalibration.stored, store = TriggerCalibration.store
        TriggerCalibration.stored = { LocalStore.shared.value(TriggerCalibration.section, $0) }
        TriggerCalibration.store = { LocalStore.shared.set(TriggerCalibration.section, $0, $1) }
        defer { TriggerCalibration.stored = stored; TriggerCalibration.store = store; TriggerCalibration.forget() }
        playback.audition(left: .none, right: .some(curve))
        clock.advance(0.1)
        playback.travel(l2: 0, r2: 0.3)
        XCTAssertEqual(last.right[9], 20)
        // A wall test that found the zones far forward: 0.3 is now past the middle.
        TriggerCalibration.save(["r2": [0, 0.03, 0.06, 0.09, 0.12, 0.15, 0.18, 0.21, 0.24, 0.27]])
        clock.advance(0.1)
        playback.travel(l2: 0, r2: 0.3)
        XCTAssertEqual(last.right[9], 80)
    }
}
