// Copyright 2026 Lollipop contributors
// Licensed under GPLv3 or any later version.
// Refer to LICENSE.txt.

import SwiftUI

struct HomeView: View {
    enum Page: Hashable { case games, options, search }
    @Bindable var model: AppModel
    @State private var page: Page = .games
    @State private var sheet: HomeSheet?
    @State private var query = ""
    @State private var filter: GameLibrary.Filter = .all

    var body: some View {
        TabView(selection: $page) {
            Tab("Library", systemImage: "square.grid.2x2", value: .games) {
                NavigationStack {
                    GameLibrary(model: model, filter: $filter)
                        .navigationTitle("Library")
                        .toolbar { libraryToolbar }
                }
            }
            Tab("Options", systemImage: "gearshape", value: .options) {
                NavigationStack {
                    OptionsView(model: model) { sheet = $0 }
                }
            }
            Tab(value: .search, role: .search) {
                NavigationStack {
                    List {
                        ForEach(searchResults, id: \.path) { game in
                            NavigationLink {
                                GameDetails(model: model, game: game)
                            } label: {
                                GameRow(game: game)
                            }
                        }
                    }
                    .overlay {
                        if searchResults.isEmpty && !query.isEmpty {
                            ContentUnavailableView.search(text: query)
                        }
                    }
                    .navigationTitle("Search")
                    .searchable(text: $query, prompt: "Search")
                }
            }
        }
        .task { model.refresh() }
        .fileImporter(
            isPresented: $model.isImporting,
            allowedContentTypes: model.importRequest?.types ?? [.data],
            allowsMultipleSelection: model.importRequest?.allowsMultiple ?? false
        ) { result in
            model.consumeImport(result)
        }
        .sheet(item: $sheet) { item in
            NavigationStack {
                switch item {
                case .setup: SetupView(model: model) { sheet = nil }
                case .artic: ArticView(model: model) { sheet = nil }
                case .netplay: NetplayView(model: model)
                case .airplay: AirPlayHelp()
                }
            }
            .presentationDragIndicator(.visible)
            .appAppearance(model.appearance)
        }
        .fullScreenCover(item: $model.game) { request in
            EmulationView(model: model, request: request)
                .interactiveDismissDisabled()
        }
        .alert(item: $model.notice) { notice in
            Alert(
                title: Text(notice.title), message: Text(notice.message),
                dismissButton: .default(Text("OK")))
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if let operation = model.operation {
                VStack(alignment: .leading, spacing: 5) {
                    Text(operation).font(.footnote.weight(.semibold))
                    ProgressView(value: model.progress)
                }
                .padding(12)
                .glassEffect(.regular, in: .rect(cornerRadius: 18))
                .padding(.horizontal)
            }
        }
    }

    private var searchResults: [LPGame] {
        let value = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return [] }
        return model.games.filter {
            [$0.title, $0.publisher, String(format: "%016llX", $0.titleID)]
                .contains { $0.localizedCaseInsensitiveContains(value) }
        }
    }

    @ToolbarContentBuilder private var libraryToolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button {
                sheet = .netplay
            } label: {
                Label(
                    "Multiplayer",
                    systemImage: model.multiplayer.isJoined ? "person.2.fill" : "person.2")
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Button("Select Applications Folder", systemImage: "folder.badge.plus") {
                    model.openPicker(.folder)
                }
                Button("Import Applications", systemImage: "plus") { model.openPicker(.games) }
                Button("Install CIA", systemImage: "square.and.arrow.down") {
                    model.openPicker(.packages)
                }
            } label: {
                Label("Add Games", systemImage: "plus")
            }
            .accessibilityIdentifier("library.add")
        }
    }
}

enum HomeSheet: String, Identifiable {
    case setup, artic, netplay, airplay
    var id: Self { self }
}

struct BrandMark: View {
    var body: some View {
        if let url = Bundle.main.url(forResource: "azahar", withExtension: "png"),
            let image = UIImage(contentsOfFile: url.path)
        {
            Image(uiImage: image).resizable().scaledToFit()
                .accessibilityHidden(true)
        } else {
            Image(systemName: "sparkle").resizable().scaledToFit().accessibilityHidden(true)
        }
    }
}

