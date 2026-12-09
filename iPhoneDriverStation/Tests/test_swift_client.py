"""
End-to-end test of PhoneDS/DriverStationClient.swift against the fake Robot Controller from
MacDriverStation/tests/test_client.py: the same scenarios the Mac client is tested with.

    ../MacDriverStation/.venv/bin/python -m unittest discover -s Tests -v     (from iPhoneDriverStation/)
"""

import os
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, os.path.join(ROOT, "..", "MacDriverStation", "tests"))
from test_client import RC_PORT, FakeRobot, encode_telemetry, wait_for  # noqa: E402

STOP = "$Stop$Robot$"
DS_PORT = 20993


class SwiftClient:
    exe = None

    @classmethod
    def build(cls):
        if cls.exe:
            return
        exe = os.path.join(tempfile.mkdtemp(prefix="clientcli"), "clientcli")
        srcs = [os.path.join(ROOT, "PhoneDS", f) for f in ("Robocol.swift", "DriverStationClient.swift", "DemoRobot.swift")]
        r = subprocess.run(["xcrun", "swiftc", "-O", "-o", exe, *srcs, os.path.join(HERE, "clientcli", "main.swift")],
                           capture_output=True, text=True)
        if r.returncode != 0:
            raise RuntimeError("swiftc failed:\n" + r.stderr)
        cls.exe = exe

    def __init__(self):
        self.build()
        self.proc = subprocess.Popen([self.exe], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True,
                                     encoding="utf-8")

    def ask(self, line):
        self.proc.stdin.write(line + "\n")
        self.proc.stdin.flush()
        return self.proc.stdout.readline().rstrip("\n")

    def ok(self, line):
        out = self.ask(line)
        if out != "OK":
            raise AssertionError(f"clientcli: {line!r} -> {out!r}")

    def status(self):
        return dict(kv.split("=", 1) for kv in self.ask("STATUS").split(" "))

    def quit(self):
        self.proc.stdin.close()
        self.proc.wait(timeout=5)
        self.proc.stdout.close()


class TestSwiftClient(unittest.TestCase):
    def setUp(self):
        self.robot = FakeRobot()
        self.ds = SwiftClient()
        self.ds.ok(f"OPEN {RC_PORT} {DS_PORT}")

    def tearDown(self):
        self.ds.ask("CLOSE 0")
        self.ds.quit()
        self.robot.close()

    def test_full_session(self):
        self.ds.ok("WAIT connected")
        self.ds.ok("WAIT opmodes 2")
        st = self.ds.status()
        self.assertEqual(st["opmodes"], "Drive//TELEOP,Auto_L/Left/AUTONOMOUS")
        self.assertEqual((st["ping"], st["state"]), ("true", "2"))
        self.assertTrue(wait_for(lambda: "CMD_NOTIFY_OP_MODE_LIST" in self.robot.acks), "we ack the RC's commands")
        # the robot said $Stop$Robot$ is running: that's idle, so the OpMode picker must stay usable
        self.assertTrue(wait_for(lambda: "CMD_NOTIFY_RUN_OP_MODE" in self.robot.acks))
        self.assertEqual((self.ds.status()["running"], self.ds.status()["active"]), ("false", STOP))

        # gamepad input reaches the robot as gamepad1, at least every 40 ms
        n0 = len(self.robot.gamepads)
        self.ds.ok("FEED 0 -1 1 0.3")
        g = self.robot.gamepads[-1]
        self.assertEqual((g["user"], g["id"], g["left_stick_y"], g["a"]), (1, 4, -1.0, True))
        self.assertGreaterEqual(len(self.robot.gamepads) - n0, 7)

        # input stops arriving (UI frozen) -> robot gets neutral input, not the last stick position
        self.ds.ok("SLEEP 0.45")
        g = self.robot.gamepads[-1]
        self.assertEqual((g["left_stick_y"], g["a"]), (0.0, False))

        # INIT / START / STOP, each command processed once
        self.ds.ok("INIT Drive")
        self.ds.ok("WAIT active Drive")
        self.assertEqual(self.ds.status()["running"], "false")
        self.ds.ok("RUN Drive")
        self.ds.ok("WAIT running")
        self.ds.ok("STOP")
        self.ds.ok(f"WAIT active {STOP}")
        names = [c for c in self.robot.commands if c[0] != "CMD_REQUEST_OP_MODE_LIST"]
        self.assertEqual(names, [("CMD_INIT_OP_MODE", "Drive"), ("CMD_RUN_OP_MODE", "Drive"),
                                 ("CMD_INIT_OP_MODE", STOP)])

        # telemetry: sorted by line key, battery picked out
        self.robot.send(encode_telemetry([("\0Ɓ", "line two"), ("\0ƀ", "line one"),
                                          ("$Robot$Battery$Level$", "12.8 V")]))
        self.ds.ok("WAIT telemetry line one|line two")
        self.assertEqual((self.ds.status()["battery"], self.ds.status()["volts"]), ("12.8_V", "12.80"))

        # battery readings the app turns into volts for the colored battery display
        for reading, volts in [("10.23", "10.23"), ("11,05", "11.05"), ("13.4V", "13.40"), ("No voltage sensor", "none")]:
            self.robot.send(encode_telemetry([("$Robot$Battery$Level$", reading)]))
            self.ds.ok(f"WAIT battery {reading}")
            self.assertEqual(self.ds.status()["volts"], volts, reading)

    def test_another_ds_connected(self):
        self.robot.busy = True
        self.ds.ok("WAIT anotherDS")
        self.assertEqual(self.ds.status()["connected"], "false")

    def test_close_stops_running_opmode(self):
        self.ds.ok("WAIT connected")
        self.ds.ok("INIT Drive")
        self.ds.ok("WAIT active Drive")
        self.ds.ok("FEED 0.5 0 0 0.1")
        self.ds.ok("CLOSE 1")
        self.assertTrue(wait_for(lambda: ("CMD_INIT_OP_MODE", STOP) in self.robot.commands, 1))
        self.assertEqual(self.robot.gamepads[-1]["left_stick_x"], 0.0)


