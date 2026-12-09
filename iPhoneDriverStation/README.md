# iPhone Driver Station (BioBuzz DS)

Drive the robot from an iPhone with a Bluetooth controller (PS5 DualSense, PS4 DualShock, Xbox),
without the Driver Station phone or Driver Hub. It's the iPhone version of
[MacDriverStation](../MacDriverStation/README.md) and speaks the same protocol (Robocol, UDP port
20884), so the robot sees a normal Driver Station. You don't change any robot code:
`gamepad1`/`gamepad2`, INIT / START / STOP, telemetry and `gamepad.rumble()` work as usual.

> **Unofficial and for practice only.** Not made or endorsed by *FIRST*. Competitions require the
> official Driver Station on a legal device.

## Install it on your iPhone

You need a Mac with Xcode 16 or newer, a free Apple ID and an iPhone with iOS 17 or newer. A paid
developer account isn't needed.

1. Open `iPhoneDriverStation/PhoneDS.xcodeproj` in Xcode.
2. **Xcode › Settings › Accounts:** click **+** and add your Apple ID.
3. Click the **PhoneDS** project, then the **PhoneDS** target › **Signing & Capabilities**:
   - Set **Team** to your "(Personal Team)".
   - Change **Bundle Identifier** from `com.biobuzz.phoneds` to something only you use, e.g.
     `com.yourteamname.phoneds`. Bundle identifiers are unique across all Apple accounts, and
     `com.biobuzz.phoneds` is already taken.
4. Connect the iPhone with a cable, unlock it and tap **Trust**.
5. On the iPhone, turn on **Settings › Privacy & Security › Developer Mode**. The iPhone restarts.
6. In Xcode, pick your iPhone as the run destination at the top of the window and press **Run** (⌘R).
7. The first time, iOS blocks the app as an "Untrusted Developer". Go to **Settings › General ›
   VPN & Device Management**, tap your Apple ID and tap **Trust**. Then open the app.

With a free Apple ID the app stops opening after **7 days**. Connect the iPhone and press Run in
Xcode again to renew it.

**After every install or renewal, open the app once with internet** (home Wi-Fi or mobile data)
before you join the robot's Wi-Fi. iOS checks your developer certificate online the first time the
app opens. On the robot's Wi-Fi, which has no internet, it says "Unable to Verify App" instead.

## Use it

1. Turn off the Driver Station phone or Driver Hub, or close the DS app. The robot accepts only
   one Driver Station at a time. If the DS is still connected, the app shows
   "Another Driver Station is connected".
2. On the iPhone, join the robot's Wi-Fi (the Control Hub network, e.g. `1234-RC`). iOS says
   "No Internet Connection"; that's fine, stay on it.
3. Pair the controller in **Settings › Bluetooth**:
   - **PS5 DualSense:** hold **PS + Create** until the light bar flashes.
   - **PS4 DualShock:** hold **PS + Share** until the light bar flashes.
   - **Xbox:** hold the pairing button on top until the Xbox logo flashes fast.
4. Open **BioBuzz DS**. When iOS asks to find devices on your local network, tap **Allow**: the
   app can't reach the robot without it. If you tapped Don't Allow, turn it on in
   **Settings › Privacy & Security › Local Network › BioBuzz DS**.
5. Hold **START + A** on the controller to make it `gamepad1`, or **START + B** for `gamepad2`,
   the same as on the real DS. On PlayStation controllers START is the **Options** button.
   You can also tap **⋯** on a gamepad card and pick the controller.
6. Tap the OpMode name to pick an OpMode, then press **INIT**, then **START**. Press **STOP** to
   stop it.

The app finds the robot by itself from the Wi-Fi network the iPhone is on: `192.168.43.1` on a
Control Hub's Wi-Fi, `192.168.49.1` on a phone Robot Controller's Wi-Fi Direct network (`DIRECT-…`).
If the iPhone isn't on either, the app says "Not on a robot's Wi-Fi".

The app works in portrait and landscape. The screen stays on while the app is open.

### Practice timer

