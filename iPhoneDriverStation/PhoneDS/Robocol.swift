// Robocol: the UDP protocol between the FTC Driver Station and the Robot Controller.
// Byte layouts read from FTC SDK 12.0 RobotCore (com.qualcomm.robotcore.robocol.*, hardware.Gamepad).
// Same layouts as MacDriverStation/macds/robocol.py; both are checked against the SDK by tests.
// All multi-byte values are big-endian. Every packet except PeerDiscovery starts with
// a 5-byte header: msgType (1), payloadSize (2), sequenceNumber (2).

import Foundation

enum Robocol {
    static let port: UInt16 = 20884
    static let version: UInt8 = 124
    static let stopOpMode = "$Stop$Robot$"

    enum MsgType: UInt8 {
        case empty = 0, heartbeat, gamepad, peerDiscovery, command, telemetry, keepAlive
    }

    enum PeerType: UInt8 {
        case notSet = 0, peer = 1, groupOwner = 2, notConnectedDueToPreexistingConnection = 3
    }

    // Gamepad.Type ordinals
    static let typeUnknown: UInt8 = 0
    static let typeXbox360: UInt8 = 2
    static let typeSonyPS4SupportedByKernel: UInt8 = 4
    static func legacyType(_ t: UInt8) -> UInt8 { t == 4 ? 3 : t }

    static let robotStates: [Int8: String] = [
        -1: "UNKNOWN", 0: "NOT_STARTED", 1: "INIT", 2: "RUNNING", 3: "STOPPED", 4: "EMERGENCY_STOP",
    ]

    private static let seqLock = NSLock()
    private static var seqCounter: UInt16 = 0
    static func nextSequenceNumber() -> UInt16 {
        seqLock.lock(); defer { seqLock.unlock() }
        let s = seqCounter
        seqCounter &+= 1
        return s
    }

    static func frame(_ type: MsgType, _ payload: Data, seq: UInt16) -> Data {
        var d = Data()
        d.be(type.rawValue)
        d.be(UInt16(payload.count))
        d.be(seq)
        d.append(payload)
        return d
    }
}

// MARK: - Big-endian helpers

extension Data {
    mutating func be<T: FixedWidthInteger>(_ v: T) {
        var b = v.bigEndian
        Swift.withUnsafeBytes(of: &b) { append(contentsOf: $0) }
    }
    mutating func be(_ f: Float) { be(f.bitPattern) }
    mutating func utf8(_ s: String, lengthPrefix16: Bool) {
        let bytes = Array(s.utf8)
        if lengthPrefix16 { be(UInt16(bytes.count)) } else { be(UInt8(bytes.count)) }
        append(contentsOf: bytes)
    }
}

struct ByteReader {
    let data: [UInt8]
    var offset: Int

    init(_ d: Data, offset: Int = 0) {
        data = [UInt8](d)
        self.offset = offset
    }

    enum Failure: Error { case tooShort }

    mutating func read<T: FixedWidthInteger>(_: T.Type) throws -> T {
        let n = MemoryLayout<T>.size
        guard offset + n <= data.count else { throw Failure.tooShort }
        var v: T = 0
        for i in 0..<n { v = (v << 8) | T(truncatingIfNeeded: data[offset + i]) }
        offset += n
        return v
    }
    mutating func float() throws -> Float { Float(bitPattern: try read(UInt32.self)) }
    mutating func bytes(_ n: Int) throws -> [UInt8] {
        guard offset + n <= data.count else { throw Failure.tooShort }
        defer { offset += n }
        return Array(data[offset..<offset + n])
    }
    mutating func string(_ n: Int) throws -> String {
        String(decoding: try bytes(n), as: UTF8.self)
    }
}

// MARK: - PeerDiscovery (fixed 13 bytes)

struct PeerDiscovery {
    var peerType: Robocol.PeerType = .peer
    var buildMonth: UInt8 = 9
    var buildYear: Int16 = 2026
    var sdkMajor: UInt8 = 12
    var sdkMinor: UInt8 = 0
    var robocolVersion: UInt8 = Robocol.version
    var seq: UInt16 = 0

