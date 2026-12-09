# BioBuzz DS

Drive your FTC robot from a **Mac** or an **iPhone** with a game controller, without the Driver
Station phone or Driver Hub. Made for practice sessions: open the app, connect a controller and
drive.

> [!IMPORTANT]
> **Unofficial and for practice only.** BioBuzz DS is not made, endorsed or supported by *FIRST*.
> It isn't legal at competitions: there, use the official Driver Station on a Driver Hub or a legal
> Android phone, and don't connect BioBuzz DS to robots at events.

<p align="center"><img src="docs/iphone.png" width="320" alt="BioBuzz DS on an iPhone, running a TeleOp with telemetry"></p>

## What it does

BioBuzz DS speaks the same network protocol as the official Driver Station app, so the robot sees
a normal Driver Station. You don't change any robot code.

- `gamepad1` and `gamepad2`, assigned with **START + A** and **START + B** like on the real DS
- INIT, START and STOP, with the TeleOp and Autonomous OpMode lists from your robot
- Telemetry, battery voltage and ping
- `gamepad.rumble()` on the controller
- A 2:00 practice timer with beeps at 0:30 and 0:00. It never starts or stops the robot.
- PS5 DualSense, PS4 DualShock, Xbox and most other controllers
- On the iPhone, a demo robot inside the app, to try it without a robot

## Mac or iPhone?

| | [Mac Driver Station](MacDriverStation/README.md) | [iPhone Driver Station](iPhoneDriverStation/README.md) |
| --- | --- | --- |
| Runs on | Any Mac with Python 3.10 or newer | iPhone with iOS 17 or newer |
| Install | Run `./run.sh` | Build it with Xcode on a Mac, using a free Apple ID |
| Renewing | Never needed | Every 7 days with a free Apple ID: press Run in Xcode again |

## Quick start on a Mac

Download or clone this repository, then:

```bash
cd BioBuzzDS/MacDriverStation
./run.sh
```

1. Turn off the official Driver Station. The robot accepts only one Driver Station at a time.
2. Connect the Mac to the robot's Wi-Fi (the Control Hub network, e.g. `1234-RC`).
3. Connect a controller and hold **START + A** to make it `gamepad1`.
4. Pick an OpMode, press **INIT**, then **START**.

For the iPhone, follow [the iPhone guide](iPhoneDriverStation/README.md). To publish it on
TestFlight or the App Store, see [APP_STORE.md](iPhoneDriverStation/APP_STORE.md).

## Compatibility

- **FTC SDK:** tested with SDK **12.0** (Driver Station protocol version 124). *FIRST* changes the
  protocol in some SDK releases. If your robot's SDK uses a different version, the app shows
  "Robot uses Robocol vX" and doesn't connect. Please
  [open an issue](../../issues) with your SDK version.
- **Robot Controller:** REV Control Hub (`192.168.43.1`) or an Android phone Robot Controller over
  Wi-Fi Direct (`192.168.49.1`). The iPhone app finds either one by itself; on the Mac, use
  `./run.sh --robot 192.168.49.1` for a phone Robot Controller.

## Safety

Put the robot on blocks the first time you try it.

- **The app freezes, quits or loses Wi-Fi:** the robot stops the OpMode after 2 s without packets.
  This is the SDK's own Driver Station timeout.
- **The app stalls for over 250 ms:** the robot gets neutral gamepads instead of the last stick
  position.
- **A controller disconnects:** the robot gets neutral input.
- **Quitting the Mac app, or leaving the iPhone app,** stops the running OpMode.

## Not supported

The autonomous 30 s timer, gamepad LED effects, touchpad finger positions, hardware configuration,
Program & Manage and firmware updates. Use the official Driver Station for those.

## Bugs and contributions

When you report a bug, include:

- Which app you used: Mac or iPhone.
- Your robot's FTC SDK version.
- Your controller.
- What happened.

Before a pull request, run the tests described in each app's README. They compare every packet
with the real SDK classes. [UPDATING.md](UPDATING.md) explains what to do when *FIRST* releases a
new SDK.

## Privacy

BioBuzz DS collects no data. See the [privacy policy](PRIVACY.md).

## License

[MIT](LICENSE). The software comes with no warranty: you use it at your own risk.

*FIRST*® and *FIRST*® Tech Challenge (FTC®) are registered trademarks of *FIRST* (For Inspiration and
Recognition of Science and Technology), which is not involved with this project.

Made by FTC team BioBuzz.
