// Copyright 2026 Lollipop contributors
// Licensed under GPLv3 or any later version.
// Refer to LICENSE.txt.

import QuartzCore
import SwiftUI
import UniformTypeIdentifiers

struct EmulationView: View {
    @Environment(\.scenePhase) private var scenePhase
    var model: AppModel
    let request: GameRequest

    @State private var input: PlayerInput?
    @State private var booted = false
    @State private var started = false
    @State private var ending = false
    @State private var paused = false
    @State private var muted = false
    @State private var turbo = false
    @State private var preferences: PlaySessionSettings
    @State private var savedPreferences: [String: Any]
    @State private var page: Page?
    @State private var confirmStop = false
    @State private var confirmRestart = false
    @State private var confirmQuickLoad = false
    @State private var stateBusy = false
    @State private var amiiboImport = false
    @State private var editingControls = false
    @State private var minimalToolbar = false
    @State private var isPortrait = true
    @State private var toolbarTouchRegions: [CGRect] = []
    @State private var surfaceFrame = CGRect.zero
    @State private var failure: String?
    @State private var snapshot: Screenshot?
    @State private var message: SessionMessage?
    @AppStorage("overlayOpacity") private var opacity = 0.85
    @AppStorage("overlayScale") private var scale = 1.0
    @AppStorage("overlayNew3DS") private var new3DS = true
    @AppStorage("dpadSliding") private var dpadSliding = true
    @AppStorage("buttonSliding") private var buttonSliding = true
    @AppStorage("overlayIndividualPlacement") private var individualPlacement = false
    @AppStorage("overlayHiddenGroups") private var hiddenGroups = ""
    @AppStorage("overlayPositions") private var positions = Data()

    private enum Page: String, Identifiable {
        case settings, globalSettings, gameSettings, controllers, hotkeys
        case save, load, cheats, overlay, netplay, airplay
        var id: Self { self }
    }

    private struct Screenshot: Identifiable {
        let url: URL
        var id: URL { url }
    }

    private struct SessionMessage: Identifiable {
        let id = UUID()
        let text: String
    }

    init(model: AppModel, request: GameRequest) {
        self.model = model
        self.request = request
        _preferences = State(initialValue: PlaySessionSettings(initial: request.settings))
        _savedPreferences = State(
            initialValue: model.settings.effective(game: request.game.map(model.gameID)))
    }

    private var overlay: Bool { preferences.value("show_touch_controls", fallback: true) }
    private var stats: Bool { preferences.value("performance_overlay", fallback: false) }
    private var touchscreen: Bool { preferences.value("touchscreen_enabled", fallback: true) }
    private var haptics: Bool { preferences.value("touch_haptics", fallback: false) }
    private var externalLayout: Int { preferences.value("secondary_display_layout", fallback: 0) }
    private var gameID: String? { request.game.map(model.gameID) }
    private var hasPanel: Bool { page != nil || snapshot != nil || editingControls }
    private var pausesForPanel: Bool {
        (page != nil && page != .netplay) || editingControls || snapshot != nil || confirmStop
            || confirmQuickLoad || confirmRestart
    }
    private var gameplayEnabled: Bool {
        !hasPanel && !paused && !confirmStop && !confirmQuickLoad && !confirmRestart
            && !amiiboImport && scenePhase == .active && !ending
    }

    var body: some View {
        presentedContent
            .fileImporter(
                isPresented: $amiiboImport, allowedContentTypes: [.data],
                onCompletion: importAmiibo
            )
            .alert(
                "Lollipop",
                isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(failure ?? "")
            }
    }

    private var emulationContent: some View {
        GeometryReader { geometry in
            emulationLayers(size: geometry.size)
                .overlay(alignment: performanceAlignment) { performanceBadge }
                .overlay(alignment: .top) {
                    toolbar.padding(.horizontal, 12).padding(.top, 6).zIndex(1)
                }
                .overlay(alignment: .bottom) { sessionNotice }
        }
    }

    private func emulationLayers(size: CGSize) -> some View {
        let landscape: Bool = size.width > size.height
        let background = UIColor(cgColor: ScreenBackground(value: preferences.value).color)
        let renderScale = DisplayRenderScale(setting: preferences.value(DisplayRenderScale.key))
        return ZStack {
            Color(uiColor: background).ignoresSafeArea()
            gameSurface(
                size: size, landscape: landscape, background: background, renderScale: renderScale)
            if started, overlay, let input {
                touchControls(input: input, size: size, landscape: landscape)
            }
            if !started || ending { loadingIndicator }
        }
    }

