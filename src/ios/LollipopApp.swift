// Copyright 2026 Lollipop contributors
// Licensed under GPLv3 or any later version.
// Refer to LICENSE.txt.

import SwiftUI
import UniformTypeIdentifiers

@main
struct LollipopApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            AppRootView(model: model)
        }
    }
}

private struct AppRootView: View {
    @Bindable var model: AppModel

    var body: some View {
        Group {
            if model.setupComplete {
                HomeView(model: model)
            } else {
                SetupView(model: model) { model.setupComplete = true }
            }
        }
        .appAppearance(model.appearance)
    }
}

struct AppNotice: Identifiable {
    let id = UUID()
    let title: String
    let message: String
}

struct GameRequest: Identifiable {
    let id = UUID()
    let path: String
    let title: String
    let game: LPGame?
    let cartridge: LPGame?
    let settings: [String: Any]
}

struct ImportRequest {
    enum Kind { case games, folder, packages, camera(String, String?) }
    let kind: Kind

    var types: [UTType] {
        switch kind {
        case .folder: [.folder]
        case .camera: [.image]
        case .games, .packages: [.data]
        }
    }

    var allowsMultiple: Bool {
        switch kind {
        case .games, .packages: true
        default: false
        }
    }
}

@MainActor
@Observable
final class AppModel {
    let core = LPCore.shared
    let defaults = UserDefaults.standard
    let multiplayer = MultiplayerModel()
    let settings = SettingsStore()
    let appearance = AppearancePreferences()
    var games: [LPGame] = []
    var favorites: Set<String>
    var recent: [String]
    var folderBookmarks: [Data]
    var setupComplete: Bool { didSet { defaults.set(setupComplete, forKey: "setupComplete") } }
    var notice: AppNotice?
    var game: GameRequest?
    var cartridge: LPGame?
    var isScanning = false
    var operation: String?
    var progress: Double = 0
    var importRequest: ImportRequest?
    var isImporting = false
    private var scanGeneration = 0

    nonisolated static let formats: Set<String> = [
        "3ds", "3dsx", "app", "axf", "cci", "cxi", "elf", "z3ds", "z3dsx", "zcci", "zcxi",
    ]

    init() {
        let defaults = UserDefaults.standard
        favorites = Set(defaults.stringArray(forKey: "favorites") ?? [])
        recent = defaults.stringArray(forKey: "recentGames") ?? []
        setupComplete = defaults.bool(forKey: "setupComplete")
        folderBookmarks = defaults.array(forKey: "gameFolders") as? [Data] ?? []
    }

    var accent: Color { appearance.accent.color }

    var gameDirectory: URL {
        core.dataDirectory.appending(path: "Games", directoryHint: .isDirectory)
    }

    func gameID(_ game: LPGame) -> String {
        let root = core.dataDirectory.path
        return game.path.hasPrefix(root + "/") ? String(game.path.dropFirst(root.count)) : game.path
    }

    func toggleFavorite(_ game: LPGame) {
        let id = gameID(game)
        if !favorites.insert(id).inserted {
            favorites.remove(id)
        }
        defaults.set(favorites.sorted(), forKey: "favorites")
    }

    func fail(_ title: String, _ message: String) {
        notice = AppNotice(title: L10n.text(title), message: message)
    }

    func openPicker(_ kind: ImportRequest.Kind) {
        importRequest = ImportRequest(kind: kind)
        isImporting = true
    }

    func resolveFolder(_ data: Data) -> URL? {
        var stale = false
        return try? URL(resolvingBookmarkData: data, bookmarkDataIsStale: &stale)
    }

    func addApplicationsFolder(_ url: URL) throws {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else {
            throw CocoaError(.fileReadUnsupportedScheme)
        }
        if !folderBookmarks.compactMap(resolveFolder).contains(url) {
            folderBookmarks.append(try url.bookmarkData(options: .minimalBookmark))
            defaults.set(folderBookmarks, forKey: "gameFolders")
        }
    }

    func removeFolder(_ data: Data) {
        folderBookmarks.removeAll { $0 == data }
        defaults.set(folderBookmarks, forKey: "gameFolders")
        refresh()
    }

