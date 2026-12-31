import DSBase
import DSConfig
import DSProtocol
import Foundation
import PAL
import VoiceCoil

/// The controller's turn as pointer movement, for fine aiming while L2 is held (`parameters.gyroCursor`). It follows the
/// controller's own axes and never asks where down is, so it feels the same sitting up and lying on a sofa.
/// No controller, clock or event-posting dependencies.
package enum GyroInput {
    /// One report: the turn rate in °/s as `InputState.gyro` has it (x + when the top edge rises, y + when the
    /// controller turns left as seen on its face), and the sensor's own 3 MHz clock.
    package struct Sample: Equatable {
        package let turn: SIMD3<Double>, timestamp: UInt32
        package init(turn: SIMD3<Double>, timestamp: UInt32) { self.turn = turn; self.timestamp = timestamp }
        package init(_ state: InputState) { self.init(turn: state.gyro, timestamp: state.timestamp) }
        var usable: Bool { turn.x.isFinite && turn.y.isFinite && turn.z.isFinite }
    }
    private static func seconds(from start: UInt32, to end: UInt32) -> Double { Double(end &- start) / InputReport.timestampHz }

    /// What the sensor reads while nothing turns. It is learned a second at a time from the moments the controller is
    /// quiet and does not steer: a slow, careful aim must not be taken for the sensor's error.
    package struct Bias {
        package static let window = 1.0, steadyHand = 2.5, table = 0.3, largest = 3.0
        package private(set) var value: SIMD3<Double> = .zero
        private var started: UInt32?, count = 0.0
        private var sum: SIMD3<Double> = .zero, squares: SIMD3<Double> = .zero
        package init() {}
        private mutating func clear() { started = nil; count = 0; sum = .zero; squares = .zero }
        package mutating func learn(_ sample: Sample, steering: Bool) {
            guard !steering, sample.usable else { clear(); return }
            guard let started else { self.started = sample.timestamp; return }
            count += 1; sum += sample.turn; squares += sample.turn * sample.turn
            let span = GyroInput.seconds(from: started, to: sample.timestamp)
            guard span >= Self.window else { return }
            defer { clear() }
            guard span <= Self.window * 1.5, count >= 50 else { return }   // a quiet link or a new controller
            let mean = sum / count, spread = max(0, (squares / count - mean * mean).max()).squareRoot()
            guard spread < Self.steadyHand, max(mean.max(), -mean.min()) < Self.largest else { return }
            value += (mean - value) * (spread < Self.table ? 0.5 : 0.1)
        }
    }

    package struct Motion {
        /// Below this rate (°/s) the movement fades out, so a hand at rest leaves the pointer where it is.
        package static let steady = 1.5
        /// Pulling L2 turns the controller a little: the first moment after it moves nothing.
        package static let settle = 0.06
        /// Two reports further apart than this start again.
        package static let maximumGap = 0.1
        /// Points for each degree (`parameters.gyroSpeed`).
        private let speed: Double
        private var last: UInt32?, held = 0.0, remainderX = 0.0, remainderY = 0.0
        package init(speed: Double) { self.speed = speed }
        package mutating func reset() { last = nil; held = 0; remainderX = 0; remainderY = 0 }
        package mutating func receive(_ sample: Sample, bias: SIMD3<Double> = .zero) -> [DesktopInput.Output] {
            guard sample.usable else { reset(); return [] }
            guard let last else { self.last = sample.timestamp; return [] }
            let elapsed = GyroInput.seconds(from: last, to: sample.timestamp)
            guard elapsed > 0 else { return [] }   // the same sample sent again
            guard elapsed <= Self.maximumGap else { reset(); self.last = sample.timestamp; return [] }
            self.last = sample.timestamp; held += elapsed
            guard held > Self.settle else { return [] }
            let turn = sample.turn - bias, rate = hypot(turn.x, turn.y)
            let degrees = min(1, rate / Self.steady) * elapsed
            remainderX -= turn.y * degrees * speed; remainderY -= turn.x * degrees * speed
            let x = remainderX.rounded(.towardZero), y = remainderY.rounded(.towardZero)
            remainderX -= x; remainderY -= y
            return x == 0 && y == 0 ? [] : [.move(x, y)]
        }
    }
}
