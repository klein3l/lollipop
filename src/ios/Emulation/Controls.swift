// Copyright 2026 Lollipop contributors
// Licensed under GPLv3 or any later version.
// Refer to LICENSE.txt.

import CoreMotion
import GameController
import SwiftUI

enum PadButton: Int, CaseIterable, Identifiable {
    case a, b, x, y, up, down, left, right, l, r, start, select, debug, gpio14, zl, zr, home, power

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .gpio14: "GPIO 14"
        case .up: L10n.text("Up")
        case .down: L10n.text("Down")
        case .left: L10n.text("Left")
        case .right: L10n.text("Right")
        case .zl, .zr: String(describing: self).uppercased()
        // These names are printed on the 3DS buttons, as in Android's non-translatable labels.
        case .start: "Start"
        case .select: "Select"
        case .debug, .home, .power: L10n.text(String(describing: self).capitalized)
        default: String(describing: self).uppercased()
        }
    }

    var defaultInput: String? {
        switch self {
        case .a: GCInputButtonB
        case .b: GCInputButtonA
        case .x: GCInputButtonY
        case .y: GCInputButtonX
        case .up: "D-Pad Up"
        case .down: "D-Pad Down"
        case .left: "D-Pad Left"
        case .right: "D-Pad Right"
        case .l: GCInputLeftShoulder
        case .r: GCInputRightShoulder
        case .zl: GCInputLeftTrigger
        case .zr: GCInputRightTrigger
        case .start: GCInputButtonMenu
        case .select: GCInputButtonOptions
        case .home: GCInputButtonHome
        default: nil
        }
    }
}

extension GamepadInput {
    var source: String {
        switch self {
        case .a: GCInputButtonA
        case .b: GCInputButtonB
        case .x: GCInputButtonX
        case .y: GCInputButtonY
        case .up: "D-Pad Up"
        case .down: "D-Pad Down"
        case .left: "D-Pad Left"
        case .right: "D-Pad Right"
        case .leftShoulder: GCInputLeftShoulder
        case .rightShoulder: GCInputRightShoulder
        case .leftTrigger: GCInputLeftTrigger
        case .rightTrigger: GCInputRightTrigger
        case .menu: GCInputButtonMenu
        case .options: GCInputButtonOptions
        case .home: GCInputButtonHome
        case .leftStick: GCInputLeftThumbstickButton
        case .rightStick: GCInputRightThumbstickButton
        }
    }
}

private struct ControllerSnapshot: Sendable {
    var pressed = Set<GamepadInput>()
    var sticks: [SIMD2<Float>] = [.zero, .zero]

    init() {}
    init(_ pad: GCExtendedGamepad) {
        pressed = Set(
            GamepadInput.allCases.filter { key in
                switch key {
                case .up: pad.dpad.up.isPressed
                case .down: pad.dpad.down.isPressed
                case .left: pad.dpad.left.isPressed
                case .right: pad.dpad.right.isPressed
                default: pad.buttons[key.source]?.isPressed ?? false
                }
            })
        sticks = [pad.leftThumbstick, pad.rightThumbstick].map {
            let value = SIMD2($0.xAxis.value, $0.yAxis.value)
            return hypotf(value.x, value.y) > 0.12 ? value : .zero
        }
    }
}

@MainActor
final class PlayerInput {
    let core: LPCore
    var touchHaptics = false
    var onHotkey: ((ControllerHotkey, Bool) -> Void)?
    var gameplayEnabled = true {
        didSet {
            guard oldValue != gameplayEnabled else { return }
            if !gameplayEnabled {
                blockedButtons.formUnion(latest.pressed)
                blockedSticks.formUnion([0, 1])
                controllerCombo.removeAll()
                core.motion([0, 0, 0, 0, 0, 0])
                releaseTouch()
            }
            read(latest)
        }
    }
    private var touchButtons = Set<PadButton>()
    private var controllerButtons = Set<PadButton>()
    private var comboButtons = Set<PadButton>()
    private var controllerCombo = Set<PadButton>()
    private var activeButtons = Set<PadButton>()
    private var touchSticks: [Int: SIMD2<Float>] = [:]
    private var physicalSticks: [Int: SIMD2<Float>] = [:]
    private var controller: GCController?
    private var observations: [any NSObjectProtocol] = []
    private let sensors = CMMotionManager()
    private let defaults = UserDefaults.standard
    private let feedback = UISelectionFeedbackGenerator()
    private var hotkeys = ControllerHotkeyConfiguration.load()
    private var router = ControllerHotkeyRouter()
    private var latest = ControllerSnapshot()
    private var blockedButtons = Set<GamepadInput>()
    private var blockedHotkeys = Set<GamepadInput>()
    private var blockedSticks = Set<Int>()
    private var generation = 0
    private var motionGeneration = 0