struct GameLibrary: View {
    enum Filter: String, CaseIterable {
        case all = "All", recent = "Recent", favorites = "Favorites"
        var icon: String {
            switch self {
            case .all: "square.grid.2x2"
            case .recent: "clock"
            case .favorites: "heart"
            }
        }
    }

    var model: AppModel
    @Binding var filter: Filter
    @State private var details: LPGame?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if !model.games.isEmpty {
                    Picker("Filter Library", selection: $filter) {
                        ForEach(Filter.allCases, id: \.self) { item in
                            Text(L10n.text(item.rawValue)).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)
                }
                let games = visible
                if !games.isEmpty {
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 230), spacing: 14)], spacing: 14
                    ) {
                        ForEach(games, id: \.path) { game in
                            gameCard(game)
                        }
                    }
                } else if model.isScanning {
                    ProgressView("Scanning Library…")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 56)
                } else if model.games.isEmpty {
                    ContentUnavailableView {
                        Label("Add Your First Game", systemImage: "gamecontroller")
                    } description: {
                        Text("Import a game from Files or link an existing games folder.")
                    } actions: {
                        Button("Import Games", systemImage: "plus") { model.openPicker(.games) }
                            .buttonStyle(.glassProminent)
                        Button("Link Folder", systemImage: "folder.badge.plus") {
                            model.openPicker(.folder)
                        }
                        .buttonStyle(.glass)
                    }
                } else {
                    ContentUnavailableView(L10n.text(emptyMessage), systemImage: filter.icon)
                }
            }
            .frame(maxWidth: 1060)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationDestination(item: $details) { GameDetails(model: model, game: $0) }
        .refreshable { model.refresh() }
    }

    private var emptyMessage: String {
        switch filter {
        case .all: "No Games"
        case .recent: "No Recent Games"
        case .favorites: "No Favorites Yet"
        }
    }

    private func gameCard(_ game: LPGame) -> some View {
        let favorite = model.favorites.contains(model.gameID(game))
        return Button {
            model.launch(game)
        } label: {
            GameRow(game: game, favorite: favorite)
                .padding(14)
                .frame(maxWidth: .infinity, minHeight: 82, alignment: .leading)
                .background(
                    Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 16)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 16).strokeBorder(.quaternary)
                        .allowsHitTesting(false)
                }
        }
        .buttonStyle(.plain)
        .contextMenu { gameMenu(game) }
    }

    private var visible: [LPGame] {
        switch filter {
        case .all: model.games
        case .favorites: model.games.filter { model.favorites.contains(model.gameID($0)) }
        case .recent: model.recent.compactMap { id in model.games.first { model.gameID($0) == id } }
        }
    }

    @ViewBuilder private func gameMenu(_ game: LPGame) -> some View {
        Button("Play", systemImage: "play.fill") { model.launch(game) }
        Button("Game Details", systemImage: "info.circle") { details = game }
        Button(
            L10n.text(
                model.favorites.contains(model.gameID(game)) ? "Remove Favorite" : "Favorite"),
            systemImage: "heart"
        ) { model.toggleFavorite(game) }
        if game.cartridge {
            Button("Insert Cartridge", systemImage: "rectangle.portrait.and.arrow.right") {
                model.cartridge = game
            }
        }
    }
}

struct GameArtwork: View {
    let game: LPGame

    var body: some View {
        Group {
            if let data = game.icon, let image = UIImage(data: data) {
                Image(uiImage: image).resizable().interpolation(.none).scaledToFit()
            } else {
                ZStack {
                    Rectangle().fill(.quaternary)
                    Image(systemName: "gamecontroller.fill")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(.rect(cornerRadius: 12))
        .accessibilityHidden(true)
    }
}

struct GameRow: View {
    let game: LPGame
    var favorite = false

    var body: some View {
        HStack(spacing: 14) {
            GameArtwork(game: game).frame(width: 46, height: 46)
            VStack(alignment: .leading, spacing: 4) {
                Text(game.title).font(.headline).foregroundStyle(.primary).lineLimit(2)
                if !game.publisher.isEmpty {
                    Text(game.publisher).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                if !game.regions.isEmpty || !game.format.isEmpty {
                    Text(game.regions.isEmpty ? game.format : game.regions)
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if favorite {
                Image(systemName: "heart.fill").font(.caption.weight(.semibold))
                    .foregroundStyle(.tint)
                    .accessibilityLabel("Favorite")
            }
        }
        .accessibilityElement(children: .combine)
    }
}