    private func gameSurface(
        size: CGSize, landscape: Bool, background: UIColor, renderScale: DisplayRenderScale
    ) -> some View {
        let surfaceHeight: CGFloat = size.height * (landscape || !overlay ? 1 : 0.62)
        return VStack(spacing: 0) {
            MetalSurface(
                background: background, renderScale: renderScale,
                toolbarTouchRegions: surfaceToolbarRegions,
                onSize: surfaceReady, touch: handleScreenTouch
            )
            .frame(height: surfaceHeight)
            .onGeometryChange(for: CGRect.self) {
                $0.frame(in: .named("emulation"))
            } action: { frame in
                surfaceFrame = frame
            }
            if !landscape && overlay { Spacer(minLength: 0) }
        }
    }

    private var surfaceToolbarRegions: [CGRect] {
        toolbarTouchRegions.map { region in
            region.offsetBy(dx: -surfaceFrame.minX, dy: -surfaceFrame.minY)
        }
    }

    private func handleScreenTouch(_ point: CGPoint, _ phase: Int) {
        if (touchscreen && gameplayEnabled) || phase == 2 {
            model.core.touch(point, phase: phase)
        }
    }

    private func touchControls(input: PlayerInput, size: CGSize, landscape: Bool) -> some View {
        let hidden: Set<String> = Set(hiddenGroups.split(separator: ",").map(String.init))
        let selected: [Int] = preferences.value("combo_buttons") as? [Int] ?? []
        let combo: Set<PadButton> = Set(selected.compactMap(PadButton.init(rawValue:)))
        let relativeCenter: Bool = preferences.value("relative_circle_pad", fallback: false)
        let height: CGFloat = size.height * (landscape ? 0.92 : 0.55)
        return TouchOverlay(
            input: input, landscape: landscape, opacity: opacity, scale: scale,
            showNewControls: new3DS, editing: editingControls, dpadSliding: dpadSliding,
            relativeCirclePad: relativeCenter, hiddenControls: hidden, comboButtons: combo
        )
        .frame(height: height)
        .frame(maxHeight: .infinity, alignment: .bottom)
    }

    private var loadingIndicator: some View {
        let title: String =
            ending ? L10n.text("Closing…") : L10n.format("Starting %@…", request.title)
        return ProgressView(title)
            .tint(.white)
            .padding(20)
            .glassEffect(.regular.tint(.black.opacity(0.45)), in: .rect(cornerRadius: 18))
    }

    @ViewBuilder private var performanceBadge: some View {
        if stats && started {
            EmulationPerformanceBadge(
                core: model.core,
                options: PerformanceBadgeOptions(preferences: preferences),
                usesArticBase: request.path.hasPrefix("artic")
            )
            .padding(.horizontal, 10)
            .padding(.top, performanceAlignment.vertical == .top ? 52 : 0)
            .padding(.bottom, 10)
            .allowsHitTesting(false)
        }
    }