    func encode() -> Data {
        var d = Data()
        d.be(Robocol.MsgType.peerDiscovery.rawValue)
        d.be(UInt16(10))
        d.be(robocolVersion)
        d.be(peerType.rawValue)
        d.be(seq)
        d.be(buildMonth)
        d.be(buildYear)
        d.be(sdkMajor)
        d.be(sdkMinor)
        d.be(UInt8(0)) // buffer is 13 bytes; the RC rejects anything shorter
        return d
    }

    static func decode(_ data: Data) throws -> PeerDiscovery {
        var r = ByteReader(data)
        guard data.count >= 13 else { throw ByteReader.Failure.tooShort }
        _ = try r.read(UInt8.self)
        _ = try r.read(UInt16.self)
        var p = PeerDiscovery()
        p.robocolVersion = try r.read(UInt8.self)
        p.peerType = Robocol.PeerType(rawValue: try r.read(UInt8.self)) ?? .notSet
        p.seq = try r.read(UInt16.self)
        p.buildMonth = try r.read(UInt8.self)
        p.buildYear = try r.read(Int16.self)
        p.sdkMajor = try r.read(UInt8.self)
        p.sdkMinor = try r.read(UInt8.self)
        return p
    }
}

// MARK: - Heartbeat

struct Heartbeat {
    var timestamp: Int64 = 0
    var robotState: Int8 = 0
    var t0: Int64 = 0, t1: Int64 = 0, t2: Int64 = 0
    var timezone = "UTC"
    var seq: UInt16 = 0

    func encode() -> Data {
        var p = Data()
        p.be(timestamp)
        p.be(robotState)
        p.be(t0); p.be(t1); p.be(t2)
        p.utf8(String(timezone.utf8.prefix(127)) ?? "UTC", lengthPrefix16: false)
        return Robocol.frame(.heartbeat, p, seq: seq)
    }

    static func decode(_ data: Data) throws -> Heartbeat {
        var r = ByteReader(data, offset: 3)
        var h = Heartbeat()
        h.seq = try r.read(UInt16.self)
        h.timestamp = try r.read(Int64.self)
        h.robotState = try r.read(Int8.self)
        h.t0 = try r.read(Int64.self)
        h.t1 = try r.read(Int64.self)
        h.t2 = try r.read(Int64.self)
        h.timezone = try r.string(Int(try r.read(UInt8.self)))
        return h
    }
}

// MARK: - Command

struct Command: Equatable {
    var name: String
    var extra: String = ""
    var timestamp: Int64 = 0
    var acknowledged = false
    var seq: UInt16 = 0

    func encode() -> Data {
        var p = Data()
        p.be(timestamp)
        p.be(UInt8(acknowledged ? 1 : 0))
        p.utf8(name, lengthPrefix16: true)
        if !acknowledged { p.utf8(extra, lengthPrefix16: true) }
        return Robocol.frame(.command, p, seq: seq)
    }

    static func decode(_ data: Data) throws -> Command {
        var r = ByteReader(data, offset: 3)
        let seq = try r.read(UInt16.self)
        let ts = try r.read(Int64.self)
        let ack = try r.read(UInt8.self) != 0
        let name = try r.string(Int(try r.read(UInt16.self)))
        var extra = ""
        if !ack { extra = try r.string(Int(try r.read(UInt16.self))) }
        return Command(name: name, extra: extra, timestamp: ts, acknowledged: ack, seq: seq)
    }

    func ack() -> Command { Command(name: name, extra: "", timestamp: timestamp, acknowledged: true, seq: seq) }
}

// MARK: - Gamepad (version 5, 60-byte payload)

struct GamepadState: Equatable {
    // Bit positions in the SDK's "buttons" int (Gamepad.fromByteArray)
    enum Button: Int, CaseIterable {
        case rightBumper = 0, leftBumper, back, start, guide, y, x, b, a,
             dpadRight, dpadLeft, dpadDown, dpadUp, rightStickButton, leftStickButton,
             touchpad, touchpadFinger2, touchpadFinger1
    }

    var leftStickX: Float = 0, leftStickY: Float = 0
    var rightStickX: Float = 0, rightStickY: Float = 0
    var leftTrigger: Float = 0, rightTrigger: Float = 0
    var buttons: UInt32 = 0

