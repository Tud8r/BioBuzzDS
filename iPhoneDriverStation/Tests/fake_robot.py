"""
A pretend Robot Controller for trying the app without a robot (Simulator or a real iPhone).

    ../MacDriverStation/.venv/bin/python Tests/fake_robot.py              (from iPhoneDriverStation/)

Then point the app at it: in the Simulator use 127.0.0.1:20990; on an iPhone on the same Wi-Fi
as the Mac use <Mac's IP>:20990. It answers like the SDK's event loop: OpMode list, INIT/START/STOP,
ping, telemetry with the gamepad values it receives, and a rumble when gamepad1 presses B
while an OpMode runs.
"""

import argparse
import json
import os
import socket
import struct
import sys
import time

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "MacDriverStation"))
from macds import robocol as rc  # noqa: E402

OPMODES = [
    {"name": "Drive TeleOp", "flavor": "TELEOP", "group": "$$$$$$$"},
    {"name": "Field Centric", "flavor": "TELEOP", "group": "$$$$$$$"},
    {"name": "Diagnostic", "flavor": "TELEOP", "group": "Test"},
    {"name": "Auto Left", "flavor": "AUTONOMOUS", "group": "Auto"},
    {"name": "Auto Right", "flavor": "AUTONOMOUS", "group": "Auto"},
]


def telemetry(lines, battery):
    strings = [("\0" + chr(384 + i), v) for i, v in enumerate(lines)] + [("$Robot$Battery$Level$", battery)]
    p = struct.pack(">qBbB", int(time.time() * 1000), 1, 2, 0) + struct.pack(">B", len(strings))
    for k, v in strings:
        kb, vb = k.encode(), v.encode()
        p += struct.pack(">H", len(kb)) + kb + struct.pack(">H", len(vb)) + vb
    p += struct.pack(">B", 0)
    return struct.pack(">BHH", rc.TELEMETRY, len(p), rc.next_sequence_number()) + p


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--bind", default="0.0.0.0")
    ap.add_argument("--port", type=int, default=20990)
    args = ap.parse_args()

    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.bind((args.bind, args.port))
    sock.settimeout(0.05)
    print(f"Fake robot on {args.bind}:{args.port}", flush=True)

    peer, last_rx = None, 0.0
    active, running, started = rc.STOP_OPMODE_NAME, False, 0.0
    pads = {1: None, 2: None}
    last_tm, last_b = 0.0, False
    seen = set()

    def send(data):
        if peer:
            sock.sendto(data, peer)

    def notify(name, extra):
        send(rc.Command(name, extra, time.monotonic_ns(), seq=rc.next_sequence_number()).encode())

    while True:
        now = time.monotonic()
        if peer and now - last_rx > 2.0:
            print(f"DS {peer[0]}:{peer[1]} timed out" + (f", stopping {active}" if active != rc.STOP_OPMODE_NAME else ""),
                  flush=True)
            peer, active, running, pads = None, rc.STOP_OPMODE_NAME, False, {1: None, 2: None}

        if peer and active != rc.STOP_OPMODE_NAME and now - last_tm > 0.25:
            last_tm = now
            lines = [f"Status: {'Running' if running else 'Initialized'} {active}"]
            if running:
                lines.append(f"Runtime: {now - started:.1f} s")
            for u in (1, 2):
                g = pads[u]
                if g:
                    pressed = [b for b in ("a", "b", "x", "y", "left_bumper", "right_bumper", "dpad_up", "dpad_down",
                                           "dpad_left", "dpad_right", "start", "back", "guide", "touchpad") if g[b]]
                    lines.append(f"gamepad{u}: ly={g['left_stick_y']:+.2f} lx={g['left_stick_x']:+.2f} "
                                 f"ry={g['right_stick_y']:+.2f} rx={g['right_stick_x']:+.2f} "
                                 f"lt={g['left_trigger']:.2f} rt={g['right_trigger']:.2f} {' '.join(pressed)}")
            if running:
                lines.append("Press B on gamepad1 to test rumble")
            send(telemetry(lines, "12.71 V"))

        try:
            data, addr = sock.recvfrom(65535)
        except socket.timeout:
            continue
        if peer and addr != peer and now - last_rx < 2.0:
            if data[0] == rc.PEER_DISCOVERY:
                busy = rc.PeerDiscovery(peer_type=rc.PEER_NOT_CONNECTED_DUE_TO_PREEXISTING_CONNECTION,
                                        sdk_build_month=9, sdk_build_year=2026)
                sock.sendto(busy.encode(), addr)
            continue
        new_peer = peer != addr
        if new_peer:
            print(f"DS connected from {addr[0]}:{addr[1]}", flush=True)
        peer, last_rx = addr, now
        if new_peer:
            # like the real RC: an idle robot reports $Stop$Robot$ as initialized *and running*
            notify("CMD_NOTIFY_INIT_OP_MODE", active)
            notify("CMD_NOTIFY_RUN_OP_MODE", active)
        t = data[0]
        if t == rc.PEER_DISCOVERY:
            send(rc.PeerDiscovery(peer_type=rc.PEER_PEER, sdk_build_month=9, sdk_build_year=2026).encode())
        elif t == rc.HEARTBEAT:
            hb = rc.Heartbeat.decode(data)
            hb.robot_state = 2
            send(hb.encode())
        elif t == rc.GAMEPAD:
            g = rc.decode_gamepad(data)
            pads[g["user"]] = g
            if g["user"] == 1 and running and g["b"] and not last_b:
                notify("CMD_RUMBLE_EFFECT", json.dumps(
                    {"user": 1, "steps": [{"large": 255, "small": 0, "duration": 250}, {"large": 0, "small": 0, "duration": 150},
                                          {"large": 0, "small": 255, "duration": 250}]}))
                print("Rumble -> gamepad1", flush=True)
            if g["user"] == 1:
                last_b = g["b"]
        elif t == rc.COMMAND:
            cmd = rc.Command.decode(data)
            if cmd.acknowledged:
                continue
            send(cmd.make_ack().encode())
            if (cmd.name, cmd.timestamp) in seen:
                continue
            seen.add((cmd.name, cmd.timestamp))
            print(f"{cmd.name} {cmd.extra}", flush=True)
            if cmd.name == "CMD_REQUEST_OP_MODE_LIST":
                notify("CMD_NOTIFY_OP_MODE_LIST", json.dumps(OPMODES))
            elif cmd.name == "CMD_INIT_OP_MODE":
                active, running = cmd.extra, False
                notify("CMD_NOTIFY_INIT_OP_MODE", cmd.extra)
                if cmd.extra == rc.STOP_OPMODE_NAME:
                    send(telemetry([], "12.71 V"))
            elif cmd.name == "CMD_RUN_OP_MODE":
                active, running, started = cmd.extra, True, time.monotonic()
                notify("CMD_NOTIFY_RUN_OP_MODE", cmd.extra)


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        pass
