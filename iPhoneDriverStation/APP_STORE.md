# Publishing BioBuzz DS on the App Store

This explains how to put the iPhone app on TestFlight or the App Store. Everything in the project
that Apple checks is already done:

- **Privacy manifest** (`PhoneDS/PrivacyInfo.xcprivacy`): no tracking and no data collected. It
  declares the two "required reason" APIs the app uses: `UserDefaults` for its own settings, and
  the system uptime clock for ping and the timer.
- **No export compliance question:** `ITSAppUsesNonExemptEncryption` is `NO` in `Info.plist`.
- **A demo robot for App Review:** reviewers don't have a robot, so they can use the pretend robot
  inside the app (the **Try the demo robot** button, or **Settings › Demo robot**).
- **App icon:** 1024 × 1024, in `PhoneDS/Assets.xcassets`.
- **Screenshots:** `docs/appstore/` at the top of the BioBuzzDS repository. The `iphone-*.png`
  files (1290 × 2796) go in the 6.9" iPhone slot, and the `ipad-*.png` files (2064 × 2752) in the
  13" iPad slot.

## What you need

- **An Apple Developer Program membership**, which costs $99 a year at
  [developer.apple.com/programs](https://developer.apple.com/programs/). The person who enrolls must
  be 18 or older. A school or team can enroll as an organization; that needs a free D-U-N-S
  number. Schools and nonprofits can ask Apple to waive the fee. The App Store shows the enrolled
  person's or organization's name as the developer.
- **A privacy policy link and a support link.** If the repository is on GitHub, use
  `https://github.com/<you>/BioBuzzDS/blob/main/PRIVACY.md` and
  `https://github.com/<you>/BioBuzzDS/issues`.

## Upload a build

1. In Xcode, open **Settings › Accounts** and sign in with the Apple ID of the paid membership.
2. Click the **PhoneDS** project, then the **PhoneDS** target › **Signing & Capabilities**. Set
   **Team** to the paid team, not a "(Personal Team)".
3. In [App Store Connect](https://appstoreconnect.apple.com), open **Apps**, click **+** and
   choose **New App**:
   - **Platform:** iOS
   - **Name:** BioBuzz DS
   - **Primary language:** English (U.S.)
   - **Bundle ID:** the one from step 2
   - **SKU:** `biobuzz-ds`

   If the bundle ID or the name is taken, pick another, e.g. `com.yourteam.biobuzzds`, and use the
   same bundle ID in Xcode.
4. In Xcode, set the run destination at the top of the window to **Any iOS Device (arm64)**.
   Choose **Product › Archive**.
5. When the Organizer window opens, choose **Distribute App › App Store Connect › Distribute**.
   The build shows up in App Store Connect after about 15 minutes.

Each upload needs a higher build number: raise **Build** under the target's **General › Identity**
(1, 2, 3, …). Raise **Version** (1.0, 1.1, …) when you release a new version on the App Store.

## Share it with TestFlight (optional)

TestFlight lets up to 10,000 people install the app from one public link, before it's on the App
Store. Each build works for 90 days.

1. In App Store Connect, open the app's **TestFlight** tab.
2. Under **External Testing**, click **+** to make a group, then add the build.
3. Fill in **What to Test** and the review notes below. Then submit it for Beta App Review, which
   usually takes about a day.
4. Once Apple approves it, turn on **Public Link** for the group and share the link.

## Submit to the App Store

In the app's **App Store** tab, fill in version 1.0 with the texts below, pick the build, and click
**Add for Review**, then **Submit for Review**. Review usually takes 1–2 days.

- **App Privacy:** choose **Data Not Collected**.
- **Age Rating:** answer "None" or "No" to every question. The result is 4+.
- **Pricing:** Free.
- **Category:** Utilities (primary), Education (secondary).
- **App Review Information:** turn off "Sign-in required". Give a contact name, phone number and
  email address.

To ship on iPhone only, without iPad screenshots: in the target's **General › Supported
Destinations**, remove iPad before you archive.

### Texts to paste

**Subtitle** (30 characters at most)

```text
Practice robot driver station
```

**Promotional text**

```text
Practice driving your robot with an iPhone and a game controller. Try it right away with the built-in demo robot.
```

**Description**

```text
Drive your team's robot from an iPhone or iPad with a game controller, without a Driver Station phone or Driver Hub. Made for practice sessions: open the app, connect a controller and drive.

BioBuzz DS works with FIRST® Tech Challenge robots running FTC SDK 12.0 on a REV Control Hub or an Android phone Robot Controller. It speaks the same network protocol as the official Driver Station, so you don't change any robot code.

• gamepad1 and gamepad2, assigned with START + A and START + B
• INIT, START and STOP, with the TeleOp and Autonomous OpModes from your robot
• Telemetry, battery voltage and ping
• Controller rumble from your OpModes
• Finds the robot by itself when you join its Wi-Fi
• A practice timer with beeps and rumbles at 0:30 and 0:00. It never starts or stops the robot.
• Works with PlayStation, Xbox and other game controllers
• A demo robot inside the app, to try everything without a robot

Safety: if the app stops or loses Wi-Fi, the robot stops the OpMode after 2 seconds. Leaving the app stops the running OpMode.

Unofficial and for practice only. BioBuzz DS is not made, endorsed or supported by FIRST. It isn't legal at competitions: there, use the official Driver Station.

FIRST® and FIRST® Tech Challenge are registered trademarks of FIRST (For Inspiration and Recognition of Science and Technology), which is not involved with this app. PlayStation and Xbox are trademarks of their owners.

Made by FTC team BioBuzz. Free and open source.
```

**Keywords** (100 characters at most; Apple rejects trademarks here, so no FTC, PlayStation or Xbox)

```text
robotics,driver station,robot,gamepad,controller,teleop,practice,team,student,STEM,drive
```

**Notes for App Review**

```text
BioBuzz DS is a driver station for student robotics teams (FIRST Tech Challenge robots). Using it normally needs a real robot, so the app includes a demo robot:

1. Open the app. A banner says the iPhone isn't on a robot's Wi-Fi. Tap "Try the demo robot". (It's also in Settings › Demo robot.)
2. Tap "Select an OpMode" and choose "Drive TeleOp".
3. Tap INIT, then START. The telemetry shows the demo robot's status and run time.
4. Optional: pair a game controller (PlayStation, Xbox or MFi) and hold START + A, or tap ⋯ on the gamepad1 card and pick the controller. The telemetry then shows the sticks and drive motor powers, and pressing B rumbles the controller.
5. Tap STOP.

The demo robot runs entirely inside the app; nothing is sent over the network. With a real robot, the app talks to it over the robot's own Wi-Fi network, which has no internet, so it asks for Local Network access. No account or sign-in is needed, and the app collects no data.
```

A short video of the app driving your real robot helps too. Upload it somewhere unlisted and add
the link to the notes.
