// 协调器的输出：一批 Output 按身份、目标和失败责任发给键盘、鼠标和手柄

import DSBase
import DSConfig
import DSProtocol
import Foundation
import PAL
import VoiceCoil

extension InputCoordinator {
    /// `strokeTime` times the stroke (gaps, acceleration) when it differs from `now`: a controller on the other Mac
    /// (DUO-TALK), whose reports arrive in network bursts. Everything else still happens at `now`.
    package func receiveTouch(_ frame:TouchpadInput.Frame,at now:Double,strokeTime:Double?=nil) {
        guard active,keyboard.ready,!keyboard.cleanupFailed,!session.voiceBlocked,!physicalNeedsRelease else {session.resetTouch();return}
        // KBD-MORE: the open keyboard has the touchpad: a finger moves its focus (KBD-GLIDE), no pointer.
        if padKeyboard.isOpen {
            session.resetTouch()
            if case .contacts(let points)=frame {keyboardTouch(points,at:strokeTime ?? now)}
            return
        }
        // LAB-DICE: while a Lab page has the touchpad, a finger on it is the page's and moves no pointer.
        let claimed=host.touchClaimed()
        if claimed {session.resetTouch()}
        process(claimed ? []:session.receiveTouch(frame,at:strokeTime ?? now),at:now)
    }
    /// The controller's turn, once for each report. Whatever keeps a finger from moving the pointer keeps this from it too.
    package func receiveMotion(_ motion:GyroInput.Sample,at now:Double) {
        gyroBias.learn(motion,steering:session.gyroHeld)
        guard motionMoves else {session.resetGyro();host.pointer().forgetBeyond();return}
        turnPointer(session.receiveMotion(motion,bias:gyroBias.value,pressed:!host.pointer().ready,at:now),at:now)
    }
    /// Between the reports, on a steady beat: a short silence of the link does not stop the pointer.
    package func glideMotion(at now:Double) {
        if motionMoves {turnPointer(session.glideMotion(at:now),at:now)}
    }
    private var motionMoves:Bool {
        session.gyroHeld && active && keyboard.ready && !keyboard.cleanupFailed && !session.voiceBlocked && !physicalNeedsRelease &&
            !padKeyboard.isOpen && !host.touchClaimed()
    }
    private func turnPointer(_ events:[DesktopInput.Output],at now:Double) {
        guard !events.isEmpty else {return}
        let pointer=host.pointer()
        pointer.turning=true
        defer {pointer.turning=false}
        process(events,at:now)
    }
    package func warn(_ message:String) {lastMessage=message;print("⚠️ \(message)")}
    private func isKeyboard(_ event:DesktopInput.Output) -> Bool {
        if case .configured(_,let action,_) = event {return action.mouse == nil}
        switch event {case .key,.shortcut,.symbol,.switcher,.confirmReturn,.optionsAction:return true;default:return false}
    }
    private func managedMouse(_ event:DesktopInput.Output)->(DesktopInput.Mouse,Bool)? {
        if case .configured(_,let action,let down)=event,let mouse=action.mouse,let down {return (mouse,down)}
        // An unchanged slot can be the last owner of a remapped shared target.
        // Keep its original Output while applying the same failure responsibility.
        let remapped=configuration.base["cross"] != Configuration.builtIn.base["cross"] ||
            configuration.base["circle"] != Configuration.builtIn.base["circle"]
        if remapped,case .mouse(let mouse,let down)=event {return (mouse,down)}
        return nil
    }
    package func cleanupOnly(_ events:[DesktopInput.Output],at now:Double) {
        cancelOptions()
        let generation=session.generation
        let cleanup=session.cancelInteractions()+session.cancelSwitch(sample,at:now)+session.shield(sample,at:now)
        for event in cleanup { if case .endInteraction(let token)=event { interactionPlayback?.clearInteraction(token) } }
        captured=nil;_=keyboard.finishSwitch(cancel:true)
        keyboard.flush();holdTarget=nil;holdLayer=nil
        guard session.generation==generation else {return}
        // Insurance and releases must still reach their adapters after an error.
        // No new click, movement, key or scroll can escape the failed batch.
        host.execute((events+cleanup).filter {
            switch $0 {
            case .mouse(_,false),.state,.layer,.wall,.resetMotion:return true
            case .configured(_,let action,false) where action.mouse != nil:return true
            default:return false
            }
        })
        mouseCleanupFailed = !host.pointer().ready
    }
    /// Both default and remapped symbol actions share the same submission permit.
    private func sendSymbol(_ symbol:KeyOutput.Symbol)->KeyOutput.Result {
        let epoch=outputEpoch, generation=session.generation, expected=target()
        return keyboard.send(symbol,checkTarget:{
            self.active && self.outputEpoch==epoch && self.session.generation==generation &&
            self.available && self.sessionAvailable() && expected != nil && expected==self.target() &&
            self.session.state.enabled && !self.session.voiceBlocked && !self.session.outputBlocked && self.keyboard.ready &&
            self.outputEpoch==epoch && self.session.generation==generation
        })
    }
    private func sendText(_ text:String)->KeyOutput.Result {
        let epoch=outputEpoch, generation=session.generation, expected=target()
        return keyboard.send(text:text,checkTarget:{
            self.active && self.outputEpoch==epoch && self.session.generation==generation &&
            self.available && self.sessionAvailable() && expected != nil && expected==self.target() &&
            self.session.state.enabled && !self.session.voiceBlocked && !self.session.outputBlocked && self.keyboard.ready &&
            self.outputEpoch==epoch && self.session.generation==generation
        })
    }
    package func process(_ events:[DesktopInput.Output],at now:Double) {
        onStatusContext?(false)
        defer { onStatusContext?(true) }
        let batchGeneration=session.generation
        var batch=events
        var completed:DesktopInput.Output?
        var earlyFailure:KeyOutput.Result?
        // A cancellation/ordinary confirmation releases Cmd before observers,
        // HID, mouse and feedback. A missed-tick begin+confirm stays sequential.
        let finish:DesktopInput.Output? = events.contains(.switcher(.cancel)) ? .switcher(.cancel)
            : events.contains(.switcher(.confirm)) && !events.contains(.switcher(.begin)) ? .switcher(.confirm):nil
        if let finish {
            captured=nil
            let result=keyboard.finishSwitch(cancel:finish == .switcher(.cancel))
            batch.removeAll{$0==finish}
            if result == .success {
                // Non-button interruptions are cleanup, not a Circle usage.
                let userCancel=circlePressed && !sample.buttons.contains(.l1) && !events.contains(where:{
                    if case .state = $0 {return true};if case .layer = $0 {return true};return false
                })
                if finish != .switcher(.cancel) || userCancel {completed=finish}
            }
            if case .failure = result {earlyFailure=result}
        }
        observe?(sample,events.filter{if case .configured = $0 {return false};return managedMouse($0)==nil && !isKeyboard($0)},now)
        if let completed {observe?(sample,[completed],now)}
        if let earlyFailure,case .failure(_,let message)=earlyFailure {
            warn(message);cleanupOnly(batch,at:now);return
        }
        for event in batch {
            guard session.generation==batchGeneration else {return}
            if !active {
                // A synchronous HID failure may end this coordinator midway through a batch.
                switch event {
                case .mouse(_,false),.wall(_,false),.state,.layer,.resetMotion,.endInteraction: break
                case .configured(_,let action,false) where action.mouse != nil:break
                default: continue
                }
            }
            if case .configured(let source,let action,_) = event,source == "r1",
               action.key != nil || action.mouse != nil,!targetValid {
                _=interrupt(at:now);cleanupOnly(batch,at:now);return
            }
            // PROFILE-VIEW §18: a key's press did its function (a repeat has no place and plays nothing).
            if let place=session.takeOrigin(event) {feel(place)}
            if let (mouse,down)=managedMouse(event) {
                let success=host.pointer().button(DeskOutput.button(mouse),down:down)
                if success,down {observe?(sample,[event],now)}
                if !success && !host.pointer().dryRun {warn(L10n.t("app.input.commit.error"));cleanupOnly(batch,at:now);return}
                continue
            }
            let result:KeyOutput.Result
            switch event {
            case .optionsAction(let id,let action):
                guard active,session.ownsOptions(id),optionsArm == id,optionsTargetValid,
                      session.state.enabled,!session.voiceBlocked,!session.outputBlocked,keyboard.ready else {cancelOptions();continue}
                if let mouse=action.mouse {
                    let button:MouseButton = DeskOutput.button(mouse)
                    guard !host.pointer().held(button) else {cancelOptions();continue}
                    let down=host.pointer().button(button,down:true)
                    let firstUp=host.pointer().button(button,down:false)
                    let up=firstUp || host.pointer().button(button,down:false)
                    result=host.pointer().dryRun ? .dryRun:down && up ? .success:.failure(partial:down,message:L10n.t("app.input.optionsClick.error"))
                } else if let sent=sendSwitch(action.key) {
                    result=sent
                } else if let plan=configuration.macros[action.rawValue] {
                    if plan.mode == .hold {
                        guard physicallyHeld("optionsHold",sample),let expected=optionsTarget else {cancelOptions();continue}
                        if keyboard.holdOwners.isEmpty {holdTarget=expected;holdLayer=session.state.layer}
                        result=holdTarget == expected ? keyboard.hold(owner:"optionsHold",key:plan.key,pressed:true,checkTarget:{self.optionsTargetValid}):.failure(partial:false,message:L10n.t("app.input.holdTarget.error"))
                    } else {result=keyboard.send(plan:plan)}
                } else if let key=action.key {
                    let (main,held)=DeskOutput.plan(key,configuration:configuration)
                    result=keyboard.send(key:main,modifiers:held)
                } else if let symbol=action.symbol {
                    result=sendSymbol(symbol)
                } else if case .text(let text)=action {
                    result=sendText(text)
                } else {
                    performOther(action)
                    cancelOptions();continue
                }
            case .configured(let source,let action,let down):
                if action == .dictation {
                    if down != false,dictationButton == nil,let button=DesktopInput.Button.allCases.first(where:{DesktopInput.Engine.slot($0) == source}) {
                        dictationButton=button;holdDictation?(true)
                    }
                    continue
                }
                if let sent=sendSwitch(action.key) {if down == false {continue};result=sent}
                else if let plan=configuration.plan(of:action) {
                    if plan.mode == .hold {
                        if down == false {result=keyboard.hold(owner:source,pressed:false)}
                        else if physicallyHeld(source,sample),available,sessionAvailable(),let expected=target() {
                            if keyboard.holdOwners.isEmpty {holdTarget=expected;holdLayer=session.state.layer}
                            result=holdTarget == expected ? keyboard.hold(owner:source,key:plan.key,pressed:true,checkTarget:{self.available && self.sessionAvailable() && self.target()==expected}):.failure(partial:false,message:L10n.t("app.input.holdTarget.error"))
                        } else {continue}
                    } else {result=keyboard.send(plan:plan)}
                }
                else if let key=action.key {let (main,held)=DeskOutput.plan(key,configuration:configuration);result=keyboard.send(key:main,modifiers:held)}
                else if let shortcut=action.shortcut {result=keyboard.send(shortcut)}
                else if let symbol=action.symbol {result=sendSymbol(symbol)}
                else if case .text(let text)=action {result=sendText(text)}
                else if let mouse=action.mouse {
                    let button:MouseButton = DeskOutput.button(mouse)
                    guard !host.pointer().held(button) else {continue}
                    let down=host.pointer().button(button,down:true)
                    let firstUp=host.pointer().button(button,down:false)
                    let up=firstUp || host.pointer().button(button,down:false)
                    result=host.pointer().dryRun ? .dryRun:down && up ? .success:.failure(partial:down,message:L10n.t("app.input.click.error"))
                }
                else {performOther(action);continue}
            case .interaction(let demand):
                guard active,session.owns(demand.token),targetValid,!host.pointer().dryRun,keyboard.ready,host.pointer().ready,!session.voiceBlocked else {
                    process(session.cancelInteractions(),at:now);continue
                }
                let playback=host.feel(), generation=session.generation
                interactionPlayback=playback
                let success=playback.setInteraction(demand)
                // The synchronous write may end, replace, or re-arm this session.
                guard active,session.generation==generation,session.owns(demand.token),
                      host.feel() === playback,interactionPlayback === playback else {continue}
                process(session.wallReceipt(demand.token,success:success && targetValid && playback.ownsInteraction(demand.token) &&
                    session.state.enabled && !session.voiceBlocked && !session.outputBlocked && keyboard.ready && host.pointer().ready),at:now)
                continue
            case .confirmationArmed(let token):
                guard active,session.ownsArmed(token),targetValid,session.state.enabled,
                      !session.voiceBlocked,!session.outputBlocked,keyboard.ready,host.pointer().ready,
                      let playback=interactionPlayback,host.feel() === playback,playback.ownsInteraction(token) else {
                    if session.owns(token) {process(session.cancelInteractions(),at:now)}
                    continue
                }
                // Optional existing preset: never queue/retry a suppressed hint.
                playback.returnArmed()
                continue
            case .endInteraction(let token):
                interactionPlayback?.clearInteraction(token)
                continue
            case .confirmReturn(let token):
                guard let playback=interactionPlayback else {process(session.cancelInteractions(),at:now);continue}
                let generation=session.generation
                let check={ [self] in
                    active && session.generation==generation && session.owns(token) && targetValid &&
                    host.feel() === playback && playback.ownsInteraction(token) &&
                    session.state.enabled && !session.voiceBlocked && !session.outputBlocked && keyboard.ready &&
                    host.pointer().ready && !host.pointer().dryRun
                }
                // R6: the guard's output is selectable; the default is the original guarded Return.
                let output=configuration.returnGuard
                if output == .return {result=keyboard.confirmReturn(checkTarget:check)}
                else if let plan=configuration.keyPlan(output) {result=keyboard.send(plan:plan,checkTarget:check)}
                else if check(),runMacro(output) {result = .success}
                else {result = .failure(partial:false,message:L10n.t("app.input.target.error"))}
                if result == .success {observe?(sample,[event],now)}
                // Retire only this ticket: an old return must not cancel a newer arm.
                if session.owns(token) {process(session.cancelInteractions(),at:now)}
                if case .failure(_,let message)=result {warn(message)}
                continue
            case .symbol(let symbol):
                result=sendSymbol(symbol)
            case .shortcut(let shortcut):result=keyboard.send(shortcut)
            case .key(let key):
                if key == .app, !targetValid { _=interrupt(at:now);return }
                if let sent=sendSwitch(key) {result=sent}
                else if key == .window {result=keyboard.send(plan:configuration.macros["cmd_grave"]!)}
                else {let (main,held)=DeskOutput.plan(key,configuration:configuration);result=keyboard.send(key:main,modifiers:held)}
            case .switcher(let action):
                switch action {
                case .begin,.left,.right:
                    guard targetValid else {_=interrupt(at:now);return}
                    result=action == .begin ? keyboard.beginSwitch():keyboard.stepSwitch(left:action == .left)
                case .confirm:
                    captured=nil;result=keyboard.finishSwitch(cancel:false)
                case .cancel:
                    captured=nil;result=keyboard.finishSwitch(cancel:true)
                }
            case .notice(let message):warn(message);continue
            default:host.execute([event]);continue
            }
            if result == .success {observe?(sample,[event],now)}
            if case .failure(_,let message)=result {
                warn(message)
                // Drop the remainder even when synchronous cleanup recovered.
                cleanupOnly(batch,at:now)
                return
            }
        }
    }

    /// Switching applications and windows where macOS's shortcuts mean something else (Windows); nil: send the shortcut.
    /// One the user wrote for the windows is always sent.
    private func sendSwitch(_ key:DesktopInput.Key?) -> KeyOutput.Result? {
        guard let own=host.switchWindow else {return nil}
        if key == .app {return keyboard.send(key:.tab,modifiers:keyboard.switcher)}
        guard key == .window,configuration.macros["cmd_grave"] == Configuration.builtIn.macros["cmd_grave"] else {return nil}
        return own() ? .success:.failure(partial:false,message:L10n.t("app.input.target.error"))
    }
}
