// XP-108: the pointer sender, the route from the rules' outputs to intents, and the macro runner, on Windows too.

import XCTest
import DSConfig
import PAL
import PALTesting
@testable import DSRuntime

final class PointerOutputTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 1920, height: 1080)
    private func make(at point: CGPoint = CGPoint(x: 100, y: 200)) -> (FakeInjector, VirtualLoop, PointerOutput) {
        let injector = FakeInjector(pointer: point), clock = VirtualLoop()
        let screen = screen
        return (injector, clock, PointerOutput(injector: injector, clock: clock, bounds: { screen }))
    }

    func testALeftClickIsAPressAndAReleaseWhereThePointerIs() {
        let (injector, _, pointer) = make()
        XCTAssertTrue(pointer.button(.left, down: true))
        XCTAssertTrue(pointer.leftHeld); XCTAssertFalse(pointer.ready)
        XCTAssertTrue(pointer.button(.left, down: false))
        XCTAssertEqual(injector.sent, [.button(.left, down: true, clicks: 1, at: CGPoint(x: 100, y: 200)),
                                       .button(.left, down: false, clicks: 1, at: CGPoint(x: 100, y: 200))])
        XCTAssertTrue(pointer.ready)
    }

    /// GyroInput: what the hand turns past an edge is used up first on the way back; every other move starts afresh.
    func testATurnPastAnEdgeComesBackToWhereItBegan() {
        let (injector, _, pointer) = make()
        func turn(_ dx: Double, _ dy: Double = 0) { pointer.turning = true; pointer.move(dx: dx, dy: dy); pointer.turning = false }
        func at(_ x: Double, _ y: Double, line: UInt = #line) { XCTAssertEqual(injector.pointerLocation, CGPoint(x: x, y: y), line: line) }
        turn(-300, -250); at(0, 0)
        turn(250); at(50, 0)
        turn(50, 250); at(100, 200)
        turn(-300); pointer.move(dx: 10, dy: 0); at(10, 200)
        turn(10); at(20, 200)
        turn(-300); pointer.forgetBeyond(); turn(10); at(10, 200)
        turn(5000); at(1919, 200)
        turn(-3190); at(1820, 200)
    }

    func testClicksCountUpWhenNearAndSoonAndStartAgainOtherwise() {
        let (injector, clock, pointer) = make()
        func click() -> Int {
            pointer.button(.left, down: true); pointer.button(.left, down: false)
            if case .button(_, _, let clicks, _) = injector.sent.last! { return clicks }
            return -1
        }
        XCTAssertEqual(click(), 1)
        clock.advance(by: 0.3); XCTAssertEqual(click(), 2)
        clock.advance(by: 0.3); XCTAssertEqual(click(), 3)
        clock.advance(by: 0.5); XCTAssertEqual(click(), 1, "too late")
        clock.advance(by: 0.1)
        pointer.move(dx: 7, dy: 0); XCTAssertEqual(click(), 2, "7 away is still near")
        clock.advance(by: 0.1)
        pointer.move(dx: 9, dy: 0); XCTAssertEqual(click(), 1, "9 away is somewhere else")
    }

    func testTheOtherButtonsSayNothingAboutClicks() {
        let (injector, _, pointer) = make()
        pointer.button(.right, down: true); pointer.button(.right, down: false)
        pointer.button(.middle, down: true)
        XCTAssertTrue(pointer.held(.middle)); XCTAssertEqual(pointer.heldButtons, .middle)
        pointer.button(.middle, down: false)
        XCTAssertEqual(injector.sent.map { intent -> Int in if case .button(_, _, let clicks, _) = intent { return clicks }; return -1 }, [0, 0, 0, 0])
    }

    func testAMoveStaysOnTheScreensAndCarriesItsRoundedDelta() {
        let (injector, _, pointer) = make()
        pointer.move(dx: 10.4, dy: -3.6)
        XCTAssertEqual(injector.sent, [.pointerMove(to: CGPoint(x: 110.4, y: 196.4), delta: Vector(dx: 10, dy: -4), held: [])])
        pointer.move(dx: 5000, dy: 5000)
        XCTAssertEqual(injector.pointerLocation, CGPoint(x: 1919, y: 1079))
        pointer.move(dx: -5000, dy: -5000)
        XCTAssertEqual(injector.pointerLocation, CGPoint(x: 0, y: 0))
    }

    func testAMoveWithTheLeftButtonDownIsADrag() {
        let (injector, _, pointer) = make()
        pointer.button(.left, down: true)
        pointer.move(dx: 4, dy: 4)
        XCTAssertEqual(injector.sent.last, .pointerMove(to: CGPoint(x: 104, y: 204), delta: Vector(dx: 4, dy: 4), held: .left))
    }

    func testCrossingTheEdgeToAnotherMachineIsNotAMoveUnlessDragging() {
        let (injector, _, pointer) = make()
        var asked: [(CGPoint, Double, Double)] = []
        pointer.crossed = { asked.append(($0, $1, $2)); return true }
        pointer.move(dx: 3, dy: 0)
        XCTAssertTrue(injector.sent.isEmpty)
        XCTAssertEqual(asked.count, 1); XCTAssertEqual(asked[0].0, CGPoint(x: 100, y: 200)); XCTAssertEqual(asked[0].1, 3)
        pointer.button(.left, down: true)
        pointer.move(dx: 3, dy: 0)
        XCTAssertEqual(asked.count, 1, "a drag is not asked")
        XCTAssertEqual(injector.sent.count, 2)
    }

    func testAScrollIsInPixelsAtThePointerWithNoGesture() {
        let (injector, _, pointer) = make()
        XCTAssertTrue(pointer.scroll(dx: -3, dy: 12))
        XCTAssertEqual(injector.sent, [.scroll(pixels: Vector(dx: -3, dy: 12), phase: .none, momentum: .none,
                                               at: CGPoint(x: 100, y: 200), mode: .pixel)])
    }

    func testWhenOutputIsNotPermittedOnlyReleasesGoOut() {
        let (injector, _, pointer) = make()
        XCTAssertTrue(pointer.button(.left, down: true))
        pointer.permitted = { false }
        XCTAssertFalse(pointer.button(.right, down: true))
        XCTAssertTrue(pointer.rightHeld, "an uncertain press stays ours")
        pointer.move(dx: 5, dy: 5); XCTAssertFalse(pointer.scroll(dx: 0, dy: 1))
        pointer.releaseButtons()
        XCTAssertEqual(injector.sent.count, 3)
        XCTAssertTrue(injector.sent.dropFirst().allSatisfy(\.isRelease))
        XCTAssertTrue(pointer.ready)
    }

    func testAReleaseTheSystemRefusesLeavesTheButtonHeld() {
        let (injector, _, pointer) = make()
        pointer.button(.left, down: true)
        injector.fails = { $0.isRelease }
        XCTAssertFalse(pointer.button(.left, down: false))
        XCTAssertTrue(pointer.leftHeld)
        injector.fails = { _ in false }
        pointer.releaseButtons()
        XCTAssertTrue(pointer.ready); XCTAssertTrue(injector.nothingHeld)
    }

    func testADryRunSendsNothingAndKeepsTheBooks() {
        let (injector, _, pointer) = make()
        var said: [String] = []
        pointer.dryRun = true; pointer.log = { said.append($0) }
        XCTAssertFalse(pointer.button(.left, down: true)); XCTAssertTrue(pointer.leftHeld)
        XCTAssertFalse(pointer.button(.left, down: false)); XCTAssertTrue(pointer.ready)
        pointer.move(dx: 1, dy: 1); XCTAssertFalse(pointer.scroll(dx: 1, dy: 1))
        XCTAssertTrue(injector.offered.isEmpty)
        XCTAssertEqual(said.count, 2)
    }

    func testTheStickCurveIsTheShippedOne() {
        let shape = Configuration.builtIn.parameters.cursorShape
        XCTAssertEqual(StickCurve.shaped(0, 0, shape).0, 0)
        XCTAssertEqual(StickCurve.shaped(shape.dead, 0, shape).0, 0)
        let full = StickCurve.shaped(1, 0, shape)
        XCTAssertEqual(full.0, 1, accuracy: 1e-9); XCTAssertEqual(full.1, 0)
        let half = StickCurve.shaped(0, -0.5, shape)
        let norm = Double((0.5 - shape.dead) / (1 - shape.dead - shape.outer))
        XCTAssertEqual(half.1, -pow(norm, shape.exponent), accuracy: 1e-6)
    }
}

