// Driver Station network client: acts like the FTC Driver Station app toward the Robot Controller.
// Port of MacDriverStation/macds/client.py, same timing as the real DS (SDK 12.0):
//   * PeerDiscovery once per second
//   * Heartbeat every 100 ms (the RC echoes it back -> ping + robot state)
//   * Gamepads every 40 ms, and immediately when they change
//   * Commands re-sent every 200 ms until acknowledged (max 10 attempts)
// The RC drops the DS (and stops the running OpMode) after 2 s without packets.

import Foundation
import Darwin

enum Clock {
    /// Monotonic seconds, stops while the phone sleeps (network timing).
    static func now() -> Double { Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1e9 }
    static func nanos() -> Int64 { Int64(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) }
    static func uptimeMs() -> Int64 { nanos() / 1_000_000 }
    /// Monotonic seconds that keep counting while the phone sleeps (practice timer).
    static func continuous() -> Double { Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9 }
}

struct OpModeInfo: Equatable, Hashable, Identifiable {
    var name: String
    var flavor: String   // TELEOP / AUTONOMOUS / UTILITY
    var group: String
    var id: String { name }
}

/// One controller bound to user 1 or 2, as produced by the UI side.
struct AssignedGamepad {
    var state: GamepadState
    var gamepadId: Int32
    var gamepadType: UInt8
    var changedAtMs: Int64
}

struct RobotStatus: Equatable {
    var connected = false
    var anotherDSConnected = false
    var protocolMismatch = ""
    var pingMs: Double?
    var robotState: Int8 = -1
    var activeOpMode = Robocol.stopOpMode
    var opModeRunning = false
    var opModes: [OpModeInfo] = []
    var telemetryLines: [String] = []
    var systemError = ""
    var systemWarning = ""
    var battery = ""
    var toast = ""
    var toastTime: Double = 0
    var rcSDK = ""
    var error = ""
    var sendError = ""            // last sendto() failure, e.g. "No route to host"
    var everConnected = false

    var opModeActive: Bool { activeOpMode != Robocol.stopOpMode }

    /// The robot's battery in volts: "12.71", "12.8 V" or "12,71" -> 12.71. nil before the first reading
    /// and when the robot has no voltage sensor (it then sends text such as "No voltage sensor").
    var batteryVolts: Double? {
        let first = battery.replacingOccurrences(of: ",", with: ".").split(separator: " ").first ?? ""
        return Double(first.trimmingCharacters(in: CharacterSet(charactersIn: "Vv")))
    }
}

final class DriverStationClient: @unchecked Sendable {
    static let gamepadStaleAfter = 0.25   // s without a fresh controller snapshot -> send neutral
    static let gamepadPeriod = 0.040
    static let gamepadMinGap = 0.008
    static let heartbeatPeriod = 0.100
    static let discoveryPeriod = 1.0
    static let commandRetry = 0.200
    static let commandMaxAttempts = 10
    static let connectionTimeout = 2.0

    let host: String
    let port: UInt16
    let localPort: UInt16
    private let log: (String) -> Void
    /// Called on the receive thread with the SDK's RumbleEffect JSON.
    var onRumble: ((String) -> Void)?

    private let lock = NSRecursiveLock()
    private var status = RobotStatus()
    private var fd: Int32 = -1
    private var robotAddr: sockaddr_in?
    private var running = false
    private let threads = DispatchGroup()
    private let wake = DispatchSemaphore(value: 0)
    private let timezone = TimeZone.current.identifier

    private var peer = PeerDiscovery()
    private var gotPeerReply = false
    private var lastRx = 0.0
    private final class Pending { var cmd: Command; var attempts = 0; var lastSent = 0.0; init(_ c: Command) { cmd = c } }
    private var pending: [Pending] = []
    private var seenCommands: [String] = []

    private var gpSnapshot: [Int: AssignedGamepad] = [:]
    private var gpSnapshotTime = 0.0
    private var gpLastSent: [Int: (Double, GamepadState?)] = [1: (0, nil), 2: (0, nil)]
    private var gpNeutralUntil: [Int: Double] = [1: 0, 2: 0]
    private var gpLastMeta: [Int: (Int32, UInt8)] = [1: (0, Robocol.typeUnknown), 2: (0, Robocol.typeUnknown)]

    init(host: String, port: UInt16 = Robocol.port, localPort: UInt16 = Robocol.port, log: @escaping (String) -> Void) {
        self.host = host
        self.port = port
        self.localPort = localPort
        self.log = log
    }