    init(core: LPCore) { self.core = core }

    func start(motion: Bool) {
        guard observations.isEmpty else { return }
        observations = [Notification.Name.GCControllerDidConnect, .GCControllerDidDisconnect].map {
            name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) {
                [weak self] _ in
                Task { @MainActor in self?.connect() }
            }
        }
        observations.append(
            NotificationCenter.default.addObserver(
                forName: .controllerBindingsChanged, object: nil, queue: .main
            ) { [weak self] _ in Task { @MainActor in self?.refreshBindings() } })
        connect()
        setMotionEnabled(motion)
    }

    func setMotionEnabled(_ motion: Bool) {
        motionGeneration += 1
        sensors.stopDeviceMotionUpdates()
        core.motion([0, 0, 0, 0, 0, 0])
        if motion, sensors.isDeviceMotionAvailable {
            let currentGeneration = motionGeneration
            sensors.deviceMotionUpdateInterval = 1.0 / 60.0
            sensors.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
                guard let data else { return }
                let acceleration = data.userAcceleration
                let gravity = data.gravity
                let rate = data.rotationRate
                let deg = 180 / Double.pi
                Task { @MainActor in
                    guard let self, self.gameplayEnabled,
                        self.motionGeneration == currentGeneration,
                        !self.observations.isEmpty
                    else { return }
                    self.core.motion(
                        [
                            -(acceleration.x + gravity.x), acceleration.z + gravity.z,
                            acceleration.y + gravity.y, -rate.x * deg,
                            rate.z * deg, rate.y * deg,
                        ].map { NSNumber(value: $0) })
                }
            }
        }
    }

    func stop() {
        generation += 1
        motionGeneration += 1
        observations.forEach { NotificationCenter.default.removeObserver($0) }
        observations.removeAll()
        controller?.extendedGamepad?.valueChangedHandler = nil
        controller = nil
        sensors.stopDeviceMotionUpdates()
        core.motion([0, 0, 0, 0, 0, 0])
        touchButtons.removeAll()
        comboButtons.removeAll()
        controllerButtons.removeAll()
        controllerCombo.removeAll()
        router.reset()
        latest = ControllerSnapshot()
        onHotkey = nil
        updateButtons()
        touchSticks.removeAll()
        physicalSticks.removeAll()
        [0, 1].forEach(updateStick)
    }

    func releaseTouch() {
        touchButtons.removeAll()
        comboButtons.removeAll()
        touchSticks.removeAll()
        updateButtons()
        [0, 1].forEach(updateStick)
    }

    func button(_ button: PadButton, pressed: Bool) {
        guard gameplayEnabled || !pressed else { return }
        if pressed {
            if touchButtons.insert(button).inserted { tapFeedback() }
        } else {
            touchButtons.remove(button)
        }
        updateButtons()
    }

    func combo(_ buttons: Set<PadButton>) {
        guard gameplayEnabled || buttons.isEmpty else { return }
        if !buttons.subtracting(comboButtons).isEmpty { tapFeedback() }
        comboButtons = buttons
        updateButtons()
    }

    func dpad(_ buttons: Set<PadButton>) {
        guard gameplayEnabled || buttons.isEmpty else { return }
        if !buttons.subtracting(touchButtons).isEmpty { tapFeedback() }
        touchButtons.subtract([.up, .down, .left, .right])
        touchButtons.formUnion(buttons)
        updateButtons()
    }

    private func tapFeedback() {
        if touchHaptics { feedback.selectionChanged() }
    }

    func stick(_ index: Int, point: SIMD2<Float>?) {
        guard gameplayEnabled || point == nil else { return }
        touchSticks[index] = point
        updateStick(index)
    }

    private func updateButtons() {
        let pressed =
            gameplayEnabled
            ? touchButtons.union(controllerButtons).union(comboButtons).union(controllerCombo) : []
        for value in activeButtons.symmetricDifference(pressed) {
            core.setButton(value.rawValue, pressed: pressed.contains(value))
        }
        activeButtons = pressed
    }

    private func updateStick(_ index: Int) {
        let value = gameplayEnabled ? (touchSticks[index] ?? physicalSticks[index] ?? .zero) : .zero
        core.setStick(index, x: value.x, y: value.y)
    }

    func holdControllerCombo(_ buttons: Set<PadButton>) {
        controllerCombo = gameplayEnabled ? buttons : []
        updateButtons()
    }

    private func refreshBindings() {
        hotkeys = .load()
        router.reset()
        controllerCombo.removeAll()
        blockedButtons.formUnion(latest.pressed)
        blockedHotkeys.formUnion(latest.pressed)
        read(latest)
    }

    private func connect() {
        let next = GCController.controllers().first { $0.extendedGamepad != nil }
        if next !== controller {
            generation += 1
            controller?.extendedGamepad?.valueChangedHandler = nil
            controller = next
            controllerCombo.removeAll()
            router.reset()
            latest = ControllerSnapshot()
            blockedButtons.removeAll()
            blockedHotkeys.removeAll()
            blockedSticks.removeAll()
        }
        guard let pad = controller?.extendedGamepad else {
            controllerButtons.removeAll()
            physicalSticks.removeAll()
            updateButtons()
            [0, 1].forEach(updateStick)
            return
        }
        controller?.handlerQueue = .main
        let generation = generation
        pad.valueChangedHandler = { [weak self] pad, _ in
            let sample = ControllerSnapshot(pad)
            MainActor.assumeIsolated {
                guard let self, self.generation == generation, !self.observations.isEmpty else {
                    return
                }
                self.read(sample)
            }
        }
        read(ControllerSnapshot(pad))
    }

    private func read(_ sample: ControllerSnapshot) {
        latest = sample
        blockedButtons.formIntersection(sample.pressed)
        blockedHotkeys.formIntersection(sample.pressed)
        if !gameplayEnabled { blockedButtons.formUnion(sample.pressed) }
        let transition = router.update(
            pressed: sample.pressed.subtracting(blockedHotkeys), configuration: hotkeys)
        let sources = Set(
            sample.pressed.subtracting(transition.consumed).subtracting(blockedButtons).map(
                \.source))
        let mapping = defaults.dictionary(forKey: "controllerMapping") as? [String: String] ?? [:]
        controllerButtons = Set(
            PadButton.allCases.filter { button in
                guard let key = mapping[String(button.rawValue)] ?? button.defaultInput else {
                    return false
                }
                return sources.contains(key)
            })
        let swap = defaults.bool(forKey: "swapSticks")
        for (index, value) in sample.sticks.enumerated() {
            if value == .zero { blockedSticks.remove(index) }
            physicalSticks[swap ? 1 - index : index] = blockedSticks.contains(index) ? .zero : value
        }
        updateButtons()
        [0, 1].forEach(updateStick)
        transition.ended.forEach { onHotkey?($0, false) }
        transition.began.forEach { onHotkey?($0, true) }
    }
}

