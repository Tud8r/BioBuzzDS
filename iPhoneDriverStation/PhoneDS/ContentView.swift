import SwiftUI

private let panel = Color(white: 0.13)
private let panel2 = Color(white: 0.18)

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.verticalSizeClass) private var vSize
    @State private var showSettings = false
    @State private var showOpModes = false

    var body: some View {
        ZStack(alignment: .bottom) {
            if vSize == .compact {   // iPhone in landscape: two columns
                HStack(alignment: .top, spacing: 12) {
                    ScrollView { VStack(spacing: 12) { header; banners; controls; TimerCard() } }
                    ScrollView { VStack(spacing: 12) { gamepads; TelemetryCard(); LogCard() } }
                }
                .padding(.horizontal, 12)
            } else {
                ScrollView {
                    VStack(spacing: 12) {
                        header; banners; controls; TimerCard(); gamepads; TelemetryCard(); LogCard()
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 24)
                }
            }
            if model.showToast {
                Text(model.status.toast)
                    .font(.subheadline)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(Capsule().fill(panel2))
                    .padding(.bottom, 20)
                    .transition(.opacity)
            }
        }
        .background(Color(white: 0.07).ignoresSafeArea())
        .animation(.default, value: model.showToast)
        .sheet(isPresented: $showSettings) { SettingsView() }
        .sheet(isPresented: $showOpModes) { OpModePicker() }
        .onChange(of: scenePhase, initial: true) { _, phase in model.scenePhaseChanged(phase) }
    }

    // MARK: header

    private var header: some View {
        let st = model.status
        return HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("BioBuzz DS").font(.headline)
                HStack(spacing: 6) {
                    Circle().fill(connectionColor).frame(width: 9, height: 9)
                    Text(connectionText).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if st.connected {
                VStack(alignment: .trailing, spacing: 3) {
                    let (label, color): (String, Color) =
                        st.robotState == 4 ? ("E-STOP", .red)
                        : st.opModeRunning ? ("RUNNING", .green)
                        : st.opModeActive ? ("INIT", .blue)
                        : ("IDLE", .gray)
                    Text(label)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Capsule().fill(color.opacity(0.35)))
                    if !st.battery.isEmpty { BatteryView(status: st) }
                }
            }
            Button { showSettings = true } label: {
                Image(systemName: "gearshape.fill").font(.title3)
            }
            .accessibilityLabel("Settings")
        }
        .padding(.top, 8)
    }

    private var connectionColor: Color {
        let st = model.status
        if st.connected { return .green }
        if st.anotherDSConnected || !st.protocolMismatch.isEmpty || !st.error.isEmpty { return .red }
        return .orange
    }

    private var connectionText: String {
        let st = model.status
        if st.connected {
            let name = model.demoMode ? "Demo robot" : "Connected"
            return st.pingMs.map { "\(name) · \(Int($0.rounded())) ms" } ?? name
        }
        if model.demoMode { return "Starting the demo robot" }
        if st.anotherDSConnected { return "Another DS is connected" }
        if !model.onRobotNetwork { return "Not on a robot's Wi-Fi" }
        return "Waiting for robot at \(model.robotAddress)"
    }

    // MARK: banners

    @ViewBuilder private var banners: some View {
        let st = model.status
        if !st.error.isEmpty { Banner(text: st.error, color: .red, icon: "xmark.octagon.fill") }
        if !st.protocolMismatch.isEmpty { Banner(text: st.protocolMismatch, color: .red, icon: "xmark.octagon.fill") }
        let tryDemo = (label: "Try the demo robot", run: { model.demoMode = true })
        if model.demoMode {
            Banner(text: "Demo robot: a pretend robot inside the app, for trying BioBuzz DS. Nothing is sent to a "
                   + "real robot.", color: .purple, icon: "sparkles",
                   action: (label: "Turn off the demo", run: { model.demoMode = false }))
        } else if st.anotherDSConnected {
            Banner(text: "Another Driver Station is connected to the robot. Close the DS app on the Driver Hub or phone; "
                   + "this app takes over a few seconds later.", color: .orange, icon: "exclamationmark.triangle.fill")
        } else if !model.onRobotNetwork && !st.connected {
            Banner(text: "This iPhone isn't on a robot's Wi-Fi. In Settings › Wi-Fi, join the Control Hub's network "
                   + "(e.g. 1234-RC) or the phone Robot Controller's (DIRECT-…). The app finds the robot by itself.",
                   color: .gray, icon: "wifi.exclamationmark", action: tryDemo)
        } else if model.waitingTooLong {
            Banner(text: "No answer from the robot at \(model.robotAddress). Join the robot's Wi-Fi and check that "
                   + "Settings › Privacy & Security › Local Network › BioBuzz DS is on."
                   + (st.sendError.isEmpty ? "" : "\nNetwork: \(st.sendError)"),
                   color: .gray, icon: "wifi.exclamationmark", action: tryDemo)
        }
        if !st.systemError.isEmpty { Banner(text: st.systemError, color: .red, icon: "exclamationmark.octagon.fill") }
        if !st.systemWarning.isEmpty { Banner(text: st.systemWarning, color: .yellow, icon: "exclamationmark.triangle.fill") }
    }

    // MARK: OpMode + INIT / START / STOP

    private var controls: some View {
        let st = model.status
        let action = model.primaryAction
        let caption = st.opModeActive ? (st.opModeRunning ? "Running" : "Initialized") : "OpMode"
        let name = st.opModeActive ? st.activeOpMode : (model.selected ?? "Select an OpMode")
        let showStop = st.connected && st.opModeActive && !st.opModeRunning
        return VStack(alignment: .leading, spacing: 12) {
            Button { showOpModes = true } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(caption).font(.caption).foregroundStyle(.secondary)
                        Text(name).font(.title3.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.6)
                    }
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down").foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!st.connected || st.opModeRunning)

            HStack(spacing: 10) {
                BigButton(label: action.label, color: action.color, enabled: action.enabled) { model.perform(action) }
                if showStop {
                    BigButton(label: "STOP", color: .red, enabled: true) { model.stopOpMode() }
                        .frame(maxWidth: 120)
                }
            }
        }
        .card()
    }

    // MARK: gamepads

    private var gamepads: some View {
        VStack(spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                GamepadCard(user: 1)
                GamepadCard(user: 2)
            }
            if model.pads.isEmpty {
                Text("No controller connected. Pair a PS4, PS5 or Xbox controller in iPhone Settings › Bluetooth.")
                    .font(.footnote).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
            }
        }
    }
}

