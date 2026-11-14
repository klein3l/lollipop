// Copyright 2026 Lollipop contributors
// Licensed under GPLv3 or any later version.
// Refer to LICENSE.txt.

import AVFoundation
import SwiftUI

struct CoreSettingsView: View {
    var model: AppModel
    let game: String?
    var whilePlaying = false
    @State private var confirmingReset = false

    private let sections: [(String, String, String)] = [
        ("General", "gauge.with.dots.needle.50percent", "CPU, speed, and turbo"),
        ("System", "cpu", "Console profile, region, and clock"),
        ("System Services", "server.rack", "Low-level system module overrides"),
        ("Graphics", "display", "Resolution, background, and rendering"),
        ("Screen Layout", "rectangle.split.1x2", "Portrait, landscape, and external display"),
        ("Audio", "speaker.wave.2", "Sound and microphone"),
        ("Controls", "gamecontroller", "Controller and touch controls"),
        ("Camera", "camera", "Sources and orientation"),
        ("Performance Overlay", "chart.bar.xaxis", "Frame rate and other metrics"),
        ("Data Management", "externaldrive", "Virtual SD and compression"),
        ("Network", "network", "Server and account settings"),
        ("Debug", "ladybug", "Logs and developer tools"),
    ]

    var body: some View {
        List {
            Section {
                ForEach(sections, id: \.0) { section, icon, subtitle in
                    NavigationLink {
                        SettingsPage(
                            model: model, game: game, category: section, whilePlaying: whilePlaying)
                    } label: {
                        SettingsNavigationLabel(title: section, subtitle: subtitle, icon: icon)
                    }
                }
            } footer: {
                if whilePlaying {
                    Text(
                        "Resolution, background color, layout, volume, speed, and touch controls apply now. Other changes need Restart Game from the in-game menu."
                    )
                    if game == nil {
                        Text("Per-game overrides take priority over global settings.")
                    }
                } else if game != nil {
                    Text("Overrides for this game take effect the next time it starts.")
                }
            }
            Section {
                Button("Reset Settings", systemImage: "arrow.counterclockwise", role: .destructive)
                {
                    confirmingReset = true
                }
            }
        }
        .navigationTitle(L10n.text(game == nil ? "Global Settings" : "Game Settings"))
        .confirmationDialog(
            "Reset these settings?", isPresented: $confirmingReset, titleVisibility: .visible
        ) {
            Button("Reset Settings", role: .destructive) { model.settings.reset(game: game) }
        }
    }
}

struct SettingsPage: View {
    var model: AppModel
    let game: String?
    let category: String
    var whilePlaying = false

    private var settings: [CoreSetting] {
        model.settings.catalog.filter { $0.group == category && supports($0) }
    }