struct ControllerSettings: View {
    @State private var controllers = GCController.controllers().map {
        $0.vendorName ?? L10n.text("Controller")
    }
    @State private var mapping =
        UserDefaults.standard.dictionary(forKey: "controllerMapping") as? [String: String] ?? [:]
    @AppStorage("swapSticks") private var swapSticks = false

    private var sources: [(String, String)] {
        [(L10n.text("Unassigned"), "none")] + GamepadInput.allCases.map { ($0.title, $0.source) }
    }

    var body: some View {
        Form {
            Section {
                if controllers.isEmpty {
                    Label("No Controller Connected", systemImage: "gamecontroller")
                }
                ForEach(Array(controllers.enumerated()), id: \.offset) {
                    Label($0.element, systemImage: "gamecontroller.fill")
                }
            } footer: {
                Text(
                    "Pair your controller in iOS Settings. Lollipop uses the first connected extended gamepad."
                )
            }
            Section {
                NavigationLink {
                    ControllerHotkeySettings()
                } label: {
                    Label("Controller Hotkeys", systemImage: "command")
                }
            }
            Section("Analog Sticks") {
                Toggle("Swap Circle Pad and C-Stick", isOn: $swapSticks)
            }
            Section("Button Mapping") {
                ForEach(PadButton.allCases.filter { $0 != .gpio14 && $0 != .debug }) { button in
                    let key = String(button.rawValue)
                    Picker(
                        button.title,
                        selection: Binding(
                            get: { mapping[key] ?? button.defaultInput ?? "none" },
                            set: {
                                mapping[key] = $0
                                UserDefaults.standard.set(mapping, forKey: "controllerMapping")
                                NotificationCenter.default.post(
                                    name: .controllerBindingsChanged, object: nil)
                            }
                        )
                    ) {
                        ForEach(sources, id: \.1) { title, code in Text(title).tag(code)
                        }
                    }
                }
                Button("Restore Default Mapping") {
                    mapping = [:]
                    UserDefaults.standard.removeObject(forKey: "controllerMapping")
                    swapSticks = false
                    NotificationCenter.default.post(name: .controllerBindingsChanged, object: nil)
                }
            }
        }
        .navigationTitle("Controllers")
        .onReceive(NotificationCenter.default.publisher(for: .GCControllerDidConnect)) { _ in
            update()
        }
        .onReceive(NotificationCenter.default.publisher(for: .GCControllerDidDisconnect)) { _ in
            update()
        }
    }