final class DeskOutputTests: XCTestCase {
    private func make(_ configuration: Configuration = .builtIn) -> (FakeInjector, DeskOutput) {
        let injector = FakeInjector(pointer: CGPoint(x: 50, y: 50)), clock = VirtualLoop()
        let keys = InputScenarios.keys(injector, configuration: configuration)
        let pointer = PointerOutput(injector: injector, clock: clock, bounds: { CGRect(x: 0, y: 0, width: 800, height: 600) })
        return (injector, DeskOutput(keys: keys, pointer: pointer, configuration: { configuration }))
    }
    private func tap(_ name: String, _ code: UInt16, _ held: InputModifiers = []) -> [InputIntent] {
        [.key(InputKey(name: name, code: code), down: true, modifiers: held, report: .key),
         .key(InputKey(name: name, code: code), down: false, modifiers: [], report: .key)]
    }

    func testEachRuleKeyIsItsTap() {
        let cases: [(DesktopInput.Key, [InputIntent])] = [
            (.enter, tap("Enter", 36)), (.lineBreak, tap("Enter", 36, .shift)), (.backspace, tap("Backspace", 51)),
            (.app, tap("Tab", 48, .primary)), (.tab, tap("Tab", 48)), (.escape, tap("Escape", 53)), (.space, tap("Space", 49)),
            (.backTab, tap("Tab", 48, .shift)), (.up, tap("ArrowUp", 126)), (.down, tap("ArrowDown", 125)),
            (.left, tap("ArrowLeft", 123)), (.right, tap("ArrowRight", 124))]
        for (key, expected) in cases {
            let (injector, output) = make()
            XCTAssertTrue(output.execute(.key(key)))
            XCTAssertEqual(injector.sent, expected, "\(key)")
        }
    }

