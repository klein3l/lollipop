// Copyright 2026 Lollipop contributors
// Licensed under GPLv3 or any later version.
// Refer to LICENSE.txt.

import SwiftUI
import UniformTypeIdentifiers

struct GameDetails: View {
    var model: AppModel
    let game: LPGame
    @State private var removal: Removal?
    @State private var folder: GameFolder?

    private struct Removal {
        let title: String
        var id: UInt64?
        var media: Int?
    }

    var body: some View {
        List {
            Section {
                VStack(spacing: 12) {
                    GameArtwork(game: game)
                        .frame(width: 80, height: 80)
                        .padding(8)
                        .background(.tint.opacity(0.12), in: .rect(cornerRadius: 20))
                    Text(game.title).font(.title2.bold()).multilineTextAlignment(.center)
                    if !game.publisher.isEmpty {
                        Text(game.publisher).font(.subheadline).foregroundStyle(.secondary)
                    }
                    Button {
                        model.launch(game)
                    } label: {
                        Label("Play", systemImage: "play.fill")
                            .labelStyle(.titleAndIcon)
                            .font(.headline)
                            .padding(.horizontal, 16)
                            .frame(minHeight: 36)
                    }
                    .buttonStyle(.glassProminent)
                    .accessibilityIdentifier("gameDetails.play")
                    .disabled(model.operation != nil)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .listRowBackground(Color.clear)
            }
            Section("Game Info") {
                info("Format", icon: "doc", value: game.format)
                if !game.regions.isEmpty { info("Region", icon: "globe", value: game.regions) }
                if game.titleID != 0 {
                    LabeledContent {
                        Text(String(format: "%016llX", game.titleID))
                            .fontDesign(.monospaced).textSelection(.enabled)
                    } label: {
                        Label("Title ID", systemImage: "number")
                    }
                }
                if game.playTime > 0 {
                    info(
                        "Play Time", icon: "clock",
                        value: Duration.seconds(game.playTime)
                            .formatted(
                                .units(
                                    allowed: [.hours, .minutes, .seconds], width: .abbreviated,
                                    maximumUnitCount: 2)))
                }
            }
            Section("Game Options") {
                NavigationLink {
                    CoreSettingsView(model: model, game: model.gameID(game))
                } label: {
                    Label("Per-Game Settings", systemImage: "slider.horizontal.3")
                }
                if game.titleID != 0 {
                    NavigationLink {
                        CheatsView(model: model, titleID: game.titleID)
                    } label: {
                        Label("Cheats", systemImage: "chevron.left.forwardslash.chevron.right")
                    }
                }
                Button(
                    model.favorites.contains(model.gameID(game))
                        ? L10n.text("Remove Favorite") : L10n.text("Add to Favorites"),
                    systemImage: model.favorites.contains(model.gameID(game))
                        ? "heart.slash" : "heart"
                ) {
                    model.toggleFavorite(game)
                }
                Button("Install Update or DLC", systemImage: "square.and.arrow.down") {
                    model.openPicker(.packages)
                }
                .disabled(model.operation != nil)
                if game.cartridge {
                    Button(
                        L10n.text(
                            model.cartridge?.path == game.path
                                ? "Eject Cartridge" : "Insert Cartridge"),
                        systemImage: "rectangle.portrait.and.arrow.right"
                    ) {
                        model.cartridge = model.cartridge?.path == game.path ? nil : game
                    }
                }
                if game.media < 0,
                    ["3ds", "cci", "cxi", "3dsx", "zcci", "zcxi", "z3dsx", "z3ds"].contains(
                        URL(fileURLWithPath: game.path).pathExtension.lowercased())
                {
                    Button(
                        L10n.text(game.compressed ? "Decompress Game" : "Compress Game"),
                        systemImage: game.compressed
                            ? "arrow.up.left.and.arrow.down.right"
                            : "arrow.down.right.and.arrow.up.left"
                    ) {
                        model.convert(game)
                    }
                    .disabled(model.operation != nil)
                }
            }
            if game.titleID != 0 {
                Section("Game Data") {
                    let folders = model.core.folders(for: game)
                    ForEach(folders.keys.sorted(), id: \.self) { name in
                        if let path = folders[name] {
                            Button(L10n.text(name), systemImage: "folder") {
                                folder = GameFolder(
                                    name: L10n.text(name), url: URL(fileURLWithPath: path))
                            }
                        }
                    }
                    Button("Clear Shader Cache", systemImage: "eraser") {
                        model.core.clearShaderCache(game.titleID) { failure in
                            Task { @MainActor in
                                if let failure {
                                    model.fail("Couldn’t Clear Shader Cache", failure)
                                }
                            }
                        }
                    }
                }
            }
            Section("Remove Content") {
                if game.media >= 0 {
                    Button("Uninstall Game", systemImage: "trash", role: .destructive) {
                        removal = Removal(title: "Uninstall this game?", id: game.titleID)
                    }
                } else if game.path.hasPrefix(model.gameDirectory.path + "/") {
                    Button("Delete Imported File", systemImage: "trash", role: .destructive) {
                        removal = Removal(title: "Delete the imported game file?")
                    }
                }
                if game.titleID >> 32 == 0x00040000 {
                    Button("Uninstall Update", systemImage: "trash", role: .destructive) {
                        removal = Removal(
                            title: "Uninstall the update?",
                            id: (game.titleID & 0xffffffff) | 0x0004000e00000000, media: 1)
                    }
                    Button("Uninstall DLC", systemImage: "trash", role: .destructive) {
                        removal = Removal(
                            title: "Uninstall DLC?",
                            id: (game.titleID & 0xffffffff) | 0x0004008c00000000, media: 1)
                    }
                }
            }
        }
        .navigationTitle("Game Details")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(
            L10n.text(removal?.title ?? "Remove Content"),
            isPresented: Binding(
                get: { removal != nil }, set: { if !$0 { removal = nil } }
            ), titleVisibility: .visible
        ) {
            if let removal {
                Button("Remove", role: .destructive) {
                    model.remove(game, titleID: removal.id, media: removal.media)
                }
            }
        }
        .sheet(item: $folder) { folder in
            NavigationStack { FolderContents(folder: folder) }
        }
    }

    private func info(_ title: String, icon: String, value: String) -> some View {
        LabeledContent {
            Text(value)
        } label: {
            Label(L10n.text(title), systemImage: icon)
        }
    }
}

struct GameFolder: Identifiable {
    let name: String
    let url: URL
    var id: URL { url }
}

struct FolderContents: View {
    let folder: GameFolder
    @State private var entries: [URL] = []
    @State private var importing = false
    @State private var error: String?