    @ViewBuilder private var sessionNotice: some View {
        if let message {
            Label(message.text, systemImage: "checkmark.circle.fill")
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 16).padding(.vertical, 10)
                .glassEffect(.regular.tint(.black.opacity(0.45)), in: .capsule)
                .padding(.bottom, 18)
                .allowsHitTesting(false)
        }
    }

    private var displayContent: some View {
        emulationContent
            .coordinateSpace(name: "emulation")
            .onPreferenceChange(EmulationToolbarTouchRegions.self) { regions in
                toolbarTouchRegions = regions
            }
            .onGeometryChange(for: Bool.self) {
                $0.size.height > $0.size.width
            } action: { portrait in
                isPortrait = portrait
            }
            .background {
                ExternalDisplayRegistration(enabled: started && !ending && externalLayout != 0)
            }
            .preferredColorScheme(.dark)
            .statusBarHidden()
    }

    // Opaque view boundaries keep each observer group small for older Swift type checkers.
    private var playbackObservedContent: some View {
        displayContent
            .onChange(of: scenePhase) { (_: ScenePhase, _: ScenePhase) in updatePause() }
            .onChange(of: hasPanel) { (_: Bool, shown: Bool) in
                if shown { releaseTouch() }
            }
            .onChange(of: pausesForPanel) { (_: Bool, _: Bool) in updatePause() }
            .onChange(of: gameplayEnabled) { (_: Bool, enabled: Bool) in
                input?.gameplayEnabled = enabled
            }
    }

    private var settingsObservedContent: some View {
        playbackObservedContent
            .onChange(of: model.settings.revision) { (_: Int, _: Int) in synchronizeSavedSettings()
            }
            .onChange(of: model.multiplayer.isJoined) { (_: Bool, _: Bool) in updatePause() }
            .onChange(of: overlay) { (_: Bool, _: Bool) in input?.releaseTouch() }
            .onChange(of: haptics) { (_: Bool, enabled: Bool) in input?.touchHaptics = enabled }
    }

    private var motionControlsEnabled: Bool {
        preferences.value("motion_controls", fallback: true)
    }

    private var inputObservedContent: some View {
        settingsObservedContent
            .onChange(of: motionControlsEnabled) { (_: Bool, enabled: Bool) in
                input?.setMotionEnabled(enabled)
            }
            .onChange(of: touchscreen) { (_: Bool, enabled: Bool) in
                if !enabled { releaseTouch() }
            }
    }

    private var sessionMessageID: UUID? { message?.id }

    private var observedContent: some View {
        inputObservedContent
            .onDisappear(perform: sessionDidDisappear)
            .task(id: sessionMessageID) { await dismissSessionMessage() }
    }

    private func sessionDidDisappear() {
        guard !hasPanel, !amiiboImport else { return }
        input?.stop()
        if booted && !ending { model.core.stop() }
    }

    private func dismissSessionMessage() async {
        guard let activeMessage: SessionMessage = message else { return }
        do {
            try await Task<Never, Never>.sleep(nanoseconds: 2_000_000_000)
        } catch { return }
        guard let currentMessage: SessionMessage = message else { return }
        if currentMessage.id == activeMessage.id { message = nil }
    }

    private var presentedContent: some View {
        observedContent
            .sheet(item: $page, content: emulationPanel)
            .sheet(item: $snapshot, content: screenshotPanel)
            .confirmationDialog(
                "Quit this game?", isPresented: $confirmStop, titleVisibility: .visible
            ) {
                Button("Quit Game", role: .destructive) { stop() }
            }
            .confirmationDialog(
                "Load Quick Save?", isPresented: $confirmQuickLoad, titleVisibility: .visible
            ) {
                Button("Load Quick Save", role: .destructive) { quickState(save: false) }
            } message: {
                Text("The game will return to the last quick save.")
            }
            .confirmationDialog(
                "Restart this game?", isPresented: $confirmRestart, titleVisibility: .visible
            ) {
                Button("Restart Game", role: .destructive) { restartGame() }
            } message: {
                Text("Unsaved progress will be lost. All saved settings will apply.")
            }
    }

    private func emulationPanel(_ page: Page) -> some View {
        NavigationStack {
            switch page {
            case .settings: quickSettings
            case .globalSettings: savedSettings(game: nil)
            case .gameSettings: savedSettings(game: gameID)
            case .controllers: ControllerSettings().toolbar { doneButton }
            case .hotkeys: ControllerHotkeySettings().toolbar { doneButton }
            case .load, .save: StateSlots(core: model.core, save: page == .save)
            case .cheats:
                if let game = request.game { CheatsView(model: model, titleID: game.titleID) }
            case .overlay: overlaySettings
            case .netplay: NetplayView(model: model)
            case .airplay: airPlaySettings
            }
        }
        .presentationDragIndicator(.visible)
        .appAppearance(model.appearance)
    }

    private func screenshotPanel(_ snapshot: Screenshot) -> some View {
        NavigationStack {
            VStack(spacing: 18) {
                if let image = UIImage(contentsOfFile: snapshot.url.path) {
                    Image(uiImage: image).resizable().scaledToFit()
                }
                ShareLink(item: snapshot.url) {
                    Label("Share Screenshot", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.glassProminent)
            }
            .padding()
            .navigationTitle("Screenshot")
            .toolbar { Button("Done") { self.snapshot = nil } }
        }
    }

    private func importAmiibo(_ result: Result<URL, Error>) {
        do {
            let url = try result.get()
            let access = url.startAccessingSecurityScopedResource()
            model.core.amiibo(url.path) { error in
                if access { url.stopAccessingSecurityScopedResource() }
                failure = error
            }
        } catch { failure = error.localizedDescription }
    }

    private var toolbar: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                if editingControls {
                    Button("Finish Editing", systemImage: "checkmark") { editingControls = false }
                        .buttonStyle(.glassProminent)
                        .frame(minHeight: 48)
                        .emulationToolbarTarget()
                } else if minimalToolbar {
                    toolbarButton("Show Game Toolbar", icon: "ellipsis") { minimalToolbar = false }
                } else {
                    toolbarButton("Quit Game", icon: "xmark") {
                        if started { confirmStop = true } else { stop() }
                    }
                    .disabled(ending)
                    .accessibilityIdentifier("emulation.quit")
                }
                Spacer(minLength: 8)
                if started && !ending && !editingControls && !minimalToolbar {
                    toolbarButton(
                        paused ? "Resume" : "Pause", icon: paused ? "play.fill" : "pause.fill"
                    ) {
                        paused.toggle()
                        updatePause()
                    }
                    toolbarButton("Quick Settings", icon: "slider.horizontal.3") {
                        page = .settings
                    }
                    .accessibilityIdentifier("emulation.settings")
                    toolbarButton("AirPlay and External Display", icon: "airplay.video") {
                        page = .airplay
                    }
                    .accessibilityIdentifier("emulation.airplay")
                    EmulationActionsMenu(configuration: actionMenuConfiguration) { menu }
                        .equatable()
                }
            }
            .tint(.white)
        }
    }

    private func toolbarButton(_ title: String, icon: String, action: @escaping () -> Void)
        -> some View
    {
        Button(action: action) {
            Label(L10n.text(title), systemImage: icon)
                .labelStyle(.iconOnly)
                .font(.body.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 48, height: 48)
                .contentShape(.rect)
                .glassEffect(.regular.tint(model.accent.opacity(0.2)).interactive(), in: .circle)
        }
        .buttonStyle(.plain)
        .emulationToolbarTarget()
    }

    private var actionMenuConfiguration: EmulationActionMenuConfiguration {
        EmulationActionMenuConfiguration(
            hasGame: gameID != nil, hasCheats: (request.game?.titleID ?? 0) != 0,
            stateBusy: stateBusy,
            swapped: preferences.value("swap_screen", fallback: false),
            upright: preferences.value("upright_screen", fallback: false),
            turbo: turbo, performanceOverlay: stats, touchControls: overlay, paused: paused
        )
    }

    @ViewBuilder private var menu: some View {
        Section("Settings and Display") {
            Button("Quick Settings", systemImage: "slider.horizontal.3") { page = .settings }
            Button("Global Settings", systemImage: "globe") { page = .globalSettings }
            if gameID != nil {
                Button("Settings for This Game", systemImage: "gamecontroller") {
                    page = .gameSettings
                }
            }
            Button("AirPlay & External Display", systemImage: "airplay.video") { page = .airplay }
            Button("Controller Hotkeys", systemImage: "command") { page = .hotkeys }
        }
        Section {
            Button("Quick Save", systemImage: "tray.and.arrow.down") { quickState(save: true) }
                .disabled(stateBusy)
            Button("Load Quick Save", systemImage: "tray.and.arrow.up") { confirmQuickLoad = true }
                .disabled(stateBusy)
            Menu("Save State Slots", systemImage: "tray.full") {
                Button("Save to Slot", systemImage: "square.and.arrow.down") { page = .save }
                Button("Load from Slot", systemImage: "square.and.arrow.up") { page = .load }
            }
        }
        Section {
            Toggle(isOn: preference("swap_screen", fallback: false)) {
                Label("Swap Screens", systemImage: "arrow.up.arrow.down")
            }
            Toggle(isOn: preference("upright_screen", fallback: false)) {
                Label("Rotate Upright", systemImage: "rotate.right")
            }
            Button("Cycle Screen Layout", systemImage: "rectangle.2.swap") { cycleLayout() }
            Toggle(
                "Turbo",
                isOn: Binding(
                    get: { turbo },
                    set: {
                        turbo = $0; model.core.setTurbo($0)
                    }))
            Toggle("Performance Overlay", isOn: preference("performance_overlay", fallback: false))
            Toggle(isOn: preference("show_touch_controls", fallback: true)) {
                Label("Touch Controls", systemImage: "gamecontroller")
            }
            Button("Edit Touch Controls", systemImage: "move.3d") { editOverlay() }
            Button("Overlay Settings", systemImage: "slider.horizontal.3") { page = .overlay }
            Button("Hide Toolbar", systemImage: "rectangle.compress.vertical") {
                minimalToolbar = true
            }
        }
        Section {
            if let game = request.game, game.titleID != 0 {
                Button("Cheats", systemImage: "chevron.left.forwardslash.chevron.right") {
                    page = .cheats
                }
            }
            Menu("Amiibo", systemImage: "wave.3.right") {
                Button("Load amiibo File", systemImage: "doc") { amiiboImport = true }
                Button("Remove amiibo", systemImage: "eject") {
                    model.core.amiibo(nil) { failure = $0 }
                }
            }
            Button("Screenshot", systemImage: "camera") { takeScreenshot() }.disabled(paused)
            Button("Multiplayer", systemImage: "person.2") { page = .netplay }
        }
        Section {
            Button("Restart Game", systemImage: "arrow.clockwise") { confirmRestart = true }
            Button("Quit Game", systemImage: "xmark", role: .destructive) { confirmStop = true }
        }
    }

    private var quickSettings: some View {
        Form {
            Section("Screens") {
                choice(
                    "landscape_layout", setting: "layout_option", title: "Landscape Layout",
                    icon: "iphone.landscape")
                choice(
                    "portrait_layout", setting: "portrait_layout_option", title: "Portrait Layout",
                    icon: "iphone")
                Toggle(isOn: preference("swap_screen", fallback: false)) {
                    Label("Swap Screens", systemImage: "arrow.up.arrow.down")
                }
                Toggle(isOn: preference("upright_screen", fallback: false)) {
                    Label("Rotate Upright", systemImage: "rotate.right")
                }
            }
            Section("Graphics") {
                choice(
                    "internal_resolution", setting: "resolution_factor",
                    title: "Internal Resolution",
                    icon: "viewfinder", fallback: 1)
                Picker(selection: displayScale) {
                    ForEach(DisplayRenderScale.allCases, id: \.rawValue) { scale in
                        Text(Double(scale.factor).formatted(.percent)).tag(scale.rawValue)
                    }
                } label: {
                    Label("Display Render Scale", systemImage: "display")
                }
                ColorPicker(selection: backgroundColor, supportsOpacity: false) {
                    Label("Background Color", systemImage: "paintpalette")
                }
                Toggle("Smooth Display Scaling", isOn: preference("filter_mode", fallback: true))
            }
            Section("Playback") {
                Toggle("Limit Emulation Speed", isOn: preference("use_frame_limit", fallback: true))
                Toggle(
                    "Turbo",
                    isOn: Binding(
                        get: { turbo },
                        set: {
                            turbo = $0; model.core.setTurbo($0)
                        }))
                Toggle(
                    "Mute Audio",
                    isOn: Binding(
                        get: { muted },
                        set: {
                            muted = $0; updatePause()
                        }))
                Slider(value: preference("volume", fallback: 1.0), in: 0...1) {
                    Text("Volume")
                }
                .accessibilityLabel("Game Volume")
                Toggle(
                    "Performance Overlay", isOn: preference("performance_overlay", fallback: false))
            }
            Section("Touch Controls") {
                Toggle(
                    "Show Touch Controls", isOn: preference("show_touch_controls", fallback: true))
                NavigationLink {
                    overlaySettings
                } label: {
                    Label("Overlay Settings", systemImage: "gamecontroller")
                }
            }
            Section {
                NavigationLink {
                    airPlaySettings
                } label: {
                    Label("AirPlay & External Display", systemImage: "airplay.video")
                }
                NavigationLink {
                    ControllerSettings()
                } label: {
                    Label("Controllers and Button Mapping", systemImage: "gamecontroller")
                }
                NavigationLink {
                    ControllerHotkeySettings()
                } label: {
                    Label("Controller Hotkeys", systemImage: "command")
                }
            }
            Section {
                if let gameID {
                    Button("Save Quick Changes for This Game", systemImage: "checkmark.circle") {
                        saveQuickChanges(game: gameID)
                    }
                    .disabled(preferences.changes.isEmpty)
                }
                Button("Save Quick Changes as Global Defaults", systemImage: "globe") {
                    saveQuickChanges(game: nil)
                }
                .disabled(preferences.changes.isEmpty)
            } footer: {
                Text(
                    "Quick settings apply during this session. Save them to use them the next time you play."
                )
            }
        }
        .navigationTitle("Quick Settings")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("Done", systemImage: "checkmark") { page = nil } }
    }

    private var doneButton: some View {
        Button("Done", systemImage: "checkmark") { page = nil }
    }

    private func savedSettings(game: String?) -> some View {
        CoreSettingsView(model: model, game: game, whilePlaying: true)
            .toolbar { doneButton }
    }

    private func saveQuickChanges(game: String?) {
        model.settings.write(preferences.changes.mapValues { $0 as Any? }, game: game)
        preferences.commitChanges()
        savedPreferences = model.settings.effective(game: gameID)
        message = SessionMessage(
            text: L10n.text(game == nil ? "Global Defaults Saved" : "Game Settings Saved"))
    }

    private func synchronizeSavedSettings() {
        let latest = model.settings.effective(game: gameID)
        let updates = preferences.synchronizeSaved(from: savedPreferences, to: latest)
        savedPreferences = latest
        if !updates.isEmpty { model.core.updateLiveSettings(updates) }
        if updates["turbo_limit"] != nil { model.core.setTurbo(turbo) }
    }

    private var airPlaySettings: some View {
        AirPlayHelp(
            externalLayout: LPExternalDisplayController.supportsSeparateDisplay
                ? preference("secondary_display_layout", fallback: 0) : nil,
            layoutChoices: choices(for: "secondary_display_layout"))
    }

    private func choices(for key: String) -> [Int: String] {
        model.settings.catalog.first { $0.id == key }?.choices ?? [:]
    }

    private func choice(
        _ id: String, setting key: String, title: String, icon: String, fallback: Int = 0
    ) -> some View {
        let options = choices(for: key)
        return Picker(selection: preference(key, fallback: fallback)) {
            ForEach(options.keys.sorted(), id: \.self) { value in
                Text(options[value] ?? "").tag(value)
            }
        } label: {
            Label(L10n.text(title), systemImage: icon)
        }
        .pickerStyle(.navigationLink)
        .accessibilityIdentifier("emulation." + id)
    }

    private var backgroundColor: Binding<CGColor> {
        Binding(
            get: { ScreenBackground(value: preferences.value).color },
            set: { color in
                if let components = ScreenBackground.changes(from: color) {
                    apply(components.compactMapValues { $0 })
                }
            })
    }

    private var displayScale: Binding<Int> {
        Binding(
            get: {
                DisplayRenderScale(setting: preferences.value(DisplayRenderScale.key)).rawValue
            }, set: { apply([DisplayRenderScale.key: $0]) })
    }

    private func preference<T>(_ key: String, fallback: T) -> Binding<T> {
        Binding(
            get: { preferences.value(key, fallback: fallback) },
            set: { apply([key: $0]) })
    }

    private func apply(_ changes: [String: Any]) {
        let updates = preferences.update(changes)
        if !updates.isEmpty { model.core.updateLiveSettings(updates) }
    }

    private func cycleLayout() {
        let key = isPortrait ? "portrait_layout_option" : "layout_option"
        let layouts = isPortrait ? [0, 2, 1] : [0, 1, 2, 3, 5, 6]
        let current: Int = preferences.value(key, fallback: 0)
        let next = layouts[(layouts.firstIndex(of: current).map { $0 + 1 } ?? 0) % layouts.count]
        apply([key: next])
        message = SessionMessage(
            text: choices(for: key)[next] ?? L10n.text("Screen Layout Changed"))
    }

    private func handleHotkey(_ action: ControllerHotkey, pressed: Bool) {
        if action == .combo {
            let buttons = (preferences.value("combo_buttons") as? [Int] ?? []).compactMap(
                PadButton.init(rawValue:))
            input?.holdControllerCombo(pressed && gameplayEnabled ? Set(buttons) : [])
            return
        }
        guard pressed, started, !ending else { return }
        if action == .settings {
            guard !confirmStop, !confirmQuickLoad, !confirmRestart, !amiiboImport, snapshot == nil
            else { return }
            page = page == nil ? .settings : nil
            minimalToolbar = false
            return
        }
        guard !hasPanel, !confirmStop, !confirmQuickLoad, !confirmRestart, !amiiboImport else {
            return
        }
        switch action {
        case .pause:
            paused.toggle()
            updatePause()
        case .swapScreens:
            apply(["swap_screen": !preferences.value("swap_screen", fallback: false)])
        case .cycleLayout: cycleLayout()
        case .quickSave: if !stateBusy { quickState(save: true) }
        case .quickLoad: if !stateBusy { confirmQuickLoad = true }
        case .turbo:
            turbo.toggle()
            model.core.setTurbo(turbo)
            message = SessionMessage(text: L10n.text(turbo ? "Turbo Enabled" : "Turbo Disabled"))
        case .screenshot: if !paused { takeScreenshot() }
        case .touchControls: apply(["show_touch_controls": !overlay])
        case .performanceOverlay: apply(["performance_overlay": !stats])
        case .quit: confirmStop = true
        case .settings, .combo: break
        }
    }

    private func editOverlay() {
        apply(["show_touch_controls": true])
        editingControls = true
        page = nil
    }

    private func releaseTouch() {
        input?.releaseTouch()
        model.core.touch(.zero, phase: 2)
    }

    private func quickState(save: Bool) {
        stateBusy = true
        model.core.stateSlot(0, save: save) { error in
            stateBusy = false
            if let error {
                failure = error
            } else {
                message = SessionMessage(
                    text: L10n.text(save ? "Quick Save Created" : "Quick Save Loaded"))
            }
        }
    }

    private var performanceAlignment: Alignment {
        switch preferences.value("performance_position", fallback: 0) {
        case 1: .topTrailing
        case 2: .bottomLeading
        case 3: .bottomTrailing
        default: .topLeading
        }
    }

    private var overlaySettings: some View {
        Form {
            Section("Touch Controls") {
                Toggle("Show Overlay", isOn: preference("show_touch_controls", fallback: true))
                Toggle("3DS Touchscreen", isOn: preference("touchscreen_enabled", fallback: true))
                Toggle("Haptic Feedback", isOn: preference("touch_haptics", fallback: false))
                Toggle(
                    "Relative Circle Pad Center",
                    isOn: preference("relative_circle_pad", fallback: false))
                Toggle("Slide Across D-Pad", isOn: $dpadSliding)
                Toggle("Slide Across Face Buttons", isOn: $buttonSliding)
                Toggle("Show C-Stick and ZL/ZR", isOn: $new3DS)
                ForEach(["Shoulders", "Directions", "Buttons", "System"], id: \.self) { group in
                    let key = group.lowercased()
                    Toggle(
                        L10n.format("Show %@", L10n.text(group)),
                        isOn: Binding(
                            get: { !hiddenGroups.split(separator: ",").contains(Substring(key)) },
                            set: { show in
                                var values = Set(
                                    hiddenGroups.split(separator: ",").map(String.init))
                                if show { values.remove(key) } else { values.insert(key) }
                                hiddenGroups = values.sorted().joined(separator: ",")
                            }
                        ))
                }
            }
            Section {
                Toggle("Move Controls Individually", isOn: $individualPlacement)
                Button("Edit Touch Control Placement", systemImage: "move.3d") { editOverlay() }
            } footer: {
                Text("With a relative center, the Circle Pad starts where your thumb lands.")
            }
            Section("Size and Opacity") {
                NavigationLink {
                    OverlayControlsSettings()
                } label: {
                    Label(
                        "Individual Control Sizes and Visibility",
                        systemImage: "button.programmable")
                }
                LabeledContent(
                    "Scale", value: scale.formatted(.percent.precision(.fractionLength(0))))
                Slider(value: $scale, in: 0.65...1.35, step: 0.05).accessibilityLabel(
                    "Control Scale")
                LabeledContent(
                    "Opacity", value: opacity.formatted(.percent.precision(.fractionLength(0))))
                Slider(value: $opacity, in: 0.25...1, step: 0.05).accessibilityLabel(
                    "Control Opacity")
            }
            Button("Reset Overlay", role: .destructive) {
                opacity = 0.85
                scale = 1
                new3DS = true
                dpadSliding = true
                buttonSliding = true
                individualPlacement = false
                hiddenGroups = ""
                positions = Data()
                UserDefaults.standard.removeObject(forKey: "overlayControlScales")
                UserDefaults.standard.removeObject(forKey: "overlayHiddenButtons")
                apply(["touch_haptics": false, "relative_circle_pad": false])
            }
        }
        .navigationTitle("Overlay Settings")
        .toolbar { Button("Done") { page = nil } }
    }

    private func surfaceReady(_ layer: CAMetalLayer, _ size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        if booted {
            model.core.resize(size)
            return
        }
        booted = true
        let lease = model.leaseForGame(path: request.path)
        let cart = request.cartridge.flatMap { model.leaseForGame(path: $0.path) }
        let core = model.core
        let player = PlayerInput(core: core)
        player.touchHaptics = haptics
        player.onHotkey = handleHotkey
        input = player
        let accepted = core.launch(
            request.path, cartridge: request.cartridge?.path, layer: layer,
            size: size, settings: request.settings
        ) {
            started = true
            player.start(motion: request.settings["motion_controls"] as? Bool ?? true)
            player.gameplayEnabled = gameplayEnabled
            updatePause()
        } finished: { error in
            player.stop()
            lease?.stopAccessingSecurityScopedResource()
            cart?.stopAccessingSecurityScopedResource()
            model.endGame(error)
        }
        if !accepted {
            lease?.stopAccessingSecurityScopedResource()
            cart?.stopAccessingSecurityScopedResource()
            model.endGame(L10n.text("Another game is already running."))
        }
    }

    private func updatePause() {
        guard booted, !ending else { return }
        let shouldPause =
            paused || scenePhase != .active || (pausesForPanel && !model.multiplayer.isJoined)
        model.core.setMuted(muted || shouldPause)
        model.core.setPaused(shouldPause)
        input?.gameplayEnabled = gameplayEnabled
    }

    private func restartGame() {
        guard !ending else { return }
        let saved = model.settings.effective(game: gameID)
        preferences = PlaySessionSettings(initial: saved)
        savedPreferences = saved
        paused = false
        turbo = false
        model.core.setTurbo(false)
        model.core.restart(withSettings: saved)
        input?.setMotionEnabled(preferences.value("motion_controls", fallback: true))
        updatePause()
    }

    private func stop() {
        guard !ending else { return }
        ending = true
        input?.stop()
        if booted { model.core.stop() } else { model.endGame(nil) }
    }

    private func takeScreenshot() {
        model.core.screenshot { data in
            guard let data else {
                failure = L10n.text("A screenshot could not be captured."); return
            }
            let name = "Lollipop-\(UUID().uuidString.prefix(8)).png"
            let url = FileManager.default.temporaryDirectory.appending(path: name)
            do {
                try data.write(to: url, options: .atomic)
                snapshot = Screenshot(url: url)
            } catch { failure = error.localizedDescription }
        }
    }
}

