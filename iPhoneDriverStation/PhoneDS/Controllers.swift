// Reads game controllers through Apple's GameController framework.
// GameController maps Xbox, DualShock 4, DualSense, Switch Pro and MFi pads onto one layout
// (extendedGamepad), so gamepad1.a is always the bottom face button (cross on PlayStation).
//
// Assignment works like the real Driver Station: hold START (Menu/Options) and press A to make a
// controller gamepad1, START + B for gamepad2. The app also has buttons for it.

import Foundation
import GameController
import CoreHaptics

@MainActor
final class Pad: Identifiable {
    let controller: GCController
    let id: Int32
    let name: String
    let gamepadType: UInt8
    var state = GamepadState()
    var changedAtMs = Clock.uptimeMs()
    let haptics: PadHaptics?

    init(_ c: GCController, id: Int32) {
        controller = c
        self.id = id
        name = c.vendorName ?? (c.productCategory.isEmpty ? "Controller" : c.productCategory)
        gamepadType = Pad.guessType(c)
        haptics = PadHaptics(c)
        // Let the app read Home / Options / Share instead of iOS using them for screenshots etc.
        for e in c.physicalInputProfile.allElements where e.isBoundToSystemGesture {
            e.preferredSystemGestureState = .disabled
        }
    }

    var typeName: String {
        gamepadType == Robocol.typeSonyPS4SupportedByKernel ? "PlayStation" : "Xbox layout"
    }

    static func guessType(_ c: GCController) -> UInt8 {
        if c.extendedGamepad is GCDualSenseGamepad || c.extendedGamepad is GCDualShockGamepad {
            return Robocol.typeSonyPS4SupportedByKernel
        }
        let n = "\(c.vendorName ?? "") \(c.productCategory)".lowercased()
        if ["ps4", "ps5", "dualshock", "dualsense", "sony"].contains(where: n.contains) {
            return Robocol.typeSonyPS4SupportedByKernel
        }
        return Robocol.typeXbox360
    }

    static func deadzone(_ value: Float, _ dz: Float) -> Float {
        let v = max(-1, min(1, value))
        if abs(v) < dz { return 0 }
        let out = ((abs(v) - dz) / (1 - dz) * 1000).rounded() / 1000
        return v > 0 ? out : -out
    }

    func read(stickDZ: Float, triggerDZ: Float) -> GamepadState {
        guard let g = controller.extendedGamepad else { return GamepadState() }
        var s = GamepadState()
        s.leftStickX = Pad.deadzone(g.leftThumbstick.xAxis.value, stickDZ)
        s.leftStickY = Pad.deadzone(-g.leftThumbstick.yAxis.value, stickDZ)   // FTC: pushing up is negative
        s.rightStickX = Pad.deadzone(g.rightThumbstick.xAxis.value, stickDZ)
        s.rightStickY = Pad.deadzone(-g.rightThumbstick.yAxis.value, stickDZ)
        s.leftTrigger = Pad.deadzone(g.leftTrigger.value, triggerDZ)
        s.rightTrigger = Pad.deadzone(g.rightTrigger.value, triggerDZ)
        s[.a] = g.buttonA.isPressed
        s[.b] = g.buttonB.isPressed
        s[.x] = g.buttonX.isPressed
        s[.y] = g.buttonY.isPressed
        s[.leftBumper] = g.leftShoulder.isPressed
        s[.rightBumper] = g.rightShoulder.isPressed
        s[.dpadUp] = g.dpad.up.isPressed
        s[.dpadDown] = g.dpad.down.isPressed
        s[.dpadLeft] = g.dpad.left.isPressed
        s[.dpadRight] = g.dpad.right.isPressed
        s[.leftStickButton] = g.leftThumbstickButton?.isPressed ?? false
        s[.rightStickButton] = g.rightThumbstickButton?.isPressed ?? false
        s[.start] = g.buttonMenu.isPressed
        s[.back] = g.buttonOptions?.isPressed ?? false
        s[.guide] = g.buttonHome?.isPressed ?? false
        if let ds = g as? GCDualSenseGamepad {
            s[.touchpad] = ds.touchpadButton.isPressed
        } else if let ds4 = g as? GCDualShockGamepad {
            s[.touchpad] = ds4.touchpadButton.isPressed
        }
        if s != state {
            state = s
            changedAtMs = Clock.uptimeMs()
        }
        return s
    }
}

