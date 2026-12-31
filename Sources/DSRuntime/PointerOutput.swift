// What the pointer is sent, as intents (XP-108). This is the pointer half of the App's `Desktop` (mouseButton,
// moveCursor, scroll, submit, releaseMouseButtons, shaped), statement for statement, with its CGEvents replaced by
// intents and its posting by an `InputInjector`.

import Foundation
import DSBase
import DSConfig
import PAL

package final class PointerOutput {
    package var dryRun = false
    package var log: (String) -> Void = { print($0) }
    /// Whether output may go out now (the session is this user's and unlocked). A release goes out regardless.
    package var permitted: () -> Bool = { true }
    /// The rectangle the pointer stays in: every screen together.
    package var bounds: () -> CGRect
    /// Desktop units in one logical point where the pointer is: a push moves it as far on every screen and system.
    package var unitsPerPoint: (CGPoint) -> Double = { _ in 1 }
    /// Asked before a move while nothing is dragged: true when the push went through the edge that hands the
    /// controller to another machine, and the move is not made here.
    package var crossed: (_ location: CGPoint, _ dx: Double, _ dy: Double) -> Bool = { _, _, _ in false }
    /// Where the pointer is; nil: the injector's (GO-1: the App's tests swap it).
    package var location: (() -> CGPoint)?
    /// Whether presses of the left button are counted into double clicks. GO-1: an Agent press is always a single
    /// click (click state 1) and leaves the controller's count alone.
    package var countsClicks = true
    private var here: CGPoint { location?() ?? injector.pointerLocation }
    /// Set while the controller's turn moves the pointer (GyroInput). What an edge stops is remembered then and used up
    /// first on the way back: when the hand is back, so is the pointer. Every other move forgets it.
    package var turning = false
    private var beyond = CGPoint.zero
    package func forgetBeyond() { beyond = .zero }

    private let injector: any InputInjector
    private let currentClock: () -> any EngineClock
    private var clock: any EngineClock { currentClock() }

    // An uncertain press remains ours until its release was taken.
    package private(set) var leftHeld = false
    package private(set) var rightHeld = false
    package private(set) var centerHeld = false
    package private(set) var lastClickTime = Date.distantPast
    package private(set) var lastClickPoint = CGPoint.zero
    package private(set) var clickCount = 0

    /// Two presses of the left button are one double click when they come within this many seconds and this near.
    package static let doubleClickSeconds = 0.4, doubleClickDistance = 8.0

    /// `clock` is read at each use, so the App's (`AppEngine.clock`) may be exchanged.
    package init(injector: any InputInjector, clock: @autoclosure @escaping () -> any EngineClock, bounds: @escaping () -> CGRect) {
        self.injector = injector; self.currentClock = clock; self.bounds = bounds
    }

    /// Sends one intent. False when it did not go out: output is not permitted now, or the system did not take it.
    /// A dry run sends nothing and says it went.
    @discardableResult package func post(_ intent: InputIntent) -> Bool {
        if dryRun { return true }
        guard intent.isRelease || permitted() else { return false }
        do { try injector.submit([intent]); return true } catch { return false }
    }

    /// `at`: where the press says it happens (default: where the pointer is).
    @discardableResult package func button(_ button: MouseButton, down: Bool, at point: CGPoint? = nil) -> Bool {
        let location = point ?? here
        if down, button == .left { leftHeld = true }
        if down, button == .right { rightHeld = true }
        if down, button == .middle { centerHeld = true }
        if dryRun {
            if button == .left { leftHeld = down }; if button == .right { rightHeld = down }
            if button == .middle { centerHeld = down }
            log("  [dry-run] mouse \(button.rawValue) \(down ? "down" : "up")"); return false
        }
        // Only the left button counts clicks; the others say nothing about it (0).
        var clicks = 0
        if !countsClicks { clicks = 1 } else if button == .left {
            if down {
                let now = clock.wallNow
                let near = hypot(location.x - lastClickPoint.x, location.y - lastClickPoint.y) < Self.doubleClickDistance
                clickCount = (now.timeIntervalSince(lastClickTime) < Self.doubleClickSeconds && near) ? clickCount + 1 : 1
                lastClickTime = now
                lastClickPoint = location
            }
            clicks = clickCount
        }
        let success = post(.button(button, down: down, clicks: clicks, at: location))
        if success, !down {
            if button == .left { leftHeld = false }; if button == .right { rightHeld = false }
            if button == .middle { centerHeld = false }
        }
        return success
    }

    package var ready: Bool { !leftHeld && !rightHeld && !centerHeld }
    package func held(_ button: MouseButton) -> Bool {
        switch button {
        case .left: return leftHeld
        case .right: return rightHeld
        case .middle: return centerHeld
        }
    }
    package var heldButtons: MouseButtons {
        var held: MouseButtons = []
        if leftHeld { held.insert(.left) }; if rightHeld { held.insert(.right) }; if centerHeld { held.insert(.middle) }
        return held
    }

    package func releaseButtons() {
        if leftHeld { button(.left, down: false) }
        if rightHeld { button(.right, down: false) }
        if centerHeld { button(.middle, down: false) }
    }

    /// GO-1: to a point, as one relative step from where the pointer is (a drag walks there step by step).
    /// `crossing` false: the move never hands the controller over (`crossed` is not asked).
    package func move(to point: CGPoint, crossing: Bool = true) {
        let from = here
        move(dx: point.x - from.x, dy: point.y - from.y, scaled: false, crossing: crossing)
    }
    package func move(dx: Double, dy: Double, crossing: Bool = true) { move(dx: dx, dy: dy, scaled: true, crossing: crossing) }
    private func move(dx: Double, dy: Double, scaled: Bool, crossing: Bool) {
        let bounds = bounds()
        var p = here
        let scale = scaled ? unitsPerPoint(p) : 1, dx = dx * scale, dy = dy * scale
        if !turning { beyond = .zero }
        if !dryRun, crossing, !leftHeld, crossed(p, dx, dy) { beyond = .zero; return }
        // Off the edge again without us: somebody else moved it.
        if p.x > bounds.minX + 1, p.x < bounds.maxX - 2 { beyond.x = 0 }
        if p.y > bounds.minY + 1, p.y < bounds.maxY - 2 { beyond.y = 0 }
        let to = CGPoint(x: p.x + beyond.x + dx, y: p.y + beyond.y + dy)
        p.x = min(max(to.x, bounds.minX), bounds.maxX - 1)
        p.y = min(max(to.y, bounds.minY), bounds.maxY - 1)
        if turning { beyond = CGPoint(x: to.x - p.x, y: to.y - p.y) }
        if dryRun { return }
        post(.pointerMove(to: p, delta: Vector(dx: dx.rounded(), dy: dy.rounded()), held: heldButtons))
    }

    /// `at`: scroll there rather than where the pointer is.
    @discardableResult package func scroll(dx: Int32, dy: Int32, at point: CGPoint? = nil) -> Bool {
        if dryRun { return false }
        return post(.scroll(pixels: Vector(dx: Double(dx), dy: Double(dy)), phase: .none, momentum: .none,
                            at: point ?? here, mode: .pixel))
    }
}

/// CFG-INPUT (design 4.2): a stick's push → speed. Inside `dead` nothing; the outer ring past `1 - outer` is full
/// speed; a component under `axis` (of the push) is dropped, so a nearly straight push stays straight; the curve is
/// `norm ^ exponent`. The shipped shape (no outer ring, no axis deadzone, exponent 2) is computed exactly as before.
package enum StickCurve {
    package static func shaped(_ x: Float, _ y: Float, _ shape: Configuration.Parameters.StickShape) -> (Double, Double) {
        var x = x, y = y
        let mag = hypot(x, y)
        if mag <= shape.dead { return (0, 0) }
        if shape.axis > 0 {
            if abs(x) < shape.axis * mag { x = 0 }
            if abs(y) < shape.axis * mag { y = 0 }
        }
        let norm = min(1, (mag - shape.dead) / (1 - shape.dead - shape.outer))
        let curve = shape.exponent == 2 ? Double(norm * norm) : pow(Double(norm), shape.exponent)
        return (Double(x / mag) * curve, Double(y / mag) * curve)
    }
}