// MARK: - Pieces

/// The robot's battery, colored by charge: green, yellow when it's getting low, red when it needs charging.
private struct BatteryView: View {
    let status: RobotStatus

    var body: some View {
        if let v = status.batteryVolts {
            let (symbol, color) = Self.look(v)
            HStack(spacing: 5) {
                Image(systemName: symbol)
                Text(String(format: "%.2f V", v)).monospacedDigit()
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Capsule().fill(color.opacity(0.18)))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(String(format: "Robot battery %.2f volts", v))
        } else {
            Label(status.battery, systemImage: "battery.0percent")   // e.g. "No voltage sensor"
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    /// FTC 12 V batteries read about 13–14 V when charged and should be swapped below 12 V.
    static func look(_ v: Double) -> (symbol: String, color: Color) {
        switch v {
        case 13...: ("battery.100percent", .green)
        case 12.5..<13: ("battery.75percent", .green)
        case 12..<12.5: ("battery.50percent", .yellow)
        case 11.5..<12: ("battery.25percent", .red)
        default: ("battery.0percent", .red)
        }
    }
}

private struct Banner: View {
    let text: String
    let color: Color
    let icon: String
    var action: (label: String, run: () -> Void)?

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).foregroundStyle(color)
            VStack(alignment: .leading, spacing: 8) {
                Text(text).font(.footnote).frame(maxWidth: .infinity, alignment: .leading)
                if let action {
                    Button(action.label, action: action.run)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .tint(color == .gray ? .accentColor : color)
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(color.opacity(0.18)))
    }
}

private struct BigButton: View {
    let label: String
    let color: Color
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            action()
        } label: {
            Text(label)
                .font(.title2.weight(.bold))
                .frame(maxWidth: .infinity, minHeight: 64)
                .foregroundStyle(.white)
                .background(RoundedRectangle(cornerRadius: 14).fill(color.opacity(enabled ? 0.9 : 0.25)))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }
}

