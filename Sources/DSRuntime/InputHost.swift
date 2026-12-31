// What the input coordinator asks of the app around it: the pointer, the controller's feel, and the few things that are
// not input (opening an app, media keys, handing the controller over, the lock screen). The app gives them all when it
// makes the coordinator (on macOS `Desktop.host`), so nothing in here names a system.

import DSConfig
import DSProtocol
import Foundation
import PAL

/// The controller's side of a press that is being confirmed, and the skill wheel's approach.
/// The instance is an identity: a new connection has a new one, and what an old one confirmed no longer counts.
package protocol InteractionFeel: AnyObject {
    /// Puts the resistance on the trigger. False when it was not written.
    func setInteraction(_ demand: PressureInteraction.Demand) -> Bool
    func clearInteraction(_ token: PressureInteraction.Token)
    func ownsInteraction(_ token: PressureInteraction.Token) -> Bool
    /// The hint that the guarded Return is ready. Optional: never queued or retried.
    func returnArmed()
    /// Both triggers on their way to open the skill wheel, or no longer.
    func wheelApproach(_ on: Bool)
    /// Both triggers hold the skill wheel open: nothing pushes back at them meanwhile.
    func wheelHeld(_ on: Bool)
}

/// The key log (design 15): controller input names and action IDs only, never typed text.
package protocol KeyLogging: AnyObject {
    var enabled: Bool { get }
    func record(_ text: String)
}

package struct InputHost {
    /// The pointer in use now.
    package var pointer: () -> PointerOutput
    /// Carries out what is neither a key nor coordinated: movement, scrolling, the trigger walls, state changes.
    package var execute: ([DesktopInput.Output]) -> Void
    /// The controller's feel now (one for each connection).
    package var feel: () -> any InteractionFeel
    package var keyLog: any KeyLogging
    /// Plays a voice-coil event.
    package var cue: (String) -> Void
    /// Opens an app, a file or an address (`open:` actions). False when there was nothing to open.
    package var open: (String) -> Bool
    package var media: (MediaKey) -> Void
    /// Hands the controller to the other computer, or takes it back.
    package var handoff: () -> Void
    /// HOP-WHEEL: L1 was let go: a hop that waited for a second press goes now.
    package var handoffLetGo: () -> Void
    /// HOP-WHEEL: the computers for the wheel, and going to one chosen there (`SkillWheel.Event.hopped`).
    package var computers: () -> HopWheel
    package var hopTo: (String?) -> Void
    /// Locks the screen; the system's way may be a shortcut, sent through this keyboard.
    package var lockScreen: (KeyOutput) -> Void
    /// The next window of the application in front, where the system has no shortcut for it (Windows); nil where it has.
    package var switchWindow: (() -> Bool)?
    package var canStartDictation: () -> Bool
    /// PICK-GUARD: a waiting confirmation takes its own inputs out of the frame.
    package var confirmClaims: (inout DesktopInput.Snapshot) -> Void
    /// LAB-DICE: a Lab page has the touchpad.
    package var touchClaimed: () -> Bool
    /// LAB-AIRDRAW: a Lab page has the sticks.
    package var sticksClaimed: () -> Bool

    package init(pointer: @escaping () -> PointerOutput, execute: @escaping ([DesktopInput.Output]) -> Void,
                 feel: @escaping () -> any InteractionFeel, keyLog: any KeyLogging, cue: @escaping (String) -> Void,
                 open: @escaping (String) -> Bool, media: @escaping (MediaKey) -> Void, handoff: @escaping () -> Void,
                 lockScreen: @escaping (KeyOutput) -> Void, switchWindow: (() -> Bool)? = nil, canStartDictation: @escaping () -> Bool = { true },
                 confirmClaims: @escaping (inout DesktopInput.Snapshot) -> Void = { _ in },
                 touchClaimed: @escaping () -> Bool = { false }, sticksClaimed: @escaping () -> Bool = { false },
                 handoffLetGo: @escaping () -> Void = {}, computers: @escaping () -> HopWheel = { HopWheel() },
                 hopTo: @escaping (String?) -> Void = { _ in }) {
        self.pointer = pointer; self.execute = execute; self.feel = feel; self.keyLog = keyLog; self.cue = cue
        self.open = open; self.media = media; self.handoff = handoff; self.lockScreen = lockScreen
        self.switchWindow = switchWindow; self.canStartDictation = canStartDictation; self.confirmClaims = confirmClaims
        self.touchClaimed = touchClaimed; self.sticksClaimed = sticksClaimed
        self.handoffLetGo = handoffLetGo; self.computers = computers; self.hopTo = hopTo
    }
}

/// What the coordinator watches: each of these may end a press or a switch that is under way.
package struct InputSurroundings {
    package var foreground: any ForegroundApp
    package var session: any SessionEvents
    /// Calls back whenever an application quits.
    package var appExited: (@escaping () -> Void) -> Cancellation
    package init(foreground: any ForegroundApp, session: any SessionEvents, appExited: @escaping (@escaping () -> Void) -> Cancellation) {
        self.foreground = foreground; self.session = session; self.appExited = appExited
    }
}