A 2:00 countdown that works like the iPhone's Timer. Use **Start**, **Pause**/**Resume** and
**Reset**. Start it whenever you begin practising a TeleOp. It's completely separate from the
robot: it never starts or stops an OpMode, and starting or stopping an OpMode doesn't affect it.

- **Cues:** a beep when you start it. With 30 s left, a double beep, a buzz on the phone and a short
  controller rumble, and the clock turns yellow. In the last 10 s the clock is red.
- **At 0:00:** a long tone, a buzz and a longer rumble, and the clock flashes. The robot keeps running.
- The beeps play even with the silent switch on, and don't stop your music.
- Change the length in **Settings** (0:30, 2:00 and 2:30 presets).

## Safety behaviour

- **Leaving the app stops the OpMode.** iOS pauses apps that aren't on screen, so when you go to
  the Home Screen, switch apps or lock the phone, the app stops the running OpMode and sends
  neutral gamepads first. An incoming call can do the same, so turn on Do Not Disturb while driving.
- **The app freezes or loses Wi-Fi:** the robot stops the OpMode after 2 s without packets. This is
  the SDK's own Driver Station timeout.
- **The app stalls for over 250 ms:** the robot gets neutral gamepads instead of the last stick
  position.
- **A controller disconnects:** the robot gets neutral input for 1 s, then nothing.

## Try it without a robot

Tap **Try the demo robot** on the "Not on a robot's Wi-Fi" banner, or turn on **Settings › Demo
robot**. A pretend robot runs inside the app: it has a few OpModes, answers INIT/START/STOP, shows
your controller's values and the drive motor powers as telemetry, and rumbles gamepad1 when you
press B while a TeleOp runs. Nothing is sent to a real robot. App Review uses it to test the app.

To test against a robot outside the app, `Tests/fake_robot.py` does the same from a Mac:

```bash
../MacDriverStation/.venv/bin/python Tests/fake_robot.py
```

In the app's Settings, turn off **Find the robot automatically** and set the robot address to
`<your Mac's IP>:20990`, with the iPhone on the same Wi-Fi as the Mac. In the Simulator use `127.0.0.1:20990`. If the Mac Driver Station is
running at the same time, it holds port 20884, so give the Simulator app another local port:

```bash
xcrun simctl spawn booted defaults write com.biobuzz.phoneds localPort -int 20992
```

## Not supported

The autonomous 30 s timer, gamepad LED effects, touchpad finger positions, hardware
configuration, Program & Manage and firmware updates. Use the real DS for those.

## Tests

Run from `iPhoneDriverStation/`. They reuse the Mac app's Python environment and SDK harness.

```bash
../MacDriverStation/.venv/bin/python -m unittest discover -s Tests -v
```

- `Tests/test_swift_wire.py` builds `Tests/wirecli` around `PhoneDS/Robocol.swift` and checks every
  packet byte-for-byte against the real FTC SDK classes, both ways. **Rerun it after updating the
  FTC SDK:** if it fails, the protocol changed.
- `Tests/test_swift_client.py` runs `PhoneDS/DriverStationClient.swift` against a fake robot,
  with the same scenarios as the Mac client's test, and against the demo robot.

## Files

- `PhoneDS/Robocol.swift` – packet formats (PeerDiscovery, Heartbeat, Gamepad, Command, Telemetry)
- `PhoneDS/DriverStationClient.swift` – network threads: discovery, heartbeats, gamepads, command acks
- `PhoneDS/Controllers.swift` – controller reading, START+A/B assignment, deadzone, rumble
- `PhoneDS/PracticeTimer.swift` – practice timer and its beeps
- `PhoneDS/DemoRobot.swift` – the demo robot: a pretend Robot Controller inside the app
- `PhoneDS/AppModel.swift` – ties it together; runs every screen refresh
- `PhoneDS/ContentView.swift` – the screens
- `PhoneDS/PrivacyInfo.xcprivacy` – privacy manifest for the App Store
- `Tools/make_icon.swift` – draws the app icon

To publish the app on TestFlight or the App Store, follow [APP_STORE.md](APP_STORE.md).