extension View {
    func card() -> some View {
        padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16).fill(panel))
    }
}

// MARK: - Practice timer

private struct TimerCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let t = model.timer
        HStack(spacing: 10) {
            TimelineView(.animation(minimumInterval: 0.1, paused: !(t.running || t.finished))) { _ in
                let now = Clock.continuous()
                let left = t.remaining(now)
                VStack(alignment: .leading, spacing: 0) {
                    Text(formatTime(left))
                        .font(.system(size: 44, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(color(left: left, now: now))
                    Text(t.finished ? "time's up" : t.paused ? "paused" : t.running ? "practice timer" : "practice timer")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button(t.running ? "Pause" : t.paused ? "Resume" : "Start") { model.toggleTimer() }
                .buttonStyle(.borderedProminent)
                .tint(t.running ? .gray : .blue)
                .controlSize(.large)
            Button("Reset") { model.resetTimer() }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .disabled(t.idle)
        }
        .card()
    }

    private func color(left: Double, now: Double) -> Color {
        let t = model.timer
        if t.finished {
            let blink = now - (t.finishedAt ?? now) < 10 && Int(now * 2) % 2 == 1
            return blink ? .secondary : .red
        }
        if t.running {
            if left <= 10 { return .red }
            if left <= t.warnAt { return .yellow }
            return .primary
        }
        return t.paused ? .primary : .secondary
    }
}

// MARK: - Gamepads

private struct GamepadCard: View {
    @Environment(AppModel.self) private var model
    let user: Int

    var body: some View {
        let pad = model.pads.first { $0.user == user }
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("gamepad\(user)").font(.headline)
                Spacer()
                Menu {
                    if model.pads.isEmpty {
                        Text("No controllers connected")
                    }
                    ForEach(model.pads) { p in
                        Button {
                            model.assign(user, p.id)
                        } label: {
                            if p.user == user { Label(p.name, systemImage: "checkmark") } else { Text(p.name) }
                        }
                    }
                    if pad != nil {
                        Divider()
                        Button("Unassign", role: .destructive) { model.unassign(user) }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.title3)
                }
            }
            if let pad {
                Text(pad.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                GamepadStateView(s: pad.state, ps: pad.isPlayStation)
            } else {
                Text("Hold START + \(user == 1 ? "A" : "B")").font(.subheadline)
                Text("on a controller, or tap \(Image(systemName: "ellipsis.circle"))")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 16).fill(panel))
    }
}

private struct GamepadStateView: View {
    let s: GamepadState
    let ps: Bool

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                StickView(x: s.leftStickX, y: s.leftStickY, pressed: s[.leftStickButton])
                VStack(spacing: 6) {
                    TriggerBar(label: ps ? "L2" : "LT", value: s.leftTrigger)
                    TriggerBar(label: ps ? "R2" : "RT", value: s.rightTrigger)
                }
                StickView(x: s.rightStickX, y: s.rightStickY, pressed: s[.rightStickButton])
            }
            let cols = Array(repeating: GridItem(.flexible(), spacing: 3), count: 6)
            LazyVGrid(columns: cols, spacing: 3) {
                chip(ps ? .symbol("xmark") : .text("A"), s[.a])
                chip(ps ? .symbol("circle") : .text("B"), s[.b])
                chip(ps ? .symbol("square") : .text("X"), s[.x])
                chip(ps ? .symbol("triangle") : .text("Y"), s[.y])
                chip(.text(ps ? "L1" : "LB"), s[.leftBumper])
                chip(.text(ps ? "R1" : "RB"), s[.rightBumper])
                chip(.symbol("arrowtriangle.up.fill"), s[.dpadUp])
                chip(.symbol("arrowtriangle.down.fill"), s[.dpadDown])
                chip(.symbol("arrowtriangle.left.fill"), s[.dpadLeft])
                chip(.symbol("arrowtriangle.right.fill"), s[.dpadRight])
                chip(.text(ps ? "OPT" : "STA"), s[.start])
                chip(.text(ps ? "SHR" : "BCK"), s[.back])
            }
        }
    }

    private enum ChipLabel { case text(String), symbol(String) }

    private func chip(_ label: ChipLabel, _ on: Bool) -> some View {
        Group {
            switch label {
            case .text(let t): Text(t).font(.system(size: 10, weight: .bold)).lineLimit(1).minimumScaleFactor(0.6)
            case .symbol(let n): Image(systemName: n).font(.system(size: 9, weight: .bold))
            }
        }
        .frame(maxWidth: .infinity, minHeight: 20)
        .foregroundStyle(on ? Color.black : Color.secondary)
        .background(RoundedRectangle(cornerRadius: 5).fill(on ? Color.yellow : panel2))
    }
}

