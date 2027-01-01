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
    /// quiet and does not steer: a slow, careful aim must not be taken for the sensor's error. Nor must a hand that only
    /// holds it: that sinks slowly, and the cursor then crept up by half a degree a second (recorded).
    package struct Bias {
        package static let window = 1.0, steadyHand = 1.0, table = 0.3, largest = 3.0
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
        /// Pulling L2 lifts the controller's front by up to two degrees (measured): the first moment after it moves nothing.
        package static let settle = 0.06
        /// Two reports further apart than this start again.
        package static let maximumGap = 0.1
        /// Bluetooth is silent for 14 to 25 ms about twice a second, and most of what was measured meanwhile never comes.
        /// The pointer goes on at its last rate then, less and less (`fade`) and never longer than `glides`. Where the next
        /// reports say it should be instead is reached over `blend`, without a jump and without losing anything.
        package static let late = 0.003, fade = 0.025, glides = 0.045, blend = 0.005
        /// It goes round a bend as the hand did: straight on, a circle had a spike at every silence (recorded). The change
        /// of the rate is taken over `recent`, and only `trust` of it goes on.
        package static let recent = 0.008, trust = 0.7
        /// A finger that presses a button turns the controller a little. For this long a slow turn is held back, and given
        /// back afterwards; a fast one is the start of a drag and goes through.
        package static let press = 0.1, slow = 25.0, fast = 45.0
        /// A button let go this soon was a click, unless the controller turned further than `leaves` degrees. The pointer
        /// goes back to where it was pressed and stays there for a second click, which Windows takes for a double click only
        /// within two points of the first: the hand alone turned one to two degrees between the two (recorded). It moves
        /// again when `again` seconds are over since the press, or once the hand has left.
        package static let click = 0.2, leaves = 3.0, again = PointerOutput.doubleClickSeconds

        /// A finger that lets go of L2 turns the controller too, by some four degrees (recorded): while the depth is more than
        /// `moving` below where it was `follow` seconds ago, and on its way below `gone` within `soon`, the pointer stands
        /// still, and that turn is not made up for. A finger that only eases from the end to half way stops nothing: that
        /// was a hitch in the middle of an aim.
        package static let follow = 0.01, moving = 0.04, soon = 0.03, gone = 0.4

        /// Points for each degree, sideways and up (`parameters.gyroSpeed`, `parameters.gyroSideways`).
        private let speed: SIMD2<Double>
        /// A hand in the air shakes several times a second. The pointer follows it this many seconds later
        /// (`parameters.gyroSmoothing`), at every speed alike: a delay that ends when the hand speeds up lets go of what it
        /// held back at once, and shook more (recorded). Nothing is lost: `behind` is the way it still has to go.
        private let smoothing: Double
        private var behind: SIMD2<Double> = .zero, eased = 0.0
        /// Where L2 was a moment ago, and whether it is being let go.
        private var level: Double?, still = false
        private struct Last { let clock: UInt32, rate: SIMD2<Double>, pace: Double, at: Double }
        private var last: Last?
        private var turned = 0.0, glided = 0.0
        /// How the rate changes, a second.
        private var bend: SIMD2<Double> = .zero
        /// The usual time between two reports on this link.
        private var usual = 0.004
        /// What the sensor said and the pointer has not done yet; how far the pointer is ahead of the sensor (below 0:
        /// behind) after a silence; what a press holds back.
        private var owed: SIMD2<Double> = .zero, ahead: SIMD2<Double> = .zero, kept: SIMD2<Double> = .zero
        private var pressed = false, pressedAt = -Double.infinity
        /// Since the last press: how far the pointer went while the button was down, how far the controller turned (degrees),
        /// and whether the pointer waits for a second click.
        private var strayed: SIMD2<Double> = .zero, away: SIMD2<Double> = .zero, waits = false

        package init(speed: Double, sideways: Double = 1, smoothing: Double = 0) {
            self.speed = SIMD2(speed * sideways, speed); self.smoothing = smoothing
        }
        package mutating func reset() {
            last = nil; turned = 0; glided = 0; owed = .zero; ahead = .zero; kept = .zero; bend = .zero; pressedAt = -.infinity
            level = nil; still = false; behind = .zero; waits = false
        }

        /// The way from `start` to `end` seconds after `last` without a report: its rate and the bend, both fading.
        private func carried(_ last: Last, from start: Double, to end: Double) -> SIMD2<Double> {
            func straight(_ time: Double) -> Double { Self.fade * (1 - exp(-min(time, Self.glides) / Self.fade)) }
            func round(_ time: Double) -> Double {
                let time = min(time, Self.glides)
                return Self.fade * (Self.fade - exp(-time / Self.fade) * (time + Self.fade))
            }
            let along = last.rate * (straight(end) - straight(start))
            return along + bend * (Self.trust * (round(end) - round(start)))
        }
        /// The part of a turn of `pace` °/s that a press holds back now.
        private func back(_ pace: Double, at now: Double) -> Double {
            now - pressedAt < Self.press ? min(1, max(0, (Self.fast - pace) / (Self.fast - Self.slow))) : 0
        }
        /// A button went down or up. True: that was a click, and the pointer belongs back where it was pressed.
        private mutating func press(_ down: Bool, at now: Double) -> Bool {
            defer { pressed = down }
            if down, !pressed {
                pressedAt = now; strayed = .zero; away = .zero; waits = false
                kept += behind; behind = .zero   // what smoothing still has to go waits too
            } else if !down, pressed {
                waits = now - pressedAt < Self.click && hypot(away.x, away.y) < Self.leaves
                return waits
            }
            return false
        }
        /// The aim moved from `start`: the pointer goes after it.
        private mutating func take(from start: SIMD2<Double>, at now: Double) -> [DesktopInput.Output] {
            let aim = owed + ahead - kept
            behind = smoothing > 0 ? (behind + aim - start) * exp(-max(0, now - eased) / smoothing) : .zero
            eased = now
            let show = aim - behind
            let x = show.x.rounded(.towardZero), y = show.y.rounded(.towardZero)
            owed -= SIMD2(x, y)
            if pressed { strayed += SIMD2(x, y) }
            return x == 0 && y == 0 ? [] : [.move(x, y)]
        }

        /// `down`: a mouse button is held. `pull`: how deep L2 is, 0 to 1. `now`: when the report came.
        package mutating func receive(_ sample: Sample, bias: SIMD3<Double> = .zero, pressed down: Bool = false, pull: Double = 0,
                                      at now: Double) -> [DesktopInput.Output] {
            guard sample.usable else { reset(); return [] }
            let turn = sample.turn - bias, pace = hypot(turn.x, turn.y)
            let rate = SIMD2(-turn.y, -turn.x) * speed * min(1, pace / Self.steady)
            let next = Last(clock: sample.timestamp, rate: rate, pace: pace, at: now)
            guard let last else { self.last = next; level = pull; eased = now; return [] }
            let elapsed = GyroInput.seconds(from: last.clock, to: sample.timestamp)
            guard elapsed > 0 else { return [] }   // the same sample sent again
            guard elapsed <= Self.maximumGap else { reset(); self.last = next; level = pull; return [] }
            let since = max(0, now - last.at)
            let silent = glided > 0 || max(elapsed, since) > max(0.004, 2.5 * usual)
            let more = silent ? carried(last, from: glided, to: since) * (1 - back(last.pace, at: now)) : .zero
            bend += ((rate - last.rate) / elapsed - bend) * (1 - exp(-elapsed / Self.recent))
            usual += (min(elapsed, 0.02) - usual) * 0.02
            self.last = next; glided = 0; turned += elapsed
            away += SIMD2(turn.x, turn.y) * elapsed
            let clicked = press(down, at: now)
            let before = level ?? pull, after = before + (pull - before) * (1 - exp(-elapsed / Self.follow))
            let falls = after - pull
            level = after; still = falls > Self.moving && pull - falls * Self.soon / Self.follow < Self.gone
            if waits, now - pressedAt >= Self.again || hypot(away.x, away.y) >= Self.leaves { waits = false }
            if still || waits { owed = .zero; ahead = .zero; kept = .zero; behind = .zero }
            if clicked { eased = now; return strayed == .zero ? [] : [.move(-strayed.x, -strayed.y)] }
            guard turned > Self.settle, !still, !waits else { eased = now; return [] }
            let start = owed + ahead - kept
            // Between two reports the rate changes evenly: the mean of both, not the newer one, is the way turned.
            let step = (last.rate + rate) * (elapsed / 2), hold = back(pace, at: now), left = exp(-since / Self.blend)
            owed += step
            if silent { ahead += more - step * (1 - hold) }
            ahead *= left
            if now - pressedAt < Self.press { kept += step * hold } else { kept *= left }
            return take(from: start, at: now)
        }

        /// Between the reports, on a steady beat: goes on through a silence of the link.
        package mutating func glide(at now: Double) -> [DesktopInput.Output] {
            guard let last, turned > Self.settle, !still, !waits else { return [] }
            let since = now - last.at
            guard since > (usual < Self.late ? Self.late : 0), since > glided, since < Self.glides else { return [] }
            let start = owed + ahead - kept
            ahead += carried(last, from: glided, to: since) * (1 - back(last.pace, at: now))
            glided = since
            return take(from: start, at: now)
        }
    }
}
