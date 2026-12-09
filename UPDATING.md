# Updating for a new FTC SDK

*FIRST* changes the Driver Station protocol (Robocol) in some SDK releases. When that happens,
robots on the new SDK ignore BioBuzz DS, and the app shows "Robot uses Robocol vX, this app speaks
v124". Both apps have tests that compare every packet with the real SDK classes. Run them for
each new SDK to find out in about a minute whether anything changed.

## You need

- A Mac with Xcode and Android Studio.
- An FTC robot project updated to the new SDK and synced in Android Studio. The sync downloads
  `RobotCore-<version>.aar` into `~/.gradle/caches`, and the tests read the SDK classes from there.
- The Mac app's Python environment. Run `MacDriverStation/run.sh` once to create it, then quit.

## 1. Run the tests against the new SDK

Use the version from the robot project's `build.dependencies.gradle` (here `12.1.0`):

```bash
cd MacDriverStation
FTC_SDK_VERSION=12.1.0 .venv/bin/python -m unittest discover -s tests -v
cd ../iPhoneDriverStation
FTC_SDK_VERSION=12.1.0 ../MacDriverStation/.venv/bin/python -m unittest discover -s Tests -v
```

- **The SDK tests are skipped:** that version's `RobotCore` isn't in your Gradle cache yet. Sync the
  robot project in Android Studio and run them again.
- **Everything passes:** the protocol didn't change. Update "tested with SDK" in
  [README.md](README.md) and you're done.
- **`test_wire` or `test_swift_wire` fails:** the protocol changed. Continue below.

## 2. Find what changed

`tests/sdk/WireCheck.java` builds and parses packets with the SDK's own classes:
`RobocolConfig`, `PeerDiscovery`, `Heartbeat`, `Command`, `TelemetryMessage` (in
`com.qualcomm.robotcore.robocol`) and `Gamepad` (in `com.qualcomm.robotcore.hardware`). The
failing test names the packet type.

- **Only the version number changed:** `test_protocol_version` fails and shows the new number.
- **A packet's layout changed:** open the class in Android Studio (it decompiles it) and compare
  its `toByteArray` and `fromByteArray` with our encoder. The `Gamepad` packet changes most often.
  It has its own version byte.

## 3. Change both apps

| | Mac (Python) | iPhone (Swift) |
| --- | --- | --- |
| Protocol version | `ROBOCOL_VERSION` in `MacDriverStation/macds/robocol.py` | `Robocol.version` in `iPhoneDriverStation/PhoneDS/Robocol.swift` |
| Packet layouts | `MacDriverStation/macds/robocol.py` | `iPhoneDriverStation/PhoneDS/Robocol.swift` |
| Gamepad version | `GAMEPAD_VERSION` | `ROBOCOL_GAMEPAD_VERSION` byte in `GamepadState.encode` |

Also update:

- The default `SDK_VERSION` in `MacDriverStation/tests/test_wire.py`.
- The "(SDK 12.0)" label in Settings › About in `iPhoneDriverStation/PhoneDS/ContentView.swift`.
- The byte-layout comments at the top of both `robocol` files.

Run both test commands again until they pass. Then try both apps with a real robot on the new SDK
before you publish a release. In the iPhone project, raise **Version** in the PhoneDS target's
**General** tab.
