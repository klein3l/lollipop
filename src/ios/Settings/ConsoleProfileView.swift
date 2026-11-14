// Copyright 2026 Lollipop contributors
// Licensed under GPLv3 or any later version.
// Refer to LICENSE.txt.

import SwiftUI

struct ConsoleProfileView: View {
    let core: LPCore
    @State private var loaded = false
    @State private var name = ""
    @State private var month = 1
    @State private var day = 1
    @State private var country = 49
    @State private var language = 1
    @State private var sound = 1
    @State private var coins = 0
    @State private var setup = false
    @State private var consoleID = ""
    @State private var mac = ""
    @State private var failure: String?
    @State private var status: String?
    @State private var regenerate: String?

    private let languages = [
        "Japanese", "English", "French", "German", "Italian", "Spanish",
        "Chinese (Simplified)", "Korean", "Dutch", "Portuguese", "Russian", "Chinese (Traditional)",
    ]

    var body: some View {
        Form {
            if !loaded {
                ProgressView("Reading Console Profile")
            } else {
                Section("Profile") {
                    TextField("Username", text: $name)
                        .onChange(of: name) { _, value in
                            if value.utf16.count > 10 {
                                name = String(value.prefix(whileUTF16CountAtMost: 10))
                            }
                        }
                    Picker("Birth Month", selection: $month) {
                        ForEach(1...12, id: \.self) { value in
                            Text(Calendar.current.monthSymbols[value - 1]).tag(value)
                        }
                    }
                    Picker("Birth Day", selection: $day) {
                        ForEach(1...maxDay, id: \.self) { Text(String($0)).tag($0) }
                    }
                    .onChange(of: month) { _, _ in day = min(day, maxDay) }
                    LabeledContent("Country Code") {
                        TextField("Country Code", value: $country, format: .number.grouping(.never))
                            .keyboardType(.numberPad).multilineTextAlignment(.trailing)
                    }
                    Picker("Language", selection: $language) {
                        ForEach(Array(languages.enumerated()), id: \.offset) {
                            Text(L10n.text($0.element)).tag($0.offset)
                        }
                    }
                    Picker("Sound Output", selection: $sound) {
                        Text("Mono").tag(0)
                        Text("Stereo").tag(1)
                        Text("Surround").tag(2)
                    }
                    Stepper("Play Coins: \(coins)", value: $coins, in: 0...300)
                    Toggle("Run System Setup", isOn: $setup)
                    if let status { Text(status).foregroundStyle(.secondary) }
                }
                Section("Identity") {
                    LabeledContent("Console ID", value: consoleID).fontDesign(.monospaced)
                    LabeledContent("MAC Address", value: mac).fontDesign(.monospaced)
                    Button("Regenerate Console ID", role: .destructive) {
                        regenerate = "Console ID"
                    }
                    Button("Regenerate MAC Address", role: .destructive) {
                        regenerate = "MAC Address"
                    }
                }
            }
        }
        .navigationTitle("Console Profile")
        .toolbar {
            Button("Save") { save() }.disabled(
                !loaded || name.isEmpty || !(0...255).contains(country))
        }
        .task { reload() }
        .confirmationDialog(
            L10n.format("Regenerate %@?", L10n.text(regenerate ?? "Identity")),
            isPresented: Binding(
                get: { regenerate != nil }, set: { if !$0 { regenerate = nil } }
            ), titleVisibility: .visible
        ) {
            Button("Regenerate", role: .destructive) {
                core.regenerateConsoleIdentity(regenerate == "MAC Address") {
                    failure = $0; reload()
                }
            }
        }
        .alert(
            "Console Profile",
            isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
    }

    private var maxDay: Int {
        [31, 29, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][min(max(month, 1), 12) - 1]
    }

    private func reload() {
        core.consoleProfile { values in
            name = values["name"] as? String ?? ""
            month = min(12, max(1, values["month"] as? Int ?? 1))
            day = min(maxDay, max(1, values["day"] as? Int ?? 1))
            country = values["country"] as? Int ?? 49
            language = values["language"] as? Int ?? 1
            sound = values["sound"] as? Int ?? 1
            coins = values["coins"] as? Int ?? 0
            setup = values["setup"] as? Bool ?? false
            consoleID = values["consoleID"] as? String ?? ""
            mac = values["mac"] as? String ?? ""
            loaded = true
        }
    }

    private func save() {
        let profile: [String: Any] = [
            "name": name, "month": month, "day": day, "country": country,
            "language": language, "sound": sound, "coins": coins, "setup": setup,
        ]
        core.saveConsoleProfile(profile) {
            failure = $0
            status = $0 == nil ? L10n.text("Profile saved") : nil
        }
    }
}

private extension String {
    func prefix(whileUTF16CountAtMost limit: Int) -> Substring {
        var length = 0
        return prefix {
            length += String($0).utf16.count
            return length <= limit
        }
    }
}
