// 录完自动整理 on Windows with a real Agent: the Mac's MemoTidyRealAgentTests over this system's job, pipe and `dsctl`.
import DSApp
import DSAudio
import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import Foundation
import PAL
import PALTesting
import PlatformHost
import PlatformWindows
@testable import WindowsDesk
import XCTest

/// `DS_TIDY_LIVE=<agent>` and `DS_AIDA_DSCTL=<dsctl.exe>`: a made-up note long enough for pages, in a folder of its own, with a
/// tool service on an address of its own. Nothing of the user's is touched; it costs the Agent's tokens.
final class WindowsTidyTests: XCTestCase {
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
        func prepare(scheduler: ConnectionScheduler) {}
        func restore(_ state: DesktopInput.State, at now: Double, light: Bool) {}
        func commit() -> HIDResult { HIDCode.success }
        func resume(enabled: Bool) {}
        func suspend() {}
        func clear() {}
        func flush() {}
        func front(app: String?, in configuration: Configuration) {}
        func travel(l2: Float, r2: Float) {}
    }
    private final class Silence: MicFrameDecoder {
        func reset() {}
        func push(_ report: [UInt8], _ sink: (UnsafePointer<Float>, UInt32) -> Void) -> (received: Int, concealed: Int) { (0, 0) }
    }
    /// A connection with no controller: the tool service wants one to ask.
    private func connection() -> ConnectionRuntime {
        let clock = VirtualLoop(), apps = FakeDesktopApps(installed: []), session = FakeSession(), injector = FakeInjector(), feel = Feel()
        let pointer = PointerOutput(injector: injector, clock: clock, bounds: { CGRect(x: 0, y: 0, width: 1920, height: 1080) })
        let host = InputHost(pointer: { pointer }, execute: { _ in }, feel: { feel }, keyLog: Log(), cue: { _ in },
                             open: { _ in false }, media: { _ in }, handoff: {}, lockScreen: { _ in })
        let scheduler = ConnectionScheduler.on(clock, clock: clock)
        let coordinator = InputCoordinator(configuration: .builtIn, keyboard: KeyOutput(injector: injector), host: host,
                                           surroundings: .init(foreground: apps, session: session, appExited: { _ in Cancellation {} }),
                                           target: { .init(pid: 1, launch: 1) }, sessionAvailable: { true }, optionsScheduler: scheduler)
        let desk = DesktopControl(host: .init(scroll: { _, _ in }, wall: { _, _ in }), coordinator: { coordinator }, pointer: { pointer })
        let life = UsageInputLifecycle { delay, work in _ = clock.schedule(after: Double(delay) / 1000, work) }
        return ConnectionRuntime(host: .init(desk: desk, feedback: Output(), foreground: apps, decoder: { Silence() }, encoder: { nil }),
                                 hid: HIDConnection(system: HIDSystem(FakeHID())), scheduler: scheduler,
                                 voice: DictationInput(coordinator: coordinator, lifecycle: life, gap: 10, sendDelay: 20) { _ in },
                                 voiceButtonName: "touchpad", autoSend: false, onFeedback: { _ in }, notice: { _ in })
    }

    func testARealAgentTidiesALongNoteByPages() throws {
        let given = ProcessInfo.processInfo.environment
        guard let agent = given["DS_TIDY_LIVE"], let dsctl = given["DS_AIDA_DSCTL"] else { throw XCTSkip("DS_TIDY_LIVE=<agent>") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tidy-" + UUID().uuidString), notes = folder.appendingPathComponent("随手记")
        try FileManager.default.createDirectory(at: notes, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let engine = WindowsEngineLoop(); AppEngine.loop = engine; AppEngine.clock = WindowsEngineClock()
        XCTAssertTrue(engine.start()); defer { engine.stop() }
        func onEngine<T>(_ work: @escaping () throws -> T) throws -> T {
            var value: Result<T, Error>?
            let done = DispatchSemaphore(value: 0)
            engine.post { value = Result(catching: work); done.signal() }
            done.wait()
            return try value!.get()
        }

        let places = ["场地", "仓库", "车站", "展厅", "食堂", "机房", "码头", "书店"], things = ["卷尺", "合同", "钥匙", "照片", "清单", "电池", "雨伞", "样品"]
        let original = (1...230).map { n in
            "嗯第\(n)件事是，呃，去\(places[n % 8])的时候要带上\(things[(n / 8 + n) % 8])，然后问一下\(n + 3)号那天行不行，不行的话就改到下午\(n % 5 + 1)点。"
        }.joined()
        let id = "20261223-090000", name = "2026-12-23 0900 要办的事.md", session = MemoSession.shared, socket = folder.path + "/tool.sock"
        try Data("---\nid: \(id)\ntitle: \"要办的事\"\ntime: 2026-12-23 09:00\nduration: 900\ntags: []\n---\n\n\(original)\n".utf8).write(to: notes.appendingPathComponent(name))
        var agents = MemoTidyAgents(home: ToolSkill.home(), skillState: { _ in ToolSkill.State.installed.rawValue }, dsctl: dsctl)
        agents.usable = { $0.lowercased().hasSuffix(".exe") }
        let elsewhere = try onEngine { WindowsTidy.agents().elsewhere }
        agents.elsewhere = elsewhere
        XCTAssertNil(agents.availability(agent).reason)

        let handler = try onEngine { [self] in
            ToolCommandHandler(host: StoreToolHost(store: ConfigurationStore(current: .shipped, path: ""), runtime: connection()))
        }
        let service = ToolService(path: socket, history: nil, server: PlatformHost.localServer, log: { print($0) }) { handler.handle($0, onProgress: $1, done: $2) }
        try service.start(); defer { service.stop() }
        let runner: MemoTidyRunner = try onEngine {
            session.store = MemoStore(folder: notes)
            session.versions = MemoVersions(root: folder.appendingPathComponent("versions"))
            var stored: Any? = ["enabled": true, "agent": agent, "effort": "low"]
            let confirmed = ConfirmedValues(file: folder.appendingPathComponent("confirmed.json"))
            confirmed.set(MemoTidy.confirmedKey, agent)
            let tidy = MemoTidy(environment: .init(
                confirm: { PhysicalConfirm(environment: .init(link: { nil }, forwarding: { false }, observe: { _ in {} }, now: { 0 }, every: { _, _ in {} },
                                                              emit: { _ in }, log: { _ in }, random: { _ in 0 })) },
                read: { stored }, write: { stored = $0 }, confirmed: confirmed, agents: { agents }, now: { Date() }, log: { _ in }))
            var environment = MemoTidyRunner.Environment.live(session: session, launch: { id, prompt, model, effort in
                WindowsTidy.launch(agents, id, prompt: prompt, model: model, effort: effort).map {
                    .init(executable: $0.executable, arguments: $0.arguments, environment: $0.environment.merging(["DS_CONTROL_TOOL_SOCKET": socket]) { $1 })
                }
            }, start: { try WindowsTidy.start($0, directory: $1, log: $2, exit: $3) })
            environment.ledger = folder.appendingPathComponent("tidy.json"); environment.work = folder.appendingPathComponent("work")
            environment.emit = { _ in }; environment.raise = { _, _ in }
            let runner = MemoTidyRunner(tidy: tidy, environment: environment)
            session.tidy = tidy; session.tidyRunner = runner
            XCTAssertTrue(runner.queue(id: id, name: name, repository: nil))
            runner.ready(id)
            return runner
        }
        defer { try? onEngine { session.tidy = nil; session.tidyRunner = nil } }
        let started = Date(), pages = try onEngine { runner.job(agent: agent + CLIMemoTidy.jobSuffix)?.pages?.count } ?? 0
        XCTAssertGreaterThan(pages, 1)
        while ["waiting", "running"].contains(try onEngine { runner.entries[id]?.state ?? "" }), Date().timeIntervalSince(started) < 600 { Thread.sleep(forTimeInterval: 0.3) }
        let entry = try XCTUnwrap(try onEngine { runner.entries[id] })
        let now = try XCTUnwrap(try onEngine { try session.store.note(id: id).map { try session.store.read($0.name).parsed.text } })
        let was = MemoTidyGate.count(original), kept = MemoTidyGate.count(now)
        let lost = (1...230).filter { !now.contains("第\($0)件事") }
        print("TIDY_LIVE \(agent) \(entry.state) \(entry.reason ?? "") \(entry.detail ?? "") pages=\(pages) \(Int(Date().timeIntervalSince(started)))s kept=\(kept)/\(was) lost=\(lost)")
        if entry.state != "tidied" { print("TIDY_LIVE log " + String(((try? String(contentsOf: folder.appendingPathComponent("work/last.log"), encoding: .utf8)) ?? "").suffix(3000))) }
        XCTAssertEqual(entry.state, "tidied"); XCTAssertNotEqual(now, original)
    }
}