    private func update() {
        controllers = GCController.controllers().map { $0.vendorName ?? L10n.text("Controller") }
    }
}

struct ControllerHotkeySettings: View {
    @State private var configuration = ControllerHotkeyConfiguration.load()
    @State private var reset = false

    var body: some View {
        Form {
            Section {
                Toggle("Enable Controller Hotkeys", isOn: $configuration.enabled)
                Picker(
                    "Hold to Enable",
                    selection: Binding(
                        get: { configuration.modifier?.rawValue ?? "none" },
                        set: { configuration.setModifier(GamepadInput(rawValue: $0)) }
                    )
                ) {
                    Text("No Modifier").tag("none")
                    ForEach(GamepadInput.allCases) { Text($0.title).tag($0.rawValue) }
                }
                .disabled(!configuration.enabled)
            } footer: {
                Text(
                    "Hold the modifier and press a shortcut button. Default: hold Left Stick Click. Shortcut buttons are kept out of the game while the modifier is held."
                )
            }
            Section("Shortcuts") {
                ForEach(ControllerHotkey.allCases) { action in
                    Picker(
                        action.title,
                        selection: Binding(
                            get: { configuration.bindings[action]?.rawValue ?? "none" },
                            set: { configuration.assign(GamepadInput(rawValue: $0), to: action) }
                        )
                    ) {
                        Text("Unassigned").tag("none")
                        ForEach(GamepadInput.allCases.filter { $0 != configuration.modifier }) {
                            Text($0.title).tag($0.rawValue)
                        }
                    }
                }
            }
            .disabled(!configuration.enabled)
            Section {
                Button("Restore Default Hotkeys", systemImage: "arrow.counterclockwise") {
                    reset = true
                }
            } footer: {
                Text(
                    "Hotkeys apply to all games and take effect immediately. Assigning a button moves it from any other shortcut. Some controllers do not have stick clicks or Options buttons."
                )
            }
        }
        .navigationTitle("Controller Hotkeys")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: configuration) { _, value in
            value.save()
            NotificationCenter.default.post(name: .controllerBindingsChanged, object: nil)
        }
        .confirmationDialog("Restore default controller hotkeys?", isPresented: $reset) {
            Button("Restore Defaults") { configuration = ControllerHotkeyConfiguration() }
        }
    }
}