    func testSwitchingWindowsIsTheConfigurationsChord() {
        let (injector, output) = make()
        output.execute(.key(.window))
        let chord = Configuration.builtIn.macros["cmd_grave"]!.chord
        XCTAssertEqual(injector.sent.count, chord.count * 2)
        XCTAssertEqual(injector.sent.prefix(chord.count).map { intent -> String in if case .key(let key, _, _, _) = intent { return key.name }; return "" },
                       chord.map(\.name))
        XCTAssertTrue(injector.nothingHeld)
    }

    func testMouseMoveScrollAndShortcutGoToTheirSenders() {
        let (injector, output) = make()
        output.execute([.mouse(.left, true), .move(3, 4), .mouse(.left, false), .mouse(.center, true), .mouse(.center, false),
                        .scroll(1, -2), .shortcut(.copy)])
        XCTAssertEqual(injector.sent.prefix(6), [
            .button(.left, down: true, clicks: 1, at: CGPoint(x: 50, y: 50)),
            .pointerMove(to: CGPoint(x: 53, y: 54), delta: Vector(dx: 3, dy: 4), held: .left),
            .button(.left, down: false, clicks: 1, at: CGPoint(x: 53, y: 54)),
            .button(.middle, down: true, clicks: 0, at: CGPoint(x: 53, y: 54)),
            .button(.middle, down: false, clicks: 0, at: CGPoint(x: 53, y: 54)),
            .scroll(pixels: Vector(dx: 1, dy: -2), phase: .none, momentum: .none, at: CGPoint(x: 53, y: 54), mode: .pixel)])
        XCTAssertEqual(injector.sent.count, 10)
        XCTAssertTrue(injector.nothingHeld)
    }

    func testWhatIsNotForThePointerOrKeyboardIsLeftToTheCaller() {
        let (injector, output) = make()
        for other: DesktopInput.Output in [.wall(.left, true), .state(.init()), .layer(.base, .macro), .resetMotion, .notice("x"),
                                           .symbol(.slash), .switcher(.begin)] {
            XCTAssertFalse(output.execute(other))
        }
        XCTAssertTrue(injector.offered.isEmpty)
    }

