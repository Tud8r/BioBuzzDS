// Command-line wrapper around PhoneDS/DriverStationClient.swift, driven by Tests/test_swift_client.py
// (which plays the robot, or starts PhoneDS/DemoRobot.swift with DEMO). One command per stdin line,
// one answer line per command.

import Foundation

var ds: DriverStationClient?
var demo: DemoRobot?

let lock = NSLock()
var rumbles = 0
var held: GamepadState?   // fed to the client at 120 Hz by a background thread (HOLD / RELEASE)
Thread {
    while true {
        lock.lock(); let s = held; lock.unlock()
        if let s { ds?.setGamepads(AssignedGamepad(state: s, gamepadId: 4, gamepadType: Robocol.typeXbox360, changedAtMs: 1), nil) }
        usleep(8_333)
    }
}.start()

func waitFor(_ timeout: Double, _ pred: () -> Bool) -> Bool {
    let end = Clock.now() + timeout
    while Clock.now() < end {
        if pred() { return true }
        usleep(10_000)
    }
    return false
}

func feed(_ s: GamepadState, _ seconds: Double) {
    let end = Clock.now() + seconds
    while Clock.now() < end {
        ds?.setGamepads(AssignedGamepad(state: s, gamepadId: 4, gamepadType: Robocol.typeXbox360, changedAtMs: 1), nil)
        usleep(8_333) // 120 Hz, like the display link
    }
}

while let line = readLine() {
    let p = line.split(separator: " ").map(String.init)
    var out = "OK"
    switch p.first ?? "" {
    case "ROBOTADDR":   // ROBOTADDR <this device's IP> -> robot address on that network, or "none"
        out = DriverStationClient.robotAddress(forLocalIP: p.count > 1 ? p[1] : "") ?? "none"
    case "DETECT":      // robot address from this Mac's own Wi-Fi, or "none"
        out = DriverStationClient.detectRobotAddress() ?? "none"
    case "OPEN":   // OPEN <robot port> <local port>
        ds = DriverStationClient(host: "127.0.0.1", port: UInt16(p[1])!, localPort: UInt16(p[2])!) { _ in }
        do { try ds!.start() } catch { out = "ERR \(error)" }
    case "DEMO":   // start the in-app demo robot and connect to it, like the app's demo mode
        do {
            let robot = DemoRobot()
            try robot.start()
            demo = robot
            ds = DriverStationClient(host: "127.0.0.1", port: robot.port, localPort: 0) { _ in }
            ds!.onRumble = { _ in lock.lock(); rumbles += 1; lock.unlock() }
            try ds!.start()
        } catch { out = "ERR \(error)" }
    case "HOLD":   // HOLD <left_stick_x> <left_stick_y> <right_stick_x> <a 0|1> <b 0|1>
        var s = GamepadState(leftStickX: Float(p[1])!, leftStickY: Float(p[2])!, rightStickX: Float(p[3])!)
        s[.a] = p[4] == "1"
        s[.b] = p[5] == "1"
        lock.lock(); held = s; lock.unlock()
    case "RELEASE":
        lock.lock(); held = nil; lock.unlock()
    case "WAIT":   // WAIT <condition> [arg]
        let arg = p.count > 2 ? p[2...].joined(separator: " ") : ""
        let ok = waitFor(3) {
            let st = ds!.snapshot()
            switch p[1] {
            case "connected": return st.connected
            case "opmodes": return st.opModes.count == Int(arg)
            case "active": return st.activeOpMode == arg
            case "running": return st.opModeRunning
            case "anotherDS": return st.anotherDSConnected
            case "telemetry": return st.telemetryLines.joined(separator: "|") == arg
            case "line": return st.telemetryLines.contains(arg)
            case "battery": return st.battery == arg
            case "rumble": lock.lock(); defer { lock.unlock() }; return rumbles >= Int(arg)!
            default: return false
            }
        }
        out = ok ? "OK" : "TIMEOUT"
    case "STATUS":
        let st = ds!.snapshot()
        out = "connected=\(st.connected) ping=\(st.pingMs != nil) state=\(st.robotState) running=\(st.opModeRunning) "
            + "active=\(st.activeOpMode.replacingOccurrences(of: " ", with: "_")) "
            + "anotherDS=\(st.anotherDSConnected) battery=\(st.battery.replacingOccurrences(of: " ", with: "_")) "
            + "volts=\(st.batteryVolts.map { String(format: "%.2f", $0) } ?? "none") "
            + "opmodes=" + st.opModes.map { "\($0.name.replacingOccurrences(of: " ", with: "_"))/\($0.group)/\($0.flavor)" }
                .joined(separator: ",")
    case "FEED":   // FEED <left_stick_x> <left_stick_y> <a 0|1> <seconds>
        var s = GamepadState(leftStickX: Float(p[1])!, leftStickY: Float(p[2])!)
        s[.a] = p[3] == "1"
        feed(s, Double(p[4])!)
    case "SLEEP":
        usleep(useconds_t(Double(p[1])! * 1e6))
    case "INIT": ds!.initOpMode(p[1...].joined(separator: " "))
    case "RUN": ds!.startOpMode(p[1...].joined(separator: " "))
    case "STOP": ds!.stopOpMode()
    case "CLOSE":
        lock.lock(); held = nil; lock.unlock()
        ds!.close(stopOpMode: p[1] == "1")
        demo?.stop()
    default: out = "ERR unknown"
    }
    print(out)
    fflush(stdout)
}