private struct StickView: View {
    let x: Float
    let y: Float
    let pressed: Bool

    var body: some View {
        let size: CGFloat = 44
        ZStack {
            Circle().stroke(Color.secondary.opacity(0.5), lineWidth: 1.5)
            Circle()
                .fill(pressed ? Color.yellow : Color.primary)
                .frame(width: pressed ? 14 : 10, height: pressed ? 14 : 10)
                .offset(x: CGFloat(x) * (size / 2 - 6), y: CGFloat(y) * (size / 2 - 6))
        }
        .frame(width: size, height: size)
    }
}

private struct TriggerBar: View {
    let label: String
    let value: Float

    var body: some View {
        HStack(spacing: 4) {
            Text(label).font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary).frame(width: 16)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(panel2)
                    Capsule().fill(Color.yellow).frame(width: g.size.width * CGFloat(value))
                }
            }
            .frame(height: 8)
        }
    }
}

// MARK: - Telemetry and log

private struct TelemetryCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let lines = model.status.telemetryLines
        VStack(alignment: .leading, spacing: 6) {
            Text("Telemetry").font(.headline)
            if lines.isEmpty {
                Text("No telemetry").font(.footnote).foregroundStyle(.secondary)
            } else {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(.system(.footnote, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .textSelection(.enabled)
        .card()
    }
}

private struct LogCard: View {
    @Environment(AppModel.self) private var model
    @State private var expanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 3) {
                ForEach(Array(model.log.suffix(60).reversed().enumerated()), id: \.offset) { _, line in
                    Text(line).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.top, 6)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text("Log").font(.headline).foregroundStyle(.primary)
                Text(model.log.last ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .tint(.secondary)
        .card()
    }
}

// MARK: - OpMode picker

private struct OpModePicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            List {
                Picker("Type", selection: $model.tab) {
                    ForEach(model.tabs, id: \.flavor) { Text($0.label).tag($0.flavor) }
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)

                let ops = model.visibleOpModes
                if ops.isEmpty {
                    Text(model.status.opModes.isEmpty ? "Waiting for the OpMode list from the robot"
                                                      : "No OpModes of this type")
                        .foregroundStyle(.secondary)
                }
                ForEach(groups(ops), id: \.0) { group, items in
                    Section {
                        ForEach(items) { op in
                            Button {
                                model.selected = op.name
                                dismiss()
                            } label: {
                                HStack {
                                    Text(op.name).foregroundStyle(.primary)
                                    Spacer()
                                    if op.name == (model.selected ?? "") {
                                        Image(systemName: "checkmark").foregroundStyle(.tint)
                                    }
                                }
                            }
                        }
                    } header: {
                        if !group.isEmpty { Text(group) }
                    }
                }
            }
            .navigationTitle("Select OpMode")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button { model.refreshOpModes() } label: { Image(systemName: "arrow.clockwise") }
                        .accessibilityLabel("Reload OpMode list")
                }
            }
        }
        .presentationDetents([.medium, .large])
        .preferredColorScheme(.dark)
    }

    private func groups(_ ops: [OpModeInfo]) -> [(String, [OpModeInfo])] {
        var out: [(String, [OpModeInfo])] = []
        for op in ops {
            if let i = out.firstIndex(where: { $0.0 == op.group }) { out[i].1.append(op) } else { out.append((op.group, [op])) }
        }
        return out
    }
}

