// Copyright 2026 Lollipop contributors
// Licensed under GPLv3 or any later version.
// Refer to LICENSE.txt.

import SwiftUI

struct OptionsView: View {
    @Bindable var model: AppModel
    let present: (HomeSheet) -> Void

    var body: some View {
        List {
            Section("Emulation") {
                NavigationLink {
                    CoreSettingsView(model: model, game: nil)
                } label: {
                    row(
                        "Core Settings", "slider.horizontal.3",
                        "Graphics, system, audio, and controls")
                }
                Button {
                    present(.artic)
                } label: {
                    row(
                        "Connect to Artic Base", "antenna.radiowaves.left.and.right",
                        "Play directly from a Nintendo 3DS")
                }
                Button {
                    present(.netplay)
                } label: {
                    row("Multiplayer", "person.2", "Join, browse, or host a room")
                }
                NavigationLink {
                    SystemFilesView(model: model)
                } label: {
                    row("System Files", "cpu", "Import system software and open the HOME Menu")
                }
            }
            Section("Storage") {
                Button {
                    model.openPicker(.packages)
                } label: {
                    row(
                        "Install CIA file", "square.and.arrow.down",
                        "Install applications, updates or DLC")
                }
                NavigationLink {
                    GameFoldersView(model: model)
                } label: {
                    row(
                        "Select Applications Folder", "folder",
                        "Allows Lollipop to populate the application list")
                }
                NavigationLink {
                    FolderContents(
                        folder: GameFolder(
                            name: L10n.text("Lollipop Data"), url: model.core.dataDirectory))
                } label: {
                    row("Lollipop Data", "externaldrive", "Browse, import, and share emulator data")
                }
            }
            Section("iPhone & iPad") {
                NavigationLink {
                    AppearanceSettings(appearance: model.appearance)
                } label: {
                    row("Appearance", "paintpalette", "Theme and accent color")
                }
                Button {
                    present(.airplay)
                } label: {
                    row(
                        "AirPlay Screen Mirroring", "airplay.video",
                        "Play on an Apple TV or compatible display")
                }
                NavigationLink {
                    ControllerSettings()
                } label: {
                    row("Controllers", "gamecontroller", "Connected controllers and button mapping")
                }
            }
            Section("Support") {
                Button {
                    present(.setup)
                } label: {
                    row("Setup", "list.bullet.rectangle", "Review permissions and data folders")
                }
                ShareLink(item: model.core.logFile) {
                    Label("Share Log", systemImage: "square.and.arrow.up")
                }
                let previousLog = model.core.logFile.deletingPathExtension().appendingPathExtension(
                    "old.txt")
                if FileManager.default.fileExists(atPath: previousLog.path) {
                    ShareLink(item: previousLog) {
                        Label("Share Previous Log", systemImage: "clock.arrow.circlepath")
                    }
                }
                NavigationLink {
                    AboutView(version: model.core.version)
                } label: {
                    Label("About Lollipop", systemImage: "info.circle")
                }
            }
        }
        .navigationTitle("Options")
    }

    private func row(_ title: String, _ icon: String, _ subtitle: String) -> some View {
        SettingsNavigationLabel(title: title, subtitle: subtitle, icon: icon)
    }
}

struct SettingsNavigationLabel: View {
    let title: String
    let subtitle: String
    let icon: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(.body, weight: .semibold))
                .foregroundStyle(.tint)
                .frame(width: 36, height: 36)
                .background(.tint.opacity(0.13), in: .rect(cornerRadius: 10))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.text(title)).foregroundStyle(.primary)
                Text(L10n.text(subtitle)).font(.subheadline).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }
}

struct GameFoldersView: View {
    @Bindable var model: AppModel

    var body: some View {
        List {
            Section("Imported Applications") {
                NavigationLink {
                    FolderContents(
                        folder: GameFolder(
                            name: L10n.text("Imported Applications"), url: model.gameDirectory))
                } label: {
                    Label("On My Device", systemImage: "iphone")
                }
            }
            Section("Linked Folders") {
                ForEach(model.folderBookmarks, id: \.self) { data in
                    Label(
                        model.resolveFolder(data)?.lastPathComponent
                            ?? L10n.text("Folder Unavailable"),
                        systemImage: "folder"
                    )
                    .swipeActions {
                        Button("Remove", role: .destructive) { model.removeFolder(data) }
                    }
                }
                Button("Select Applications Folder", systemImage: "folder.badge.plus") {
                    model.openPicker(.folder)
                }
            }
        }
        .navigationTitle("Applications Folders")
    }
}

struct AppearanceSettings: View {
    @Bindable var appearance: AppearancePreferences

