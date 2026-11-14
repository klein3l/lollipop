// Copyright 2026 Lollipop contributors
// Licensed under GPLv3 or any later version.
// Refer to LICENSE.txt.

import SwiftUI

struct CheatsView: View {
    var model: AppModel
    let titleID: UInt64
    @State private var entries: [Cheat] = []
    @State private var editing: Cheat?
    @State private var failure: String?

    struct Cheat: Identifiable {
        let id: Int
        var name = ""
        var code = ""
        var notes = ""
        var enabled = false
    }

    var body: some View {
        List {
            ForEach(entries) { cheat in
                HStack {
                    Button {
                        editing = cheat
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(cheat.name).foregroundStyle(.primary)
                            if !cheat.notes.isEmpty {
                                Text(cheat.notes).font(.caption).foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    Spacer()
                    Toggle(
                        "Enable \(cheat.name)",
                        isOn: Binding(
                            get: { cheat.enabled },
                            set: { value in
                                var changed = cheat
                                changed.enabled = value
                                save(changed)
                            })
                    )
                    .labelsHidden()
                }
                .swipeActions {
                    Button("Delete", role: .destructive) { save(cheat, remove: true) }
                }
            }
        }
        .overlay {
            if entries.isEmpty {
                ContentUnavailableView(
                    "No Cheats", systemImage: "chevron.left.forwardslash.chevron.right",
                    description: Text("Add a Gateway cheat code with the plus button."))
            }
        }
        .navigationTitle("Cheats")
        .toolbar { Button("Add Cheat", systemImage: "plus") { editing = Cheat(id: -1) } }
        .task { reload() }
        .sheet(item: $editing) { cheat in
            NavigationStack {
                CheatEditor(cheat: cheat) { save($0) }
            }
        }
        .alert(
            "Cheats",
            isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
    }

    private func reload() {
        model.core.cheats(titleID) { items in
            entries = items.enumerated().map { index, value in
                Cheat(
                    id: index, name: value["name"] as? String ?? "",
                    code: value["code"] as? String ?? "",
                    notes: value["notes"] as? String ?? "",
                    enabled: value["enabled"] as? Bool ?? false)
            }
        }
    }

    private func save(_ cheat: Cheat, remove: Bool = false) {
        model.core.editCheat(
            titleID, index: cheat.id, name: cheat.name, code: cheat.code,
            notes: cheat.notes, enabled: cheat.enabled, remove: remove
        ) {
            if let message = $0 { failure = message }
            reload()
        }
    }
}

private struct CheatEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var cheat: CheatsView.Cheat
    let save: (CheatsView.Cheat) -> Void

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $cheat.name)
                Toggle("Enabled", isOn: $cheat.enabled)
            }
            Section("Gateway Codes") {
                TextEditor(text: $cheat.code)
                    .font(.body.monospaced()).autocorrectionDisabled()
                    .textInputAutocapitalization(.characters)
                    .frame(minHeight: 132)
            }
            Section("Notes") { TextField("Notes", text: $cheat.notes, axis: .vertical) }
        }
        .navigationTitle(L10n.text(cheat.id < 0 ? "Add Cheat" : "Edit Cheat"))
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    save(cheat); dismiss()
                }
                .disabled(
                    cheat.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !validCode
                )
            }
        }
    }

    private var validCode: Bool {
        let lines = cheat.code.split(whereSeparator: \.isNewline)
        return !lines.isEmpty
            && lines.allSatisfy {
                String($0).range(
                    of: #"^\s*[0-9A-Fa-f]{8}\s+[0-9A-Fa-f]{8}\s*$"#, options: .regularExpression)
                    != nil
            }
    }
}
