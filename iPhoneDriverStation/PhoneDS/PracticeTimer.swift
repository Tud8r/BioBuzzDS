// Practice timer: a countdown (2:00 by default) that works like the iPhone's Timer.
// Start, pause, resume and reset it whenever you like. It never touches the robot or the OpMode;
// it only beeps, buzzes the phone and rumbles the controllers at 0:30 and 0:00.
// Port of MacDriverStation/macds/timer.py.

import AVFoundation
import Foundation

struct Countdown: Equatable {
    var duration: Double = 120
    var warnAt: Double = 30               // cue when this many seconds are left
    private(set) var finished = false     // reached 0:00, waiting for reset / restart
    private(set) var finishedAt: Double?
    private var endAt: Double?            // set while running
    private var pausedLeft: Double?       // set while paused
    private var warned = false

    var running: Bool { endAt != nil }
    var paused: Bool { pausedLeft != nil }
    var idle: Bool { !(running || paused || finished) }

    func remaining(_ now: Double) -> Double {
        if let endAt { return max(0, endAt - now) }
        if let pausedLeft { return pausedLeft }
        return finished ? 0 : duration
    }

    /// Start from the top, or resume if paused. Returns "start" or "resume".
    @discardableResult
    mutating func start(_ now: Double) -> String {
        if running { return "" }
        let left: Double, event: String
        if let p = pausedLeft {
            (left, event) = (p, "resume")
        } else {
            (left, event) = (duration, "start")
            warned = false
        }
        pausedLeft = nil
        finished = false
        finishedAt = nil
        endAt = now + left
        return event
    }

    @discardableResult
    mutating func pause(_ now: Double) -> String {
        guard let e = endAt else { return "" }
        pausedLeft = max(0, e - now)
        endAt = nil
        return "pause"
    }

    /// The one-button control: start / pause / resume.
    mutating func toggle(_ now: Double) -> String { running ? pause(now) : start(now) }

    mutating func reset() {
        endAt = nil
        pausedLeft = nil
        finishedAt = nil
        finished = false
        warned = false
    }

    /// Call every frame. Returns cue events: "warn" (0:30 left) and "expire" (0:00).
    mutating func update(_ now: Double) -> [String] {
        guard let e = endAt else { return [] }
        let left = e - now
        if left <= 0 {
            endAt = nil
            finished = true
            finishedAt = now
            return ["expire"]
        }
        if left <= warnAt && !warned && duration > warnAt {
            warned = true
            return ["warn"]
        }
        return []
    }
}

func formatTime(_ seconds: Double) -> String {
    let s = Int(seconds.rounded(.up))
    return "\(s / 60):" + String(format: "%02d", s % 60)
}

/// Short synthesized beeps. Plays even with the silent switch on, like the Clock app's timer,
/// and mixes with music instead of stopping it.
final class Beeper {
    private var players: [String: AVAudioPlayer] = [:]
    private var sessionReady = false

    init() {
        let sounds: [String: [(Double, Double)]] = [
            "start": [(880, 0.18)],
            "warn": [(988, 0.15), (0, 0.08), (988, 0.15)],
            "expire": [(440, 0.9)],
        ]
        for (name, parts) in sounds {
            if let p = try? AVAudioPlayer(data: Beeper.wav(parts)) {
                p.prepareToPlay()
                players[name] = p
            }
        }
    }

    func play(_ name: String) {
        guard let p = players[name] else { return }
        if !sessionReady {
            try? AVAudioSession.sharedInstance().setCategory(.playback, options: [.mixWithOthers])
            try? AVAudioSession.sharedInstance().setActive(true)
            sessionReady = true
        }
        p.currentTime = 0
        p.play()
    }

    /// 16-bit mono PCM WAV with 10 ms fades so the tones don't click.
    static func wav(_ parts: [(hz: Double, secs: Double)], rate: Int = 44100) -> Data {
        var samples: [Int16] = []
        for (hz, secs) in parts {
            let n = Int(Double(rate) * secs)
            let fade = max(1, rate / 100)
            for i in 0..<n {
                let env = min(1, Double(i) / Double(fade), Double(n - i) / Double(fade))
                let v = hz > 0 ? 0.35 * 32767 * env * sin(2 * .pi * hz * Double(i) / Double(rate)) : 0
                samples.append(Int16(v))
            }
        }
        var d = Data()
        func le<T: FixedWidthInteger>(_ v: T) { var x = v.littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
        let dataBytes = samples.count * 2
        d.append(contentsOf: Array("RIFF".utf8)); le(UInt32(36 + dataBytes))
        d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); le(UInt32(16)); le(UInt16(1)); le(UInt16(1))
        le(UInt32(rate)); le(UInt32(rate * 2)); le(UInt16(2)); le(UInt16(16))
        d.append(contentsOf: Array("data".utf8)); le(UInt32(dataBytes))
        for s in samples { le(s) }
        return d
    }
}