    var body: some View {
        Form {
            if category == "Graphics" { graphicsSections }
            if category == "General" { performanceSection }
            if category == "System", game == nil, !whilePlaying {
                Section {
                    NavigationLink {
                        ConsoleProfileView(core: model.core)
                    } label: {
                        Label("Console Profile", systemImage: "person.crop.circle")
                    }
                }
            }
            if category == "Camera" {
                cameraSection
            }
            if category == "Controls" {
                Section {
                    NavigationLink {
                        ControllerSettings()
                    } label: {
                        Label("Controller Mapping", systemImage: "gamecontroller")
                    }
                    NavigationLink {
                        ControllerHotkeySettings()
                    } label: {
                        Label("Controller Hotkeys", systemImage: "command")
                    }
                    Toggle(
                        "Touch Controls", isOn: customToggle("show_touch_controls", default: true))
                    Toggle(
                        "3DS Touchscreen", isOn: customToggle("touchscreen_enabled", default: true))
                    Toggle("Motion Controls", isOn: customToggle("motion_controls", default: true))
                    NavigationLink("Combo Button") { comboSettings }
                }
            }
            if category == "Performance Overlay" {
                Section {
                    Toggle(
                        "Show Performance Overlay",
                        isOn: customToggle("performance_overlay", default: false))
                    Toggle(
                        "Record Frame Times",
                        isOn: customToggle("record_frame_times", default: false))
                    Toggle(
                        "Glass Background",
                        isOn: customToggle("performance_background", default: true))
                    Picker(
                        "Position",
                        selection: Binding(
                            get: {
                                model.settings.value("performance_position", game: game) as? Int
                                    ?? 0
                            },
                            set: {
                                model.settings.write("performance_position", value: $0, game: game)
                            }
                        )
                    ) {
                        Text("Top Left").tag(0)
                        Text("Top Right").tag(1)
                        Text("Bottom Left").tag(2)
                        Text("Bottom Right").tag(3)
                    }
                }
                Section("Metrics") {
                    Toggle("Game FPS", isOn: customToggle("performance_fps", default: true))
                    Toggle(
                        "Emulation Speed", isOn: customToggle("performance_speed", default: true))
                    Toggle(
                        "Frame Time", isOn: customToggle("performance_frame_time", default: false))
                    Toggle("App Memory", isOn: customToggle("performance_memory", default: false))
                    Toggle(
                        "Available App Memory",
                        isOn: customToggle("performance_available", default: false))
                    Toggle(
                        "Device Thermal State",
                        isOn: customToggle("performance_thermal", default: false))
                    Toggle(
                        "Artic Base Traffic",
                        isOn: customToggle("performance_artic", default: false))
                }
            }
            if category != "Graphics" && category != "General" && !settings.isEmpty {
                Section {
                    ForEach(settings, content: configurableRow)
                } footer: {
                    if category == "System Services" {
                        Text(
                            "Low-level services require matching system modules imported from your console. Changes need Restart Game."
                        )
                    }
                }
            }
        }
        .navigationTitle(L10n.text(category))
        .navigationBarTitleDisplayMode(.inline)
        .alert(
            "Couldn’t Save Credential",
            isPresented: Binding(
                get: { model.settings.credentialError != nil },
                set: { if !$0 { model.settings.credentialError = nil } }
            )
        ) {
            Button("OK", role: .cancel) { model.settings.credentialError = nil }
        } message: {
            Text(model.settings.credentialError ?? "")
        }
    }

    private var performanceSection: some View {
        Group {
            Section {
                LabeledContent("CPU Engine", value: L10n.text("Fast Interpreter"))
                rows(["cpu_clock_percentage"])
            } header: {
                Text("CPU")
            } footer: {
                Text("The fast interpreter uses direct memory access and runs without JIT.")
            }
            Section("Emulation Speed") {
                Toggle(
                    "Limit Emulation Speed", isOn: customToggle("use_frame_limit", default: true))
                rows(["frame_limit", "turbo_limit"])
            }
        }
    }

    private let displayKeys = ["resolution_factor", "filter_mode", "use_integer_scaling"]
    private let renderingKeys = [
        "use_hw_shader", "antialiasing", "use_disk_shader_cache", "use_vsync", "async_presentation",
        "use_limit_frames_ahead_of_gpu",
        "async_shader_compilation", "use_skip_duplicate_frames",
    ]
    private let textureKeys = [
        "texture_filter", "texture_sampling", "custom_textures", "preload_textures",
        "async_custom_loading", "dump_textures",
    ]

    private var graphicsSections: some View {
        Group {
            Section {
                rows(["resolution_factor"])
                Picker(selection: displayScale) {
                    ForEach(DisplayRenderScale.allCases, id: \.rawValue) { scale in
                        Text(
                            scale == .full
                                ? L10n.text("100% (Full)")
                                : Double(scale.factor).formatted(.percent)
                        ).tag(scale)
                    }
                } label: {
                    Label("Display Render Scale", systemImage: "iphone")
                }
                .contextMenu { restoreGlobal([DisplayRenderScale.key]) }
                ColorPicker(selection: backgroundColor, supportsOpacity: false) {
                    Label("Background Color", systemImage: "paintpalette")
                }
                .contextMenu { restoreGlobal(ScreenBackground.keys) }
                rows(Array(displayKeys.dropFirst()))
            } header: {
                Text("Display")
            } footer: {
                Text(
                    whilePlaying
                        ? L10n.text(
                            "1× is the original 3DS resolution. Resolution, display scale, and background color apply immediately."
                        )
                        : L10n.text(
                            "1× is the original 3DS resolution. Display render scale defaults to 75% without JIT. Lower either scale to reduce graphics work. Changes apply the next time a game starts."
                        )
                )
            }
            Section("Rendering") { rows(renderingKeys) }
            Section("Textures") { rows(textureKeys) }
            Section("Advanced") {
                LabeledContent("Graphics API", value: L10n.text("Vulkan via Metal"))
                let visibleKeys = displayKeys + renderingKeys + textureKeys + ScreenBackground.keys
                ForEach(settings.filter { !visibleKeys.contains($0.id) }, content: configurableRow)
            }
        }
    }

