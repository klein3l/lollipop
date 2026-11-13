import Foundation
import Observation

@MainActor final class LPCore {
    static let shared = LPCore()
    func settingsCatalog() -> [[String: Any]] {
        let values: [String: Any] = ["resolution_factor": 1, "frame_limit": 100.0, "volume": 1.0]
        return values.map {
            ["key": $0.key, "group": "Test", "title": $0.key, "kind": "number", "value": $0.value]
        }
    }
}

final class TestDefaults: UserDefaults, @unchecked Sendable {
    private var values: [String: Any] = [:]
    override func dictionary(forKey key: String) -> [String: Any]? { values[key] as? [String: Any] }
    override func string(forKey key: String) -> String? { values[key] as? String }
    override func set(_ value: Any?, forKey key: String) { values[key] = value }
    override func removeObject(forKey key: String) { values[key] = nil }
}

final class TestCredentials: CredentialStorage {
    var values: [String: String] = [:]
    var fails = false
    func read(scope: String?) -> String? { values[scope ?? "global"] }
    func write(_ value: String?, scope: String?) throws {
        if fails { throw CocoaError(.fileWriteNoPermission) }
        values[scope ?? "global"] = value
    }
}

@main struct SettingsTests {
    @MainActor static func main() {
        let defaults = TestDefaults()
        defaults.set("light", forKey: "theme")
        defaults.set("Orchid", forKey: "tint")
        let appearance = AppearancePreferences(defaults: defaults)
        precondition(appearance.mode == .light && appearance.accent == .orchid)
        let modeChanged = DispatchSemaphore(value: 0)
        withObservationTracking {
            _ = appearance.mode.colorScheme
        } onChange: {
            modeChanged.signal()
        }
        appearance.mode = .dark
        precondition(modeChanged.wait(timeout: .now()) == .success)
        let accentChanged = DispatchSemaphore(value: 0)
        withObservationTracking {
            _ = appearance.accent.color
        } onChange: {
            accentChanged.signal()
        }
        appearance.accent = .ruby
        precondition(accentChanged.wait(timeout: .now()) == .success)
        let restoredAppearance = AppearancePreferences(defaults: defaults)
        precondition(restoredAppearance.mode == .dark && restoredAppearance.accent == .ruby)
        print(
            "PASS: legacy appearance preferences, immediate observation updates, and theme persistence"
        )
        let credentials = TestCredentials()
        defaults.set(["network_token": "old-token"], forKey: "coreSettings")
        let store = SettingsStore(defaults: defaults, credentials: credentials)
        precondition(store.string("network_token") == "old-token")
        precondition(defaults.dictionary(forKey: "coreSettings")?["network_token"] == nil)
        store.write("network_token", value: "game-token", game: "game")
        precondition(store.string("network_token", game: "game") == "game-token")
        precondition(
            defaults.dictionary(forKey: "gameSettings")?.description.contains("game-token") != true)
        store.write("network_token", value: nil, game: "game")
        precondition(store.string("network_token", game: "game") == "old-token")
        let initial = store.effective(game: "game")
        var session = PlaySessionSettings(initial: initial)
        store.write("resolution_factor", value: 2, game: "game")
        let overridden = store.effective(game: "game")
        _ = session.synchronizeSaved(from: initial, to: overridden)
        store.write("resolution_factor", value: 4)
        let changedGlobal = store.effective(game: "game")
        precondition(
            session.synchronizeSaved(from: overridden, to: changedGlobal)["resolution_factor"]
                == nil)
        store.write("resolution_factor", value: nil, game: "game")
        let inherited = store.effective(game: "game")
        let delta = session.synchronizeSaved(from: changedGlobal, to: inherited)
        precondition(delta["resolution_factor"] as? Int == 4)
        precondition(
            inherited["use_cpu_jit"] as? Bool == false
                && inherited["use_fastinterp"] as? Bool == true)
        precondition(inherited["use_shader_jit"] as? Bool == false)
        let lockedDefaults = TestDefaults()
        lockedDefaults.set(["network_token": "pending-migration"], forKey: "coreSettings")
        let lockedCredentials = TestCredentials()
        lockedCredentials.fails = true
        let lockedStore = SettingsStore(defaults: lockedDefaults, credentials: lockedCredentials)
        precondition(lockedStore.credentialError != nil)
        precondition(lockedStore.string("network_token") == "pending-migration")
        lockedCredentials.fails = false
        lockedStore.write("network_token", value: "replacement")
        precondition(lockedStore.string("network_token") == "replacement")
        precondition(lockedDefaults.dictionary(forKey: "coreSettings")?["network_token"] == nil)
        _ = session.update(["use_frame_limit": false])
        let unlimited = session.update(["frame_limit": 150.0])
        precondition(unlimited["use_frame_limit"] as? Bool == false)

        var router = ControllerHotkeyRouter()
        var hotkeys = ControllerHotkeyConfiguration()
        precondition(router.update(pressed: [.y], configuration: hotkeys).began.isEmpty)
        let pressed = router.update(pressed: [.leftStick, .y], configuration: hotkeys)
        precondition(pressed.began == [.quickSave])
        precondition(
            router.update(pressed: [.leftStick, .y], configuration: hotkeys).began.isEmpty)
        precondition(router.update(pressed: [.y], configuration: hotkeys).consumed.contains(.y))
        precondition(router.update(pressed: [], configuration: hotkeys).consumed.isEmpty)
        hotkeys.assign(.a, to: .quickSave)
        precondition(hotkeys.bindings[.screenshot] == nil)
        hotkeys.save(defaults: defaults)
        precondition(ControllerHotkeyConfiguration.load(defaults: defaults) == hotkeys)
        print(
            "PASS: credential migration, secret storage, setting inheritance, no-JIT policy, speed restoration, and hotkey routing"
        )
    }
}