struct TouchOverlay: View {
    let input: PlayerInput
    let landscape: Bool
    var opacity: Double
    var scale: Double
    var showNewControls: Bool
    var editing: Bool
    var dpadSliding: Bool
    var relativeCirclePad: Bool
    var hiddenControls: Set<String>
    var comboButtons: Set<PadButton>
    @AppStorage("overlayPositions") private var positions = Data()
    @AppStorage("overlayControlScales") private var controlScales = Data()
    @AppStorage("overlayHiddenButtons") private var hiddenButtons = ""
    @AppStorage("buttonSliding") private var buttonSliding = true
    @AppStorage("overlayIndividualPlacement") private var individualPlacement = false
    @State private var overlaySize = CGSize(width: 400, height: 480)
    @State private var dragOffsets: [String: CGSize] = [:]

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            if !hiddenControls.contains("shoulders") {
                cluster("shoulders", x: 0.5, y: landscape ? 0.14 : 0.08, size: size) {
                    HStack {
                        key(.l, width: 50)
                        if showNewControls { key(.zl, width: 48) }
                        Spacer(minLength: 0)
                        if showNewControls { key(.zr, width: 48) }
                        key(.r, width: 50)
                    }
                    .frame(width: max(0, (size.width - 24) / max(1, scale)))
                }
            }
            if !hiddenControls.contains("directions") {
                cluster("directions", x: landscape ? 0.11 : 0.21, y: 0.68, size: size) {
                    VStack(spacing: 10) {
                        sized("circle", width: 64) {
                            StickView(label: "Circle Pad", relativeCenter: relativeCirclePad) {
                                input.stick(0, point: $0)
                            }
                        }
                        sized("dpad", width: 94) {
                            DirectionPad(sliding: dpadSliding) { input.dpad($0) }
                        }
                    }
                }
            }
            if !hiddenControls.contains("buttons") {
                cluster("buttons", x: landscape ? 0.89 : 0.79, y: 0.68, size: size) {
                    VStack(spacing: 6) {
                        if showNewControls {
                            sized("cstick", width: 44) {
                                StickView(label: "C-Stick", size: 44) { input.stick(1, point: $0) }
                            }
                        }
                        key(.x)
                        HStack(spacing: 28) {
                            key(.y); key(.a)
                        }
                        key(.b)
                    }
                }
            }
            if !hiddenControls.contains("system") {
                cluster("system", x: 0.5, y: 0.94, size: size) {
                    HStack(spacing: 9) {
                        key(.select, width: 54)
                        key(.home, width: 50)
                        key(.start, width: 54)
                        if !comboButtons.isEmpty && visible("combo") {
                            let factor = OverlayControls.scale("combo", data: controlScales)
                            movable("combo") {
                                PadKey(title: L10n.text("Combo"), width: 56) {
                                    input.combo($0 ? comboButtons : [])
                                }
                                .scaleEffect(factor).frame(width: 56 * factor, height: 33 * factor)
                            }
                        }
                    }
                }
            }
        }
        .coordinateSpace(name: "lollipop-overlay")
        .onGeometryChange(for: CGSize.self) {
            $0.size
        } action: {
            overlaySize = $0
        }
        .opacity(editing ? 1 : opacity)
    }

    @ViewBuilder private func key(_ button: PadButton, width: CGFloat = 41) -> some View {
        let key = String(describing: button)
        if visible(key) {
            let factor = OverlayControls.scale(key, data: controlScales)
            movable(key) {
                PadKey(
                    title: button.title, icon: button == .home ? "house.fill" : nil, width: width,
                    slideGroup: buttonSliding && [.a, .b, .x, .y].contains(button) ? "face" : nil
                ) {
                    input.button(button, pressed: $0)
                }
                .scaleEffect(factor)
                .frame(width: width * factor, height: (width == 41 ? 41 : 33) * factor)
            }
        }
    }

    private func visible(_ key: String) -> Bool {
        !hiddenButtons.split(separator: ",").contains(Substring(key))
    }

    @ViewBuilder private func sized<Content: View>(
        _ key: String, width: CGFloat,
        @ViewBuilder content: () -> Content
    ) -> some View {
        if visible(key) {
            let factor = OverlayControls.scale(key, data: controlScales)
            movable(key) {
                content().scaleEffect(factor).frame(width: width * factor, height: width * factor)
            }
        }
    }

    private func movable<Content: View>(_ name: String, @ViewBuilder content: () -> Content)
        -> some View
    {
        let key = (landscape ? "landscape.control." : "portrait.control.") + name
        let saved = (try? JSONDecoder().decode([String: CGPoint].self, from: positions)) ?? [:]
        let position = saved[key] ?? .zero
        let offset = dragOffsets[key] ?? .zero
        return content()
            .allowsHitTesting(!editing)
            .overlay {
                if editing && individualPlacement {
                    RoundedRectangle(cornerRadius: 12)
                        .fill(.black.opacity(0.14))
                        .strokeBorder(
                            .white.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [4, 4])
                        )
                        .gesture(
                            DragGesture(coordinateSpace: .named("lollipop-overlay"))
                                .onChanged { drag in
                                    dragOffsets[key] = CGSize(
                                        width: drag.translation.width / scale,
                                        height: drag.translation.height / scale)
                                }
                                .onEnded { drag in
                                    let endX = drag.location.x.clamped(
                                        to: 8...max(8, overlaySize.width - 8))
                                    let endY = drag.location.y.clamped(
                                        to: 8...max(8, overlaySize.height - 8))
                                    var updated = saved
                                    updated[key] = CGPoint(
                                        x: position.x + (endX - drag.startLocation.x)
                                            / max(1, overlaySize.width * scale),
                                        y: position.y + (endY - drag.startLocation.y)
                                            / max(1, overlaySize.height * scale))
                                    positions = (try? JSONEncoder().encode(updated)) ?? Data()
                                    dragOffsets[key] = nil
                                })
                }
            }
            .offset(
                x: position.x * overlaySize.width + offset.width,
                y: position.y * overlaySize.height + offset.height)
    }

    private func cluster<Content: View>(
        _ name: String, x: CGFloat, y: CGFloat, size: CGSize,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let key = (landscape ? "landscape." : "portrait.") + name
        let saved = (try? JSONDecoder().decode([String: CGPoint].self, from: positions)) ?? [:]
        let center = saved[key] ?? CGPoint(x: x, y: y)
        let offset = dragOffsets[key] ?? .zero
        return content()
            .allowsHitTesting(!editing || individualPlacement)
            .overlay {
                if editing && !individualPlacement {
                    RoundedRectangle(cornerRadius: 16)
                        .fill(.black.opacity(0.14))
                        .strokeBorder(
                            .white.opacity(0.65), style: StrokeStyle(lineWidth: 1, dash: [4, 4])
                        )
                        .gesture(
                            DragGesture().onChanged { dragOffsets[key] = $0.translation }.onEnded {
                                drag in
                                let newX = (center.x + drag.translation.width / max(size.width, 1))
                                    .clamped(to: 0.08...0.92)
                                let newY =
                                    (center.y + drag.translation.height / max(size.height, 1))
                                    .clamped(to: 0.08...0.94)
                                var updated = saved
                                updated[key] = CGPoint(x: newX, y: newY)
                                positions = (try? JSONEncoder().encode(updated)) ?? Data()
                                dragOffsets.removeValue(forKey: key)
                            })
                }
            }
            .scaleEffect(scale)
            .position(
                x: size.width * center.x + offset.width, y: size.height * center.y + offset.height)
    }
}