    /// "192.168.43.1" or "192.168.43.1:20884" -> (host, port)
    static func parseAddress(_ s: String) -> (host: String, port: UInt16)? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        if let i = t.lastIndex(of: ":"), !t.contains("::") {
            guard let p = UInt16(t[t.index(after: i)...]), p > 0, i > t.startIndex else { return nil }
            return (String(t[..<i]), p)
        }
        return (t, Robocol.port)
    }

    /// Where the Robot Controller always is: a Control Hub's own Wi-Fi network, and a phone Robot
    /// Controller's Wi-Fi Direct network.
    static let standardRobotAddresses = ["192.168.43.1", "192.168.49.1"]

    /// The robot's address on the network that `localIP` (this device's address) is on, or nil when
    /// that isn't a robot's network. "192.168.43.23" -> "192.168.43.1".
    static func robotAddress(forLocalIP localIP: String) -> String? {
        let parts = localIP.split(separator: ".")
        guard parts.count == 4, parts.allSatisfy({ UInt8($0) != nil }) else { return nil }
        let prefix = parts[0..<3].joined(separator: ".") + "."
        return standardRobotAddresses.first { $0.hasPrefix(prefix) }
    }

    /// The robot's address, found from this device's Wi-Fi (en0) address. nil when not on a robot's network.
    static func detectRobotAddress(interface: String = "en0") -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return nil }
        defer { freeifaddrs(list) }
        var p = list
        while let ifa = p?.pointee {
            p = ifa.ifa_next
            guard let sa = ifa.ifa_addr, sa.pointee.sa_family == sa_family_t(AF_INET),
                  String(cString: ifa.ifa_name) == interface else { continue }
            var sin = sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee }
            var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            guard inet_ntop(AF_INET, &sin.sin_addr, &buf, socklen_t(INET_ADDRSTRLEN)) != nil else { continue }
            if let a = robotAddress(forLocalIP: String(cString: buf)) { return a }
        }
        return nil
    }

    // MARK: lifecycle

    func start() throws {
        guard let addr = Self.resolve(host, port) else {
            setError("Can't find robot address \"\(host)\"")
            throw POSIXError(.EADDRNOTAVAIL)
        }
        robotAddr = addr
        let s = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard s >= 0 else { throw POSIXError(.EBADF) }
        var one: Int32 = 1
        setsockopt(s, SOL_SOCKET, SO_REUSEADDR, &one, socklen_t(MemoryLayout<Int32>.size))
        var local = sockaddr_in()
        local.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        local.sin_family = sa_family_t(AF_INET)
        local.sin_port = localPort.bigEndian
        local.sin_addr.s_addr = INADDR_ANY
        let bound = withUnsafePointer(to: &local) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(s, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        if bound != 0 {
            let msg = String(cString: strerror(errno))
            Darwin.close(s)
            setError("Can't open UDP port \(localPort): \(msg)")
            throw POSIXError(.EADDRINUSE)
        }
        var tv = timeval(tv_sec: 0, tv_usec: 100_000)
        setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        fd = s
        running = true
        for (body, name) in [(sendLoop, "ds-send"), (recvLoop, "ds-recv")] as [(() -> Void, String)] {
            threads.enter()
            let t = Thread { [threads] in body(); threads.leave() }
            t.name = name
            t.qualityOfService = .userInteractive
            t.start()
        }
    }

    /// Stops the running OpMode (if any), sends neutral gamepads and closes the socket.
    func close(stopOpMode: Bool = true) {
        guard running else { return }
        let st = snapshot()
        if stopOpMode && st.connected && st.opModeActive {
            var cmd = Command(name: "CMD_INIT_OP_MODE", extra: Robocol.stopOpMode, timestamp: Clock.nanos())
            for _ in 0..<3 {
                cmd.seq = Robocol.nextSequenceNumber()
                send(cmd.encode())
                usleep(20_000)
            }
        }
        for user in [1, 2] {
            lock.lock(); let (gid, gtype) = gpLastMeta[user]!; lock.unlock()
            send(GamepadState().encode(user: UInt8(user), gamepadId: gid, timestampMs: Clock.uptimeMs(),
                                       type: gtype, seq: Robocol.nextSequenceNumber()))
        }
        running = false
        wake.signal()
        _ = threads.wait(timeout: .now() + 1)
        Darwin.close(fd)
        fd = -1
    }

    // MARK: public API (main thread)

    func setGamepads(_ gp1: AssignedGamepad?, _ gp2: AssignedGamepad?) {
        var changed = false
        lock.lock()
        for (user, gp) in [(1, gp1), (2, gp2)] {
            let prev = gpSnapshot[user]
            if prev != nil && gp == nil {
                gpNeutralUntil[user] = Clock.now() + 1.0   // controller went away: neutral for a second
            }
            if let gp { gpLastMeta[user] = (gp.gamepadId, gp.gamepadType) }
            if (prev == nil) != (gp == nil) || (gp != nil && gp!.state != prev!.state) { changed = true }
            gpSnapshot[user] = gp
        }
        gpSnapshotTime = Clock.now()
        lock.unlock()
        if changed { wake.signal() }
    }

    func initOpMode(_ name: String) { sendCommand("CMD_INIT_OP_MODE", name) }
    func startOpMode(_ name: String) { sendCommand("CMD_RUN_OP_MODE", name) }
    func stopOpMode() { sendCommand("CMD_INIT_OP_MODE", Robocol.stopOpMode) }
    func requestOpModeList() { sendCommand("CMD_REQUEST_OP_MODE_LIST", "") }

    func sendCommand(_ name: String, _ extra: String = "") {
        let cmd = Command(name: name, extra: extra, timestamp: Clock.nanos(), seq: Robocol.nextSequenceNumber())
        lock.lock(); pending.append(Pending(cmd)); lock.unlock()
        wake.signal()
    }

    func snapshot() -> RobotStatus {
        lock.lock(); defer { lock.unlock() }
        return status
    }

    // MARK: sending

    private func setError(_ e: String) {
        lock.lock(); status.error = e; lock.unlock()
    }

    private func send(_ data: Data) {
        guard fd >= 0, var addr = robotAddr else { return }
        let r = data.withUnsafeBytes { buf in
            withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    sendto(fd, buf.baseAddress, buf.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
        // "No route to host" etc. while not on the robot's Wi-Fi (or Local Network not allowed); keep trying
        let err = r < 0 ? String(cString: strerror(errno)) : ""
        lock.lock()
        if status.sendError != err { status.sendError = err }
        lock.unlock()
    }

    private func sendLoop() {
        var lastDiscovery = 0.0, lastHeartbeat = 0.0
        while running {
            let now = Clock.now()
            if now - lastDiscovery >= Self.discoveryPeriod {
                lastDiscovery = now
                lock.lock(); peer.seq = Robocol.nextSequenceNumber(); let p = peer; lock.unlock()
                send(p.encode())
            }
            if now - lastHeartbeat >= Self.heartbeatPeriod {
                lastHeartbeat = now
                send(Heartbeat(timestamp: Clock.nanos(), robotState: 0, t0: Int64(Date().timeIntervalSince1970 * 1000),
                               timezone: timezone, seq: Robocol.nextSequenceNumber()).encode())
            }
            sendGamepads(now)
            sendCommands(now)

            lock.lock()
            let connected = gotPeerReply && (now - lastRx) < Self.connectionTimeout
            if connected != status.connected {
                status.connected = connected
                if connected {
                    status.everConnected = true
                    status.anotherDSConnected = false
                    log("Connected to robot (SDK \(status.rcSDK))")
                } else {
                    log("Lost connection to robot")
                    status.pingMs = nil
                    status.opModeRunning = false
                    gotPeerReply = false
                }
            }
            lock.unlock()
            _ = wake.wait(timeout: .now() + .milliseconds(10))
        }
    }

    private func sendGamepads(_ now: Double) {
        lock.lock()
        let snap = gpSnapshot
        let stale = now - gpSnapshotTime > Self.gamepadStaleAfter
        let neutralUntil = gpNeutralUntil
        let meta = gpLastMeta
        lock.unlock()
        for user in [1, 2] {
            let state: GamepadState, gid: Int32, gtype: UInt8, ts: Int64
            if let gp = snap[user] {
                state = stale ? GamepadState() : gp.state
                (gid, gtype, ts) = (gp.gamepadId, gp.gamepadType, gp.changedAtMs)
            } else if now < neutralUntil[user]! {
                (gid, gtype) = meta[user]!
                state = GamepadState()
                ts = Clock.uptimeMs()
            } else {
                continue
            }
            let (lastTime, lastState) = gpLastSent[user]!
            let changed = state != lastState
            if (changed && now - lastTime >= Self.gamepadMinGap) || now - lastTime >= Self.gamepadPeriod {
                send(state.encode(user: UInt8(user), gamepadId: gid, timestampMs: ts, type: gtype,
                                  seq: Robocol.nextSequenceNumber()))
                gpLastSent[user] = (now, state)
            }
        }
    }

    private func sendCommands(_ now: Double) {
        lock.lock(); let list = pending; lock.unlock()
        var done: [Pending] = []
        for p in list {
            if p.attempts >= Self.commandMaxAttempts {
                log("Robot never acknowledged \(p.cmd.name)")
                done.append(p)
            } else if p.cmd.acknowledged {
                send(p.cmd.encode())
                done.append(p)
            } else if now - p.lastSent >= Self.commandRetry {
                p.attempts += 1
                p.lastSent = now
                send(p.cmd.encode())
            }
        }
        if !done.isEmpty {
            lock.lock(); pending.removeAll { p in done.contains { $0 === p } }; lock.unlock()
        }
    }

    // MARK: receiving

    private func recvLoop() {
        let cap = 65536
        let buf = UnsafeMutableRawPointer.allocate(byteCount: cap, alignment: 8)
        defer { buf.deallocate() }
        while running {
            var from = sockaddr_in()
            var len = socklen_t(MemoryLayout<sockaddr_in>.size)
            let n = withUnsafeMutablePointer(to: &from) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { recvfrom(fd, buf, cap, 0, $0, &len) }
            }
            if n < 0 {
                if errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR { continue }
                if !running { break }
                usleep(50_000)
                continue
            }
            guard n > 0, from.sin_addr.s_addr == robotAddr?.sin_addr.s_addr else { continue }
            let data = Data(bytes: buf, count: n)
            do { try handlePacket(data) } catch { log("Bad packet (type \(data[0])): \(error)") }
        }
    }

    private func handlePacket(_ data: Data) throws {
        let type = Robocol.MsgType(rawValue: data[0])
        if type == .peerDiscovery {
            onPeerDiscovery(try PeerDiscovery.decode(data))
            return
        }
        lock.lock(); lastRx = Clock.now(); lock.unlock()
        switch type {
        case .heartbeat:
            let hb = try Heartbeat.decode(data)
            lock.lock()
            status.pingMs = Double(Clock.nanos() - hb.timestamp) / 1e6
            if status.robotState != hb.robotState { log("Robot state \(hb.robotState)") }
            status.robotState = hb.robotState
            lock.unlock()
        case .command:
            onCommand(try Command.decode(data))
        case .telemetry:
            onTelemetry(try Telemetry.decode(data))
        default:
            break // KEEPALIVE / EMPTY / GAMEPAD: nothing to do
        }
    }

    private func onPeerDiscovery(_ pd: PeerDiscovery) {
        lock.lock()
        if pd.robocolVersion != Robocol.version {
            if status.protocolMismatch.isEmpty { log("Robot speaks Robocol v\(pd.robocolVersion), not v\(Robocol.version)") }
            status.protocolMismatch = "Robot uses Robocol v\(pd.robocolVersion), this app speaks v\(Robocol.version) " +
                "(SDK 12.0). Update Robocol.swift for the robot's SDK."
            lock.unlock()
            return
        }
        if pd.peerType == .notConnectedDueToPreexistingConnection {
            if !status.anotherDSConnected { log("Robot says another Driver Station is connected") }
            status.anotherDSConnected = true
            lock.unlock()
            return
        }
        status.anotherDSConnected = false
        status.protocolMismatch = ""
        // Report the same SDK version/build as the robot so it shows no "apps mismatched" warning.
        peer.sdkMajor = pd.sdkMajor
        peer.sdkMinor = pd.sdkMinor
        if (1...12).contains(pd.buildMonth) {
            peer.buildMonth = pd.buildMonth
            peer.buildYear = pd.buildYear
        }
        status.rcSDK = "\(pd.sdkMajor).\(pd.sdkMinor)"
        let first = !gotPeerReply
        gotPeerReply = true
        lastRx = Clock.now()
        lock.unlock()
        if first { requestOpModeList() }
    }

    private func onCommand(_ cmd: Command) {
        if cmd.acknowledged {
            lock.lock()
            pending.removeAll { $0.cmd.name == cmd.name && $0.cmd.timestamp == cmd.timestamp }
            lock.unlock()
            return
        }
        // acknowledge every command, but act on each one only once (the RC re-sends until acked)
        send(cmd.ack().encode())
        let key = "\(cmd.name)|\(cmd.timestamp)"
        lock.lock()
        if seenCommands.contains(key) { lock.unlock(); return }
        seenCommands.append(key)
        if seenCommands.count > 64 { seenCommands.removeFirst(seenCommands.count - 64) }

        let extra = cmd.extra
        switch cmd.name {
        case "CMD_NOTIFY_OP_MODE_LIST":
            status.opModes = parseOpModeList(extra)
            log(status.opModes.isEmpty ? "Robot sent no OpModes: \(extra.prefix(300))"
                                       : "Robot sent \(status.opModes.count) OpModes")
        case "CMD_NOTIFY_INIT_OP_MODE":
            status.activeOpMode = extra
            status.opModeRunning = false
            if extra == Robocol.stopOpMode { status.telemetryLines = [] }
        case "CMD_NOTIFY_RUN_OP_MODE":
            status.activeOpMode = extra
            // An idle robot reports $Stop$Robot$ as running when a DS connects; that isn't an OpMode running.
            status.opModeRunning = extra != Robocol.stopOpMode
        case "CMD_NOTIFY_ROBOT_STATE":
            if let s = Int8(extra) { status.robotState = s }
        case "CMD_SHOW_TOAST", "CMD_SHOW_DIALOG":
            status.toast = messageFrom(extra)
            log("Robot: \(status.toast)")
            status.toastTime = Clock.now()
        default:
            if cmd.name != "CMD_RUMBLE_EFFECT" { log("Robot sent \(cmd.name) \(extra.prefix(100))") }
        }
        lock.unlock()
        if cmd.name == "CMD_RUMBLE_EFFECT" { onRumble?(extra) }
    }

    private func onTelemetry(_ t: Telemetry) {
        lock.lock(); defer { lock.unlock() }
        var lines = t.strings.filter { $0.0.hasPrefix("\0") }
        for (k, v) in t.strings {
            switch k {
            case "$System$Error$":
                if status.systemError != v { log("Robot error: \(v)") }
                status.systemError = v
            case "$System$Warning$":
                if status.systemWarning != v { log("Robot warning: \(v)") }
                status.systemWarning = v
            case "$System$None$": status.systemError = ""; status.systemWarning = ""
            case "$Robot$Battery$Level$": status.battery = v
            default:
                if !k.hasPrefix("\0") && !k.hasPrefix("$") { lines.append((k, v)) } // old-style key/value
            }
        }
        if !lines.isEmpty {
            if lines.count == 1 && lines[0].0 == "\0" && lines[0].1.isEmpty {
                status.telemetryLines = []
            } else {
                if t.isSorted || lines.allSatisfy({ $0.0.hasPrefix("\0") }) {
                    lines.sort { Array($0.0.unicodeScalars.map(\.value)).lexicographicallyPrecedes($1.0.unicodeScalars.map(\.value)) }
                }
                status.telemetryLines = lines.map { $0.0.hasPrefix("\0") ? $0.1 : "\($0.0): \($0.1)" }
            }
        }
        if t.robotState >= 0 { status.robotState = t.robotState }
    }

    private func parseOpModeList(_ extra: String) -> [OpModeInfo] {
        guard let raw = try? JSONSerialization.jsonObject(with: Data(extra.utf8)) as? [[String: Any]] else { return [] }
        var out: [OpModeInfo] = []
        for m in raw {
            let name = m["name"] as? String ?? ""
            let flavor = m["flavor"] as? String ?? "TELEOP"
            if name.isEmpty || flavor == "SYSTEM" || name == Robocol.stopOpMode { continue }
            var group = m["group"] as? String ?? ""
            if group == "$$$$$$$" { group = "" } // OpModeMeta.DefaultGroup = "no group"
            out.append(OpModeInfo(name: name, flavor: flavor, group: group))
        }
        return out.sorted { ($0.group.lowercased(), $0.name.lowercased()) < ($1.group.lowercased(), $1.name.lowercased()) }
    }

    private func messageFrom(_ extra: String) -> String {
        if let obj = try? JSONSerialization.jsonObject(with: Data(extra.utf8)) as? [String: Any] {
            for k in ["message", "text", "title"] { if let s = obj[k] as? String, !s.isEmpty { return s } }
        }
        return extra
    }

    private static func resolve(_ host: String, _ port: UInt16) -> sockaddr_in? {
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        if inet_pton(AF_INET, host, &addr.sin_addr) == 1 { return addr }
        var hints = addrinfo()
        hints.ai_family = AF_INET
        hints.ai_socktype = SOCK_DGRAM
        var res: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &res) == 0, let r = res, let sa = r.pointee.ai_addr else { return nil }
        defer { freeaddrinfo(res) }
        sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { addr.sin_addr = $0.pointee.sin_addr }
        return addr
    }
}
