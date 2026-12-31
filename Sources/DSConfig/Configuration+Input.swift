import Foundation

/// CFG-CORE · 输入 (INPUT): the cursor, scroll, touchpad, repeat, hold, combo, idle-sleep and lock parameters, and the
/// `input` block (desktop control at launch, the handoff edge push).
extension Configuration {
    @PerLanguage package static var inputParameters: [ParameterSpec] = [
        .number("cursorSpeed", L10n.t("app.config.input.cursorSpeed.label"), 1600, 1...10000),
        .number("scrollSpeed", L10n.t("app.config.input.scrollSpeed.label"), 1400, 1...10000),
        .number("cursorDeadzone", L10n.t("app.config.input.cursorDeadzone.label"), 0.10, 0...0.9),
        .number("scrollDeadzone", L10n.t("app.config.input.scrollDeadzone.label"), 0.12, 0...0.9),
        .number("slowReduction", L10n.t("app.config.input.slowReduction.label"), 0.8, 0...0.95),
        .number("fastIncrease", L10n.t("app.config.input.fastIncrease.label"), 1.5, 0...5),
        .number("zoomDeadzone", L10n.t("app.config.input.zoomDeadzone.label"), 0.35, 0.13...0.95),
        .number("zoomInterval", L10n.t("app.config.input.zoomInterval.label"), 0.2, 0.05...2),
        .number("repeatDelay", L10n.t("app.config.input.repeatDelay.label"), 0.4, 0.1...2),
        .number("repeatInterval", L10n.t("app.config.input.repeatInterval.label"), 0.05, 0.02...1),
        .number("touchpadSensitivity", L10n.t("app.config.input.touchpadSensitivity.label"), 0.35, 0.01...5),
        .number("touchpadDeadzone", L10n.t("app.config.input.touchpadDeadzone.label"), 1, 0...20),
        .number("touchpadAcceleration", L10n.t("app.config.input.touchpadAcceleration.label"), 0, 0...3),
        .number("optionsHoldThreshold", L10n.t("app.config.input.optionsHoldThreshold.label"), 0.4, 0.2...1.5),
        .number("touchpadHoldThreshold", L10n.t("app.config.input.touchpadHoldThreshold.label"), 0.3, 0.15...1.5),
        .number("idleSleepMinutes", L10n.t("app.config.input.idleSleepMinutes.label"), 15, 0...60, choices: [0, 5, 10, 15, 30, 60], globalOnly: true),
        .number("comboWindow", L10n.t("app.config.input.comboWindow.label"), 0.15, 0.03...0.4, globalOnly: true),
        // CFG-INPUT (design 4.2): how a stick's push becomes speed, which stick does what, and the decision times.
        .number("cursorCurve", L10n.t("app.config.input.cursorCurve.label"), 2, 1...3),
        .number("scrollCurve", L10n.t("app.config.input.scrollCurve.label"), 2, 1...3),
        .number("cursorOuterDeadzone", L10n.t("app.config.input.cursorOuterDeadzone.label"), 0, 0...0.5),
        .number("scrollOuterDeadzone", L10n.t("app.config.input.scrollOuterDeadzone.label"), 0, 0...0.5),
        .number("cursorAxisDeadzone", L10n.t("app.config.input.cursorAxisDeadzone.label"), 0, 0...0.5),
        .number("scrollAxisDeadzone", L10n.t("app.config.input.scrollAxisDeadzone.label"), 0, 0...0.5),
        .toggle("swapSticks", L10n.t("app.config.input.swapSticks.label"), false),
        .toggle("cursorStick", L10n.t("app.config.input.cursorStick.label"), true),
        .toggle("scrollStick", L10n.t("app.config.input.scrollStick.label"), true),
        // The controller's turn moves the cursor while L2 is held (GyroInput.swift): off until asked for; points for each degree up and
        // down, how many times that sideways, where a screen is wider, and how many seconds later, against a shaking hand.
        .toggle("gyroCursor", L10n.t("app.config.input.gyroCursor.label"), false),
        .number("gyroSpeed", L10n.t("app.config.input.gyroSpeed.label"), 18, 1...60),
        .number("gyroSideways", L10n.t("app.config.input.gyroSideways.label"), 1.4, 0.5...3),
        .number("gyroSmoothing", L10n.t("app.config.input.gyroSmoothing.label"), 0.03, 0...0.1),
        .number("pressThreshold", L10n.t("app.config.input.pressThreshold.label"), 0.5, 0.2...0.8),
        .number("stickEdge", L10n.t("app.config.input.stickEdge.label"), 0.85, 0.6...0.98),
        .number("l1HoldTime", L10n.t("app.config.input.l1HoldTime.label"), 0.25, 0.1...1),
        .number("r1HoldTime", L10n.t("app.config.input.r1HoldTime.label"), 0.25, 0.1...1),
        .number("stickClickTime", L10n.t("app.config.input.stickClickTime.label"), 0.25, 0.1...1),
        .number("comboHoldTime", L10n.t("app.config.input.comboHoldTime.label"), 0.4, 0.2...1.5),
        .number("comboDoubleWindow", L10n.t("app.config.input.comboDoubleWindow.label"), 0.25, 0.1...0.6),
        .number("webTapTime", L10n.t("app.config.input.webTapTime.label"), 0.25, 0.1...0.6),
        .number("webChordWindow", L10n.t("app.config.input.webChordWindow.label"), 0.08, 0.03...0.3),
        .number("webRepeatDelay", L10n.t("app.config.input.webRepeatDelay.label"), 0.35, 0.1...1.5),
        .number("webPadInterval", L10n.t("app.config.input.webPadInterval.label"), 0.11, 0.03...1),
        .number("webStickInterval", L10n.t("app.config.input.webStickInterval.label"), 0.15, 0.03...1),
        .number("padShoulderHold", L10n.t("app.config.input.padShoulderHold.label"), 0.25, 0.1...1),
        .number("touchpadMaxGap", L10n.t("app.config.input.touchpadMaxGap.label"), 0.1, 0.03...0.5),
        .toggle("invertScroll", L10n.t("app.config.input.invertScroll.label"), false),
        .toggle("lockScreenOnLock", L10n.t("app.config.input.lockScreenOnLock.label"), true, globalOnly: true),
        .toggle("swapConfirm", L10n.t("app.config.input.swapConfirm.label"), false, globalOnly: true),
        .number("agentStepDelay", L10n.t("app.config.input.agentStepDelay.label"), 0.45, 0.25...2.0, globalOnly: true),
    ]
    package static func validateInput(_ p: Parameters) throws {
        guard p.numbers["zoomDeadzone"]! > p.numbers["scrollDeadzone"]! else { throw Invalid("parameters.zoomDeadzone", L10n.t("app.config.input.parameters.zoomDeadzone.error")) }
        guard p.repeatInterval <= p.repeatDelay else { throw Invalid("parameters.repeatInterval", L10n.t("app.config.input.parameters.repeatInterval.error")) }
        for stick in ["cursor", "scroll"] {
            guard p.numbers[stick + "Deadzone"]! + p.numbers[stick + "OuterDeadzone"]! <= 0.95 else {
                throw Invalid("parameters.\(stick)OuterDeadzone", L10n.t("app.config.input.parameters.stickOuterDeadzone.error"))
            }
        }
        if let full = p.numbers["safeThreshold"] {
            guard Double(p.pressThreshold) < full else { throw Invalid("parameters.pressThreshold", L10n.t("app.config.input.parameters.pressThreshold.error")) }
        }
    }