private struct PadKey: View {
    @Environment(\.appAccent) private var accent
    let title: String
    var icon: String?
    let width: CGFloat
    var slideGroup: String? = nil
    let action: (Bool) -> Void
    @State private var pressed = false

    var body: some View {
        Group {
            if let icon {
                Image(systemName: icon).font(.caption.bold())
            } else {
                Text(title).font(
                    .system(size: width == 41 ? 17 : 11, weight: .semibold, design: .rounded)
                )
                .lineLimit(1).minimumScaleFactor(0.6)
            }
        }
        .foregroundStyle(.white)
        .frame(width: width, height: width == 41 ? 41 : 33)
        .glassEffect(
            pressed ? .regular.tint(accent) : .regular.tint(.black.opacity(0.55)), in: .capsule
        )
        .overlay {
            TouchReceiver(slideGroup: slideGroup) { _, active in
                if active != pressed {
                    pressed = active
                    action(active)
                }
            }
        }
        .accessibilityLabel(title)
    }
}

private struct DirectionPad: View {
    let sliding: Bool
    var action: (Set<PadButton>) -> Void
    @State private var active = Set<PadButton>()
    @State private var holding = false

    var body: some View {
        ZStack {
            Capsule().fill(.black.opacity(0.58)).frame(width: 94, height: 31)
            Capsule().fill(.black.opacity(0.58)).frame(width: 31, height: 94)
            ForEach([PadButton.up, .left, .right, .down]) { button in
                Image(systemName: "triangle.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .rotationEffect(.degrees(rotation(button)))
                    .foregroundStyle(active.contains(button) ? Color.orange : .white)
                    .offset(
                        x: button == .left ? -30 : button == .right ? 30 : 0,
                        y: button == .up ? -30 : button == .down ? 30 : 0)
            }
        }
        .frame(width: 94, height: 94)
        .overlay {
            TouchReceiver { point, pressed in
                if pressed && holding && !sliding { return }
                holding = pressed
                var next = Set<PadButton>()
                if pressed {
                    if point.x < 0.35 { next.insert(.left) }
                    if point.x > 0.65 { next.insert(.right) }
                    if point.y < 0.35 { next.insert(.up) }
                    if point.y > 0.65 { next.insert(.down) }
                }
                if next != active { active = next; action(next) }
            }
        }
        .accessibilityLabel("Directional Pad")
    }

    private func rotation(_ button: PadButton) -> Double {
        switch button {
        case .left: -90
        case .right: 90
        case .down: 180
        default: 0
        }
    }
}

private struct StickView: View {
    let label: String
    var size: CGFloat = 64
    var relativeCenter = false
    let action: (SIMD2<Float>?) -> Void
    @State private var offset: CGSize = .zero
    @State private var center: CGPoint?