// MARK: - Settings

private struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            Form {
                Section {
                    Toggle("Find the robot automatically", isOn: $model.autoAddress)
                    if model.autoAddress {
                        LabeledContent("Address", value: model.onRobotNetwork ? model.robotAddress : "Join the robot's Wi-Fi")
                    } else {
                        TextField("Robot address", text: $address)
                            .keyboardType(.numbersAndPunctuation)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .onSubmit { model.setManualAddress(address) }
                    }
                } header: {
                    Text("Robot")
                } footer: {
                    Text((model.autoAddress
                          ? "Uses 192.168.43.1 on a Control Hub's Wi-Fi and 192.168.49.1 on a phone Robot Controller's. "
                          : "For example 192.168.43.1, or 127.0.0.1:20990 for the fake robot. ")
                         + "The robot accepts one Driver Station at a time: close the DS app on the Driver Hub "
                         + "or phone first.")
                }

                Section {
                    Toggle("Demo robot", isOn: $model.demoMode)
                } footer: {
                    Text("A pretend robot inside the app, for trying BioBuzz DS without a robot. It has a few "
                         + "OpModes, shows your controller in telemetry and rumbles it when you press B. Nothing is "
                         + "sent to a real robot.")
                }

                Section("Controllers") {
                    VStack(alignment: .leading) {
                        Text("Joystick deadzone: \(model.deadzone, specifier: "%.2f")")
                        Slider(value: $model.deadzone, in: 0...0.3, step: 0.01)
                    }
                    Toggle("Make the first controller gamepad1", isOn: $model.autoAssign)
                }

                Section {
                    Stepper("Length: \(formatTime(Double(model.timerSeconds)))", value: $model.timerSeconds,
                            in: 10...600, step: 10)
                    HStack {
                        ForEach([30, 120, 150], id: \.self) { s in
                            Button(formatTime(Double(s))) { model.timerSeconds = s }
                                .buttonStyle(.bordered)
                                .tint(model.timerSeconds == s ? .blue : .gray)
                        }
                    }
                } header: {
                    Text("Practice timer")
                } footer: {
                    Text("Beeps and rumbles at 0:30 and 0:00. It never starts or stops the robot.")
                }

                Section {
                    LabeledContent("Robot SDK", value: model.status.rcSDK.isEmpty ? "–" : model.status.rcSDK)
                    LabeledContent("Protocol", value: "Robocol v\(Robocol.version) (SDK 12.0)")
                } header: {
                    Text("About")
                } footer: {
                    Text("Unofficial app, not made or endorsed by FIRST. For practice only: competitions require the "
                         + "official FTC Driver Station. "
                         + "Leaving the app stops the running OpMode.")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        if !model.autoAddress { model.setManualAddress(address) }
                        dismiss()
                    }
                }
            }
        }
        .onAppear { address = model.manualAddress }
        .onDisappear { if !model.autoAddress { model.setManualAddress(address) } }   // swiping the sheet away saves too
        .preferredColorScheme(.dark)
    }
}
