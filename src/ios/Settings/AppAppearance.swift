// Copyright 2026 Lollipop contributors
// Licensed under GPLv3 or any later version.
// Refer to LICENSE.txt.

import SwiftUI

enum AppearanceMode: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: Self { self }
    var title: String {
        switch self {
        case .system: L10n.text("Follow System")
        case .light: L10n.text("Light")
        case .dark: L10n.text("Dark")
        }
    }
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

enum AccentTheme: String, CaseIterable, Identifiable {
    // Preserve the preference values used by earlier releases.
    case orange = "Lollipop Orange"
    case ruby = "Ruby"
    case rose = "Rose"
    case amber = "Amber"
    case jade = "Jade"
    case forest = "Forest"
    case lagoon = "Lagoon"
    case ocean = "Ocean"
    case azure = "Azure"
    case midnight = "Midnight"
    case orchid = "Orchid"
    case cocoa = "Cocoa"
    case graphite = "Graphite"

    var id: Self { self }
    var color: Color {
        switch self {
        case .orange: Color(red: 0.98, green: 0.39, blue: 0.15)
        case .ruby: .red
        case .rose: .pink
        case .amber: .orange
        case .jade: .mint
        case .forest: .green
        case .lagoon: .teal
        case .ocean: .cyan
        case .azure: .blue
        case .midnight: .indigo
        case .orchid: .purple
        case .cocoa: .brown
        case .graphite: .gray
        }
    }
}

@MainActor
@Observable
final class AppearancePreferences {
    private let defaults: UserDefaults
    var mode: AppearanceMode { didSet { defaults.set(mode.rawValue, forKey: "theme") } }
    var accent: AccentTheme { didSet { defaults.set(accent.rawValue, forKey: "tint") } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        mode = defaults.string(forKey: "theme").flatMap(AppearanceMode.init(rawValue:)) ?? .system
        accent = defaults.string(forKey: "tint").flatMap(AccentTheme.init(rawValue:)) ?? .orange
    }
}

private struct AppAccentKey: EnvironmentKey {
    static let defaultValue = AccentTheme.orange.color
}

extension EnvironmentValues {
    var appAccent: Color {
        get { self[AppAccentKey.self] }
        set { self[AppAccentKey.self] = newValue }
    }
}

private struct AppAppearanceModifier: ViewModifier {
    @Bindable var appearance: AppearancePreferences

    func body(content: Content) -> some View {
        content
            .preferredColorScheme(appearance.mode.colorScheme)
            .tint(appearance.accent.color)
            .environment(\.appAccent, appearance.accent.color)
    }
}

extension View {
    func appAppearance(_ appearance: AppearancePreferences) -> some View {
        modifier(AppAppearanceModifier(appearance: appearance))
    }
}
