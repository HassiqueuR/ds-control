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
private func total(_ output: [DesktopInput.Output]) -> (x: Double, y: Double) {
    TouchSamples.movement(output).reduce((0, 0)) { ($0.0 + $1.0, $0.1 + $1.1) }
}

final class GyroInputTests: XCTestCase {
    private func moved(_ turn: SIMD3<Double>, speed: Double = 10, seconds: Double = 1.06, from clock: UInt32 = 0) -> (x: Double, y: Double) {
        var motion = GyroInput.Motion(speed: speed), turning = Turning(clock: clock)
        return total(turning.reports(turn, seconds: seconds).flatMap { motion.receive($0) })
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
    func testARestingHandLeavesThePointerAlone() {
        XCTAssertEqual(abs(moved([0, 0.2, 0]).x), 0)
        XCTAssertLessThan(abs(moved([0, 0.75, 0]).x), 5)   // half the rate, half the movement
    }
    func testTheFirstMomentARepeatedReportAndAGapMoveNothing() {
        var motion = GyroInput.Motion(speed: 10), turning = Turning()
        XCTAssertTrue(turning.reports([0, -100, 0], seconds: 0.06).flatMap { motion.receive($0) }.isEmpty)
        let next = turning.reports([0, -100, 0], seconds: 0.012)
        XCTAssertFalse(next.flatMap { motion.receive($0) }.isEmpty)
        XCTAssertTrue(motion.receive(next.last!).isEmpty)
        XCTAssertTrue(motion.receive(.init(turn: [0, -100, 0], timestamp: turning.clock &+ 600_000)).isEmpty)
        XCTAssertTrue(motion.receive(.init(turn: [0, .nan, 0], timestamp: turning.clock &+ 612_000)).isEmpty)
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
        XCTAssertEqual(learned(error, noise: 1.5, seconds: 40).y, -0.8, accuracy: 0.05, "held in a hand it takes longer")
        XCTAssertEqual(learned(error, steering: true), .zero)
        XCTAssertEqual(learned([0, 20, 0]), .zero)
        XCTAssertEqual(learned(error, noise: 10), .zero)
        var motion = GyroInput.Motion(speed: 60), turning = Turning()
        XCTAssertTrue(turning.reports(error, seconds: 2).flatMap { motion.receive($0, bias: table) }.isEmpty)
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
        return !turning.reports([0, -30, 0], seconds: 0.2).flatMap { session.receiveMotion($0, bias: .zero) }.isEmpty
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
