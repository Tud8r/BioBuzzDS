"""
Checks PhoneDS/Robocol.swift against the real FTC SDK classes, byte for byte.

    ../MacDriverStation/.venv/bin/python -m unittest discover -s Tests -v     (from iPhoneDriverStation/)

Builds Tests/wirecli (a command-line wrapper around Robocol.swift) with swiftc, and reuses the
SDK harness from MacDriverStation/tests (compiles WireCheck.java against RobotCore from Gradle).
"""

import os
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, os.path.join(ROOT, "..", "MacDriverStation", "tests"))
from test_wire import SdkHarness, kv  # noqa: E402


class SwiftCli:
    proc = None

    @classmethod
    def start(cls):
        cls.tmp = tempfile.mkdtemp(prefix="wirecli")
        exe = os.path.join(cls.tmp, "wirecli")
        r = subprocess.run(["xcrun", "swiftc", "-O", "-o", exe, os.path.join(ROOT, "PhoneDS", "Robocol.swift"),
                            os.path.join(HERE, "wirecli", "main.swift")], capture_output=True, text=True)
        if r.returncode != 0:
            raise RuntimeError("swiftc failed:\n" + r.stderr)
        cls.proc = subprocess.Popen([exe], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, encoding="utf-8")

    @classmethod
    def ask(cls, line):
        cls.proc.stdin.write(line + "\n")
        cls.proc.stdin.flush()
        out = cls.proc.stdout.readline().rstrip("\n")
        if out.startswith("ERR") or not out:
            raise AssertionError(f"wirecli: {line!r} -> {out!r}")
        return out

    @classmethod
    def stop(cls):
        if cls.proc:
            cls.proc.stdin.close()
            cls.proc.wait(timeout=5)
            cls.proc.stdout.close()


class TestSwiftAgainstSdk(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        SdkHarness.start()
        SwiftCli.start()

    @classmethod
    def tearDownClass(cls):
        SwiftCli.stop()
        SdkHarness.stop()

    def test_gamepad_bytes_equal_sdk(self):
        sdk = SdkHarness.ask("MAKE_GAMEPAD")
        seq = int(sdk[6:10], 16)
        self.assertEqual(SwiftCli.ask(f"ENC_GAMEPAD {seq}"), sdk)

    def test_gamepad_parses_in_sdk(self):
        got = kv(SdkHarness.ask("PARSE_GAMEPAD " + SwiftCli.ask("ENC_GAMEPAD 42")))
        self.assertEqual((got["id"], got["user"], got["type"], got["ly"], got["rt"], got["a"], got["y"], got["dl"],
                          got["start"], got["rb"], got["lsb"], got["touchpad"], got["b"], got["seq"]),
                         ("7", "TWO", "SONY_PS4_SUPPORTED_BY_KERNEL", "-1.000", "1.000", "true", "true", "true",
                          "true", "true", "true", "true", "false", "42"))

    def test_command_parses_in_sdk(self):
        line = SdkHarness.ask("PARSE_COMMAND " + SwiftCli.ask("ENC_COMMAND")).replace("Drive TeleOp ü", "DTü")
        got = kv(line)
        self.assertEqual((got["name"], got["extra"], got["ack"], got["ts"], got["seq"]),
                         ("CMD_INIT_OP_MODE", "DTü", "false", "1234567890123", "7"))

    def test_sdk_command_decodes_and_ack_matches(self):
        first, sdk_ack = SdkHarness.ask("MAKE_COMMAND", 2)
        data, ts = first.split(" ")
        got = kv(SwiftCli.ask("DEC_COMMAND " + data))
        self.assertEqual((got["name"], got["extra"], got["ack"], got["ts"]),
                         ("CMD_NOTIFY_INIT_OP_MODE", "Drive_TeleOp_ü", "false", ts))
        self.assertEqual(SwiftCli.ask("ACK_OF " + data), sdk_ack)

    def test_heartbeat_both_ways(self):
        got = kv(SdkHarness.ask("PARSE_HEARTBEAT " + SwiftCli.ask("ENC_HEARTBEAT")))
        self.assertEqual(got, {"ts": "987654321", "state": "0", "t0": "1764700000000", "t1": "0", "t2": "0",
                               "tz": "Europe/Bucharest", "seq": "9"})
        data, ts = SdkHarness.ask("MAKE_HEARTBEAT").split(" ")
        self.assertEqual(kv(SwiftCli.ask("DEC_HEARTBEAT " + data)),
                         {"ts": ts, "state": "2", "t0": "1000", "t1": "2000", "t2": "3000", "tz": "Europe/Bucharest"})

    def test_peer_discovery_both_ways(self):
        enc = SwiftCli.ask("ENC_PEER")
        self.assertEqual(len(enc), 26)  # 13 bytes
        self.assertEqual(kv(SdkHarness.ask("PARSE_PEER " + enc)),
                         {"type": "PEER", "month": "2026-09", "major": "12", "minor": "0", "seq": "300"})
        self.assertEqual(kv(SwiftCli.ask("DEC_PEER " + enc)),
                         {"type": "1", "month": "2026-9", "major": "12", "minor": "0", "robocol": "124"})

    def test_sdk_telemetry_decodes(self):
        out = SwiftCli.ask("DEC_TELEMETRY " + SdkHarness.ask("MAKE_TELEMETRY"))
        self.assertEqual(out, "state=2|0,181>second line|0,180>Heading: 90.0|"
                              "24,52,6f,62,6f,74,24,42,61,74,74,65,72,79,24,4c,65,76,65,6c,24>12.71 V|speed#0.5")


if __name__ == "__main__":
    unittest.main()
