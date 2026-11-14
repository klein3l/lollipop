// Copyright 2026 Lollipop contributors
// Licensed under GPLv3 or any later version.
// Refer to LICENSE.txt.

import SwiftUI

@MainActor
@Observable
final class MultiplayerModel {
    struct Message: Identifiable {
        let id = UUID()
        var sender = ""
        let text: String
    }

    let network = LPNetplay.shared
    var state = "Idle"
    var room: [String: Any] = [:]
    var chat: [Message] = []
    var failure: String?
    private(set) var blocked = Set(
        UserDefaults.standard.stringArray(forKey: "blockedPlayers") ?? [])

    func block(_ name: String) {
        blocked.insert(name)
        UserDefaults.standard.set(blocked.sorted(), forKey: "blockedPlayers")
        chat.removeAll { $0.sender == name }
    }

    func unblock(_ name: String) {
        blocked.remove(name)
        UserDefaults.standard.set(blocked.sorted(), forKey: "blockedPlayers")
    }

    var report: String {
        let roomName = room["name"] as? String ?? L10n.text("Room")
        return L10n.format("Lollipop multiplayer report\nRoom: %@\n\n", roomName)
            + chat.map(\.text).joined(separator: "\n")
    }

    init() {
        network.onEvent = { [weak self] kind, text in
            guard let self else { return }
            switch kind {
            case "error": self.failure = text
            case "state":
                if text == "Joining" { self.chat.removeAll() }
                self.state = text
                self.refresh()
            case "room": self.refresh()
            case "chat":
                guard let data = text.data(using: .utf8),
                    let entry = try? JSONSerialization.jsonObject(with: data) as? [String: String],
                    let sender = entry["sender"], let message = entry["message"],
                    !self.blocked.contains(sender)
                else { return }
                self.chat.append(Message(sender: sender, text: "\(sender): \(message)"))
                if self.chat.count > 300 { self.chat.removeFirst(self.chat.count - 300) }
            case "status":
                self.chat.append(Message(text: text))
                if self.chat.count > 300 { self.chat.removeFirst(self.chat.count - 300) }
            default: break
            }
        }
    }

    var isJoined: Bool { state == "Joined" || state == "Moderator" }
    var moderator: Bool { state == "Moderator" }
    var connecting: Bool { state == "Joining" }

    func refresh() {
        network.roomInfo { [weak self] value in
            Task { @MainActor in self?.room = value }
        }
    }
}

struct NetplayView: View {
    @Environment(\.dismiss) private var dismiss
    var model: AppModel
    @State private var mode: Mode = .lobby
    @AppStorage("netplayName") private var nickname = ""
    @AppStorage("netplayAddress") private var address = ""
    @AppStorage("netplayPort") private var port = "24872"
    @State private var password = ""
    @State private var roomName = ""
    @State private var players = 8
    @State private var preferredGame = ""
    @State private var rooms: [LobbyRoom] = []
    @State private var roomLoading = false
    @State private var roomQuery = ""
    @State private var lobbyFailure: String?
    @State private var selected: LobbyRoom?
    @State private var showLeave = false
    @State private var showBans = false
    @State private var chatText = ""
    @AppStorage("hideRoomChat") private var hideChat = false
    @AppStorage("filteredChatTerms") private var filteredTerms = ""

    private enum Mode: String, CaseIterable {
        case lobby = "Lobby", direct = "Direct", host = "Host"
    }
    private var multiplayer: MultiplayerModel { model.multiplayer }

