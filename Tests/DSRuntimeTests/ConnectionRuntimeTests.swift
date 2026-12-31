// A whole connection with nothing of a system behind it: a controller is plugged in, its reports go in at the bottom
// and what the injector is asked to send comes out. The connection's own behaviour is tested in ds-padTests (macOS);
// these run on every system and hold the seam (`ConnectionHost`, `DesktopHost`).

import DSConfig
import DSProtocol
import PAL
import PALTesting
import XCTest
@testable import DSRuntime

final class ConnectionRuntimeTests: XCTestCase {
    private final class Feel: InteractionFeel {
        func setInteraction(_ demand: PressureInteraction.Demand) -> Bool { true }
        func clearInteraction(_ token: PressureInteraction.Token) {}
        func ownsInteraction(_ token: PressureInteraction.Token) -> Bool { true }
        func returnArmed() {}
        func wheelApproach(_ on: Bool) {}
        func wheelHeld(_ on: Bool) {}
    }
    private final class Log: KeyLogging { var enabled = false; func record(_ text: String) {} }
    private final class Output: ControllerFeedback {
        var said: [String] = [], result = HIDCode.success
        func prepare(scheduler: ConnectionScheduler) { said.append("prepare") }
        func restore(_ state: DesktopInput.State, at now: Double, light: Bool) { said.append("restore") }
        func commit() -> HIDResult { said.append("commit"); return result }
        func resume(enabled: Bool) { said.append("resume") }
        func suspend() { said.append("suspend") }
        func clear() { said.append("clear") }
        func flush() {}
        func front(app: String?, in configuration: Configuration) {}
        func travel(l2: Float, r2: Float) {}
    }
    private final class Silence: MicFrameDecoder {
        func reset() {}
        func push(_ report: [UInt8], _ sink: (UnsafePointer<Float>, UInt32) -> Void) -> (received: Int, concealed: Int) { (0, 0) }
    }
    private final class Rig {
        let injector = FakeInjector(), clock = VirtualLoop(), apps = FakeDesktopApps(installed: [.init(id: "game", name: "Game"), .init(id: "editor", name: "Editor")])
        let session = FakeSession(), pads = FakeHID(), output = Output()
        private(set) var voiceKey: [Bool] = []
        private(set) var runtime: ConnectionRuntime!
        private(set) var desk: DesktopControl!

        init() {
            let clock = clock, injector = injector, session = session, apps = apps, feel = Feel()
            let pointer = PointerOutput(injector: injector, clock: clock, bounds: { CGRect(x: 0, y: 0, width: 1920, height: 1080) })
            let host = InputHost(pointer: { pointer }, execute: { [unowned self] in desk.execute($0) }, feel: { feel }, keyLog: Log(), cue: { _ in },
                                 open: { _ in false }, media: { _ in }, handoff: {}, lockScreen: { _ in })
            let scheduler = ConnectionScheduler.on(clock, clock: clock)
            let coordinator = InputCoordinator(
                configuration: .builtIn, keyboard: KeyOutput(injector: injector), host: host,
                surroundings: .init(foreground: apps, session: session, appExited: { _ in Cancellation {} }),
                target: { .init(pid: 1, launch: 1) }, sessionAvailable: { session.isActive }, optionsScheduler: scheduler)
            desk = DesktopControl(host: .init(scroll: { pointer.scroll(dx: $0, dy: $1) }, wall: { _, _ in }), coordinator: { coordinator }, pointer: { pointer })
            let life = UsageInputLifecycle { delay, work in _ = clock.schedule(after: Double(delay) / 1000, work) }
            let voice = DictationInput(coordinator: coordinator, lifecycle: life, gap: 10, sendDelay: 20) { [unowned self] in voiceKey.append($0) }
            runtime = ConnectionRuntime(
                host: .init(desk: desk, feedback: output, foreground: apps, decoder: { Silence() }, encoder: { nil }),
                hid: HIDConnection(system: HIDSystem(pads)), scheduler: scheduler, voice: voice, voiceButtonName: "touchpad", autoSend: false,
                onFeedback: { _ in }, notice: { _ in })
            runtime.start()
        }
        /// One USB report: the byte with the four face buttons (0x20 cross) and the one with the touchpad (0x02).
        func report(face: UInt8 = 0, more: UInt8 = 0) {
            var bytes = [UInt8](repeating: 0, count: 64)
            bytes[0] = 1
            for axis in 1...4 { bytes[axis] = 128 }
            bytes[8] = 8 | face; bytes[10] = more
            bytes[33] = 0x80; bytes[37] = 0x80   // no finger on the touchpad
            pads.deliver(1, HIDInputReport(reportID: 1, bytes: bytes, transport: .usb))
        }
        func plugIn() { pads.attach(id: 1); report() }
        func close() { runtime.stop() }
    }

    func testAPluggedInControllerDrivesTheDesktopAndPullingItReleasesEverything() {
        let rig = Rig(); defer { rig.close() }
        XCTAssertEqual(rig.runtime.connectionState, "notDetected")
        rig.plugIn()
        XCTAssertEqual(rig.runtime.connectionState, "connected")
        XCTAssertEqual(rig.output.said.suffix(4), ["prepare", "restore", "commit", "resume"])
        rig.report(face: 0x20)
        XCTAssertEqual(rig.injector.heldButtons, .left)
        rig.pads.detach(1)
        XCTAssertEqual(rig.injector.heldButtons, [])
        XCTAssertEqual(rig.runtime.connectionState, "notDetected")
        XCTAssertEqual(rig.output.said.last, "clear")
        XCTAssertNil(rig.desk.controller)
    }