    /// The `input` block (Global only).
    package struct Input: ConfigurationBlock {
        package static let key = "input"
        /// CFG-INPUT (design 4.1): the system gestures, trigger → system action. These are today's built-in gestures;
        /// each is recognised by its own code path, so a user who changes nothing feels nothing new:
        ///   R3 held + R2 to the end (desktop) · L3 held + L2 to the end (stick lock) · L1 + ↓ (Return guard) ·
        ///   PS held 0.6 s (the app) · L1 twice (web layer, Chrome) · L2 + R2 to the end (the main wheel).
        /// Any other gesture for them is a hold of a group (`hold:a+b@秒`), watched in front of every input owner.
        package static let desktopDefault = Bindings.Trigger("seq:r3>r2Full")!, sticksDefault = Bindings.Trigger("seq:l3>l2Full")!
        package static let returnArmDefault = Bindings.Trigger("seq:l1>down")!, showAppDefault = Bindings.Trigger("hold:home@0.6")!
        package static let webHintsDefault = Bindings.Trigger("double:l1")!, wheelDefault = Bindings.Trigger("chord:l2Full+r2Full")!
        package static let defaultGestures: [Bindings.Trigger: Action] = [
            desktopDefault: .system_desktop, sticksDefault: .system_sticks, returnArmDefault: .system_returnArm,
            showAppDefault: .system_showApp, webHintsDefault: .system_webHints, wheelDefault: .system_wheel("main"),
        ]
        /// The Return guard may also be armed with L1 and another of these (one at a time): its confirmation keeps L1 held.
        package static let armKeys = ["up", "down", "left", "right", "cross", "circle", "square", "triangle"]
        package var gestures = defaultGestures
        /// Desktop control (cursor, keys, windows) on when the app starts; `--no-desktop` turns it off for one launch.
        package var desktopAtLaunch = true
        /// Handoff: how far the cursor must push past the shared edge, for how long, and the pause after a switch.
        package var edgeDistance = 220.0, edgeDuration = 0.25, edgePause = 0.3
        package init() {}
        @PerLanguage package static var fields: [ConfigurationField<Self>] = [
            .bool("desktopAtLaunch", L10n.t("app.config.input.desktopAtLaunch.label"), \.desktopAtLaunch),
            .number("edgePush.distance", L10n.t("app.config.input.edgePush.distance.label"), \.edgeDistance, 50...2000, step: 10),
            .number("edgePush.duration", L10n.t("app.config.input.edgePush.duration.label"), \.edgeDuration, 0.05...2, step: 0.05),
            .number("edgePush.pause", L10n.t("app.config.input.edgePush.pause.label"), \.edgePause, 0...2, step: 0.05),
            .init(name: "gestures", label: L10n.t("app.config.input.gestures.label"), parse: { $0.gestures = try Input.gestures($1, $2) },
                  write: { $0.gestureObject }, equal: { $0.gestures == $1.gestures },
                  setting: ["kind": "gestures"]),
        ]
        /// Written whole when it differs from the default; a default taken away is written as `none`.
        package var gestureObject: [String: Any] {
            var root = Dictionary(uniqueKeysWithValues: gestures.map { ($0.key.key, $0.value.rawValue as Any) })
            for trigger in Self.defaultGestures.keys where gestures[trigger] == nil { root[trigger.key] = Action.none.rawValue }
            return root
        }
        /// `{"<trigger>": "<system action>" | "none"}` over the defaults. What each system action may be bound to:
        /// its own built-in gesture, a hold of a group, and for the Return guard L1 + one other key.
        package static func gestures(_ value: JSON, _ path: String) throws -> [Bindings.Trigger: Action] {
            guard case .object(let fields) = value, fields.count <= 32 else { throw Invalid(path, L10n.t("app.config.input.gestures.shape.error")) }
            var result = defaultGestures, written = Set<Bindings.Trigger>()
            for (text, value) in fields.sorted(by: { $0.key < $1.key }) {
                let at = path + "." + text
                guard let trigger = Bindings.Trigger(text) else { throw Invalid(at, L10n.t("app.config.input.gestures.gesture.error")) }
                guard written.insert(trigger).inserted else { throw Invalid(at, L10n.t("app.config.input.gestures.duplicate.error")) }
                guard let id = value.text, let action = Action(rawValue: id), action == .none || action.system else {
                    throw Invalid(at, L10n.t("app.config.input.gestures.action.error"))
                }
                if action == .none { result[trigger] = nil; continue }
                let builtIn = defaultGestures[trigger].map { $0 == action || $0.wheel && action.wheel } ?? false
                let armKey = action == .system_returnArm && trigger.gesture == .seq && trigger.prefix == ["l1"]
                    && trigger.inputs.count == 1 && armKeys.contains(trigger.inputs[0])
                let showApp = action == .system_showApp && trigger.gesture == .hold && trigger.inputs.count == 1
                    && Bindings.buttons.contains(trigger.inputs[0]) && !["l2", "r2"].contains(trigger.inputs[0])
                guard builtIn || armKey || showApp || trigger.gesture == .hold && action != .system_returnArm else {
                    throw Invalid(at, action == .system_returnArm ? L10n.t("app.config.input.gestures.returnArm.error")
                                  : L10n.t("app.config.input.gestures.builtinOnly.error"))
                }
                if trigger.gesture == .hold {
                    guard trigger.inputs.allSatisfy({ Bindings.touch[$0] == nil }) else { throw Invalid(at, L10n.t("app.config.input.gestures.touchpad.error")) }
                    guard trigger.inputs.allSatisfy({ !["l2", "r2"].contains($0) }) else { throw Invalid(at, L10n.t("app.config.input.gestures.fullPull.error")) }
                    // Sticks belong to the wheel while it is open: one held open by a stick would never let go.
                    guard !action.wheel || !trigger.inputs.contains(where: Bindings.edges.contains) else {
                        throw Invalid(at, L10n.t("app.config.input.gestures.wheelStick.error"))
                    }
                }
                result[trigger] = action
            }
            // AC-CORE: desktop on / off and the stick lock keeping a gesture is the safety rule `safety.lockout` (Safety.swift).
            guard result.values.filter({ $0 == .system_returnArm }).count <= 1 else { throw Invalid(path, L10n.t("app.config.input.gestures.returnArmSingle.error")) }
            return result
        }
        /// Which built-in recognisers are still bound (each only when its own gesture is in the table).
        package var desktopBuiltIn: Bool { gestures[Self.desktopDefault] == .system_desktop }
        package var sticksBuiltIn: Bool { gestures[Self.sticksDefault] == .system_sticks }
        package var webHintsBuiltIn: Bool { gestures[Self.webHintsDefault] == .system_webHints }
        /// The wheel the L2 + R2 gesture opens, if it is still bound.
        package var wheelBuiltIn: String? { if case .system_wheel(let name)? = gestures[Self.wheelDefault] { return name }; return nil }
        /// The key that, with L1 held, arms the Return guard; nil when it is not bound.
        package var armKey: String? { gestures.first { $0.value == .system_returnArm }?.key.inputs.first }
        /// PS-style long presses of one key that summon the app: key → seconds (handled by `TriggerStage`).
        package var showAppHolds: [String: (Bindings.Trigger, Double)] {
            Dictionary(gestures.filter { $0.value == .system_showApp && $0.key.gesture == .hold && $0.key.inputs.count == 1 && Bindings.buttons.contains($0.key.inputs[0]) }
                .map { ($0.key.inputs[0], ($0.key, $0.key.seconds ?? ComboTiming.holdTime)) }) { a, _ in a }
        }
        /// Holds of a group, watched by `GestureStage` in front of every input owner.
        package var groupGestures: [(Bindings.Trigger, Action)] {
            gestures.filter { $0.key.gesture == .hold && showAppHolds[$0.key.inputs[0]]?.0 != $0.key }.sorted { $0.key.key < $1.key.key }.map { ($0.key, $0.value) }
        }
    }
}