/// Plays rumble on a controller. Uses the left/right grips separately when the controller has
/// them (DualSense, Xbox), so the SDK's large/small motor values map like they do on Android.
final class PadHaptics {
    private var engines: [(engine: CHHapticEngine, large: Bool?)] = []
    private var players: [CHHapticAdvancedPatternPlayer] = []

    init?(_ c: GCController) {
        guard let h = c.haptics else { return nil }
        let locs = h.supportedLocalities
        if locs.contains(.leftHandle) && locs.contains(.rightHandle),
           let l = h.createEngine(withLocality: .leftHandle), let r = h.createEngine(withLocality: .rightHandle) {
            engines = [(l, true), (r, false)]
        } else if let e = h.createEngine(withLocality: .default) {
            engines = [(e, nil)]
        } else {
            return nil
        }
        for (e, _) in engines {
            e.resetHandler = { [weak e] in try? e?.start() }
            try? e.start()
        }
    }

    /// large/small: 0...255 like the SDK. durationMs < 0 means until the next effect.
    func play(large: Int, small: Int, durationMs: Int) {
        stop()
        guard large > 0 || small > 0, durationMs != 0 else { return }
        for (engine, isLarge) in engines {
            let raw = isLarge == nil ? max(large, small) : (isLarge! ? large : small)
            guard raw > 0 else { continue }
            let continuous = durationMs < 0
            let seconds = continuous ? 1.0 : Double(durationMs) / 1000
            let event = CHHapticEvent(eventType: .hapticContinuous, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: Float(raw) / 255),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: isLarge == false ? 0.8 : 0.3),
            ], relativeTime: 0, duration: seconds)
            do {
                try engine.start()
                let player = try engine.makeAdvancedPlayer(with: CHHapticPattern(events: [event], parameters: []))
                player.loopEnabled = continuous
                try player.start(atTime: CHHapticTimeImmediate)
                players.append(player)
            } catch {
                continue
            }
        }
    }

    func stop() {
        for p in players { try? p.stop(atTime: CHHapticTimeImmediate) }
        players.removeAll()
    }
}

@MainActor
final class ControllerManager {
    var stickDeadzone: Float = 0.08
    var triggerDeadzone: Float = 0.02
    var autoAssign = false
    var log: (String) -> Void = { _ in }
    /// Called right after a controller's input changes, so the robot gets it without waiting a frame.
    var onInput: () -> Void = {}

    private(set) var pads: [Pad] = []
    private(set) var users: [Int: Int32] = [:]   // user (1/2) -> pad id
    private var nextId: Int32 = 1
    private var rumble: [Int: (start: Double, steps: [(Int, Int, Int)], applied: Int)] = [:]

    init() {
        NotificationCenter.default.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { [weak self] n in
            guard let c = n.object as? GCController else { return }
            MainActor.assumeIsolated { self?.add(c) }
        }
        NotificationCenter.default.addObserver(forName: .GCControllerDidDisconnect, object: nil, queue: .main) { [weak self] n in
            guard let c = n.object as? GCController else { return }
            MainActor.assumeIsolated { self?.remove(c) }
        }
        GCController.shouldMonitorBackgroundEvents = false
        for c in GCController.controllers() { add(c) }
    }

    private func add(_ c: GCController) {
        guard c.extendedGamepad != nil, !pads.contains(where: { $0.controller === c }) else { return }
        let pad = Pad(c, id: nextId)
        nextId += 1
        pads.append(pad)
        c.extendedGamepad?.valueChangedHandler = { [weak self] _, _ in
            MainActor.assumeIsolated { self?.onInput() }
        }
        log("Controller connected: \(pad.name)")
        if autoAssign && users[1] == nil { assign(1, pad.id) }
        updatePlayerLights()
    }

