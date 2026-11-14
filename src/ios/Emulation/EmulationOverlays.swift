// Copyright 2026 Lollipop contributors
// Licensed under GPLv3 or any later version.
// Refer to LICENSE.txt.

import SwiftUI

struct EmulationToolbarTouchRegions: PreferenceKey {
    static let defaultValue: [CGRect] = []

    static func reduce(value: inout [CGRect], nextValue: () -> [CGRect]) {
        value.append(contentsOf: nextValue())
    }
}

extension View {
    func emulationToolbarTarget() -> some View {
        background {
            GeometryReader { geometry in
                Color.clear.preference(
                    key: EmulationToolbarTouchRegions.self,
                    value: [geometry.frame(in: .named("emulation"))])
            }
            .allowsHitTesting(false)
        }
    }
}

struct EmulationActionMenuConfiguration: Equatable {
    let hasGame: Bool
    let hasCheats: Bool
    let stateBusy: Bool
    let swapped: Bool
    let upright: Bool
    let turbo: Bool
    let performanceOverlay: Bool
    let touchControls: Bool
    let paused: Bool
}

struct EmulationActionsMenu<Content: View>: View, Equatable {
    @Environment(\.appAccent) private var accent
    let configuration: EmulationActionMenuConfiguration
    @ViewBuilder let content: () -> Content

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.configuration == rhs.configuration }

    var body: some View {
        // Parent updates, such as dismissing a toast, must not recreate an open menu.
        Menu(content: content) {
            Label("More Game Actions", systemImage: "ellipsis")
                .labelStyle(.iconOnly)
                .font(.body.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 48, height: 48)
                .contentShape(.rect)
                .glassEffect(.regular.tint(accent.opacity(0.2)).interactive(), in: .circle)
        }
        .buttonStyle(.plain)
        .emulationToolbarTarget()
        .accessibilityIdentifier("emulation.actions")
    }
}

struct PerformanceBadgeOptions: Equatable {
    let fps, speed, frameTime, memory, available, thermal, artic, background: Bool

    init(preferences: PlaySessionSettings) {
        fps = preferences.value("performance_fps", fallback: true)
        speed = preferences.value("performance_speed", fallback: true)
        frameTime = preferences.value("performance_frame_time", fallback: false)
        memory = preferences.value("performance_memory", fallback: false)
        available = preferences.value("performance_available", fallback: false)
        thermal = preferences.value("performance_thermal", fallback: false)
        artic = preferences.value("performance_artic", fallback: false)
        background = preferences.value("performance_background", fallback: true)
    }
}

struct EmulationPerformanceBadge: View {
    let core: LPCore
    let options: PerformanceBadgeOptions
    let usesArticBase: Bool
    @State private var metrics: [String: NSNumber] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if options.fps {
                Text(L10n.format("%.0f FPS", metrics["fps"]?.doubleValue ?? 0))
            }
            if options.speed {
                Text(L10n.format("%.0f%% speed", (metrics["speed"]?.doubleValue ?? 0) * 100))
            }
            if options.frameTime {
                Text(L10n.format("%.1f ms / frame", metrics["frameTime"]?.doubleValue ?? 0))
            }
            if options.memory {
                Text(
                    L10n.format(
                        "RAM: %@",
                        ByteCountFormatter.string(
                            fromByteCount: metrics["memory"]?.int64Value ?? 0,
                            countStyle: .memory)))
            }
            if options.available {
                Text(
                    L10n.format(
                        "Available: %@",
                        ByteCountFormatter.string(
                            fromByteCount: metrics["available"]?.int64Value ?? 0,
                            countStyle: .memory)))
            }
            if options.thermal {
                let states = ["Nominal", "Fair", "Serious", "Critical"]
                let state = ProcessInfo.processInfo.thermalState.rawValue
                Text(
                    L10n.format(
                        "Thermal: %@",
                        L10n.text(states.indices.contains(state) ? states[state] : "Unknown")))
            }
            if options.artic && usesArticBase {
                Text(
                    L10n.format(
                        "Artic: %@/s",
                        ByteCountFormatter.string(
                            fromByteCount: metrics["articTraffic"]?.int64Value ?? 0,
                            countStyle: .file)))
            }
        }
        .font(.caption.monospacedDigit())
        .padding(9)
        .glassEffect(
            options.background ? .regular.tint(.black.opacity(0.5)) : .identity,
            in: .rect(cornerRadius: 10)
        )
        .task { await updateMetrics() }
    }

    private func updateMetrics() async {
        // Telemetry updates belong to this badge, not to the screen which hosts the menu.
        while !Task<Never, Never>.isCancelled {
            metrics = await core.performance()
            do {
                try await Task<Never, Never>.sleep(nanoseconds: 1_000_000_000)
            } catch { return }
        }
    }
}
