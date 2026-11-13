// Copyright 2026 Lollipop contributors
// Licensed under GPLv3 or any later version.
// Refer to LICENSE.txt.

import CoreGraphics
import Foundation

struct ScreenBackground {
    static let keys = ["bg_red", "bg_green", "bg_blue"]
    private static let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let red: CGFloat
    let green: CGFloat
    let blue: CGFloat

    init(value: (String) -> Any?) {
        let channels = Self.keys.map { key in
            let component = (value(key) as? NSNumber)?.doubleValue ?? 0
            return component.isFinite ? CGFloat(min(1, max(0, component))) : 0
        }
        red = channels[0]
        green = channels[1]
        blue = channels[2]
    }

    var color: CGColor { CGColor(srgbRed: red, green: green, blue: blue, alpha: 1) }

    static func changes(from color: CGColor) -> [String: Any?]? {
        guard
            let components = color.converted(
                to: space, intent: .relativeColorimetric, options: nil)?.components,
            components.count == 4
        else { return nil }
        return Dictionary(
            uniqueKeysWithValues: zip(keys, components).map { key, channel in
                (key, (channel.isFinite ? Double(min(1, max(0, channel))) : 0) as Any?)
            })
    }
}

enum DisplayRenderScale: Int, CaseIterable {
    static let key = "ios_display_scale"
    case reduced = 50, balanced = 75, full = 100

    init(setting: Any?) {
        self = (setting as? Int).flatMap(Self.init(rawValue:)) ?? .balanced
    }

    var factor: CGFloat { CGFloat(rawValue) / 100 }

    func drawableSize(for bounds: CGSize, nativeScale: CGFloat) -> CGSize {
        let scale = nativeScale * factor
        return CGSize(
            width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())
    }
}

enum RuntimeSettings {
    static let frontendDefaults: [String: Any] = [
        "show_touch_controls": true, "touchscreen_enabled": true, "motion_controls": true,
        "touch_haptics": false, "relative_circle_pad": false, "combo_buttons": [Int](),
        "performance_overlay": false, "performance_position": 0, "performance_background": true,
        "performance_fps": true, "performance_speed": true, "performance_frame_time": false,
        "performance_memory": false, "performance_available": false, "performance_thermal": false,
        "performance_artic": false, "use_frame_limit": true, "record_frame_times": false,
    ]
    static let layoutKeys: Set<String> = [
        "layout_option", "portrait_layout_option", "swap_screen", "large_screen_proportion",
        "small_screen_position", "screen_gap", "custom_top_x", "custom_top_y", "custom_top_width",
        "custom_top_height", "custom_bottom_x", "custom_bottom_y", "custom_bottom_width",
        "custom_bottom_height",
        "aspect_ratio", "cardboard_screen_size", "cardboard_x_shift", "cardboard_y_shift",
        "upright_screen",
        "custom_portrait_top_x", "custom_portrait_top_y", "custom_portrait_top_width",
        "custom_portrait_top_height",
        "custom_portrait_bottom_x", "custom_portrait_bottom_y", "custom_portrait_bottom_width",
        "custom_portrait_bottom_height", "secondary_display_layout",
    ]
    static let coreKeys = layoutKeys.union([
        "resolution_factor", "filter_mode", "volume", "bg_red", "bg_green", "bg_blue",
        "frame_limit", "turbo_limit", "use_frame_limit", "use_integer_scaling",
        "record_frame_times",
    ])
    static let frontendKeys = Set(frontendDefaults.keys).union([DisplayRenderScale.key])

    static func canApply(_ key: String) -> Bool {
        coreKeys.contains(key) || frontendKeys.contains(key)
    }
    static func equal(_ first: Any?, _ second: Any?) -> Bool {
        if first == nil && second == nil { return true }
        guard let first = first as? NSObject, let second = second as? NSObject else { return false }
        return first.isEqual(second)
    }
}

struct PlaySessionSettings {
    private(set) var initial: [String: Any]
    private(set) var changes: [String: Any] = [:]

    func value(_ key: String) -> Any? { changes[key] ?? initial[key] }

    func value<T>(_ key: String, fallback: T) -> T { value(key) as? T ?? fallback }

    mutating func update(_ values: [String: Any]) -> [String: Any] {
        changes.merge(values) { _, new in new }
        return coreUpdates(values)
    }

    private func coreUpdates(_ values: [String: Any]) -> [String: Any] {
        var core = values.filter { RuntimeSettings.coreKeys.contains($0.key) }
        if core["use_frame_limit"] != nil || core["frame_limit"] != nil {
            core["use_frame_limit"] = value("use_frame_limit", fallback: true)
            core["frame_limit"] = value("frame_limit", fallback: 100.0)
        }
        return core
    }

    mutating func synchronizeSaved(from previous: [String: Any], to latest: [String: Any])
        -> [String: Any]
    {
        var updates: [String: Any] = [:]
        for key in Set(previous.keys).union(latest.keys) where RuntimeSettings.canApply(key) {
            guard !RuntimeSettings.equal(previous[key], latest[key]) else { continue }
            initial[key] = latest[key]
            changes[key] = nil
            if let value = latest[key] { updates[key] = value }
        }
        return coreUpdates(updates)
    }

