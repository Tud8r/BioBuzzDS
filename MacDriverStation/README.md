# Mac Driver Station

Drive the robot from a Mac with a USB or Bluetooth controller, without the Driver Station phone or Driver Hub.

The Mac speaks the same UDP protocol as the official Driver Station app (Robocol, port 20884), so the
robot sees a normal Driver Station. You don't change any robot code: `gamepad1`/`gamepad2`,
INIT / START / STOP, telemetry and `gamepad.rumble()` work as usual.

> **Unofficial and for practice only.** Not made or endorsed by *FIRST*. Competitions require the
> official Driver Station on a legal device.

You need a Mac with Python 3.10 or newer (check with `python3 --version`; get it from
[python.org](https://www.python.org/downloads/) or with `brew install python`). No Apple account needed.

## Run it

1. Turn off the Driver Station phone or Driver Hub, or just close the DS app. The robot accepts
   only one Driver Station at a time. If the DS is still connected, the app shows
   "Another Driver Station is connected".
2. Connect the Mac to the robot's Wi-Fi (the Control Hub network, e.g. `1234-RC`).
3. Connect a controller to the Mac (USB or Bluetooth).
4. Start the app:

   ```bash
   ./run.sh
   ```

   On first run, `run.sh` creates `.venv` and installs `pygame-ce`.
   For a phone Robot Controller (Wi-Fi Direct) use `./run.sh --robot 192.168.49.1`.
5. Hold **START + A** on the controller to make it `gamepad1`, or **START + B** for `gamepad2`,
   the same as on the real DS.
6. Pick an OpMode and press **INIT**, then **START**.

| Key | Action |
| --- | --- |
| Enter | INIT, or START if the OpMode is initialized |
| Space / Esc | STOP |
| Up / Down | Move the OpMode selection |
| Tab | Switch TeleOp / Autonomous list |
| R | Re-request the OpMode list |
| T | Practice timer: start / pause / resume |
| Delete | Practice timer: reset to 2:00 |
| Cmd+Q | Quit (stops the running OpMode first) |

Options: `--deadzone 0.08` sets the joystick deadzone. `--auto-assign` makes the first controller
`gamepad1` without START+A. `--timer-seconds 150` changes the practice timer's length.

### Practice timer

A 2:00 countdown under the INIT/START button that works like a phone timer. Use **Start**,
**Pause**/**Resume** and **Reset**, or press **T** and **Delete**. Start it whenever you begin
practising a TeleOp. It's completely separate from the robot: it never starts or stops an OpMode,
and starting or stopping an OpMode doesn't affect it.

- **Cues:** a beep when you start it. With 30 s left, a double beep and a short controller rumble,
  and the clock turns yellow. In the last 10 s the clock is red.
- **At 0:00:** a long tone and a longer rumble, and the clock flashes "time's up". The robot keeps
  running.
- **After time's up:** Start runs it again from 2:00.

If macOS asks whether "Python" may accept incoming network connections, click **Allow**. The
robot's replies arrive on UDP port 20884.

## Why this instead of the FTC Dashboard gamepad

- **Background input:** Dashboard reads the controller only while its browser tab is drawing
  frames. If the tab or window is hidden or in the background, the robot zeroes the gamepad
  after 500 ms. This app keeps reading the controller when its window isn't focused.
- **Controller support:** Dashboard ignores any controller its browser doesn't map as "standard"
  (or as a known Sony or Logitech ID). This app uses SDL's controller database, which maps Xbox,
  DualShock 4, DualSense, Switch Pro, 8BitDo, Logitech and most others to one layout.
- **No conflict with the DS:** Dashboard can't drive while a DS has gamepads assigned. This app
  *is* the DS, so Dashboard still works alongside it for config and graphs.

## Safety behaviour

- **The app freezes or quits:** the robot stops the OpMode after 2 s without packets. This is
  the SDK's own Driver Station timeout.
- **The window stalls for over 250 ms:** for example, macOS can block the window while you drag
  it. The robot gets neutral gamepads instead of the last stick position.
- **A controller disconnects:** the robot gets neutral input for 1 s, then nothing.
- **Quitting the app** stops the running OpMode.

## Not supported

The autonomous 30 s timer, gamepad LED effects, hardware configuration, Program & Manage and
firmware updates. Use the real DS for those.

## Tests

```bash
.venv/bin/python -m unittest discover -s tests -v
```

- `tests/test_wire.py` compiles `tests/sdk/WireCheck.java` against the real `RobotCore` SDK jar
  from your Gradle cache. It checks every packet byte-for-byte both ways.
  **Rerun it after updating the FTC SDK:** if it fails, the protocol changed. Set
  `FTC_SDK_VERSION=12.1.0` (or whichever version) to test a different SDK.
- `tests/test_client.py` runs the whole client against a fake robot on localhost.

## Files

- `macds/robocol.py` – packet formats (PeerDiscovery, Heartbeat, Gamepad, Command, Telemetry)
- `macds/client.py` – network threads: discovery, heartbeats, gamepads, command acks, robot state
- `macds/controllers.py` – controller reading, START+A/B assignment, deadzone, rumble
- `macds/app.py` – window and main loop
- `macds/timer.py` – practice timer and its beeps
- `macds/macos.py` – stops App Nap from throttling the app when it's in the background
