import DSBase
import DSConfig
import DSProtocol
import Foundation
import PAL
import VoiceCoil

/// R8–R10: long-press, double-tap, chords and sequences (hold a prefix, then press steps), in front of the unchanged engine.
/// Only buttons that some trigger uses are held back, and only for as long as their gesture needs;
/// a short press that turns out to be a plain press is handed back to the engine as a press and release.
/// Pure: time comes from the caller.
package struct TriggerStage {
    package init() {}
    package struct Result {
        package var input: DesktopInput.Snapshot
        /// Samples the engine sees first: a held-back press given back as a plain press.
        package var before: [DesktopInput.Snapshot] = []
        package var fired: [Configuration.Action] = []
        /// A prefix with L1 just engaged: the engine starts over, so nothing it began (L1 layer, L1 tap) completes.
        package var reset = false
        /// R12: a press ended dictation toggle mode; send the dictation key once more. The press itself is swallowed.
        package var endToggle = false
        /// Design 15: what each held-back key was decided to be, in words, for the key log.
        package var notes: [String] = []
        /// TSK-TEACH: the same decisions for the tutorial, step by step.
        package var events: [ComboEvent] = []
        /// TSK-INPUT R3: PS was held for `appHold.time`; bring the app window to the front.
        package var showApp = false
    }
    /// TSK-TEACH R2: what the tutorial needs to light the steps and say why a try did not fire.
    package enum ComboEvent: Equatable {
        case step(prefix: [String], steps: [String])     // the prefix is held and these steps match so far
        case fired(String)                               // a trigger's key, e.g. `seq:l1+l2>right,left`
        case wrong(prefix: [String], steps: [String])    // these steps begin no combo of this prefix
        case reversed([String])                          // the prefix's keys went down in the wrong order
        case shallow                                     // L1 held, L2 pulled but not past half
        package var object: [String: Any] {
            switch self {
            case .step(let prefix, let steps): return ["kind": "step", "prefix": prefix, "steps": steps]
            case .fired(let key): return ["kind": "fired", "trigger": key]
            case .wrong(let prefix, let steps): return ["kind": "wrong", "prefix": prefix, "steps": steps]
            case .reversed(let prefix): return ["kind": "reversed", "prefix": prefix]
            case .shallow: return ["kind": "shallow"]
            }
        }
    }
    package static let holdTime = ComboTiming.holdTime, doubleWindow = ComboTiming.doubleWindow   // AC-CORE: in the library
    /// TSK-INPUT R3: the built-in long-press; a shorter press is a plain PS, handed back on release. CFG-INPUT: bound in
    /// `input.gestures` (`hold:home@0.6` → `system_showApp`), like any one-key hold that summons the app.
    package static let appHold = (trigger: Bindings.Trigger(.hold, ["home"], seconds: 0.6), time: 0.6)
    private static func label(_ name: String) -> String { Bindings.labels[name] ?? name }

    private enum Press { case held(Double), released(Double), swallowed, passed }
    private var presses: [String: Press] = [:]
    private var previous: Set<String> = []
    private var combo: (prefix: [String], steps: [String], since: Double, used: Bool)?   // while a prefix is held
    /// The keys bound after an aiming L2 are still theirs this long after it is let go: □ a moment late must not be a line
    /// break over the text that was just selected.
    package static let linger = 0.2
    private var lifted: Double?
    private var hidden: Set<String> = []    // held through a sequence; hidden until each is released
    private var latched: Set<String> = []   // stick directions already counted, until that stick recentres
    private var warnedShallow = false
    private var shallowSince:Double?
    private var table:Table?

    /// What `receive` needs of the configuration, sorted out once: reports come up to 800 times a second. Comparing two
    /// dictionaries that share their storage takes no time.
    private struct Table {
        let gestures: [Bindings.Trigger: Configuration.Action], all: [Bindings.Trigger: Configuration.Action], holdTime: Double
        let triggers: [Bindings.Trigger: Configuration.Action], sequences: [Bindings.Trigger], prefixes: Set<[String]>
        /// A hold with no action is the built-in one: it summons the app instead of firing.
        var holds: [String: (Bindings.Trigger, Configuration.Action?, Double)]
        var doubles: [String: (Bindings.Trigger, Configuration.Action)] = [:], chords: [Bindings.Trigger] = []
        let managed: Set<String>
        /// AIDA: L1 in a chord only is never held back: L1 + a key right after it is the L1 layer's. When the chord
        /// comes, the engine starts over (`reset`), so the L1 it saw does nothing.
        let l1Passes: Bool
        init(_ configuration: Configuration) {
            gestures = configuration.input.gestures; all = configuration.triggers; holdTime = configuration.parameters.comboHoldTime
            // CFG-INPUT: a hold of a group is `GestureStage`'s.
            triggers = all.filter { $0.value != .none && !$0.key.group }
            sequences = triggers.keys.filter { $0.gesture == .seq }
            prefixes = Set(sequences.map(\.prefix))
            holds = configuration.input.showAppHolds.mapValues { ($0.0, nil, $0.1) }
            for (trigger, action) in triggers {
                switch trigger.gesture {
                case .hold: holds[trigger.inputs[0]] = (trigger, action, trigger.seconds ?? holdTime)
                case .double: doubles[trigger.inputs[0]] = (trigger, action)
                case .chord: chords.append(trigger)
                default: break
                }
            }
            chords.sort { $0.inputs.count > $1.inputs.count }
            managed = Set(holds.keys).union(doubles.keys).union(chords.flatMap(\.inputs)).intersection(TriggerStage.names.values)
            l1Passes = chords.contains { $0.inputs.contains("l1") } && holds["l1"] == nil && doubles["l1"] == nil
        }
        func isFor(_ configuration: Configuration) -> Bool {
            gestures == configuration.input.gestures && all == configuration.triggers && holdTime == configuration.parameters.comboHoldTime
        }
    }

    /// Dictation toggle mode is on: the next press of any button ends it.
    package var toggled = false
    /// Held keys whose gesture already fired.
    package var spent: Set<String> { hidden.union(presses.compactMap { if case .swallowed = $0.value { return $0.key }; return nil }) }
    package var atRest: Bool { presses.isEmpty && combo == nil && hidden.isEmpty }

    /// TSK-PAD-NATIVE: a fresh stage that takes what is held now as already pressed, so nothing held counts as a new
    /// press and nothing is hidden (held L1 / R1 / L3 keep their global gestures going), but for `spent`: the keys of a
    /// gesture that already fired (L1 + R1 opening AIDA is what moved the mode). Those stay hidden until let go.
    package mutating func adopt(_ input:DesktopInput.Snapshot,spent:Set<String>=[]) {
        previous=Set(input.buttons.compactMap {Self.names[$0]}).union(input.l2 > 0.5 ? ["l2"]:[]).union(spent)
        hidden=spent
        _=directions(input)
    }
    package mutating func suppress(_ input:DesktopInput.Snapshot) {
        let down=Set(input.buttons.compactMap {Self.names[$0]}).union(input.l2 > 0.5 ? ["l2"]:[])
        self=TriggerStage();previous=down;hidden=down
        _=directions(input)
    }

    package static let names: [DesktopInput.Button: String] = [
        .cross: "cross", .circle: "circle", .square: "square", .triangle: "triangle", .l1: "l1", .r1: "r1",
        .create: "create", .options: "options", .l3: "l3", .home: "home", .up: "up", .down: "down", .left: "left", .right: "right"]

    package mutating func receive(_ raw: DesktopInput.Snapshot, configuration: Configuration, at now: Double, l1Since: Double? = nil) -> Result {
        var down = Set(raw.buttons.compactMap { Self.names[$0] })
        if table?.isFor(configuration) != true { table = Table(configuration) }
        let table = table!, triggers = table.triggers, sequences = table.sequences, doubleWindow = configuration.parameters.comboDoubleWindow
        // L2 that aims (`parameters.gyroCursor`) with keys bound after it is held as soon as it moves the cursor, however
        // lightly (`DesktopSession.gyroHeld`): with the cursor turning, □ is never a line break.
        let aimer = configuration.parameters.gyroCursor && table.prefixes.contains(["l2"]) && !down.contains("l1")
        if aimer ? raw.l2 >= (previous.contains("l2") ? 0.1 : 0.2) : raw.l2 > configuration.parameters.pressThreshold { down.insert("l2") }
        var pressed = down.subtracting(previous)
        previous = down
        var fired: [Configuration.Action] = [], before: [Set<String>] = [], reset = false, endToggle = false, notes: [String] = [], events: [ComboEvent] = []
        var showApp = false
        // Design 15: one decision window for every key that belongs to a combo.
        let window = configuration.parameters.comboWindow
        func fire(_ trigger: Bindings.Trigger, _ action: Configuration.Action) { fired.append(action); notes.append(L10n.t("app.triggerStage.fired.status", ["label": trigger.label, "action": action.rawValue])); events.append(.fired(trigger.key)) }
        if toggled, !pressed.isEmpty { toggled = false; endToggle = true; hidden.formUnion(down); pressed = [] }

        // A sequence starts when its prefix's last key goes down with nothing else held,
        // so L2-then-L1 stays a plain L2 + L1 and L1 + L3 + L2 stays the insurance gesture.
        // L2 that aims starts its own whatever else is held: a drag may have begun before it.
        let aiming = aimer && pressed.contains("l2")
        if combo == nil, !pressed.isEmpty, let prefix = table.prefixes.first(where: { down == Set($0) && pressed.contains($0.last!) }) ?? (aiming ? ["l2"] : nil) {
            combo = (prefix, [], now, false); lifted = nil; presses = [:]; latched = directions(raw).1
            if prefix.contains("l1") { reset = true }
            events.append(.step(prefix: prefix, steps: []))
        } else if combo == nil, !pressed.isEmpty, let prefix = table.prefixes.first(where: { $0.count > 1 && down == Set($0) && !pressed.contains($0.last!) }) {
            events.append(.reversed(prefix))
        }
        // Crossing the shallow range during a normal pull is not a failed gesture.
        if raw.l2 < 0.1 { warnedShallow = false }
        if down == ["l1"],raw.l2 >= 0.15,raw.l2 <= 0.5 {
            if shallowSince == nil {shallowSince=now}
        } else {shallowSince=nil}
        if combo == nil, !warnedShallow, down == ["l1"], raw.l2 >= 0.15, sequences.contains(where: { $0.prefix == ["l1", "l2"] }) {
            if let since=shallowSince,now-since>=0.4 {warnedShallow = true; events.append(.shallow)}
        }
        // It goes on aiming: only the keys bound after it are taken, and the cursor, the clicks and the sticks work as they do
        // without them.
        let aims = combo?.prefix == ["l2"] && configuration.parameters.gyroCursor
        if down.contains("l2") { lifted = nil } else if aims, lifted == nil { lifted = now }
        // L1 begins something else, so it ends the wait at once.
        let over = lifted.map { now - $0 >= Self.linger || down.contains("l1") } ?? false
        if var run = combo {
            let mine = sequences.filter { $0.prefix == run.prefix }
            let starts = { (steps: [String]) in mine.contains { $0.inputs.starts(with: steps) } }
            let order = Bindings.buttons
            for step in pressed.subtracting(run.prefix).sorted(by: { order.firstIndex(of: $0)! < order.firstIndex(of: $1)! }) + directions(raw).0 {
                if aims {
                    guard !over, starts([step]) || starts(run.steps + [step]) else { continue }
                    hidden.insert(step)
                }
                run.used = true
                // Pressed together with the prefix: a chord of the same keys wins (time tells them apart).
                if run.steps.isEmpty, now - run.since <= window, let chord = triggers.keys.first(where: { $0.gesture == .chord && Set($0.inputs) == Set(run.prefix + [step]) }) {
                    fire(chord, triggers[chord]!); continue
                }
                run.steps.append(step)
                if !starts(run.steps) {
                    events.append(.wrong(prefix: run.prefix, steps: run.steps))
                    run.steps = starts([step]) ? [step] : []
                    if !run.steps.isEmpty { events.append(.step(prefix: run.prefix, steps: run.steps)) }
                } else { events.append(.step(prefix: run.prefix, steps: run.steps)) }
                // Nothing longer begins with it: fire now, so holding the prefix and pressing again repeats.
                if let exact = mine.first(where: { $0.inputs == run.steps }), !mine.contains(where: { $0.inputs.count > run.steps.count && $0.inputs.starts(with: run.steps) }) {
                    fire(exact, triggers[exact]!); run.steps = []
                }
            }
            if !aims { hidden.formUnion(down) }
            if Set(run.prefix).isSubset(of: down) || aims && !over { combo = run }
            else {
                if let exact = mine.first(where: { $0.inputs == run.steps }) { fire(exact, triggers[exact]!) }
                // A single-key prefix let go with nothing after it was a plain press of that key.
                if !run.used, !aims, run.prefix.count == 1, run.prefix != ["l1"] { before.append(Set(run.prefix)); hidden.subtract(run.prefix); notes.append(L10n.t("app.triggerStage.single.status", ["input": Self.label(run.prefix[0])])) }
                combo = nil
            }
        }
        hidden.formIntersection(down)

        // Long-press, double-tap and chords, for the buttons that have them.
        let holds = table.holds, doubles = table.doubles, chords = table.chords
        // A button that is up and was up has nothing to decide.
        let managed = pressed.isEmpty && presses.isEmpty ? [] : table.managed.subtracting(hidden).sorted()
        for name in managed {
            switch presses[name] {
            case nil:
                if pressed.contains(name) && combo == nil { presses[name] = .held(name == "l1" ? min(now, l1Since ?? now) : now) }
            case .held(let since)?:
                if !down.contains(name) {
                    if name == "l1", table.l1Passes { presses[name] = nil } else if doubles[name] != nil { presses[name] = .released(now) } else { before.append([name]); presses[name] = nil; notes.append(L10n.t("app.triggerStage.single.status", ["input": Self.label(name)])) }
                } else if let (trigger, action, time) = holds[name], now - since >= time {
                    if let action { fire(trigger, action) }
                    else { showApp = true; notes.append(L10n.t("app.triggerStage.showApp.status", ["label": trigger.label])); events.append(.fired(trigger.key)) }
                    presses[name] = .swallowed
                } else if holds[name] == nil, now - since >= (doubles[name] != nil ? doubleWindow : window) {
                    presses[name] = .passed   // a drag or an L1 layer: the engine sees it from here on
                    notes.append(L10n.t("app.triggerStage.holdPassed.status", ["input": Self.label(name)]))
                }
            case .released(let since)?:
                if pressed.contains(name), let (trigger, action) = doubles[name] { fire(trigger, action); presses[name] = .swallowed }
                else if now - since >= doubleWindow { before.append([name]); presses[name] = nil; notes.append(L10n.t("app.triggerStage.single.status", ["input": Self.label(name)])) }
            case .swallowed?, .passed?:
                if !down.contains(name) { presses[name] = nil }
            }
        }
        for chord in chords where !presses.isEmpty {
            let times = chord.inputs.compactMap { if case .held(let t)? = presses[$0] { return t }; return nil }
            guard times.count == chord.inputs.count, times.max()! - times.min()! <= window else { continue }
            fire(chord, triggers[chord]!)
            if table.l1Passes, chord.inputs.contains("l1") { reset = true }
            for name in chord.inputs { presses[name] = .swallowed }
        }

        // What the engine sees: everything still held back, or held through a combo, is masked.
        var masked: Set<String> = hidden
        for (name, press) in presses {
            switch press {
            case .passed: break
            case .held where name == "l1" && table.l1Passes: break
            default: masked.insert(name)
            }
        }
        var input = raw
        let buttons = { (names: Set<String>) in Set(Self.names.filter { names.contains($0.value) }.map(\.key)) }
        input.buttons.subtract(buttons(masked))
        input.physicalButtons?.subtract(buttons(masked))
        if masked.contains("l2") { input.l2 = 0 }
        if combo != nil, !aims { input.leftX = 0; input.leftY = 0; input.rightX = 0; input.rightY = 0 }
        let replay = before.map { names -> DesktopInput.Snapshot in var tap = input; tap.buttons.formUnion(buttons(names)); return tap }
        return Result(input: input, before: replay, fired: fired, reset: reset, endToggle: endToggle, notes: notes, events: events, showApp: showApp)
    }

    /// Stick directions past half travel not yet counted; a direction counts again once its stick recentres.
    private mutating func directions(_ raw: DesktopInput.Snapshot) -> ([String], Set<String>) {
        var fresh: [String] = []
        for (stick, x, y) in [("leftStick", raw.leftX, raw.leftY), ("rightStick", raw.rightX, raw.rightY)] {
            let reach = max(abs(x), abs(y))
            if reach < 0.3 { latched = latched.filter { !$0.hasPrefix(stick) } }
            guard reach > 0.5, !latched.contains(where: { $0.hasPrefix(stick) }) else { continue }
            let name = stick + (abs(x) > abs(y) ? (x > 0 ? "Right" : "Left") : (y > 0 ? "Up" : "Down"))
            latched.insert(name); fresh.append(name)
        }
        return (fresh, latched)
    }
}

/// TSK-TEACH: the trigger stage's last decisions, sent in the status for the tutorial. Each has a growing `id`, so the
/// page handles each once even when two status pushes are merged.
package final class ComboLog {
    package static let shared = ComboLog()
    package private(set) var events: [[String: Any]] = []
    private var next = 0
    package func record(_ event: TriggerStage.ComboEvent) {
        next += 1
        var object = event.object; object["id"] = next
        events.append(object); if events.count > 20 { events.removeFirst(events.count - 20) }
    }
}