    mutating func commitChanges() {
        initial.merge(changes) { _, new in new }
        changes.removeAll()
    }
}

struct CoreSetting: Identifiable {
    let id: String
    let group: String
    let title: String
    let kind: String
    let defaultValue: Any
    let choices: [Int: String]

    init?(_ descriptor: [String: Any]) {
        guard let id = descriptor["key"] as? String,
            let group = descriptor["group"] as? String,
            let title = descriptor["title"] as? String,
            let kind = descriptor["kind"] as? String,
            let defaultValue = descriptor["value"]
        else { return nil }
        self.id = id
        self.group = group
        self.title = title
        self.kind = kind
        self.defaultValue = defaultValue
        choices = descriptor["choices"] as? [Int: String] ?? [:]
    }
}

@MainActor
@Observable
final class SettingsStore {
    let catalog: [CoreSetting]
    private(set) var revision = 0
    private let defaults: UserDefaults
    private let credentials: any CredentialStorage
    var credentialError: String?
    private var global: [String: Any]
    private var perGame: [String: [String: Any]]

    init(
        defaults: UserDefaults = .standard,
        credentials: any CredentialStorage = KeychainCredentials()
    ) {
        self.defaults = defaults
        self.credentials = credentials
        catalog = LPCore.shared.settingsCatalog().compactMap(CoreSetting.init)
        global = defaults.dictionary(forKey: "coreSettings") ?? [:]
        perGame = defaults.dictionary(forKey: "gameSettings") as? [String: [String: Any]] ?? [:]
        if let token = global["network_token"] as? String {
            do {
                try credentials.write(token, scope: nil)
                global["network_token"] = nil
                defaults.set(global, forKey: "coreSettings")
            } catch { credentialError = error.localizedDescription }
        }
        for game in perGame.keys {
            if let token = perGame[game]?["network_token"] as? String {
                do {
                    try credentials.write(token, scope: game)
                    perGame[game]?["network_token"] = nil
                } catch { credentialError = error.localizedDescription }
            }
        }
        defaults.set(perGame, forKey: "gameSettings")
    }

    func effective(game: String?) -> [String: Any] {
        var values = RuntimeSettings.frontendDefaults
        values.merge(Dictionary(uniqueKeysWithValues: catalog.map { ($0.id, $0.defaultValue) })) {
            _, core in core
        }
        values.merge(global) { _, new in new }
        if let game, let overrides = perGame[game] { values.merge(overrides) { _, new in new } }
        values["use_cpu_jit"] = false
        values["use_fastinterp"] = true
        values["use_shader_jit"] = false
        values["network_token"] = value("network_token", game: game)
        return values
    }

    func value(_ key: String, game: String? = nil) -> Any? {
        if key == "network_token" {
            if let game, let token = credentials.read(scope: game) ?? perGame[game]?[key] as? String
            {
                return token
            }
            return credentials.read(scope: nil) ?? global[key] as? String ?? ""
        }
        if let game, let value = perGame[game]?[key] { return value }
        return global[key] ?? catalog.first(where: { $0.id == key })?.defaultValue
            ?? RuntimeSettings.frontendDefaults[key]
    }

    func string(_ key: String, game: String? = nil) -> String {
        value(key, game: game) as? String ?? ""
    }

    func bool(_ key: String, game: String? = nil) -> Bool {
        value(key, game: game) as? Bool ?? false
    }

    func hasOverride(_ key: String, game: String) -> Bool {
        if key == "network_token", credentials.read(scope: game) != nil { return true }
        return perGame[game]?[key] != nil
    }

    func write(_ key: String, value: Any?, game: String? = nil) {
        write([key: value], game: game)
    }

    func write(_ changes: [String: Any?], game: String? = nil) {
        var changes = changes
        if let token = changes["network_token"] {
            do {
                try credentials.write(token as? String, scope: game)
                if let game {
                    perGame[game]?["network_token"] = nil
                } else {
                    global["network_token"] = nil
                }
            } catch {
                credentialError = error.localizedDescription
            }
            changes.removeValue(forKey: "network_token")
        }
        if let game {
            var settings = perGame[game] ?? [:]
            for (key, value) in changes { settings[key] = value }
            perGame[game] = settings.isEmpty ? nil : settings
            defaults.set(perGame, forKey: "gameSettings")
        } else {
            for (key, value) in changes { global[key] = value }
            defaults.set(global, forKey: "coreSettings")
        }
        revision += 1
    }

    func displayRenderScale(game: String?) -> DisplayRenderScale {
        DisplayRenderScale(setting: value(DisplayRenderScale.key, game: game))
    }

    func reset(game: String?) {
        do { try credentials.write(nil, scope: game) } catch {
            credentialError = error.localizedDescription
        }
        if let game {
            perGame[game] = nil
            defaults.set(perGame, forKey: "gameSettings")
        } else {
            global.removeAll()
            defaults.removeObject(forKey: "coreSettings")
        }
        revision += 1
    }
}