    var body: some View {
        List(entries, id: \.self) { entry in
            if entry.hasDirectoryPath {
                NavigationLink {
                    FolderContents(folder: GameFolder(name: entry.lastPathComponent, url: entry))
                } label: {
                    Label(entry.lastPathComponent, systemImage: "folder")
                }
            } else {
                ShareLink(item: entry) { Label(entry.lastPathComponent, systemImage: "doc") }
            }
        }
        .overlay {
            if entries.isEmpty { ContentUnavailableView("Empty Folder", systemImage: "folder") }
        }
        .navigationTitle(folder.name)
        .toolbar {
            Button("Import File", systemImage: "plus") { importing = true }
        }
        .fileImporter(
            isPresented: $importing, allowedContentTypes: [.data, .folder],
            allowsMultipleSelection: true, onCompletion: importFiles
        )
        .alert(
            "Import Failed",
            isPresented: Binding(
                get: { error != nil },
                set: { if !$0 { error = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
        .task { load() }
    }

    private func importFiles(_ result: Result<[URL], Error>) {
        do {
            for url in try result.get() { _ = try AppModel.copyToLibrary(url, folder: folder.url) }
            load()
        } catch { self.error = error.localizedDescription }
    }

    private func load() {
        entries =
            ((try? FileManager.default.contentsOfDirectory(
                at: folder.url, includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles])) ?? [])
            .sorted {
                $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent)
                    == .orderedAscending
            }
    }
}