extension Configuration.Input {
    @PerLanguage package static var actionLabels: [String: String] = ["system_desktop": L10n.t("app.config.input.gesture.desktop.name"), "system_sticks": L10n.t("app.config.input.gesture.sticks.name"), "system_returnArm": L10n.t("app.config.input.gesture.returnArm.name"),
                               "system_showApp": L10n.t("app.config.input.gesture.showApp.name"), "system_webHints": L10n.t("app.config.input.gesture.webHints.name"), "system_wheel:main": L10n.t("app.config.input.gesture.wheel.name")]
    /// The page's 系统手势 section: each system action, what it does, its built-in gesture, and the rules it keeps.
    @PerLanguage package static var systemCatalog: [[String: Any]] = [
        ["action": "system_desktop", "label": L10n.t("app.config.input.gesture.desktop.name"), "default": desktopDefault.key, "required": true,
         "description": L10n.t("app.config.input.gesture.desktop.hint")],
        ["action": "system_sticks", "label": L10n.t("app.config.input.gesture.sticks.name"), "default": sticksDefault.key, "required": true,
         "description": L10n.t("app.config.input.gesture.sticks.hint")],
        ["action": "system_returnArm", "label": L10n.t("app.config.input.gesture.returnArm.name"), "default": returnArmDefault.key, "armKeys": armKeys,
         "description": L10n.t("app.config.input.gesture.returnArm.hint")],
        ["action": "system_showApp", "label": L10n.t("app.config.input.gesture.showApp.name"), "default": showAppDefault.key,
         "description": L10n.t("app.config.input.gesture.showApp.hint")],
        ["action": "system_webHints", "label": L10n.t("app.config.input.gesture.webHints.name"), "default": webHintsDefault.key,
         "description": L10n.t("app.config.input.gesture.webHints.hint")],
        ["action": "system_wheel:main", "label": L10n.t("app.config.input.gesture.wheel.name"), "default": wheelDefault.key,
         "description": L10n.t("app.config.input.gesture.wheel.hint")],
    ]
    @PerLanguage package static var readOnlyGestures: [[String: String]] = [
        ["id": "l1Layer", "label": L10n.t("app.config.input.l1Layer.label"), "description": L10n.t("app.config.input.l1Layer.hint")],
        ["id": "r1Switcher", "label": L10n.t("app.config.input.r1Switcher.label"), "description": L10n.t("app.config.input.r1Switcher.hint")],
    ]
}