    func testAKeyboardFailureIsReported() {
        let (injector, output) = make()
        var said: [String] = []
        output.notice = { said.append($0) }
        injector.unreachable = "secure desktop"
        output.execute(.key(.enter))
        XCTAssertEqual(said, [L10n.t("app.keyboardOutput.textSend.error")])
    }

    /// The rules and the senders together: a press of ✕ in the shipped configuration is a left click.
    func testTheEngineDrivesTheSendersEndToEnd() {
        let (injector, output) = make()
        var engine = DesktopInput.Engine()
        _ = engine.handle(.init(), cause: .install, at: 0)
        output.execute(engine.handle(.init(buttons: [.cross]), at: 1))
        output.execute(engine.handle(.init(), at: 1.1))
        XCTAssertEqual(injector.sent, [.button(.left, down: true, clicks: 1, at: CGPoint(x: 50, y: 50)),
                                       .button(.left, down: false, clicks: 1, at: CGPoint(x: 50, y: 50))])
    }
}

final class MacroRunnerCoreTests: XCTestCase {
    private func make(_ loop: VirtualLoop, _ done: @escaping (MacroStep) -> Bool) -> MacroRunner {
        MacroRunner(scheduler: .on(loop, clock: loop), perform: done)
    }
    private let steps: [MacroStep] = [.text("a"), .delay(200), .text("b"), .open("https://example.com")]

    func testStepsRunInOrderAndADelayWaits() {
        let loop = VirtualLoop()
        var done: [MacroStep] = [], finished: [Int?] = []
        let runner = make(loop) { done.append($0); return true }
        runner.trigger("m", steps) { finished.append($0) }
        XCTAssertEqual(done, [.text("a")]); XCTAssertEqual(runner.running, "m")
        loop.advance(by: 0.19); XCTAssertEqual(done.count, 1)
        loop.advance(by: 0.02)
        XCTAssertEqual(done, [.text("a"), .text("b"), .open("https://example.com")])
        XCTAssertNil(runner.running); XCTAssertEqual(finished, [nil])
    }

    func testTriggeringTheRunningMacroAgainStopsIt() {
        let loop = VirtualLoop()
        var done: [MacroStep] = [], finished: [Int?] = []
        let runner = make(loop) { done.append($0); return true }
        runner.trigger("m", steps) { finished.append($0) }
        runner.trigger("m", steps) { finished.append($0) }
        loop.advance(by: 1)
        XCTAssertEqual(done, [.text("a")]); XCTAssertNil(runner.running); XCTAssertEqual(finished, [-1])
    }

    func testAnotherMacroReplacesTheRunningOne() {
        let loop = VirtualLoop()
        var done: [MacroStep] = []
        let runner = make(loop) { done.append($0); return true }
        runner.trigger("m", steps)
        runner.trigger("n", [.text("z")])
        loop.advance(by: 1)
        XCTAssertEqual(done, [.text("a"), .text("z")])
    }

    func testAFailedStepAndARefusalEndItWithTheStepsIndex() {
        let loop = VirtualLoop()
        var finished: [Int?] = []
        let failing = make(loop) { $0 != .text("b") }
        failing.trigger("m", steps) { finished.append($0) }
        loop.advance(by: 1)
        XCTAssertEqual(finished, [2])
        var allowed = true
        let refused = make(loop) { _ in true }
        refused.allowed = { allowed }
        refused.trigger("m", steps) { finished.append($0) }
        allowed = false
        loop.advance(by: 1)
        XCTAssertEqual(finished, [2, 2])
    }

    func testCancelStopsTheWaitAndSaysSo() {
        let loop = VirtualLoop()
        var done: [MacroStep] = [], finished: [Int?] = []
        let runner = make(loop) { done.append($0); return true }
        runner.trigger("m", steps) { finished.append($0) }
        runner.cancel()
        loop.advance(by: 1)
        XCTAssertEqual(done, [.text("a")]); XCTAssertEqual(finished, [-1])
        runner.cancel(); XCTAssertEqual(finished, [-1])
    }
}
