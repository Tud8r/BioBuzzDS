// Glue between the network client, the controllers, the practice timer and the SwiftUI screens.
// A display link runs tick() every frame (60-120 Hz), like the Mac app's main loop.

import Observation
import QuartzCore
import SwiftUI
import UIKit

struct PadInfo: Equatable, Identifiable {
    var id: Int32
    var name: String
    var typeName: String
    var isPlayStation: Bool
    var user: Int?
    var state: GamepadState
}

struct PrimaryAction {
    enum Kind { case initOpMode(String), start(String), stop, none }
    var label: String
    var color: Color
    var kind: Kind
    var enabled: Bool { if case .none = kind { return false } else { return true } }
}

@Observable @MainActor
final class AppModel {
    static let defaultAddress = "192.168.43.1"

    // Settings (saved). "-robotAddress 127.0.0.1:20990" on the command line sets a manual address for that run.
    /// Find the robot from the Wi-Fi network this iPhone is on (Control Hub or phone Robot Controller).
    var autoAddress: Bool { didSet { save("autoRobotAddress", autoAddress); updateAddress() } }
    /// Used when autoAddress is off, e.g. "127.0.0.1:20990" for the fake robot.
    private(set) var manualAddress: String
    /// The address the app talks to right now.
    private(set) var robotAddress: String
    /// False while automatic and the iPhone isn't on a robot's Wi-Fi.
    private(set) var onRobotNetwork = true
    /// Talk to the pretend robot inside the app (DemoRobot.swift) instead of a real one. Not saved;
    /// "-demoRobot" on the command line turns it on for that run.
    var demoMode: Bool { didSet { if demoMode != oldValue { demoModeChanged() } } }
    var deadzone: Double { didSet { controllers.stickDeadzone = Float(deadzone); save("deadzone", deadzone) } }
    var timerSeconds: Int { didSet { timer.duration = Double(timerSeconds); save("timerSeconds", timerSeconds) } }
    var autoAssign: Bool { didSet { controllers.autoAssign = autoAssign; save("autoAssign", autoAssign) } }

    var status = RobotStatus()
    var pads: [PadInfo] = []
    var selected: String?
    var tab = "TELEOP"
    var log: [String] = []
    var timer = Countdown()
    var waitingTooLong = false
    var showToast = false

    @ObservationIgnored let controllers = ControllerManager()
    @ObservationIgnored private var client: DriverStationClient?
    @ObservationIgnored private var demoRobot: DemoRobot?
    @ObservationIgnored private var clientStartedAt = 0.0
    @ObservationIgnored private let beeper = Beeper()
    @ObservationIgnored private var ticker: Ticker?
    @ObservationIgnored private var lastUIRefresh = 0.0
    @ObservationIgnored private var lastAddressCheck = 0.0

    init() {
        let d = UserDefaults.standard
        let saved = d.string(forKey: "robotAddress")
        let manual = saved ?? AppModel.defaultAddress
        let auto: Bool
        if ProcessInfo.processInfo.arguments.contains("-robotAddress") {
            auto = false
        } else if let a = d.object(forKey: "autoRobotAddress") as? Bool {
            auto = a
        } else {
            // Older versions saved one of the two standard addresses: automatic picks the same one on that network.
            auto = saved.map { DriverStationClient.standardRobotAddresses.contains($0) } ?? true
        }
        let found = DriverStationClient.detectRobotAddress()
        manualAddress = manual
        autoAddress = auto
        robotAddress = auto ? (found ?? AppModel.defaultAddress) : manual
        onRobotNetwork = !auto || found != nil
        demoMode = ProcessInfo.processInfo.arguments.contains("-demoRobot")
        deadzone = d.object(forKey: "deadzone") as? Double ?? 0.08
        timerSeconds = d.object(forKey: "timerSeconds") as? Int ?? 120
        autoAssign = d.object(forKey: "autoAssign") as? Bool ?? false
        controllers.stickDeadzone = Float(deadzone)
        controllers.autoAssign = autoAssign
        timer.duration = Double(timerSeconds)
        controllers.log = { [weak self] in self?.addLog($0) }
        controllers.onInput = { [weak self] in self?.pushInput() }
    }

    private func save(_ key: String, _ value: Any) { UserDefaults.standard.set(value, forKey: key) }