extension Configuration.Action {
    package var wheel: Bool { if case .system_wheel = self { return true }; return false }
}

extension Configuration.Parameters {
    package var lockScreenOnLock: Bool { switches["lockScreenOnLock"]! }
    /// TSK-PAD-NATIVE (spec §4.5): ✕ backs out and ○ confirms in the interface mode, the web layer and this app's
    /// own menus. The ordinary mappings of ✕ and ○ stay as they are.
    package var swapConfirm: Bool { switches["swapConfirm"]! }
    package static let agentStepDelayRange: ClosedRange<Double> = 0.25...2.0
    package static let agentStepDelayDefault: Double = 0.45
    /// Hard-bounded human reaction window before each `direct`-tier step (0.25–2.0 s).
    package var agentStepDelay: Double {
        let raw = numbers["agentStepDelay"] ?? Self.agentStepDelayDefault
        return min(Self.agentStepDelayRange.upperBound, max(Self.agentStepDelayRange.lowerBound, raw))
    }
    /// Minutes without strong input before the controller locks itself; 0 never locks.
    package var idleSleepMinutes: Double { numbers["idleSleepMinutes"]! }
    package var cursorSpeed: Double { numbers["cursorSpeed"]! }
    package var scrollSpeed: Double { numbers["scrollSpeed"]! }
    package var cursorDeadzone: Float { Float(numbers["cursorDeadzone"]!) }
    package var scrollDeadzone: Float { Float(numbers["scrollDeadzone"]!) }
    package var zoomDeadzone: Float { Float(numbers["zoomDeadzone"]!) }
    package var zoomInterval: Double { numbers["zoomInterval"]! }
    package var repeatDelay: Double { numbers["repeatDelay"]! }
    package var repeatInterval: Double { numbers["repeatInterval"]! }
    package var optionsHoldThreshold: Double { numbers["optionsHoldThreshold"]! }
    package var touchpadHoldThreshold: Double { numbers["touchpadHoldThreshold"]! }
    /// Design 15: how long a key that belongs to a combo waits to see whether it is pressed alone or together.
    package var comboWindow: Double { numbers["comboWindow"]! }
    package func multiplier(l2: Float, r2: Float, r3: Bool) -> Double {
        (1 - numbers["slowReduction"]! * Double(l2)) * (r3 ? 1 : 1 + numbers["fastIncrease"]! * Double(r2))
    }
    // CFG-INPUT (design 4.2)
    package var pressThreshold: Float { Float(numbers["pressThreshold"]!) }
    /// A stick past this (its distance from the centre) is pushed to the edge: `lsDown` and the rest, in gestures.
    package var stickEdge: Float { Float(numbers["stickEdge"]!) }
    package var l1HoldTime: Double { numbers["l1HoldTime"]! }
    package var r1HoldTime: Double { numbers["r1HoldTime"]! }
    package var stickClickTime: Double { numbers["stickClickTime"]! }
    package var comboHoldTime: Double { numbers["comboHoldTime"]! }
    package var comboDoubleWindow: Double { numbers["comboDoubleWindow"]! }
    package var padShoulderHold: Double { numbers["padShoulderHold"]! }
    /// The shape of one stick's push: inner and outer deadzone, the axis deadzone and the curve's exponent.
    package struct StickShape: Equatable {
        package var dead: Float, outer: Float = 0, axis: Float = 0, exponent: Double = 2
        package init(dead: Float, outer: Float = 0, axis: Float = 0, exponent: Double = 2) { self.dead = dead; self.outer = outer; self.axis = axis; self.exponent = exponent }
    }
    package var cursorShape: StickShape {
        .init(dead: cursorDeadzone, outer: Float(numbers["cursorOuterDeadzone"]!), axis: Float(numbers["cursorAxisDeadzone"]!), exponent: numbers["cursorCurve"]!)
    }
    package var scrollShape: StickShape {
        .init(dead: scrollDeadzone, outer: Float(numbers["scrollOuterDeadzone"]!), axis: Float(numbers["scrollAxisDeadzone"]!), exponent: numbers["scrollCurve"]!)
    }
    package var swapSticks: Bool { switches["swapSticks"]! }
    package var cursorStick: Bool { switches["cursorStick"]! }
    package var scrollStick: Bool { switches["scrollStick"]! }
    package var gyroCursor: Bool { switches["gyroCursor"]! }
    package var gyroSpeed: Double { numbers["gyroSpeed"]! }
    package var gyroSideways: Double { numbers["gyroSideways"]! }
    package var gyroSmoothing: Double { numbers["gyroSmoothing"]! }
}