    private var backgroundColor: Binding<CGColor> {
        Binding(
            get: { ScreenBackground { model.settings.value($0, game: game) }.color },
            set: {
                if let changes = ScreenBackground.changes(from: $0) {
                    model.settings.write(changes, game: game)
                }
            }
        )
    }

    private var displayScale: Binding<DisplayRenderScale> {
        Binding(
            get: { model.settings.displayRenderScale(game: game) },
            set: { model.settings.write(DisplayRenderScale.key, value: $0.rawValue, game: game) })
    }

    @ViewBuilder private func rows(_ keys: [String]) -> some View {
        ForEach(keys, id: \.self) { key in
            if let setting = settings.first(where: { $0.id == key }) {
                configurableRow(setting)
            }
        }
    }

    @ViewBuilder private func restoreGlobal(_ keys: [String]) -> some View {
        if let game, keys.contains(where: { model.settings.hasOverride($0, game: game) }) {
            Button("Use Global Setting", systemImage: "arrow.uturn.backward") {
                model.settings.write(
                    Dictionary(uniqueKeysWithValues: keys.map { ($0, nil as Any?) }), game: game)
            }
        }
    }

    @ViewBuilder private func configurableRow(_ setting: CoreSetting) -> some View {
        if setting.id == "network_token" {
            SecureField(setting.title, text: binding(setting, fallback: ""))
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .contextMenu { restoreGlobal([setting.id]) }
        } else {
            settingRow(setting).contextMenu { restoreGlobal([setting.id]) }
        }
    }

    private func supports(_ setting: CoreSetting) -> Bool {
        if setting.id == "secondary_display_layout" {
            return LPExternalDisplayController.supportsSeparateDisplay
        }
        return true
    }

    @ViewBuilder private func settingRow(_ setting: CoreSetting) -> some View {
        if setting.id == "resolution_factor" {
            Picker(selection: binding(setting, fallback: 1)) {
                ForEach(setting.choices.keys.sorted(), id: \.self) { scale in
                    if let label = setting.choices[scale] { Text(label).tag(scale) }
                }
            } label: {
                Label(setting.title, systemImage: "viewfinder")
            }
            .pickerStyle(.navigationLink)
        } else if !setting.choices.isEmpty {
            Picker(setting.title, selection: binding(setting, fallback: 0)) {
                ForEach(setting.choices.keys.sorted(), id: \.self) { key in
                    Text(setting.choices[key] ?? "").tag(key)
                }
            }
            .onChange(of: model.settings.value(setting.id, game: game) as? Int) { _, value in
                if setting.id == "input_type", value == 0 || value == 6 {
                    Task { _ = await AVCaptureDevice.requestAccess(for: .audio) }
                }
            }
        } else if setting.kind == "toggle" {
            Toggle(setting.title, isOn: binding(setting, fallback: false))
        } else if setting.kind == "text" {
            VStack(alignment: .leading) {
                Text(setting.title).font(.subheadline)
                TextField(setting.title, text: binding(setting, fallback: ""))
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .foregroundStyle(.secondary)
            }
        } else if setting.id == "init_time" {
            DatePicker(
                setting.title,
                selection: Binding(
                    get: {
                        Date(
                            timeIntervalSince1970: (model.settings.value(setting.id, game: game)
                                as? NSNumber)?.doubleValue ?? 0)
                    },
                    set: {
                        model.settings.write(
                            setting.id, value: Int($0.timeIntervalSince1970), game: game)
                    }
                ))
        } else if setting.id == "volume" {
            VStack(alignment: .leading) {
                LabeledContent {
                    Text(
                        (model.settings.value(setting.id, game: game) as? Double ?? 1),
                        format: .percent.precision(.fractionLength(0))
                    )
                    .monospacedDigit()
                } label: {
                    Label(setting.title, systemImage: "speaker.wave.2")
                }
                Slider(value: binding(setting, fallback: 1.0), in: 0...1)
                    .accessibilityLabel(setting.title)
            }
        } else {
            LabeledContent(setting.title) {
                if setting.kind == "decimal" {
                    TextField(
                        setting.title, value: binding(setting, fallback: 0.0), format: .number
                    )
                    .keyboardType(.numbersAndPunctuation)
                    .multilineTextAlignment(.trailing)
                    .frame(minWidth: 60)
                } else {
                    TextField(
                        setting.title, value: binding(setting, fallback: 0),
                        format: .number.grouping(.never)
                    )
                    .keyboardType(.numbersAndPunctuation)
                    .multilineTextAlignment(.trailing)
                    .frame(minWidth: 60)
                }
            }
        }
    }

