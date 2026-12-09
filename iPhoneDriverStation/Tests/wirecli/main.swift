// Command-line wrapper around PhoneDS/Robocol.swift, driven by Tests/test_swift_wire.py.
// One command per stdin line, one answer line per command.

import Foundation

func kv(_ pairs: [(String, Any)]) -> String { pairs.map { "\($0.0)=\($0.1)" }.joined(separator: " ") }

while let line = readLine() {
    let parts = line.split(separator: " ", maxSplits: 1).map(String.init)
    let arg = parts.count > 1 ? parts[1] : ""
    do {
        switch parts.first ?? "" {
        case "ENC_GAMEPAD": // same values as WireCheck MAKE_GAMEPAD
            var g = GamepadState(leftStickX: 0.25, leftStickY: -1, rightStickX: 0.5, rightStickY: 0.125,
                                 leftTrigger: 0.75, rightTrigger: 1)
            for b: GamepadState.Button in [.a, .y, .dpadLeft, .start, .rightBumper, .leftStickButton, .touchpad] { g[b] = true }
            print(g.encode(user: 2, gamepadId: 7, timestampMs: 123456789, type: Robocol.typeSonyPS4SupportedByKernel,
                           seq: UInt16(arg)!).hex)
        case "ENC_COMMAND":
            print(Command(name: "CMD_INIT_OP_MODE", extra: "Drive TeleOp ü", timestamp: 1234567890123, seq: 7).encode().hex)
        case "ACK_OF":
            print(try Command.decode(Data(hex: arg)!).ack().encode().hex)
        case "DEC_COMMAND":
            let c = try Command.decode(Data(hex: arg)!)
            print(kv([("name", c.name), ("extra", c.extra.replacingOccurrences(of: " ", with: "_")),
                      ("ack", c.acknowledged), ("ts", c.timestamp)]))
        case "ENC_HEARTBEAT":
            print(Heartbeat(timestamp: 987654321, robotState: 0, t0: 1764700000000, timezone: "Europe/Bucharest", seq: 9)
                .encode().hex)
        case "DEC_HEARTBEAT":
            let h = try Heartbeat.decode(Data(hex: arg)!)
            print(kv([("ts", h.timestamp), ("state", h.robotState), ("t0", h.t0), ("t1", h.t1), ("t2", h.t2), ("tz", h.timezone)]))
        case "ENC_PEER":
            print(PeerDiscovery(peerType: .peer, buildMonth: 9, buildYear: 2026, seq: 300).encode().hex)
        case "DEC_PEER":
            let p = try PeerDiscovery.decode(Data(hex: arg)!)
            print(kv([("type", p.peerType.rawValue), ("month", "\(p.buildYear)-\(p.buildMonth)"), ("major", p.sdkMajor),
                      ("minor", p.sdkMinor), ("robocol", p.robocolVersion)]))
        case "DEC_TELEMETRY":
            let t = try Telemetry.decode(Data(hex: arg)!)
            let strings = t.strings.map { "\($0.0.unicodeScalars.map { String($0.value, radix: 16) }.joined(separator: ","))>\($0.1)" }
            print("state=\(t.robotState)|" + strings.joined(separator: "|") + "|" +
                  t.numbers.map { "\($0.0)#\($0.1)" }.joined(separator: "|"))
        default:
            print("ERR unknown")
        }
    } catch {
        print("ERR \(error)")
    }
    fflush(stdout)
}
