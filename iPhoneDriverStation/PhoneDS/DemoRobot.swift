// A pretend Robot Controller inside the app, for trying BioBuzz DS without a robot (App Review's
// testers don't have one). Swift version of Tests/fake_robot.py: it speaks Robocol over UDP on
// 127.0.0.1, so the app's real network code talks to it exactly like it talks to a Control Hub.
// Nothing leaves the iPhone.

import Darwin
import Foundation

final class DemoRobot: @unchecked Sendable {
    static let opModes: [(name: String, flavor: String, group: String)] = [
        ("Drive TeleOp", "TELEOP", "$$$$$$$"),   // "$$$$$$$" is the SDK's "no group"
        ("Field Centric", "TELEOP", "$$$$$$$"),
        ("Diagnostic", "TELEOP", "Test"),
        ("Auto Left", "AUTONOMOUS", "Auto"),
        ("Auto Right", "AUTONOMOUS", "Auto"),
    ]
    static let battery = "12.71"
    static let autoSteps = ["Drive forward 24 in", "Turn left 90°", "Score the sample", "Park"]

    /// The UDP port it listens on, at 127.0.0.1. The system picks a free one in start().
    private(set) var port: UInt16 = 0
    private var fd: Int32 = -1
    private var running = false
    private let finished = DispatchSemaphore(value: 0)

    // Robot state, only touched on the robot's own thread.
    private var peer: sockaddr_in?
    private var lastRx = 0.0
    private var active = Robocol.stopOpMode
    private var opModeRunning = false
    private var startedAt = 0.0
    private var pads: [UInt8: (state: GamepadState, time: Double)] = [:]
    private var lastTelemetry = 0.0
    private var lastB = false
    private var seen: [String] = []