    func testWhatIsHeldWhenItIsPluggedInDoesNothingUntilReleased() {
        let rig = Rig(); defer { rig.close() }
        rig.pads.attach(id: 1); rig.report(face: 0x20); rig.report(face: 0x20)
        XCTAssertEqual(rig.injector.heldButtons, [])
        rig.report(); rig.report(face: 0x20)
        XCTAssertEqual(rig.injector.heldButtons, .left)
    }

    func testAFirstReportThatIsNotWrittenEndsTheConnection() {
        let rig = Rig(); defer { rig.close() }
        rig.output.result = HIDCode.notReady
        rig.plugIn()
        XCTAssertFalse(rig.runtime.accepting)
        XCTAssertEqual(rig.runtime.connectionState, "faulted")
    }

    func testHoldingTheTouchpadDictatesUntilItIsLetGo() {
        let rig = Rig(); defer { rig.close() }
        rig.plugIn()
        rig.report(more: 0x02); rig.clock.advance(by: 1)
        XCTAssertEqual(rig.voiceKey, [true])
        rig.report(); rig.clock.advance(by: 1)
        XCTAssertEqual(rig.voiceKey, [true, false])
    }

    func testAGameInFrontGetsTheControllerAndLeavingItTakesItBack() {
        let rig = Rig(); defer { rig.close() }
        rig.plugIn()
        rig.runtime.frontAppDetails = { [apps = rig.apps] in
            apps.current.map { .init(bundleID: $0.id, category: $0.id == "game" ? "public.app-category.games" : nil, executable: nil) }
        }
        XCTAssertTrue(rig.apps.launch("game"))
        XCTAssertTrue(rig.runtime.handedBack); XCTAssertEqual(rig.runtime.connectionState, "handedBack")
        XCTAssertFalse(rig.pads.isSeized(1))
        XCTAssertTrue(rig.apps.launch("editor"))
        XCTAssertFalse(rig.runtime.handedBack); XCTAssertEqual(rig.runtime.connectionState, "connected")
    }

    func testThePageIsAnsweredOnceForEveryMessageItMaySend() throws {
        let rig = Rig(); defer { rig.close() }
        rig.plugIn()
        let store = ConfigurationStore(current: .shipped, path: "")
        var commands = PageBridge.configurationCommands, later: ((Bool, [String: Any]) -> Void)?
        commands["later"] = .init([]) { later = $0.finish }
        commands["unanswered"] = .init([])
        let bridge = PageBridge(store: store, runtime: rig.runtime, refresher: .init(runtime: rig.runtime, store: store),
                                coordinator: rig.desk.coordinator, snapshot: { ["status": 1] }, commands: commands)
        var answers: [[String: Any]] = []
        func send(_ text: String, frame: Bool = true, origin: String = "dscontrol://app") throws -> [String: Any]? {
            let before = answers.count
            bridge.receive(Data(text.utf8), mainFrame: frame, origin: try XCTUnwrap(URL(string: origin))) {
                answers.append((try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] ?? [:])
            }
            return answers.count > before ? answers.last : nil
        }
        func code(_ answer: [String: Any]?) -> String? { (answer?["error"] as? [String: Any])?["code"] as? String }
        let ask = #"{"version":1,"id":"a","type":"getSnapshot","payload":{}}"#
        XCTAssertNil(try send(ask, frame: false)); XCTAssertNil(try send(ask, origin: "https://app"))
        XCTAssertEqual((try send(ask)?["result"] as? [String: Any])?["status"] as? Int, 1)
        // `true` is not the version 1, though Foundation reads it as one.
        XCTAssertEqual(code(try send(#"{"version":true,"id":"a","type":"getSnapshot","payload":{}}"#)), "INVALID_MESSAGE")
        XCTAssertEqual(code(try send(#"{"version":1,"id":"a","type":"getSnapshot","payload":{"x":1}}"#)), "INVALID_MESSAGE")
        XCTAssertEqual(code(try send(#"{"version":1,"id":"a","type":"none","payload":{}}"#)), "UNKNOWN_TYPE")
        XCTAssertEqual(code(try send(#"{"version":1,"id":"a","type":"unanswered","payload":{}}"#)), "INTERNAL_ERROR")
        let checked = try send(#"{"version":1,"id":"a","type":"validateConfig","payload":{"config":{"schemaVersion":0}}}"#)
        XCTAssertEqual((checked?["result"] as? [String: Any])?["valid"] as? Bool, false)
        // A second message under an id still being answered is refused; the first gets its one answer.
        let slow = #"{"version":1,"id":"b","type":"later","payload":{}}"#
        XCTAssertNil(try send(slow)); XCTAssertEqual(code(try send(slow)), "INVALID_MESSAGE")
        let count = answers.count
        later?(true, [:]); later?(true, [:])
        XCTAssertEqual(answers.count, count + 1)
        XCTAssertNil(try send(slow)); bridge.invalidate(); later?(true, [:])
        XCTAssertNil(try send(ask)); XCTAssertEqual(answers.count, count + 1)
    }
}