    var body: some View {
        Form {
            Section("Appearance") {
                Picker("Appearance", selection: $appearance.mode) {
                    ForEach(AppearanceMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            Section("Color Theme") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 12)], spacing: 12) {
                    ForEach(AccentTheme.allCases) { theme in
                        let selected = appearance.accent == theme
                        Button {
                            appearance.accent = theme
                        } label: {
                            VStack(spacing: 8) {
                                RoundedRectangle(cornerRadius: 12)
                                    .fill(theme.color.gradient)
                                    .frame(height: 44)
                                    .overlay {
                                        if selected {
                                            Image(systemName: "checkmark")
                                                .font(.headline.bold()).foregroundStyle(.white)
                                                .shadow(color: .black.opacity(0.4), radius: 2)
                                        }
                                    }
                                Text(
                                    L10n.text(
                                        theme.rawValue == "Lollipop Orange"
                                            ? "Orange" : theme.rawValue)
                                )
                                .font(.caption.weight(.semibold)).foregroundStyle(.primary)
                                .lineLimit(1).minimumScaleFactor(0.8)
                            }
                            .padding(8)
                            .background(
                                selected
                                    ? theme.color.opacity(0.12) : Color.secondary.opacity(0.06),
                                in: .rect(cornerRadius: 16)
                            )
                            .overlay {
                                RoundedRectangle(cornerRadius: 16)
                                    .strokeBorder(selected ? theme.color : .clear, lineWidth: 2)
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(L10n.text(theme.rawValue))
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .navigationTitle("Appearance")
        .appAppearance(appearance)
    }
}

struct AirPlayHelp: View {
    @Environment(\.dismiss) private var dismiss
    var externalLayout: Binding<Int>? = nil
    var layoutChoices: [Int: String] = [:]

    var body: some View {
        Form {
            if let externalLayout {
                Section {
                    Picker(selection: externalLayout) {
                        ForEach(layoutChoices.keys.sorted(), id: \.self) { value in
                            Text(layoutChoices[value] ?? "").tag(value)
                        }
                    } label: {
                        Label("External Display Layout", systemImage: "rectangle.on.rectangle")
                    }
                    .pickerStyle(.navigationLink)
                } header: {
                    Text("External Display")
                } footer: {
                    Text(
                        "Mirror Device shows the same view as this device. Choose another layout to send a separate view to a supported AirPlay or wired display."
                    )
                }
            }
            Section {
                SettingsNavigationLabel(
                    title: "Open Control Center",
                    subtitle: "Swipe down from the top-right corner of your device.",
                    icon: "1.circle")
                SettingsNavigationLabel(
                    title: "Tap Screen Mirroring",
                    subtitle: "Choose your Apple TV, Mac, or compatible display.",
                    icon: "2.circle")
                SettingsNavigationLabel(
                    title: "Return to Lollipop",
                    subtitle: "Close Control Center and tap Done.",
                    icon: "3.circle")
            } header: {
                Text("Connect with AirPlay")
            } footer: {
                Text(
                    "Both devices should be on the same Wi-Fi network. Use Control Center to stop mirroring."
                )
            }
        }
        .navigationTitle("AirPlay & Displays")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("Done", systemImage: "checkmark") { dismiss() } }
    }
}

struct AboutView: View {
    let version: String

    var body: some View {
        List {
            Section {
                VStack(spacing: 8) {
                    BrandMark().frame(width: 84, height: 84)
                    Text(
                        Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
                            ?? "Lollipop"
                    )
                    .font(.title.bold())
                    if let appVersion = Bundle.main.object(
                        forInfoDictionaryKey: "CFBundleShortVersionString") as? String
                    {
                        Text("iOS Version \(appVersion)").font(.subheadline).foregroundStyle(
                            .secondary)
                    }
                    Text("Emulator engine: \(version)").font(.footnote).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding()
            }
            Section {
                if let source = metadataURL("LollipopSourceURL") {
                    Link(destination: source) {
                        Label(
                            "Lollipop Source Code",
                            systemImage: "chevron.left.forwardslash.chevron.right")
                    }
                }
                if let support = metadataURL("LollipopSupportURL") {
                    Link(destination: support) {
                        Label("Support and Reporting", systemImage: "questionmark.circle")
                    }
                }
                if let privacy = metadataURL("LollipopPrivacyURL") {
                    Link(destination: privacy) {
                        Label("Privacy Policy", systemImage: "hand.raised")
                    }
                }
                if let policy = Bundle.main.url(forResource: "Privacy", withExtension: "txt"),
                    let text = try? String(contentsOf: policy, encoding: .utf8)
                {
                    NavigationLink {
                        ScrollView {
                            Text(text).padding().frame(maxWidth: 620).frame(maxWidth: .infinity)
                        }
                        .navigationTitle("Privacy")
                    } label: {
                        Label("Privacy in Lollipop", systemImage: "hand.raised")
                    }
                }
                Link(destination: URL(string: "https://github.com/azahar-emu/azahar")!) {
                    Label("Azahar Engine Credits", systemImage: "heart")
                }
                if let license = Bundle.main.url(forResource: "LICENSE", withExtension: "txt"),
                    let text = try? String(contentsOf: license, encoding: .utf8)
                {
                    NavigationLink("Open Source License") {
                        ScrollView {
                            Text(text).font(.footnote.monospaced()).padding().textSelection(
                                .enabled)
                        }
                        .navigationTitle("License")
                    }
                }
                if let license = Bundle.main.url(
                    forResource: "ThirdPartyNotices", withExtension: "txt"),
                    let text = try? String(contentsOf: license, encoding: .utf8)
                {
                    NavigationLink("Third-Party Notices") {
                        ScrollView {
                            Text(text).font(.footnote.monospaced()).padding().textSelection(
                                .enabled)
                        }
                        .navigationTitle("Notices")
                    }
                }
            }
        }
        .navigationTitle("About")
    }

    private func metadataURL(_ key: String) -> URL? {
        guard let text = Bundle.main.object(forInfoDictionaryKey: key) as? String,
            let url = URL(string: text), url.scheme == "https", url.host != nil
        else { return nil }
        return url
    }
}