private struct MetalSurface: UIViewRepresentable {
    let background: UIColor
    let renderScale: DisplayRenderScale
    let toolbarTouchRegions: [CGRect]
    let onSize: (CAMetalLayer, CGSize) -> Void
    let touch: (CGPoint, Int) -> Void

    func makeUIView(context: Context) -> Surface {
        let view = Surface()
        updateUIView(view, context: context)
        return view
    }

    func updateUIView(_ view: Surface, context: Context) {
        view.onSize = onSize
        view.touch = touch
        view.backgroundColor = background
        view.toolbarTouchRegions = toolbarTouchRegions
        if view.renderScale != renderScale {
            view.renderScale = renderScale
            view.setNeedsLayout()
        }
    }

    final class Surface: UIView {
        override class var layerClass: AnyClass { CAMetalLayer.self }

        var onSize: ((CAMetalLayer, CGSize) -> Void)?
        var touch: ((CGPoint, Int) -> Void)?
        var renderScale = DisplayRenderScale.full
        var toolbarTouchRegions: [CGRect] = []
        private var lastSize = CGSize.zero

        override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
            // Keep UIKit's full-size Metal view out of the toolbar's hit testing.
            !toolbarTouchRegions.contains(where: { $0.contains(point) })
                && super.point(inside: point, with: event)
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard let layer = layer as? CAMetalLayer, let window else { return }
            let nativeScale = window.traitCollection.displayScale
            let size = renderScale.drawableSize(for: bounds.size, nativeScale: nativeScale)
            if size.width > 0, size.height > 0, size != lastSize {
                lastSize = size
                layer.framebufferOnly = false
                layer.contentsScale = nativeScale * renderScale.factor
                layer.drawableSize = size
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.window != nil, self.lastSize == size else { return }
                    self.onSize?(layer, size)
                }
            }
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            forward(touches, phase: 0)
        }
        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
            forward(touches, phase: 1)
        }
        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
            forward(touches, phase: 2)
        }
        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
            forward(touches, phase: 2)
        }

        private func forward(_ touches: Set<UITouch>, phase: Int) {
            guard let point = touches.first?.location(in: self), bounds.width > 0, bounds.height > 0
            else { return }
            touch?(CGPoint(x: point.x / bounds.width, y: point.y / bounds.height), phase)
        }
    }
}