    func refresh() {
        scanGeneration += 1
        let generation = scanGeneration
        let roots = [gameDirectory] + folderBookmarks.compactMap(resolveFolder)
        isScanning = true
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Self.scanFiles(in: roots)
            }.value
            let titles = await core.scan(result.paths)
            result.leases.forEach { $0.stopAccessingSecurityScopedResource() }
            guard generation == scanGeneration else { return }
            games = titles.sorted {
                $0.title.localizedStandardCompare($1.title) == .orderedAscending
            }
            isScanning = false
        }
    }

    nonisolated private static func scanFiles(in roots: [URL]) -> (paths: [String], leases: [URL]) {
        let manager = FileManager.default
        var paths = Set<String>()
        var leases: [URL] = []
        for root in roots {
            if root.startAccessingSecurityScopedResource() { leases.append(root) }
            guard
                let entries = manager.enumerator(
                    at: root, includingPropertiesForKeys: [.isRegularFileKey],
                    options: [.skipsHiddenFiles, .skipsPackageDescendants]
                )
            else { continue }
            for case let url as URL in entries {
                if formats.contains(url.pathExtension.lowercased()),
                    (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
                {
                    paths.insert(url.path)
                }
            }
        }
        return (paths.sorted(), leases)
    }

    func consumeImport(_ result: Result<[URL], Error>) {
        guard let importRequest else { return }
        do {
            let urls = try result.get()
            switch importRequest.kind {
            case .games: importGames(urls)
            case .packages: installPackages(urls)
            case .folder:
                guard let url = urls.first else { return }
                try addApplicationsFolder(url)
                refresh()
            case .camera(let key, let game):
                guard let url = urls.first else { return }
                let folder = core.dataDirectory.appending(
                    path: "Camera", directoryHint: .isDirectory)
                let destination = try Self.copyToLibrary(url, folder: folder)
                settings.write(key, value: destination.path, game: game)
            }
        } catch {
            fail("Import Failed", error.localizedDescription)
        }
    }

    nonisolated static func copyToLibrary(_ source: URL, folder: URL) throws -> URL {
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let original = folder.appending(path: source.lastPathComponent)
        let stem = source.deletingPathExtension().lastPathComponent
        let ext = source.pathExtension
        var target = original
        var index = 2
        while files.fileExists(atPath: target.path) {
            let name = "\(stem) \(index)"
            target = folder.appending(path: ext.isEmpty ? name : "\(name).\(ext)")
            index += 1
        }
        var coordinationError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(
            readingItemAt: source, options: [], error: &coordinationError
        ) {
            do { try files.copyItem(at: $0, to: target) } catch { copyError = error }
        }
        if let error = coordinationError ?? copyError { throw error }
        return target
    }

    func importGames(_ urls: [URL]) {
        guard operation == nil, !urls.isEmpty else { return }
        operation = L10n.text("Importing Games")
        progress = 0
        let folder = gameDirectory
        Task {
            var errors: [String] = []
            for (index, url) in urls.enumerated() {
                do {
                    let suffix = url.pathExtension.lowercased()
                    guard Self.formats.contains(suffix) else {
                        errors.append(
                            L10n.format("%@ uses an unsupported extension.", url.lastPathComponent))
                        continue
                    }
                    _ = try await Task.detached(priority: .userInitiated) {
                        try Self.copyToLibrary(url, folder: folder)
                    }.value
                } catch {
                    errors.append("\(url.lastPathComponent) — \(error.localizedDescription)")
                }
                progress = Double(index + 1) / Double(urls.count)
            }
            operation = nil
            refresh()
            if !errors.isEmpty {
                fail("Some Games Couldn’t Be Imported", errors.joined(separator: "\n"))
            }
        }
    }

    func installPackages(_ urls: [URL]) {
        guard operation == nil, !urls.isEmpty else { return }
        operation = L10n.text("Installing CIA")
        progress = 0
        let staging = FileManager.default.temporaryDirectory
            .appending(path: "CIA-" + UUID().uuidString, directoryHint: .isDirectory)
        let compress = settings.bool("compress_cia_installs")
        Task {
            defer {
                try? FileManager.default.removeItem(at: staging)
                operation = nil
                refresh()
            }
            var failures: [String] = []
            for (index, url) in urls.enumerated() {
                guard ["cia", "zcia"].contains(url.pathExtension.lowercased()) else {
                    failures.append(L10n.format("%@ is not a CIA package.", url.lastPathComponent))
                    continue
                }
                do {
                    let local = try await Task.detached(priority: .userInitiated) {
                        try Self.copyToLibrary(url, folder: staging)
                    }.value
                    let failure: String? = await withCheckedContinuation { continuation in
                        core.install(local.path, compress: compress) { value in
                            self.progress = (Double(index) + value) / Double(urls.count)
                        } completion: {
                            continuation.resume(returning: $0)
                        }
                    }
                    try? FileManager.default.removeItem(at: local)
                    if let failure { failures.append("\(url.lastPathComponent) — \(failure)") }
                } catch {
                    failures.append("\(url.lastPathComponent) — \(error.localizedDescription)")
                }
                progress = Double(index + 1) / Double(urls.count)
            }
            if !failures.isEmpty { fail("Installation Failed", failures.joined(separator: "\n")) }
        }
    }

    func launch(_ item: LPGame) {
        guard game == nil, operation == nil else { return }
        let id = gameID(item)
        recent.removeAll { $0 == id }
        recent.insert(id, at: 0)
        recent = Array(recent.prefix(12))
        defaults.set(recent, forKey: "recentGames")
        game = GameRequest(
            path: item.path, title: item.title, game: item, cartridge: cartridge,
            settings: settings.effective(game: id))
    }

    func launchSpecial(_ path: String, title: String) {
        guard game == nil, operation == nil else { return }
        game = GameRequest(
            path: path, title: title, game: nil, cartridge: cartridge,
            settings: settings.effective(game: nil))
    }

    func endGame(_ error: String?) {
        game = nil
        refresh()
        if let error { fail("Emulation Ended", error) }
    }

    func convert(_ game: LPGame) {
        guard operation == nil else { return }
        let input = URL(fileURLWithPath: game.path)
        let extensionMap = [
            "3ds": "zcci", "cci": "zcci", "cxi": "zcxi", "3dsx": "z3dsx",
            "zcci": "cci", "zcxi": "cxi", "z3dsx": "3dsx", "z3ds": "cci",
        ]
        guard let ext = extensionMap[input.pathExtension.lowercased()] else { return }
        try? FileManager.default.createDirectory(
            at: gameDirectory, withIntermediateDirectories: true)
        var output = gameDirectory.appending(path: input.deletingPathExtension().lastPathComponent)
            .appendingPathExtension(ext)
        if FileManager.default.fileExists(atPath: output.path) {
            output = output.deletingPathExtension().appendingPathExtension(
                UUID().uuidString + "." + ext)
        }
        let lease = leaseForGame(path: game.path)
        operation = L10n.text(game.compressed ? "Decompressing Game" : "Compressing Game")
        progress = 0
        core.convert(game.path, to: output.path, decompress: game.compressed) { [weak self] value in
            self?.progress = value
        } completion: { [weak self] failure in
            lease?.stopAccessingSecurityScopedResource()
            Task { @MainActor in
                self?.operation = nil
                if let failure { self?.fail("Conversion Failed", failure) }
                self?.refresh()
            }
        }
    }

    func leaseForGame(path: String) -> URL? {
        for root in folderBookmarks.compactMap(resolveFolder) where path.hasPrefix(root.path + "/")
        {
            if root.startAccessingSecurityScopedResource() { return root }
        }
        return nil
    }

    func remove(_ game: LPGame, titleID: UInt64? = nil, media: Int? = nil) {
        if let titleID {
            core.uninstall(titleID, media: media ?? game.media) { [weak self] failure in
                Task { @MainActor in
                    if let failure { self?.fail("Couldn’t Remove Content", failure) }
                    self?.refresh()
                }
            }
        } else if game.media < 0 {
            guard game.path.hasPrefix(gameDirectory.path + "/") else { return }
            do {
                try FileManager.default.removeItem(atPath: game.path)
                refresh()
            } catch { fail("Couldn’t Remove Game", error.localizedDescription) }
        }
    }
}