    func addLog(_ s: String) {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        let line = "\(f.string(from: Date()))  \(s)"
        print(line) // shows up with `xcrun devicectl device process launch --console`
        log.append(line)
        if log.count > 200 { log.removeFirst(log.count - 200) }
    }

    // MARK: lifecycle

    func scenePhaseChanged(_ phase: ScenePhase) {
        switch phase {
        case .active:
            UIApplication.shared.isIdleTimerDisabled = true   // keep the screen on while driving
            updateAddress()
            startClient()
            if ticker == nil { ticker = Ticker { [weak self] in self?.tick() } }
        case .background:
            // iOS suspends apps in the background, so stop cleanly instead of letting the robot time out.
            if status.connected && status.opModeActive { addLog("App went to the background: stopping the OpMode") }
            stopClient()
            ticker?.stop()
            ticker = nil
            UIApplication.shared.isIdleTimerDisabled = false
        default:
            break
        }
    }

    func setManualAddress(_ address: String) {
        let a = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard a != manualAddress else { return }
        manualAddress = a
        save("robotAddress", a)
        updateAddress()
    }

    /// Picks the address to talk to and reconnects if it changed. When automatic, it's the robot on the
    /// Wi-Fi network this iPhone is on; off a robot's network it keeps the last one, so a Wi-Fi blip
    /// doesn't reconnect.
    private func updateAddress() {
        let a: String
        if autoAddress {
            let found = DriverStationClient.detectRobotAddress()
            if (found != nil) != onRobotNetwork { onRobotNetwork = found != nil }
            a = found ?? robotAddress
            if let f = found, f != robotAddress {
                addLog("Found a \(f == "192.168.49.1" ? "phone Robot Controller" : "Control Hub") network: using \(f)")
            }
        } else {
            if !onRobotNetwork { onRobotNetwork = true }
            a = manualAddress
        }
        guard a != robotAddress else { return }
        robotAddress = a
        if client != nil && !demoMode {
            stopClient()
            startClient()
        }
    }

    private func demoModeChanged() {
        addLog(demoMode ? "Demo robot on: a pretend robot inside the app" : "Demo robot off")
        if client != nil {
            stopClient()
            startClient()
        }
    }

    private func startClient() {
        guard client == nil else { return }
        status = RobotStatus()
        let host: String, port: UInt16, localPort: UInt16
        if demoMode {
            let robot = DemoRobot()
            do {
                try robot.start()
            } catch {
                status.error = "Couldn't start the demo robot: \(error.localizedDescription)"
                return
            }
            demoRobot = robot
            (host, port, localPort) = ("127.0.0.1", robot.port, 0)   // 0: any free port
        } else {
            guard let (h, p) = DriverStationClient.parseAddress(robotAddress) else {
                status.error = "\"\(robotAddress)\" isn't a valid robot address"
                return
            }
            (host, port) = (h, p)
            // Hidden test setting: lets the app run in the Simulator while the Mac app holds port 20884.
            let lp = UserDefaults.standard.integer(forKey: "localPort")
            localPort = (1...65535).contains(lp) ? UInt16(lp) : Robocol.port
        }
        let c = DriverStationClient(host: host, port: port, localPort: localPort) { [weak self] msg in
            Task { @MainActor in self?.addLog(msg) }
        }
        c.onRumble = { [weak self] json in
            Task { @MainActor in self?.controllers.queueRumble(json) }
        }
        do {
            try c.start()
            client = c
            clientStartedAt = Clock.now()
            addLog(demoMode ? "Talking to the demo robot" : "Talking to \(host):\(port), waiting for the robot")
        } catch {
            demoRobot?.stop()
            demoRobot = nil
            status = c.snapshot()
            addLog(status.error)
        }
    }

    private func stopClient() {
        client?.close(stopOpMode: true)
        client = nil
        demoRobot?.stop()
        demoRobot = nil
        status = RobotStatus()
    }

    // MARK: every frame

    private func pushInput() {
        controllers.update()
        client?.setGamepads(controllers.assigned(1), controllers.assigned(2))
    }