    var body: some View {
        Group {
            if multiplayer.isJoined {
                connected
            } else {
                connectionForm
            }
        }
        .navigationTitle("Multiplayer")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Close", systemImage: "xmark") { dismiss() }
            }
            if multiplayer.isJoined {
                ToolbarItem(placement: .primaryAction) {
                    Button("Leave Room", systemImage: "rectangle.portrait.and.arrow.right") {
                        showLeave = true
                    }
                }
            }
        }
        .task { multiplayer.refresh() }
        .alert(
            "Multiplayer",
            isPresented: Binding(
                get: { multiplayer.failure != nil },
                set: {
                    if !$0 { multiplayer.failure = nil }
                })
        ) {
            Button("OK", role: .cancel) { multiplayer.failure = nil }
        } message: {
            Text(multiplayer.failure ?? "")
        }
        .confirmationDialog("Leave this room?", isPresented: $showLeave, titleVisibility: .visible)
        {
            Button("Leave Room", role: .destructive) { multiplayer.network.leave() }
        }
        .sheet(item: $selected) { room in
            NavigationStack {
                Form {
                    TextField("Nickname", text: $nickname).autocorrectionDisabled()
                    if room.locked { SecureField("Room Password", text: $password) }
                    Button("Join Room", systemImage: "arrow.right.circle.fill") {
                        selected = nil
                        connect(room.address, room.port)
                    }
                    .disabled(!validName)
                }
                .navigationTitle(room.name)
                .toolbar { Button("Close", systemImage: "xmark") { selected = nil } }
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showBans) {
            NavigationStack {
                List(multiplayer.room["bans"] as? [String] ?? [], id: \.self) { name in
                    Button("Unban \(name)") { multiplayer.network.moderate(name, action: 2) }
                }
                .navigationTitle("Ban List")
                .toolbar { Button("Done") { showBans = false } }
            }
        }
    }

    private var connectionForm: some View {
        Form {
            Section {
                Picker("Connection Mode", selection: $mode) {
                    ForEach(Mode.allCases, id: \.self) { Text(L10n.text($0.rawValue)).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            if multiplayer.connecting {
                ProgressView("Connecting…")
                Button("Cancel Connection", role: .cancel) { multiplayer.network.leave() }
            }
            switch mode {
            case .lobby:
                Section {
                    TextField("Filter Rooms", text: $roomQuery)
                        .autocorrectionDisabled()
                    Button("Refresh Lobby", systemImage: "arrow.clockwise", action: refreshRooms)
                        .disabled(roomLoading)
                    if roomLoading {
                        ProgressView()
                    } else if let lobbyFailure {
                        Text(lobbyFailure).foregroundStyle(.secondary)
                    } else if rooms.isEmpty {
                        Text("No rooms found.").foregroundStyle(.secondary)
                    }
                } footer: {
                    Text("Use Core Settings → Network to choose a room list server.")
                }
                Section("Rooms") {
                    ForEach(
                        rooms.filter {
                            roomQuery.isEmpty || $0.name.localizedCaseInsensitiveContains(roomQuery)
                                || $0.game.localizedCaseInsensitiveContains(roomQuery)
                        }
                    ) { room in
                        Button {
                            password = ""
                            selected = room
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Label(room.name, systemImage: room.locked ? "lock" : "person.2")
                                Text(
                                    "\(room.game.isEmpty ? L10n.text("Any game") : room.game) · \(room.players)/\(room.capacity)"
                                )
                                .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            case .direct:
                Section("Direct Connection") {
                    identityFields
                    TextField("Room Address", text: $address)
                        .keyboardType(.URL).textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Join Room", systemImage: "arrow.right.circle.fill") {
                        if let portNumber { connect(address, portNumber) }
                    }
                    .disabled(
                        !validName || address.isEmpty || portNumber == nil || multiplayer.connecting
                    )
                }
            case .host:
                Section("Host a Private Room") {
                    identityFields
                    TextField("Room Name", text: $roomName)
                    Stepper("Player Limit: \(players)", value: $players, in: 2...16)
                    Picker("Preferred Game", selection: $preferredGame) {
                        Text("Any Game").tag("")
                        ForEach(model.games, id: \.path) { game in Text(game.title).tag(game.path) }
                    }
                    Button("Host Room", systemImage: "plus.circle.fill") {
                        guard let portNumber else { return }
                        let game = model.games.first { $0.path == preferredGame }
                        multiplayer.network.host(
                            roomName, nickname: nickname, port: portNumber,
                            password: password, players: players,
                            game: game?.title ?? "", titleID: game?.titleID ?? 0)
                    }
                    .disabled(
                        !validName || !(3...20).contains(roomName.count) || portNumber == nil
                            || multiplayer.connecting)
                }
            }
        }
        .task { if rooms.isEmpty, !model.settings.string("web_api_url").isEmpty { refreshRooms() } }
    }

    private var identityFields: some View {
        Group {
            TextField("Nickname", text: $nickname).autocorrectionDisabled()
            TextField("Port", text: $port).keyboardType(.numberPad)
            SecureField("Password (Optional)", text: $password)
        }
    }

    private var connected: some View {
        List {
            Section("Room") {
                LabeledContent(
                    "Name", value: multiplayer.room["name"] as? String ?? L10n.text("Connected"))
                if let game = multiplayer.room["game"] as? String, !game.isEmpty {
                    LabeledContent("Preferred Game", value: game)
                }
                if let port = multiplayer.room["port"] as? Int, port > 0 {
                    LabeledContent("Port", value: String(port))
                }
                if multiplayer.moderator {
                    Button("Ban List", systemImage: "person.crop.circle.badge.minus") {
                        multiplayer.network.moderate("", action: 3)
                        showBans = true
                    }
                }
                ShareLink(item: multiplayer.report, subject: Text("Lollipop multiplayer report")) {
                    Label("Share Room Report", systemImage: "flag")
                }
                if let text = Bundle.main.object(forInfoDictionaryKey: "LollipopSupportURL")
                    as? String,
                    let support = URL(string: text), support.scheme == "https"
                {
                    Link(destination: support) {
                        Label("Report a Player or Room", systemImage: "flag")
                    }
                }
            }
            Section("Players") {
                ForEach(
                    Array((multiplayer.room["members"] as? [[String: String]] ?? []).enumerated()),
                    id: \.offset
                ) {
                    _, member in
                    let name = member["nickname"] ?? L10n.text("Player")
                    VStack(alignment: .leading, spacing: 4) {
                        Text(name)
                        if let game = member["game"], !game.isEmpty {
                            Text(game).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .contextMenu {
                        if name != nickname {
                            Button(
                                "Block Chat from Player",
                                systemImage: "person.crop.circle.badge.xmark"
                            ) {
                                multiplayer.block(name)
                            }
                        }
                        if multiplayer.moderator, name != nickname {
                            Button("Kick", role: .destructive) {
                                multiplayer.network.moderate(name, action: 0)
                            }
                            Button("Ban", role: .destructive) {
                                multiplayer.network.moderate(name, action: 1)
                            }
                        }
                    }
                }
            }
            Section("Chat") {
                Toggle("Hide Room Chat", isOn: $hideChat)
                TextField("Filtered words (comma-separated)", text: $filteredTerms)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                if !hideChat {
                    ForEach(multiplayer.chat) { message in
                        Text(filtered(message.text)).textSelection(.enabled)
                    }
                }
            }
            if !multiplayer.blocked.isEmpty {
                Section("Blocked Players") {
                    ForEach(multiplayer.blocked.sorted(), id: \.self) { name in
                        Button("Unblock \(name)") { multiplayer.unblock(name) }
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            HStack {
                TextField("Message", text: $chatText)
                    .onSubmit(send)
                Button("Send", systemImage: "arrow.up.circle.fill", action: send)
                    .labelStyle(.iconOnly).font(.title2)
                    .disabled(chatText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(12).glassEffect(.regular, in: .capsule).padding()
        }
    }

    private var validName: Bool { (2...20).contains(nickname.utf8.count) }
    private func filtered(_ message: String) -> String {
        let terms = filteredTerms.split(separator: ",").map {
            $0.trimmingCharacters(in: .whitespaces).lowercased()
        }
        .filter { !$0.isEmpty }
        return terms.contains(where: { message.lowercased().contains($0) })
            ? L10n.text("Filtered message") : message
    }
    private var portNumber: Int? { Int(port).flatMap { (1...65535).contains($0) ? $0 : nil } }

    private func connect(_ address: String, _ port: Int) {
        multiplayer.network.join(
            address.trimmingCharacters(in: .whitespacesAndNewlines),
            port: port, nickname: nickname, password: password)
    }

    private func send() {
        let message = chatText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty else { return }
        multiplayer.network.send(String(message.prefix(250)))
        chatText = ""
    }

    private func refreshRooms() {
        roomLoading = true
        lobbyFailure = nil
        multiplayer.network.rooms(
            model.settings.string("web_api_url"),
            token: model.settings.string("network_token")
        ) { value, failure in
            rooms = value.compactMap(LobbyRoom.init)
            lobbyFailure = failure
            roomLoading = false
        }
    }
}

private struct LobbyRoom: Identifiable {
    let id: String
    let name: String
    let address: String
    let port: Int
    let game: String
    let locked: Bool
    let players: Int
    let capacity: Int

    init?(_ data: [AnyHashable: Any]) {
        guard let name = data["name"] as? String, let address = data["address"] as? String,
            let port = data["port"] as? Int
        else { return nil }
        self.id = (data["id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "\(address):\(port)"
        self.name = name
        self.address = address
        self.port = port
        game = data["game"] as? String ?? ""
        locked = data["password"] as? Bool ?? false
        players = data["players"] as? Int ?? 0
        capacity = data["capacity"] as? Int ?? 0
    }
}