    private var comboSettings: some View {
        Form {
            Section {
                ForEach(PadButton.allCases.filter { ![.debug, .gpio14, .power].contains($0) }) {
                    button in
                    Toggle(
                        button.title,
                        isOn: Binding(
                            get: {
                                let selected =
                                    model.settings.value("combo_buttons", game: game) as? [Int]
                                    ?? []
                                return selected.contains(button.rawValue)
                            },
                            set: { enabled in
                                var selected = Set(
                                    model.settings.value("combo_buttons", game: game) as? [Int]
                                        ?? [])
                                if enabled {
                                    selected.insert(button.rawValue)
                                } else {
                                    selected.remove(button.rawValue)
                                }
                                model.settings.write(
                                    "combo_buttons", value: selected.sorted(), game: game)
                            }
                        ))
                }
            } footer: {
                Text("Hold Combo on the touch overlay to press all selected buttons together.")
            }
        }
        .navigationTitle("Combo Button")
    }

    private var cameraSection: some View {
        ForEach(Array(["Outer Right", "Inner", "Outer Left"].enumerated()), id: \.offset) {
            index, title in
            let prefix = "camera_\(index)_"
            Section(L10n.text(title)) {
                Picker(
                    "Source",
                    selection: Binding(
                        get: {
                            model.settings.value(prefix + "mode", game: game) as? String ?? "blank"
                        },
                        set: { value in
                            model.settings.write(prefix + "mode", value: value, game: game)
                            if value == "front" || value == "back" {
                                Task { _ = await AVCaptureDevice.requestAccess(for: .video) }
                            }
                        }
                    )
                ) {
                    Text("Blank").tag("blank")
                    Text("Still Image").tag("image")
                    Text("Front Camera").tag("front")
                    Text("Back Camera").tag("back")
                }
                if model.settings.string(prefix + "mode", game: game) == "image" {
                    if !whilePlaying {
                        Button("Choose Image", systemImage: "photo") {
                            model.openPicker(.camera(prefix + "image", game))
                        }
                    } else {
                        Text("Choose a camera image from the library after leaving the game.")
                            .foregroundStyle(.secondary)
                    }
                    let path = model.settings.string(prefix + "image", game: game)
                    if !path.isEmpty {
                        Text(URL(fileURLWithPath: path).lastPathComponent).foregroundStyle(
                            .secondary)
                    }
                }
                Picker(
                    "Flip",
                    selection: Binding(
                        get: { model.settings.value(prefix + "flip", game: game) as? Int ?? 0 },
                        set: { model.settings.write(prefix + "flip", value: $0, game: game) }
                    )
                ) {
                    Text("Off").tag(0)
                    Text("Horizontal").tag(1)
                    Text("Vertical").tag(2)
                    Text("Both").tag(3)
                }
            }
        }
    }

    private func binding<T>(_ setting: CoreSetting, fallback: T) -> Binding<T> {
        Binding(
            get: { model.settings.value(setting.id, game: game) as? T ?? fallback },
            set: { model.settings.write(setting.id, value: $0, game: game) })
    }

    private func customToggle(_ key: String, default fallback: Bool) -> Binding<Bool> {
        Binding(
            get: { model.settings.value(key, game: game) as? Bool ?? fallback },
            set: { model.settings.write(key, value: $0, game: game) })
    }
}

struct ArticView: View {
    var model: AppModel
    let close: () -> Void
    @AppStorage("articAddress") private var address = ""
    @State private var failure = false