class TestDemoRobot(unittest.TestCase):
    """The pretend robot inside the app (PhoneDS/DemoRobot.swift), driven by the app's real client."""

    def setUp(self):
        self.ds = SwiftClient()
        self.ds.ok("DEMO")

    def tearDown(self):
        self.ds.ask("CLOSE 1")
        self.ds.quit()

    def test_demo_session(self):
        self.ds.ok("WAIT connected")
        self.ds.ok("WAIT opmodes 5")
        st = self.ds.status()
        self.assertEqual(st["opmodes"], "Drive_TeleOp//TELEOP,Field_Centric//TELEOP,Auto_Left/Auto/AUTONOMOUS,"
                                        "Auto_Right/Auto/AUTONOMOUS,Diagnostic/Test/TELEOP")
        self.assertEqual((st["ping"], st["state"], st["running"], st["active"]), ("true", "2", "false", STOP))

        self.ds.ok("INIT Drive TeleOp")
        self.ds.ok("WAIT active Drive TeleOp")
        self.ds.ok("WAIT line Status: Initialized Drive TeleOp")
        self.assertEqual((self.ds.status()["battery"], self.ds.status()["volts"]), ("12.71", "12.71"))
        self.ds.ok("WAIT line gamepad1: hold START + A on a controller")

        self.ds.ok("RUN Drive TeleOp")
        self.ds.ok("WAIT running")
        self.ds.ok("HOLD 0 -1 0.5 1 0")   # full forward, half right turn, A pressed
        self.ds.ok("WAIT line Drive motors: left +1.00, right +0.50")
        self.ds.ok("WAIT line gamepad1: left (+0.00, -1.00) right (+0.50, +0.00) LT 0.00 RT 0.00 a")
        self.ds.ok("HOLD 0 0 0 0 1")      # B: the demo robot rumbles gamepad1
        self.ds.ok("WAIT rumble 1")
        self.ds.ok("RELEASE")

        self.ds.ok("STOP")
        self.ds.ok(f"WAIT active {STOP}")
        self.assertEqual(self.ds.status()["running"], "false")

    def test_demo_autonomous(self):
        self.ds.ok("WAIT connected")
        self.ds.ok("INIT Auto Left")
        self.ds.ok("WAIT active Auto Left")
        self.ds.ok("RUN Auto Left")
        self.ds.ok("WAIT line Step 1 of 4: Drive forward 24 in")


class TestRobotAddress(unittest.TestCase):
    """Automatic robot address: the standard robot address on the Wi-Fi network the iPhone is on."""

    def test_found_from_the_wifi_network(self):
        ds = SwiftClient()
        try:
            cases = [("192.168.43.23", "192.168.43.1"),    # Control Hub Wi-Fi
                     ("192.168.43.1", "192.168.43.1"),
                     ("192.168.49.104", "192.168.49.1"),   # phone Robot Controller (Wi-Fi Direct)
                     ("192.168.2.143", "none"),            # a home network
                     ("10.0.43.5", "none"),
                     ("192.168.430.1", "none"),
                     ("garbage", "none"), ("", "none")]
            for ip, want in cases:
                self.assertEqual(ds.ask(f"ROBOTADDR {ip}"), want, ip)
            self.assertIn(ds.ask("DETECT"), ("none", "192.168.43.1", "192.168.49.1"))  # reads real interfaces
        finally:
            ds.quit()


if __name__ == "__main__":
    unittest.main()