    private func tick() {
        pushInput()

        var t = timer                       // copy, so an unchanged timer doesn't redraw the UI
        for ev in t.update(Clock.continuous()) { timerCue(ev) }
        if t != timer { timer = t }

        let now = Clock.now()
        guard now - lastUIRefresh >= 1.0 / 30 else { return }
        lastUIRefresh = now
        if autoAddress && now - lastAddressCheck >= 1 {   // the iPhone may have joined another Wi-Fi
            lastAddressCheck = now
            updateAddress()
        }
        if let c = client {
            let s = c.snapshot()
            if s != status {
                if s.toastTime != status.toastTime && !s.toast.isEmpty { addLog("Robot: \(s.toast)") }
                status = s
            }
        }
        let toast = !status.toast.isEmpty && now - status.toastTime < 4
        if toast != showToast { showToast = toast }
        let waiting = client != nil && !status.connected && now - clientStartedAt > 5
        if waiting != waitingTooLong { waitingTooLong = waiting }
        let infos = controllers.pads.map {
            PadInfo(id: $0.id, name: $0.name, typeName: $0.typeName,
                    isPlayStation: $0.gamepadType == Robocol.typeSonyPS4SupportedByKernel,
                    user: controllers.user(of: $0), state: $0.state)
        }
        if infos != pads { pads = infos }
        if !status.opModes.isEmpty && !tabs.contains(where: { $0.flavor == tab }) { tab = "TELEOP" }
    }

    // MARK: OpModes

    var tabs: [(flavor: String, label: String)] {
        var t = [("TELEOP", "TeleOp"), ("AUTONOMOUS", "Autonomous")]
        if status.opModes.contains(where: { $0.flavor == "UTILITY" }) { t.append(("UTILITY", "Utility")) }
        return t
    }

    var visibleOpModes: [OpModeInfo] { status.opModes.filter { $0.flavor == tab } }

    /// The big DS button: INIT, then START, then STOP. Same rules as the Mac app.
    var primaryAction: PrimaryAction {
        let st = status
        if !st.connected { return PrimaryAction(label: "INIT", color: .blue, kind: .none) }
        if st.opModeActive && st.opModeRunning { return PrimaryAction(label: "STOP", color: .red, kind: .stop) }
        if st.opModeActive && (selected == nil || selected == st.activeOpMode) {
            return PrimaryAction(label: "START", color: .green, kind: .start(st.activeOpMode))
        }
        if let s = selected { return PrimaryAction(label: "INIT", color: .blue, kind: .initOpMode(s)) }
        return PrimaryAction(label: "INIT", color: .blue, kind: .none)
    }

    func perform(_ a: PrimaryAction) {
        switch a.kind {
        case .initOpMode(let name): client?.initOpMode(name)
        case .start(let name): client?.startOpMode(name)
        case .stop: client?.stopOpMode()
        case .none: break
        }
    }

    func stopOpMode() { client?.stopOpMode() }
    func refreshOpModes() { client?.requestOpModeList() }

    // MARK: practice timer (never touches the robot)

    func toggleTimer() {
        let now = Clock.continuous()
        switch timer.toggle(now) {
        case "start":
            beeper.play("start")
            addLog("Timer started: \(formatTime(timer.duration))")
        case "resume":
            addLog("Timer resumed")
        case "pause":
            addLog("Timer paused at \(formatTime(timer.remaining(now)))")
        default:
            break
        }
    }

    func resetTimer() {
        guard !timer.idle else { return }
        timer.reset()
        addLog("Timer reset to \(formatTime(timer.duration))")
    }

    private func timerCue(_ ev: String) {
        beeper.play(ev)
        if ev == "warn" {
            controllers.rumbleLocal(large: 200, small: 200, durationMs: 300)
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            addLog("Timer: \(Int(timer.warnAt)) seconds left")
        } else if ev == "expire" {
            controllers.rumbleLocal(large: 255, small: 255, durationMs: 700)
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            addLog("Timer: time's up")
        }
    }

    // MARK: controllers

    func assign(_ user: Int, _ padId: Int32) { controllers.assign(user, padId) }
    func unassign(_ user: Int) { controllers.unassign(user) }
}

/// Calls a closure on every screen refresh.
private final class Ticker: NSObject {
    private var link: CADisplayLink?
    private let fn: @MainActor () -> Void

    init(_ fn: @escaping @MainActor () -> Void) {
        self.fn = fn
        super.init()
        let l = CADisplayLink(target: self, selector: #selector(step))
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        l.add(to: .main, forMode: .common)
        link = l
    }

    @objc private func step() { MainActor.assumeIsolated { fn() } }

    func stop() {
        link?.invalidate()
        link = nil
    }
}