    func start() throws {
        let s = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard s >= 0 else { throw POSIXError(.EBADF) }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let ok = withUnsafeMutablePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(s, $0, len) == 0 && getsockname(s, $0, &len) == 0 }
        }
        guard ok else {
            let e = errno
            Darwin.close(s)
            throw POSIXError(POSIXErrorCode(rawValue: e) ?? .EADDRINUSE)
        }
        port = UInt16(bigEndian: addr.sin_port)
        var tv = timeval(tv_sec: 0, tv_usec: 50_000)
        setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        fd = s
        running = true
        let t = Thread { [self] in
            loop()
            finished.signal()
        }
        t.name = "demo-robot"
        t.start()
    }

    func stop() {
        guard running else { return }
        running = false
        _ = finished.wait(timeout: .now() + 1)
        Darwin.close(fd)
        fd = -1
    }

    // MARK: robot thread

    private func loop() {
        let cap = 65536
        let buf = UnsafeMutableRawPointer.allocate(byteCount: cap, alignment: 8)
        defer { buf.deallocate() }
        while running {
            let now = Clock.now()
            if peer != nil && now - lastRx > DriverStationClient.connectionTimeout {
                // like the SDK: the Driver Station went quiet, so the OpMode stops
                peer = nil
                active = Robocol.stopOpMode
                opModeRunning = false
                pads = [:]
            }
            if peer != nil && active != Robocol.stopOpMode && now - lastTelemetry >= 0.25 {
                lastTelemetry = now
                sendTelemetry(now)
            }
            var from = sockaddr_in()
            var len = socklen_t(MemoryLayout<sockaddr_in>.size)
            let n = withUnsafeMutablePointer(to: &from) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { recvfrom(fd, buf, cap, 0, $0, &len) }
            }
            if n > 0 { handle(Data(bytes: buf, count: n), from: from) }
        }
    }

    private func handle(_ data: Data, from: sockaddr_in) {
        let now = Clock.now()
        let isNew = peer.map { $0.sin_port != from.sin_port || $0.sin_addr.s_addr != from.sin_addr.s_addr } ?? true
        peer = from
        lastRx = now
        if isNew {
            // like a real Robot Controller: an idle robot reports $Stop$Robot$ as initialized and running
            notify("CMD_NOTIFY_INIT_OP_MODE", active)
            notify("CMD_NOTIFY_RUN_OP_MODE", active)
        }
        do {
            switch Robocol.MsgType(rawValue: data[0]) {
            case .peerDiscovery:
                send(PeerDiscovery(peerType: .peer, seq: Robocol.nextSequenceNumber()).encode())
            case .heartbeat:
                var hb = try Heartbeat.decode(data)
                hb.robotState = 2   // RUNNING: the robot is up
                send(hb.encode())
            case .gamepad:
                let (user, state) = try GamepadState.decode(data)
                pads[user] = (state, now)
                if user == 1 {
                    if opModeRunning && state[.b] && !lastB { rumble() }
                    lastB = state[.b]
                }
            case .command:
                onCommand(try Command.decode(data))
            default:
                break
            }
        } catch {
            // a packet it can't read: a real robot ignores it too
        }
    }

    private func onCommand(_ cmd: Command) {
        guard !cmd.acknowledged else { return }   // the app acknowledging our notifications
        send(cmd.ack().encode())
        let key = "\(cmd.name)|\(cmd.timestamp)"
        guard !seen.contains(key) else { return }   // the app re-sends until acknowledged: act once
        seen.append(key)
        if seen.count > 64 { seen.removeFirst() }
        switch cmd.name {
        case "CMD_REQUEST_OP_MODE_LIST":
            let list = Self.opModes.map { ["name": $0.name, "flavor": $0.flavor, "group": $0.group] }
            notify("CMD_NOTIFY_OP_MODE_LIST", json(list))
        case "CMD_INIT_OP_MODE":
            active = cmd.extra
            opModeRunning = false
            notify("CMD_NOTIFY_INIT_OP_MODE", cmd.extra)
        case "CMD_RUN_OP_MODE":
            active = cmd.extra
            opModeRunning = true
            startedAt = Clock.now()
            notify("CMD_NOTIFY_RUN_OP_MODE", cmd.extra)
        default:
            break
        }
    }

    private func rumble() {
        let steps = [(255, 0, 250), (0, 0, 150), (0, 255, 250)].map { ["large": $0.0, "small": $0.1, "duration": $0.2] }
        notify("CMD_RUMBLE_EFFECT", json(["user": 1, "steps": steps] as [String: Any]))
    }

    private func sendTelemetry(_ now: Double) {
        let isAuto = Self.opModes.contains { $0.name == active && $0.flavor == "AUTONOMOUS" }
        let runtime = now - startedAt
        var lines = ["Demo robot: a pretend robot inside the app",
                     "Status: \(opModeRunning ? "Running" : "Initialized") \(active)"]
        if opModeRunning {
            lines.append(String(format: "Runtime: %.1f s", runtime))
            if isAuto {
                let step = Int(runtime / 5)
                lines.append(step < Self.autoSteps.count
                             ? "Step \(step + 1) of \(Self.autoSteps.count): \(Self.autoSteps[step])"
                             : "Done: parked")
            }
        }
        let live = pads.filter { now - $0.value.time < 0.5 }.mapValues(\.state)
        if opModeRunning && !isAuto, let g = live[1] {
            let drive = -num(g.leftStickY), turn = num(g.rightStickX)
            lines.append(String(format: "Drive motors: left %+.2f, right %+.2f",
                                num(Float(min(1, max(-1, drive + turn)))), num(Float(min(1, max(-1, drive - turn))))))
        }
        for user: UInt8 in [1, 2] {
            lines.append(live[user].map { describe(user, $0) }
                         ?? "gamepad\(user): hold START + \(user == 1 ? "A" : "B") on a controller")
        }
        if opModeRunning && !isAuto { lines.append("Press B on gamepad1 to test rumble") }

        // "\0" + a character per line: the keys the SDK gives telemetry lines, sorted by the app
        var strings = lines.enumerated().map { ("\u{0}" + String(Character(UnicodeScalar(UInt32(384 + $0.offset))!)), $0.element) }
        strings.append(("$Robot$Battery$Level$", Self.battery))
        let t = Telemetry(timestamp: Int64(Date().timeIntervalSince1970 * 1000), isSorted: true, robotState: 2,
                          tag: "", strings: strings, numbers: [])
        send(t.encode(seq: Robocol.nextSequenceNumber()))
    }

    private func describe(_ user: UInt8, _ g: GamepadState) -> String {
        let buttons: [(GamepadState.Button, String)] = [
            (.a, "a"), (.b, "b"), (.x, "x"), (.y, "y"), (.leftBumper, "left_bumper"), (.rightBumper, "right_bumper"),
            (.dpadUp, "dpad_up"), (.dpadDown, "dpad_down"), (.dpadLeft, "dpad_left"), (.dpadRight, "dpad_right"),
            (.start, "start"), (.back, "back"), (.guide, "guide"), (.touchpad, "touchpad"),
        ]
        let pressed = buttons.filter { g[$0.0] }.map(\.1)
        let s = String(format: "gamepad%d: left (%+.2f, %+.2f) right (%+.2f, %+.2f) LT %.2f RT %.2f", Int(user),
                       num(g.leftStickX), num(g.leftStickY), num(g.rightStickX), num(g.rightStickY),
                       num(g.leftTrigger), num(g.rightTrigger))
        return pressed.isEmpty ? s : s + " " + pressed.joined(separator: " ")
    }

    /// As a Double, with -0 shown as +0.00 like Java's telemetry would.
    private func num(_ f: Float) -> Double { f == 0 ? 0 : Double(f) }

    // MARK: sending

    private func notify(_ name: String, _ extra: String) {
        send(Command(name: name, extra: extra, timestamp: Clock.nanos(), seq: Robocol.nextSequenceNumber()).encode())
    }

    private func json(_ obj: Any) -> String {
        guard let d = try? JSONSerialization.data(withJSONObject: obj) else { return "" }
        return String(decoding: d, as: UTF8.self)
    }

    private func send(_ data: Data) {
        guard var to = peer, fd >= 0 else { return }
        _ = data.withUnsafeBytes { b in
            withUnsafePointer(to: &to) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    sendto(fd, b.baseAddress, b.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
    }
}
