// Copyright 2026 Lollipop contributors
// Licensed under GPLv3 or any later version.
// Refer to LICENSE.txt.

import Foundation

enum GamepadInput: String, CaseIterable, Identifiable, Codable, Sendable {
    case a, b, x, y, up, down, left, right
    case leftShoulder, rightShoulder, leftTrigger, rightTrigger
    case menu, options, home, leftStick, rightStick

    var id: String { rawValue }
    var title: String {
        switch self {
        case .a: L10n.text("A / Cross")
        case .b: L10n.text("B / Circle")
        case .x: L10n.text("X / Square")
        case .y: L10n.text("Y / Triangle")
        case .up: L10n.text("D-Pad Up")
        case .down: L10n.text("D-Pad Down")
        case .left: L10n.text("D-Pad Left")
        case .right: L10n.text("D-Pad Right")
        case .leftShoulder: L10n.text("Left Bumper")
        case .rightShoulder: L10n.text("Right Bumper")
        case .leftTrigger: L10n.text("Left Trigger")
        case .rightTrigger: L10n.text("Right Trigger")
        case .menu: L10n.text("Menu")
        case .options: L10n.text("Options")
        case .home: L10n.text("Home")
        case .leftStick: L10n.text("Left Stick Click")
        case .rightStick: L10n.text("Right Stick Click")
        }
    }
}

enum ControllerHotkey: String, CaseIterable, Identifiable, Codable, Sendable {
    case settings, pause, swapScreens, cycleLayout, quickSave, quickLoad, turbo
    case screenshot, touchControls, performanceOverlay, combo, quit

    var id: String { rawValue }
    var title: String {
        switch self {
        case .settings: L10n.text("Open Quick Settings")
        case .pause: L10n.text("Pause or Resume")
        case .swapScreens: L10n.text("Swap Screens")
        case .cycleLayout: L10n.text("Cycle Screen Layout")
        case .quickSave: L10n.text("Quick Save")
        case .quickLoad: L10n.text("Load Quick Save")
        case .turbo: L10n.text("Toggle Turbo")
        case .screenshot: L10n.text("Take Screenshot")
        case .touchControls: L10n.text("Show or Hide Touch Controls")
        case .performanceOverlay: L10n.text("Show or Hide Performance")
        case .combo: L10n.text("Hold Combo Buttons")
        case .quit: L10n.text("Quit Game")
        }
    }
}

struct ControllerHotkeyConfiguration: Equatable, Sendable {
    static let storageKey = "controllerHotkeys"
    var enabled = true
    var modifier: GamepadInput? = .leftStick
    var bindings: [ControllerHotkey: GamepadInput] = [
        .settings: .menu, .pause: .options, .swapScreens: .rightShoulder, .cycleLayout: .right,
        .quickSave: .y, .quickLoad: .x, .turbo: .rightTrigger, .screenshot: .a,
        .touchControls: .b, .performanceOverlay: .up, .combo: .leftTrigger, .quit: .down,
    ]

    static func load(defaults: UserDefaults = .standard) -> Self {
        var result = Self()
        guard let data = defaults.dictionary(forKey: storageKey) else { return result }
        result.enabled = data["enabled"] as? Bool ?? true
        result.modifier = (data["modifier"] as? String).flatMap(GamepadInput.init(rawValue:))
        if let bindings = data["bindings"] as? [String: String] {
            result.bindings = [:]
            for action in ControllerHotkey.allCases {
                if let input = bindings[action.rawValue].flatMap(GamepadInput.init(rawValue:)) {
                    result.assign(input, to: action)
                }
            }
        }
        return result
    }

    func save(defaults: UserDefaults = .standard) {
        defaults.set(
            [
                "enabled": enabled, "modifier": modifier?.rawValue ?? "none",
                "bindings": Dictionary(
                    uniqueKeysWithValues: bindings.map { ($0.key.rawValue, $0.value.rawValue) }),
            ], forKey: Self.storageKey)
    }

    mutating func assign(_ input: GamepadInput?, to action: ControllerHotkey) {
        bindings = bindings.filter { $0.key != action && $0.value != input }
        if let input, input != modifier { bindings[action] = input }
    }

    mutating func setModifier(_ input: GamepadInput?) {
        modifier = input
        if let input { bindings = bindings.filter { $0.value != input } }
    }
}

struct HotkeyTransition: Equatable {
    var began: [ControllerHotkey] = []
    var ended: [ControllerHotkey] = []
    var consumed = Set<GamepadInput>()
}

struct ControllerHotkeyRouter {
    private var active = Set<ControllerHotkey>()
    private var consumedUntilRelease = Set<GamepadInput>()

    mutating func update(pressed: Set<GamepadInput>, configuration: ControllerHotkeyConfiguration)
        -> HotkeyTransition
    {
        consumedUntilRelease.formIntersection(pressed)
        let modifierHeld = configuration.modifier.map { pressed.contains($0) } ?? true
        var next = Set<ControllerHotkey>()
        if configuration.enabled && modifierHeld {
            if let modifier = configuration.modifier { consumedUntilRelease.insert(modifier) }
            for action in ControllerHotkey.allCases {
                if let key = configuration.bindings[action], pressed.contains(key) {
                    next.insert(action)
                    consumedUntilRelease.insert(key)
                }
            }
        }
        let transition = HotkeyTransition(
            began: ControllerHotkey.allCases.filter { next.contains($0) && !active.contains($0) },
            ended: ControllerHotkey.allCases.filter { active.contains($0) && !next.contains($0) },
            consumed: consumedUntilRelease
        )
        active = next
        return transition
    }

    mutating func reset() { self = Self() }
}

extension Notification.Name {
    static let controllerBindingsChanged = Notification.Name("Lollipop.ControllerBindingsChanged")
}