    private func remove(_ c: GCController) {
        guard let i = pads.firstIndex(where: { $0.controller === c }) else { return }
        let pad = pads.remove(at: i)
        pad.haptics?.stop()
        log("Controller disconnected: \(pad.name)")
        for u in [1, 2] where users[u] == pad.id { users[u] = nil }
    }

    /// Reads every controller and handles START+A / START+B. Call every frame.
    func update() {
        for pad in pads {
            let s = pad.read(stickDZ: stickDeadzone, triggerDZ: triggerDeadzone)
            if s[.start] && s[.a] {
                assign(1, pad.id)
            } else if s[.start] && s[.b] {
                assign(2, pad.id)
            }
        }
        updateRumble()
    }

    func assign(_ user: Int, _ padId: Int32) {
        guard users[user] != padId, let pad = pads.first(where: { $0.id == padId }) else { return }
        let other = user == 1 ? 2 : 1
        if users[other] == padId { users[other] = nil }
        users[user] = padId
        log("\(pad.name) -> gamepad\(user)")
        updatePlayerLights()
    }

    func unassign(_ user: Int) {
        guard users[user] != nil else { return }
        users[user] = nil
        log("gamepad\(user) unassigned")
        updatePlayerLights()
    }

    func user(of pad: Pad) -> Int? { [1, 2].first { users[$0] == pad.id } }

    func pad(for user: Int) -> Pad? {
        guard let id = users[user] else { return nil }
        return pads.first { $0.id == id }
    }

    func assigned(_ user: Int) -> AssignedGamepad? {
        guard let p = pad(for: user) else { return nil }
        return AssignedGamepad(state: p.state, gamepadId: p.id, gamepadType: p.gamepadType, changedAtMs: p.changedAtMs)
    }

    /// The controller's player LEDs show 1 or 2, like a console.
    private func updatePlayerLights() {
        for p in pads {
            switch user(of: p) {
            case 1: p.controller.playerIndex = .index1
            case 2: p.controller.playerIndex = .index2
            default: p.controller.playerIndex = .indexUnset
            }
        }
    }

    // MARK: rumble

    /// The SDK's RumbleEffect JSON from gamepad.rumble() / runRumbleEffect() in the OpMode.
    func queueRumble(_ effectJSON: String) {
        guard let eff = try? JSONSerialization.jsonObject(with: Data(effectJSON.utf8)) as? [String: Any] else { return }
        let user = (eff["user"] as? NSNumber)?.intValue ?? 1
        let steps = (eff["steps"] as? [[String: Any]] ?? []).map {
            (($0["large"] as? NSNumber)?.intValue ?? 0, ($0["small"] as? NSNumber)?.intValue ?? 0,
             ($0["duration"] as? NSNumber)?.intValue ?? 0)
        }
        rumble[user] = (Clock.now(), steps, -1)
    }

    /// Rumble every assigned controller (practice timer cues). large/small: 0...255.
    func rumbleLocal(large: Int, small: Int, durationMs: Int) {
        for user in [1, 2] where pad(for: user) != nil {
            rumble[user] = (Clock.now(), [(large, small, durationMs)], -1)
        }
    }

    private func updateRumble() {
        let now = Clock.now()
        for (user, r) in rumble {
            let pad = pad(for: user)
            let elapsedMs = (now - r.start) * 1000
            var idx: Int?
            var t = 0.0
            for (i, step) in r.steps.enumerated() {
                if step.2 < 0 || elapsedMs < t + Double(step.2) { idx = i; break }
                t += Double(step.2)
            }
            if let idx {
                if idx != r.applied {
                    let (large, small, d) = r.steps[idx]
                    let remaining = d < 0 ? -1 : max(1, Int(t + Double(d) - elapsedMs))
                    pad?.haptics?.play(large: large, small: small, durationMs: remaining)
                    rumble[user] = (r.start, r.steps, idx)
                }
            } else {
                pad?.haptics?.stop()
                rumble[user] = nil
            }
        }
    }
}
