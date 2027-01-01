import DSConfig
import PAL
import PALTesting
import VoiceCoil
import XCTest
@testable import DSRuntime
@testable import DSTesting

/// Reports of one steady turn, 4 ms apart on the sensor's clock.
private struct Turning {
    var clock: UInt32 = 0
    mutating func reports(_ turn: SIMD3<Double>, seconds: Double, noise: Double = 0) -> [GyroInput.Sample] {
        (0..<Int((seconds / 0.004).rounded())).map { n in
            clock = clock &+ 12_000
            return .init(turn: turn + SIMD3(repeating: n % 2 == 0 ? noise : -noise), timestamp: clock)
        }
    }
}
private extension GyroInput.Sample { var time: Double { Double(timestamp) / 3_000_000 } }
private func total(_ output: [DesktopInput.Output]) -> (x: Double, y: Double) {
    TouchSamples.movement(output).reduce((0, 0)) { ($0.0 + $1.0, $0.1 + $1.1) }
}

final class GyroInputTests: XCTestCase {
    private func moved(_ turn: SIMD3<Double>, speed: Double = 10, seconds: Double = 1.06, from clock: UInt32 = 0) -> (x: Double, y: Double) {
        var motion = GyroInput.Motion(speed: speed), turning = Turning(clock: clock)
        return total(turning.reports(turn, seconds: seconds).flatMap { motion.receive($0, at: $0.time) })
    }
    func testThePointerFollowsTheController() {
        // Ten degrees at ten points each: left is y +, the top edge rising is x +. Leaning (z) moves nothing.
        for (turn, x, y) in [(SIMD3(0, 10, 0), -100.0, 0.0), (SIMD3(0, -10, 0), 100, 0), (SIMD3(10, 0, 0), 0, -100), (SIMD3(-10, 0, 0), 0, 100), (SIMD3(0, 0, 50), 0, 0)] as [(SIMD3<Double>, Double, Double)] {
            let to = moved(turn)
            XCTAssertEqual(to.x, x, accuracy: 2); XCTAssertEqual(to.y, y, accuracy: 2)
        }
        XCTAssertEqual(moved([0, -10, 0], speed: 20).x, 200, accuracy: 3)
        XCTAssertEqual(moved([0, -10, 0], from: .max - 1_000_000).x, 100, accuracy: 2, "the sensor's clock wraps")
    }
    /// Smoothing halves a shake of ten a second and more, and what it holds back comes: the way is as long, a little later.
    func testSmoothingSteadiesAShakingHandAndLosesNothing() {
        func shaken(_ smoothing: Double, turn: Double) -> (most: Double, end: Double) {
            var motion = GyroInput.Motion(speed: 20, smoothing: smoothing), x = 0.0, most = 0.0
            for n in 0..<600 {
                let time = Double(n) * 0.002, moving = time > 0.1 && time < 0.9
                let rate = moving ? turn + (turn == 0 ? 60 * cos(2 * Double.pi * 10 * (time - 0.1)) : 0) : 0
                x += total(motion.receive(.init(turn: [0, -rate, 0], timestamp: UInt32(n) * 6_000), at: time)).x
                most = max(most, abs(x))
            }
            return (most, x)
        }
        let plain = shaken(0, turn: 0), smooth = shaken(0.03, turn: 0)
        XCTAssertGreaterThan(plain.most, 17); XCTAssertLessThan(smooth.most, plain.most * 0.7)
        XCTAssertEqual(shaken(0.03, turn: 50).end, shaken(0, turn: 50).end, accuracy: 2)
    }
    /// Ten degrees go as far at any depth of L2, also while the finger eases to half way; letting go drags nothing along.
    func testTheDepthOfL2ChangesNothingAndLettingGoMovesLittle() {
        var motion = GyroInput.Motion(speed: 10), turning = Turning()
        func turn(_ depth: Double, _ seconds: Double = 0.2) -> Double {
            total(turning.reports([0, -50, 0], seconds: seconds).flatMap { motion.receive($0, pull: depth, at: $0.time) }).x
        }
        for depth in [0.3, 1] { _ = turn(depth); XCTAssertEqual(turn(depth), 100, accuracy: 2) }
        let eased = [0.94, 0.81, 0.73, 0.68, 0.63, 0.59, 0.55, 0.51, 0.46, 0.45].reduce(0) { $0 + turn($1, 0.012) }   // recorded
        XCTAssertEqual(eased, 60, accuracy: 4, "a finger that eases stops nothing")
        _ = turn(1)
        var way = 0.0
        for n in 1...12 { way += turn(1 - Double(n) * 0.08, 0.004) }   // let go within 48 ms, as most are: 2.4 degrees
        XCTAssertLessThan(abs(way), 10)
    }
    func testARestingHandLeavesThePointerAlone() {
        XCTAssertEqual(abs(moved([0, 0.2, 0]).x), 0)
        XCTAssertLessThan(abs(moved([0, 0.75, 0]).x), 5)   // half the rate, half the movement
    }
    func testTheFirstMomentARepeatedReportAndAGapMoveNothing() {
        var motion = GyroInput.Motion(speed: 10), turning = Turning()
        XCTAssertTrue(turning.reports([0, -100, 0], seconds: 0.06).flatMap { motion.receive($0, at: $0.time) }.isEmpty)
        let next = turning.reports([0, -100, 0], seconds: 0.012)
        XCTAssertFalse(next.flatMap { motion.receive($0, at: $0.time) }.isEmpty)
        XCTAssertTrue(motion.receive(next.last!, at: next.last!.time).isEmpty)
        for (rate, later) in [(-100, 600_000), (.nan, 612_000)] as [(Double, UInt32)] {
            let report = GyroInput.Sample(turn: [0, rate, 0], timestamp: turning.clock &+ later)
            XCTAssertTrue(motion.receive(report, at: report.time).isEmpty)
        }
    }
    /// A swing out and back with a report every 1.25 ms, as over Bluetooth, and the link silent for 25 ms on each way.
    func testASilentLinkNeitherStopsThePointerNorLeavesItElsewhere() {
        for losing in [false, true] {
            var motion = GyroInput.Motion(speed: 20), x = 0.0, out = 0.0, shown = 0.0, beat = 0.0, frozen = 0
            for n in 0...1000 {
                let time = Double(n) * 0.00125, swing = time - 0.1
                while beat <= time {
                    x += total(motion.glide(at: beat)).x
                    if beat > 0.16, beat < 0.4, abs(x - shown) < 1 { frozen += 1 }
                    shown = x; beat += 1.0 / 240
                }
                if losing, (160..<180).contains(n) || (560..<580).contains(n) { continue }
                let rate = swing > 0 && swing < 1 ? -100 * sin(2 * Double.pi * swing) : 0
                x += total(motion.receive(.init(turn: [0, rate, 0], timestamp: UInt32(n) * 3_750), at: time)).x
                out = max(out, x)
            }
            XCTAssertEqual(frozen, 0, "losing \(losing)")
            XCTAssertEqual(out, 636.6, accuracy: 4)
            XCTAssertEqual(x, 0, accuracy: 2)
        }
    }
    /// A circle of 160 points, one and a half a second, with the link silent for 25 ms five times: no spike sticks out of it.
    func testASilentLinkFollowsTheBend() {
        var motion = GyroInput.Motion(speed: 20), x = 0.0, y = 0.0, beat = 0.0, furthest = 0.0, middle: (x: Double, y: Double)?
        func go(_ output: [DesktopInput.Output], at time: Double) {
            let way = total(output); x += way.x; y += way.y
            guard time > 0.12 else { return }
            let center = middle ?? (x: x - 160 * cos(3 * Double.pi * time), y: y - 160 * sin(3 * Double.pi * time))
            middle = center
            furthest = max(furthest, abs(hypot(x - center.x, y - center.y) - 160))
        }
        for n in 0...1200 {
            let time = Double(n) * 0.00125, angle = 3 * Double.pi * time
            while beat <= time { go(motion.glide(at: beat), at: beat); beat += 1.0 / 240 }
            if [240, 400, 560, 720, 880].contains(where: { ($0..<$0 + 20).contains(n) }) { continue }
            let pace = 8 * 3 * Double.pi
            go(motion.receive(.init(turn: [-pace * cos(angle), pace * sin(angle), 0], timestamp: UInt32(n) * 3_750), at: time), at: time)
        }
        XCTAssertLessThan(furthest, 4.2)
    }
    func testTheKickOfAPressIsHeldBackAndADragIsNot() {
        /// The furthest from the start until the button is let go, and where it ends.
        func press(_ kick: Double, down: Bool) -> (most: Double, end: Double) {
            var motion = GyroInput.Motion(speed: 20), y = 0.0, most = 0.0
            for n in 1...400 {
                let time = Double(n) * 0.00125
                let rate = (161..<193).contains(n) ? kick : (233..<265).contains(n) ? -kick : 0
                y += total(motion.receive(.init(turn: [rate, 0, 0], timestamp: UInt32(n) * 3_750), pressed: down && (161..<233).contains(n), at: time)).y
                if n < 233 { most = max(most, abs(y)) }
            }
            return (most, y)
        }
        XCTAssertGreaterThan(press(15, down: false).most, 10)
        XCTAssertLessThan(press(15, down: true).most, 4)
        XCTAssertEqual(press(15, down: true).end, 0, accuracy: 1)
        XCTAssertEqual(press(100, down: true).most, press(100, down: false).most, accuracy: 3)
    }
    /// Two clicks with a hand that is never still land on one spot; a hand that leaves, or a longer press, is followed.
    func testASecondClickLandsWhereTheFirstDid() {
        for smoothing in [0, 0.03] {
            var motion = GyroInput.Motion(speed: 20, smoothing: smoothing), x = 0.0, at: [Int: Double] = [:]
            func run(_ milliseconds: Range<Int>, _ rate: Double, down: Bool = false) {
                for n in milliseconds {
                    x += total(motion.receive(.init(turn: [0, -rate, 0], timestamp: UInt32(n) * 3_000), pressed: down, at: Double(n) * 0.001)).x
                    at[n] = x
                }
            }
            run(0..<300, 12); run(300..<360, 22, down: true); run(360..<500, 9)
            XCTAssertEqual(at[499]!, at[299]!, accuracy: 1, "the second press")
            run(500..<560, 22, down: true); run(560..<880, 5)
            XCTAssertEqual(at[879]!, at[299]!, accuracy: 1, "and a third")
            run(880..<1200, 10)
            XCTAssertEqual(at[1199]! - at[899]!, 60, accuracy: 8, "then it goes on, without a jump")
            run(1200..<1250, 0, down: true); run(1250..<1500, 60)
            XCTAssertGreaterThan(x - at[1249]!, 150, "the hand has left")
            run(1500..<1700, 0); run(1700..<2100, 20, down: true); run(2100..<2250, 0)
            XCTAssertEqual(x - at[1699]!, 160, accuracy: 4, "a drag loses nothing")
        }
    }
    func testTheErrorAtRestIsLearnedOnlyWhileQuietAndNotSteering() {
        let error = SIMD3(0.4, -0.8, 0.2)
        func learned(_ turn: SIMD3<Double>, noise: Double = 0, seconds: Double = 12, steering: Bool = false) -> SIMD3<Double> {
            var bias = GyroInput.Bias(), turning = Turning()
            for report in turning.reports(turn, seconds: seconds, noise: noise) { bias.learn(report, steering: steering) }
            return bias.value
        }
        let table = learned(error)
        for axis in 0..<3 { XCTAssertEqual(table[axis], error[axis], accuracy: 0.01) }
        XCTAssertEqual(learned(error, noise: 0.8, seconds: 40).y, -0.8, accuracy: 0.05, "not quite at rest it takes longer")
        XCTAssertEqual(learned(error, noise: 1.6), .zero, "a hand that holds it sinks: that is not the sensor's error")
        XCTAssertEqual(learned(error, steering: true), .zero)
        XCTAssertEqual(learned([0, 20, 0]), .zero)
        XCTAssertEqual(learned(error, noise: 10), .zero)
        var motion = GyroInput.Motion(speed: 60), turning = Turning()
        XCTAssertTrue(turning.reports(error, seconds: 2).flatMap { motion.receive($0, bias: table, at: $0.time) }.isEmpty)
    }
}

