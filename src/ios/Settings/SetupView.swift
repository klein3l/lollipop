// Copyright 2026 Lollipop contributors
// Licensed under GPLv3 or any later version.
// Refer to LICENSE.txt.

import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

struct SetupView: View {
    var model: AppModel
    let close: () -> Void

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @State private var step: Step = .welcome
    @State private var microphone = false
    @State private var camera = false
    @State private var userFolder: Bool
    @State private var selectingApplications = false
    @State private var alert: SetupAlert?
    @State private var acknowledged = Set<Step>()

    init(model: AppModel, close: @escaping () -> Void) {
        self.model = model
        self.close = close
        _userFolder = State(initialValue: model.setupComplete)
    }

    private enum Step: Int {
        case welcome, permissions, folders, done

        var title: String {
            switch self {
            case .welcome: "Welcome!"
            case .permissions: "Permissions"
            case .folders: "Data Folders"
            case .done: "Done"
            }
        }

        var description: String {
            switch self {
            case .welcome: "Learn how to set up Lollipop and jump into emulation."
            case .permissions: "Grant optional permissions to use specific features of the emulator"
            case .folders: "Select data folders\n(User folder is required)"
            case .done: "You're all set.\nEnjoy using the emulator!"
            }
        }

        var symbol: String {
            switch self {
            case .welcome: "gamecontroller"
            case .permissions: "lock.shield"
            case .folders: "folder"
            case .done: "checkmark"
            }
        }
    }

    private struct SetupAlert: Identifiable {
        enum Action { case message, skip, permission }
        let id = UUID()
        let title: String
        let message: String
        var action: Action = .message
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                if step == .welcome {
                    BrandMark().frame(width: 88, height: 88)
                } else {
                    Image(systemName: step.symbol)
                        .font(.system(size: 46))
                        .foregroundStyle(.tint)
                        .accessibilityHidden(true)
                }
                VStack(spacing: 8) {
                    Text(L10n.text(step.title)).font(.largeTitle.bold()).accessibilityAddTraits(
                        .isHeader)
                    Text(L10n.text(step.description)).foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.center)

                switch step {
                case .welcome:
                    Button("Get started", systemImage: "arrow.right") { advance() }
                        .buttonStyle(.glassProminent)
                case .permissions:
                    VStack(spacing: 0) {
                        setupRow(
                            "Microphone", icon: "mic",
                            description:
                                L10n.text(
                                    "Grant the microphone permission below to emulate the 3DS microphone."
                                ),
                            actionTitle: "Grant permission", complete: microphone
                        ) {
                            Task { await requestMedia(.audio) }
                        }
                        Divider()
                        setupRow(
                            "Camera", icon: "camera",
                            description:
                                L10n.text(
                                    "Grant the camera permission below to emulate the 3DS camera."),
                            actionTitle: "Grant permission", complete: camera
                        ) {
                            Task { await requestMedia(.video) }
                        }
                    }
                case .folders:
                    VStack(spacing: 0) {
                        setupRow(
                            "Select User Folder", icon: "folder",
                            description: userFolder
                                ? model.core.dataDirectory.lastPathComponent
                                : L10n.text(
                                    "Select your user data directory with the button below."),
                            actionTitle: "Select", complete: userFolder, action: selectUserFolder)
                        Divider()
                        setupRow(
                            "Applications", icon: "gamecontroller",
                            description: L10n.text(
                                "Select your Applications folder with the button below."),
                            actionTitle: "Select", complete: applicationsSelected
                        ) {
                            selectingApplications = true
                        }
                    }
                case .done:
                    Button("Continue", systemImage: "arrow.right", action: close)
                        .buttonStyle(.glassProminent)
                }
            }
            .frame(maxWidth: 480)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom) {
            if step != .welcome {
                HStack {
                    Button("Back") { move(-1) }.buttonStyle(.glass)
                    Spacer()
                    if step != .done {
                        Button("Next", action: next).buttonStyle(.glassProminent)
                    }
                }
                .frame(maxWidth: 480)
                .padding()
            }
        }
        .task { await refreshPermissions() }
        .onChange(of: scenePhase) { _, value in
            if value == .active { Task { await refreshPermissions() } }
        }
        .fileImporter(
            isPresented: $selectingApplications, allowedContentTypes: [.folder],
            onCompletion: selectApplicationsFolder
        )
        .alert(item: $alert) { item in
            switch item.action {
            case .message:
                Alert(
                    title: Text(L10n.text(item.title)), message: Text(item.message),
                    dismissButton: .default(Text("OK")))
            case .skip:
                Alert(
                    title: Text(L10n.text(item.title)), message: Text(item.message),
                    primaryButton: .default(Text("Skip")) {
                        acknowledged.insert(step)
                        advance()
                    }, secondaryButton: .cancel(Text("Cancel")))
            case .permission:
                Alert(
                    title: Text(L10n.text(item.title)), message: Text(item.message),
                    primaryButton: .default(Text("Settings")) {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            openURL(url)
                        }
                    }, secondaryButton: .cancel(Text("Cancel")))
            }
        }
    }

    private var applicationsSelected: Bool {
        model.folderBookmarks.contains { model.resolveFolder($0) != nil }
    }

    private func selectApplicationsFolder(_ result: Result<URL, Error>) {
        do {
            try model.addApplicationsFolder(result.get())
            if model.setupComplete { model.refresh() }
        } catch {
            alert = SetupAlert(title: "Invalid Selection", message: error.localizedDescription)
        }
    }

    private func setupRow(
        _ title: String, icon: String, description: String, actionTitle: String,
        complete: Bool, action: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Label(L10n.text(title), systemImage: icon).font(.headline)
            Text(description).font(.subheadline).foregroundStyle(.secondary)
            if complete {
                Label("Complete!", systemImage: "checkmark").font(.subheadline).foregroundStyle(
                    .secondary)
            } else {
                Button(L10n.text(actionTitle), action: action).buttonStyle(.glass)
            }
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func selectUserFolder() {
        // iOS gives Lollipop a private writable user folder when the app is installed.
        let folder = model.core.dataDirectory
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            guard FileManager.default.isWritableFile(atPath: folder.path) else {
                throw CocoaError(.fileWriteNoPermission)
            }
            userFolder = true
        } catch {
            alert = SetupAlert(title: "Invalid Selection", message: error.localizedDescription)
        }
    }

    private func next() {
        if step == .folders && !userFolder {
            alert = SetupAlert(
                title: "You can't skip setting up the user folder",
                message:
                    L10n.text(
                        "This step is required to allow Lollipop to work. Please select a directory and then you can continue."
                    )
            )
        } else if step == .folders && !applicationsSelected && !acknowledged.contains(step) {
            alert = SetupAlert(
                title: "Skip selecting applications folder?",
                message:
                    L10n.text(
                        "Software won't be displayed in the Applications list if a folder isn't selected."
                    ),
                action: .skip)
        } else {
            advance()
        }
    }

    private func move(_ offset: Int) {
        if let next = Step(rawValue: step.rawValue + offset) {
            step = next
        }
    }

    private func advance() { move(1) }

    private func refreshPermissions() async {
        microphone = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        camera = AVCaptureDevice.authorizationStatus(for: .video) == .authorized
    }

    private func requestMedia(_ type: AVMediaType) async {
        if !(await AVCaptureDevice.requestAccess(for: type)) {
            alert = SetupAlert(
                title: "Permission denied", message: L10n.text("Grant permission in Settings."),
                action: .permission)
        }
        await refreshPermissions()
    }

}