private struct StateSlots: View {
    @Environment(\.dismiss) private var dismiss
    let core: LPCore
    let save: Bool
    @State private var dates: [NSNumber: Date] = [:]
    @State private var overwrite: Int?
    @State private var busy = false
    @State private var failure: String?

    var body: some View {
        List {
            ForEach(0...10, id: \.self) { slot in
                let date = dates[NSNumber(value: slot)]
                Button {
                    if save && date != nil { overwrite = slot } else { choose(slot) }
                } label: {
                    HStack {
                        Label(
                            slot == 0 ? L10n.text("Quick Save") : L10n.format("Slot %lld", slot),
                            systemImage: date == nil ? "tray" : "tray.full")
                        Spacer()
                        if let date {
                            Text(date, format: .dateTime.month(.abbreviated).day().hour().minute())
                                .font(.caption).foregroundStyle(.secondary)
                        } else {
                            Text("Empty").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .disabled(!save && date == nil)
            }
        }
        .disabled(busy)
        .overlay { if busy { ProgressView().padding(20).glassEffect(.regular) } }
        .navigationTitle(L10n.text(save ? "Save State" : "Load State"))
        .toolbar { Button("Close", systemImage: "xmark") { dismiss() } }
        .task { await refreshSlots() }
        .confirmationDialog(
            "Overwrite this save state?",
            isPresented: Binding(
                get: { overwrite != nil }, set: { if !$0 { overwrite = nil } }
            ), titleVisibility: .visible
        ) {
            Button("Overwrite", role: .destructive) { if let overwrite { choose(overwrite) } }
        }
        .alert(
            "Save States",
            isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
    }

    private func refreshSlots() async {
        dates = await core.stateSlots()
    }

    private func choose(_ slot: Int) {
        busy = true
        core.stateSlot(slot, save: save) { error in
            busy = false
            if let error { failure = error } else { dismiss() }
        }
    }
}

private struct ExternalDisplayRegistration: UIViewControllerRepresentable {
    let enabled: Bool

    func makeUIViewController(context: Context) -> LPExternalDisplayController {
        LPExternalDisplayController()
    }

    func updateUIViewController(_ controller: LPExternalDisplayController, context: Context) {
        controller.externalDisplayEnabled = enabled
    }

    static func dismantleUIViewController(
        _ controller: LPExternalDisplayController, coordinator: ()
    ) {
        controller.externalDisplayEnabled = false
    }
}
