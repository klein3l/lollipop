// Copyright 2026 Lollipop contributors
// Licensed under GPLv3 or any later version.
// Refer to LICENSE.txt.

import SwiftUI

enum OverlayControls {
    static let items: [(String, String)] = [
        ("a", "A"), ("b", "B"), ("x", "X"), ("y", "Y"), ("l", "L"), ("r", "R"),
        ("zl", "ZL"), ("zr", "ZR"), ("start", "Start"), ("select", "Select"), ("home", "Home"),
        ("circle", "Circle Pad"), ("dpad", "D-Pad"), ("cstick", "C-Stick"), ("combo", "Combo"),
    ]
    static func scale(_ key: String, data: Data) -> Double {
        let value = (try? JSONDecoder().decode([String: Double].self, from: data))?[key] ?? 1
        return value.isFinite ? min(1.5, max(0.5, value)) : 1
    }
}

struct OverlayControlsSettings: View {
    @AppStorage("overlayControlScales") private var scales = Data()
    @AppStorage("overlayHiddenButtons") private var hidden = ""

    var body: some View {
        Form {
            Section {
                ForEach(OverlayControls.items, id: \.0) { key, title in
                    let label = ["start", "select"].contains(key) ? title : L10n.text(title)
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle(
                            label,
                            isOn: Binding(
                                get: { !hidden.split(separator: ",").contains(Substring(key)) },
                                set: { visible in
                                    var values = Set(hidden.split(separator: ",").map(String.init))
                                    if visible { values.remove(key) } else { values.insert(key) }
                                    hidden = values.sorted().joined(separator: ",")
                                }
                            ))
                        if !hidden.split(separator: ",").contains(Substring(key)) {
                            LabeledContent(
                                "Size",
                                value: OverlayControls.scale(key, data: scales)
                                    .formatted(.percent.precision(.fractionLength(0)))
                            )
                            .font(.subheadline).foregroundStyle(.secondary)
                            Slider(
                                value: Binding(
                                    get: { OverlayControls.scale(key, data: scales) },
                                    set: { value in
                                        var values =
                                            (try? JSONDecoder().decode(
                                                [String: Double].self, from: scales)) ?? [:]
                                        values[key] = value
                                        scales = (try? JSONEncoder().encode(values)) ?? Data()
                                    }
                                ), in: 0.5...1.5, step: 0.05
                            ).accessibilityLabel(L10n.format("%@ Size", label))
                        }
                    }
                    .padding(.vertical, 4)
                }
            } footer: {
                Text(
                    "Control sizes are multiplied by the overall overlay scale. Applies immediately to all games."
                )
            }
            Button("Restore All Controls", systemImage: "arrow.counterclockwise") {
                scales = Data()
                hidden = ""
            }
        }
        .navigationTitle("Individual Controls")
        .navigationBarTitleDisplayMode(.inline)
    }
}
