// DesktopSession.swift — 一次桌面控制会话：引擎、光标/滚动累积、触控板运动（与操作系统无关）

import DSBase
import DSConfig
import DSProtocol
import Foundation
import PAL
import VoiceCoil

/// Device-independent adapter; returned events are the operating-system/HID output boundary.
package struct DesktopSession {
    package let configuration:Configuration
    private var engine: DesktopInput.Engine
    package private(set) var generation = 0
    package var active = false
    private var lastTick = 0.0
    private var moveX = 0.0, moveY = 0.0, scrollX = 0.0, scrollY = 0.0
    private let cursorSpeed: Double, scrollSpeed: Double, scrollSign: Double
    private let rightThreshold:Float
    private var touch: TouchpadInput.Motion
    private var touchMultiplier = 1.0
    private var gyro: GyroInput.Motion
    /// L2 is held and the controller's turn moves the cursor (`parameters.gyroCursor`). R2 pulled as well ends it: the
    /// two together open the loadout.
    package private(set) var gyroHeld = false
    private var gyroPull = 0.0
    package var interacting:Bool {engine.interacting}
    package var guarding:Bool {engine.guarding}
    package var optionsPending:OptionsPress.Pending? {engine.optionsPending}
    package func ownsOptions(_ id:UUID)->Bool {engine.ownsOptions(id)}
    package mutating func cancelOptions(_ sample:DesktopInput.Snapshot) {engine.cancelOptions(sample)}
    package func owns(_ token:PressureInteraction.Token) -> Bool {engine.owns(token)}
    package func ownsArmed(_ token:PressureInteraction.Token) -> Bool {engine.ownsArmed(token)}
    package mutating func cancelInteractions() -> [DesktopInput.Output] { consume(engine.cancelInteractions()) }
    package mutating func wallReceipt(_ token:PressureInteraction.Token,success:Bool) -> [DesktopInput.Output] {
        consume(engine.wallReceipt(token,success:success))
    }
    package var state: DesktopInput.State { engine.state }
    /// PROFILE-VIEW §18: the place a press output came from, once (nil for a repeat or no key).
    package mutating func takeOrigin(_ output:DesktopInput.Output) -> String? {engine.takeOrigin(output)}

    package init(configuration:Configuration = .builtIn, cursorSpeed: Double? = nil, scrollSpeed: Double? = nil, scrollSign: Double? = nil, rightThreshold: Float = 0.92,
         enabled: Bool=true, sticksEnabled: Bool=true, touchConfiguration: TouchpadInput.Configuration? = nil, generation:Int=0) {
        self.configuration=configuration
        self.generation=generation;self.rightThreshold=rightThreshold
        self.cursorSpeed = cursorSpeed ?? configuration.parameters.cursorSpeed
        self.scrollSpeed = scrollSpeed ?? configuration.parameters.scrollSpeed
        self.scrollSign = scrollSign ?? (configuration.parameters.invertScroll ? -1:1)
        engine = DesktopInput.Engine(enabled:enabled,sticksEnabled:sticksEnabled,rightThreshold:rightThreshold,configuration:configuration)
        touch = .init(configuration:touchConfiguration ?? configuration.parameters.touch)
        gyro = .init(speed:configuration.parameters.gyroSpeed,sideways:configuration.parameters.gyroSideways,
                     smoothing:configuration.parameters.gyroSmoothing)
    }
    package func replacement(configuration:Configuration,rightThreshold:Float?=nil) -> Self {
        Self(configuration:configuration,rightThreshold:rightThreshold ?? self.rightThreshold,enabled:state.enabled,
             sticksEnabled:state.sticksEnabled,generation:generation+1)
    }

    package mutating func begin(_ input: DesktopInput.Snapshot, at now: Double) -> [DesktopInput.Output] {
        var events = active ? end(at: now) : []
        generation += 1
        engine.prepareGeneration(generation)
        active = true
        lastTick = now
        events += consume(engine.handle(roled(input), cause: .install, at: now))
        return events
    }

    package mutating func end(at now: Double) -> [DesktopInput.Output] {
        guard active else { return [] }
        active = false
        generation += 1
        return consume(engine.handle(.init(), cause: .cancel, at: now))
    }
    package var switching:Bool {engine.switching}
    package var selecting:Bool {engine.selecting}
    package var l1Pending:Bool {engine.l1Pending}
    package var r3Held:Bool {engine.r3Held}
    package var voiceBlocked:Bool {
        get {engine.voiceBlocked}
        set {engine.voiceBlocked=newValue}
    }
    package var outputBlocked:Bool {
        get {engine.outputBlocked}
        set {engine.outputBlocked=newValue}
    }
    package var layer:DesktopInput.Layer {engine.state.layer}
    package mutating func cancelSwitch(_ sample:DesktopInput.Snapshot,at now:Double) -> [DesktopInput.Output] {
        consume(engine.cancelSwitch(roled(sample),at:now))
    }
    package mutating func shield(_ sample:DesktopInput.Snapshot,at now:Double) -> [DesktopInput.Output] {
        consume(engine.shield(roled(sample),at:now))
    }
    /// CFG-INPUT: a system gesture (`GestureStage`) switched desktop control or the stick lock.
    package mutating func toggleDesktop(_ sample:DesktopInput.Snapshot,at now:Double) -> [DesktopInput.Output] {
        consume(engine.toggleDesktop(roled(sample),at:now))
    }
    package mutating func toggleSticks(_ sample:DesktopInput.Snapshot) -> [DesktopInput.Output] {
        consume(engine.toggleSticks(roled(sample)))
    }
    /// CFG-INPUT (design 4.2): which stick moves the cursor and which scrolls (and zooms in the L1 layer). Swapped, the
    /// mappings behind this point see the sticks exchanged; a stick switched off reads as centred.
    package func roled(_ input:DesktopInput.Snapshot) -> DesktopInput.Snapshot {
        let p=configuration.parameters
        guard p.swapSticks || !p.cursorStick || !p.scrollStick else {return input}
        var input=input
        if p.swapSticks {swap(&input.leftX,&input.rightX);swap(&input.leftY,&input.rightY)}
        if !p.cursorStick {input.leftX=0;input.leftY=0}
        if !p.scrollStick {input.rightX=0;input.rightY=0}
        return input
    }

    private mutating func consume(_ events: [DesktopInput.Output]) -> [DesktopInput.Output] {
        events.filter {
            if $0 == .resetMotion {
                touch.reset();gyro.reset()
                moveX = 0; moveY = 0; scrollX = 0; scrollY = 0
                return false
            }
            return true
        }
    }

    package mutating func receive(_ input: DesktopInput.Snapshot, cause: DesktopInput.Cause, at now: Double,
                          generation token: Int) -> [DesktopInput.Output] {
        guard active, token == generation else { return [] }
        let input = roled(input)
        var events = consume(engine.handle(input, cause: cause, at: now))
        if case .optionsDeadline = cause {return events}
        if !engine.touchpadAllowed { touch.reset() }
        gyroHeld = configuration.parameters.gyroCursor && !input.l2IsVoice && input.l2 >= (gyroHeld ? 0.1:0.2) && input.r2 < 0.2
        gyroPull = Double(input.l2)
        let multiplier = configuration.parameters.multiplier(l2:input.l2,r2:engine.l1Pending ? 0:input.r2,r3:engine.r3Held)
        touchMultiplier = multiplier
        guard cause == .tick else { return events }
        let dt = min(0.05, max(0, now - lastTick))
        lastTick = now
        if engine.cursorAllowed,configuration.base["leftStick"]?.interface != true {
            let (x, y) = StickCurve.shaped(input.leftX, input.leftY, configuration.parameters.cursorShape)
            if x == 0 && y == 0 { moveX = 0; moveY = 0 }
            else {
                moveX += x * cursorSpeed * multiplier * dt
                moveY -= y * cursorSpeed * multiplier * dt
                let ix = moveX.rounded(.towardZero), iy = moveY.rounded(.towardZero)
                if ix != 0 || iy != 0 {
                    moveX -= ix; moveY -= iy
                    events.append(.move(ix, iy))
                }
            }
        } else { moveX = 0; moveY = 0 }
        if engine.scrollAllowed,configuration.base["rightStick"]?.interface != true {
            let (x, y) = StickCurve.shaped(input.rightX, input.rightY, configuration.parameters.scrollShape)
            if x == 0 && y == 0 { scrollX = 0; scrollY = 0 }
            else {
                scrollX -= x * scrollSpeed * 0.7 * multiplier * dt * scrollSign
                scrollY += y * scrollSpeed * multiplier * dt * scrollSign
                let ix = scrollX.rounded(.towardZero), iy = scrollY.rounded(.towardZero)
                if ix != 0 || iy != 0 {
                    scrollX -= ix; scrollY -= iy
                    events.append(.scroll(Int32(ix), Int32(iy)))
                }
            }
        } else { scrollX = 0; scrollY = 0 }
        return events
    }
    package mutating func resetTouch() { touch.reset() }
    package mutating func receiveTouch(_ frame: TouchpadInput.Frame, at now: Double) -> [DesktopInput.Output] {
        guard active,engine.touchpadAllowed,!engine.outputBlocked else { touch.reset(); return [] }
        return touch.receive(frame,at:now,multiplier:touchMultiplier)
    }
    package mutating func resetGyro() { gyro.reset() }
    /// Where a finger on the touchpad may move the pointer, the controller's turn may too. L2's slowing is for the stick: at any
    /// depth the turn has one speed, so turning back comes back.
    package mutating func receiveMotion(_ sample: GyroInput.Sample, bias: SIMD3<Double>, pressed: Bool = false, at now: Double) -> [DesktopInput.Output] {
        guard gyroMoves else { gyro.reset(); return [] }
        return gyro.receive(sample,bias:bias,pressed:pressed,pull:gyroPull,at:now)
    }
    package mutating func glideMotion(at now: Double) -> [DesktopInput.Output] { gyroMoves ? gyro.glide(at:now):[] }
    private var gyroMoves: Bool { active && gyroHeld && engine.touchpadAllowed && !engine.outputBlocked }
}