    subscript(_ b: Button) -> Bool {
        get { buttons & (1 << UInt32(b.rawValue)) != 0 }
        set { if newValue { buttons |= 1 << UInt32(b.rawValue) } else { buttons &= ~(1 << UInt32(b.rawValue)) } }
    }

    var atRest: Bool {
        leftStickX == 0 && leftStickY == 0 && rightStickX == 0 && rightStickY == 0 && leftTrigger == 0 && rightTrigger == 0
    }

    func encode(user: UInt8, gamepadId: Int32, timestampMs: Int64, type: UInt8, seq: UInt16) -> Data {
        var p = Data()
        p.be(UInt8(5))          // ROBOCOL_GAMEPAD_VERSION
        p.be(gamepadId)
        p.be(timestampMs)
        p.be(leftStickX); p.be(leftStickY)
        p.be(rightStickX); p.be(rightStickY)
        p.be(leftTrigger); p.be(rightTrigger)
        p.be(buttons)
        p.be(user)
        p.be(Robocol.legacyType(type))
        p.be(type)
        for _ in 0..<4 { p.be(Float(0)) } // touchpad finger x/y
        assert(p.count == 60)
        return Robocol.frame(.gamepad, p, seq: seq)
    }

    /// The robot's side, for the demo robot: the user number and state in a gamepad packet.
    static func decode(_ data: Data) throws -> (user: UInt8, state: GamepadState) {
        var r = ByteReader(data, offset: 5)
        _ = try r.read(UInt8.self)   // version
        _ = try r.read(Int32.self)   // gamepad id
        _ = try r.read(Int64.self)   // timestamp
        var s = GamepadState()
        s.leftStickX = try r.float(); s.leftStickY = try r.float()
        s.rightStickX = try r.float(); s.rightStickY = try r.float()
        s.leftTrigger = try r.float(); s.rightTrigger = try r.float()
        s.buttons = try r.read(UInt32.self)
        return (try r.read(UInt8.self), s)
    }
}

// MARK: - Telemetry (RC -> DS)

struct Telemetry {
    var timestamp: Int64
    var isSorted: Bool
    var robotState: Int8
    var tag: String
    var strings: [(String, String)]
    var numbers: [(String, Float)]

    static func decode(_ data: Data) throws -> Telemetry {
        var r = ByteReader(data, offset: 5)
        let ts = try r.read(Int64.self)
        let sorted = try r.read(UInt8.self) != 0
        let state = try r.read(Int8.self)
        let tag = try r.string(Int(try r.read(UInt8.self)))
        var strings: [(String, String)] = []
        for _ in 0..<Int(try r.read(UInt8.self)) {
            let k = try r.string(Int(try r.read(UInt16.self)))
            let v = try r.string(Int(try r.read(UInt16.self)))
            strings.append((k, v))
        }
        var numbers: [(String, Float)] = []
        for _ in 0..<Int(try r.read(UInt8.self)) {
            let k = try r.string(Int(try r.read(UInt16.self)))
            numbers.append((k, try r.float()))
        }
        return Telemetry(timestamp: ts, isSorted: sorted, robotState: state, tag: tag, strings: strings, numbers: numbers)
    }

    /// The robot's side, for the demo robot.
    func encode(seq: UInt16) -> Data {
        var p = Data()
        p.be(timestamp)
        p.be(UInt8(isSorted ? 1 : 0))
        p.be(robotState)
        p.utf8(tag, lengthPrefix16: false)
        p.be(UInt8(strings.count))
        for (k, v) in strings { p.utf8(k, lengthPrefix16: true); p.utf8(v, lengthPrefix16: true) }
        p.be(UInt8(numbers.count))
        for (k, v) in numbers { p.utf8(k, lengthPrefix16: true); p.be(v) }
        return Robocol.frame(.telemetry, p, seq: seq)
    }
}

extension Data {
    var hex: String { map { String(format: "%02x", $0) }.joined() }
    init?(hex: String) {
        var d = Data()
        var i = hex.startIndex
        while i < hex.endIndex {
            let j = hex.index(i, offsetBy: 2)
            guard let b = UInt8(hex[i..<j], radix: 16) else { return nil }
            d.append(b)
            i = j
        }
        self = d
    }
}