    var body: some View {
        Form {
            Section {
                TextField("192.168.1.10", text: $address)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Connect", systemImage: "antenna.radiowaves.left.and.right") {
                    if let endpoint = articEndpoint(address) {
                        address = endpoint
                        close()
                        model.launchSpecial("articbase://" + endpoint, title: "Artic Base")
                    } else {
                        failure = true
                    }
                }
                .disabled(address.isEmpty || model.operation != nil)
            } header: {
                Text("Console Address")
            } footer: {
                Text(
                    "Start Artic Base Server on your 3DS. Use its address and optionally add a port. The default port is 5543."
                )
            }
        }
        .navigationTitle("Artic Base")
        .toolbar { Button("Close", systemImage: "xmark", action: close) }
        .alert("Enter a Valid Address", isPresented: $failure) {
            Button("OK", role: .cancel) {}
        }
    }
}

func articEndpoint(_ value: String) -> String? {
    let endpoint = value.trimmingCharacters(in: .whitespacesAndNewlines)
    let parts = endpoint.split(separator: ":", omittingEmptySubsequences: false)
    guard (1...2).contains(parts.count), !parts[0].isEmpty,
        parts[0].utf8.allSatisfy({
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45
                || $0 == 46
        })
    else { return nil }
    if parts.count == 2, UInt16(parts[1]).map({ $0 > 0 }) != true { return nil }
    return endpoint
}

struct SystemFilesView: View {
    var model: AppModel
    @AppStorage("articAddress") private var address = ""
    @State private var oldInstalled = false
    @State private var newInstalled = false
    @State private var new3DS = true
    @State private var region = 1
    @State private var confirmation: Action?
    @State private var failure: String?

    private enum Action { case remove, unlink }

    var body: some View {
        Form {
            Section("System Software") {
                LabeledContent(
                    "Old Nintendo 3DS", value: L10n.text(oldInstalled ? "Installed" : "Incomplete"))
                LabeledContent(
                    "New Nintendo 3DS", value: L10n.text(newInstalled ? "Installed" : "Incomplete"))
                Picker("Console Model", selection: $new3DS) {
                    Text("Old Nintendo 3DS").tag(false)
                    Text("New Nintendo 3DS").tag(true)
                }
                TextField("Console Address", text: $address)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Import from 3DS", systemImage: "square.and.arrow.down") {
                    guard let endpoint = articEndpoint(address) else {
                        failure = L10n.text("Enter the address shown on your 3DS.")
                        return
                    }
                    let scheme = new3DS ? "articinin://" : "articinio://"
                    model.launchSpecial(scheme + endpoint, title: L10n.text("System Setup"))
                }
                .disabled(address.isEmpty || model.operation != nil)
            }
            Section("HOME Menu") {
                Picker("Region", selection: $region) {
                    ForEach(
                        Array(
                            [
                                "Japan", "North America", "Europe", "Australia", "China", "Korea",
                                "Taiwan",
                            ]
                            .enumerated()), id: \.offset
                    ) { index, name in Text(L10n.text(name)).tag(index) }
                }
                Button("Open HOME Menu", systemImage: "house") {
                    let path = model.core.homeMenuPath(region)
                    if path.isEmpty {
                        failure = L10n.text("Install the system files for this region first.")
                    } else {
                        model.launchSpecial(path, title: L10n.text("Nintendo 3DS HOME Menu"))
                    }
                }
            }
            Section {
                Button("Unlink Console", systemImage: "link.badge.minus", role: .destructive) {
                    confirmation = .unlink
                }
                Button("Remove System Files", systemImage: "trash", role: .destructive) {
                    confirmation = .remove
                }
            }
        }
        .navigationTitle("System Files")
        .task { refresh() }
        .onChange(of: model.game?.id) { _, value in if value == nil { refresh() } }
        .confirmationDialog(
            L10n.text(confirmation == .unlink ? "Unlink the console?" : "Remove system files?"),
            isPresented: Binding(
                get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }),
            titleVisibility: .visible
        ) {
            if confirmation == .unlink {
                Button("Unlink", role: .destructive) {
                    model.core.unlinkConsole {
                        failure = $0; refresh()
                    }
                }
            } else {
                Button("Remove", role: .destructive) {
                    model.core.removeSystemFiles(new3DS) {
                        failure = $0; refresh()
                    }
                }
            }
        }
        .alert(
            "System Files",
            isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
    }

    private func refresh() {
        model.core.systemStatus {
            oldInstalled = $0; newInstalled = $1
        }
    }
}