final class GyroDesktopTests: XCTestCase {
    private static let on = ConfigFixture.resolve(#"{"schemaVersion":1,"parameters":{"gyroCursor":true,"gyroSpeed":10}}"#).configuration
    private func session(_ configuration: Configuration = on) -> DesktopSession {
        var session = DesktopSession(configuration: configuration)
        _ = session.begin(.init(), at: 0)
        return session
    }
    private func moves(_ session: inout DesktopSession, _ input: DesktopInput.Snapshot, at now: Double, cause: DesktopInput.Cause = .input) -> Bool {
        _ = session.receive(input, cause: cause, at: now, generation: session.generation)
        var turning = Turning()
        session.resetGyro()
        return !turning.reports([0, -30, 0], seconds: 0.2).flatMap { session.receiveMotion($0, bias: .zero, at: $0.time) }.isEmpty
    }
    func testOnlyWhileL2IsHeldAndOnlyWhenTurnedOn() {
        var off = session(.builtIn)
        XCTAssertFalse(moves(&off, .init(l2: 1), at: 0.1))
        var s = session()
        XCTAssertFalse(moves(&s, .init(), at: 0.1))
        XCTAssertTrue(moves(&s, .init(l2: 0.5), at: 0.2))
        XCTAssertTrue(moves(&s, .init(buttons: [.cross], l2: 0.15), at: 0.3), "selecting text; a finger that eases off a little keeps it")
        XCTAssertFalse(moves(&s, .init(l2: 1, r2: 1), at: 0.4), "both triggers open the loadout")
        XCTAssertFalse(moves(&s, .init(l2: 0.05), at: 0.5))
        XCTAssertFalse(moves(&s, .init(l2: 0.15), at: 0.6))
        XCTAssertFalse(moves(&s, .init(l2: 1, l2IsVoice: true), at: 0.7))
    }
    func testNotInTheL1LayerNorWithTheSticksLocked() {
        var s = session()
        XCTAssertFalse(moves(&s, .init(buttons: [.l1], l2: 1), at: 0.1))
        XCTAssertFalse(moves(&s, .init(buttons: [.l1], l2: 1), at: 0.5, cause: .tick))
        XCTAssertEqual(s.state.layer, .macro)
        _ = s.receive(.init(), cause: .input, at: 0.6, generation: s.generation)
        XCTAssertTrue(moves(&s, .init(l2: 1), at: 0.7))
        var locked = DesktopSession(configuration: Self.on, sticksEnabled: false)
        _ = locked.begin(.init(), at: 0)
        XCTAssertFalse(moves(&locked, .init(l2: 1), at: 0.1))
    }
}