    var body: some View {
        Circle()
            .fill(.black.opacity(0.58))
            .overlay {
                Circle()
                    .fill(.gray.opacity(0.6))
                    .frame(width: size * 0.56, height: size * 0.56)
                    .offset(offset)
                    .overlay(Circle().strokeBorder(.white.opacity(0.2)))
            }
            .frame(width: size, height: size)
            .overlay {
                TouchReceiver { point, pressed in
                    if !pressed {
                        offset = .zero
                        center = nil
                        action(nil)
                        return
                    }
                    if center == nil { center = relativeCenter ? point : CGPoint(x: 0.5, y: 0.5) }
                    let x = (point.x - (center?.x ?? 0.5)) * 2
                    let y = (point.y - (center?.y ?? 0.5)) * 2
                    let radius = max(1, hypot(x, y))
                    offset = CGSize(width: x / radius * size * 0.3, height: y / radius * size * 0.3)
                    action(SIMD2(Float(x / radius), Float(-y / radius)))
                }
            }
            .accessibilityLabel(L10n.text(label))
    }
}

struct TouchReceiver: UIViewRepresentable {
    var slideGroup: String? = nil
    let handler: (CGPoint, Bool) -> Void

    func makeUIView(context: Context) -> Receiver {
        let view = Receiver()
        view.handler = handler
        view.slideGroup = slideGroup
        return view
    }

    func updateUIView(_ view: Receiver, context: Context) {
        view.handler = handler
        view.slideGroup = slideGroup
    }

    final class Receiver: UIView {
        var handler: ((CGPoint, Bool) -> Void)?
        var slideGroup: String?
        private static let receivers = NSHashTable<Receiver>.weakObjects()
        private weak var recipient: Receiver?
        private var sources = Set<ObjectIdentifier>()

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil {
                Self.receivers.add(self)
            } else {
                recipient?.receive(from: self, point: .zero, active: false)
                recipient = nil
                Self.receivers.remove(self)
                if !sources.isEmpty {
                    sources.removeAll()
                    handler?(.zero, false)
                }
            }
        }

        private func receive(from source: Receiver, point: CGPoint, active: Bool) {
            if active {
                sources.insert(ObjectIdentifier(source))
            } else {
                sources.remove(ObjectIdentifier(source))
            }
            handler?(point, !sources.isEmpty)
        }
        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            send(touches, true)
        }
        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
            send(touches, true)
        }
        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
            send(touches, false)
        }
        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
            send(touches, false)
        }

        private func send(_ touches: Set<UITouch>, _ active: Bool) {
            guard let touch = touches.first else { return }
            if let slideGroup {
                let target =
                    active
                    ? Self.receivers.allObjects.first { view in
                        view.slideGroup == slideGroup && view.window === window
                            && view.isUserInteractionEnabled && !view.isHidden
                            && view.bounds.contains(touch.location(in: view))
                    } : nil
                if recipient !== target {
                    recipient?.receive(from: self, point: .zero, active: false)
                    recipient = target
                }
                if let target, target.bounds.width > 0, target.bounds.height > 0 {
                    let point = touch.location(in: target)
                    target.receive(
                        from: self,
                        point: CGPoint(
                            x: point.x / target.bounds.width,
                            y: point.y / target.bounds.height), active: active)
                }
            } else if bounds.width > 0 && bounds.height > 0 {
                let point = touch.location(in: self)
                handler?(CGPoint(x: point.x / bounds.width, y: point.y / bounds.height), active)
            }
        }
    }
}

private extension CGFloat {
    func clamped(to bounds: ClosedRange<CGFloat>) -> CGFloat {
        Swift.min(bounds.upperBound, Swift.max(bounds.lowerBound, self))
    }
}
