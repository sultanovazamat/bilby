import AVFoundation
import AppKit
import BilbyCore
import BilbySources
import BilbyUI
import CoreAudio
import SwiftUI

@main
struct BilbyApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            // Enumerating Core Audio processes is not free, and warming the
            // model costs seconds. Both happen when the menu opens — the only
            // moment the list has to be right and the user is about to act.
            Color.clear.frame(height: 0).onAppear { delegate.menuOpened() }
            let menu = delegate.menu

            // The state, before anything that asks to change it. Always
            // present: a line that appears and disappears leaves its absence
            // to be interpreted.
            Label {
                Text(menu.header)
            } icon: {
                if let id = menu.listening?.id, let icon = delegate.icon(for: id) {
                    Image(nsImage: icon)
                } else {
                    Image(systemName: "waveform.slash")
                }
            }

            Divider()

            // The only way in. Naming one app on a line of its own meant
            // guessing which of several was meant, and the guess was
            // alphabetical.
            Menu {
                ForEach(menu.apps) { app in
                    Toggle(
                        isOn: Binding(
                            get: { menu.checkedApp == app.id }, set: { _ in delegate.chooseApp(app.id) })
                    ) {
                        Label {
                            Text(app.isPlaying ? "\(app.name), playing" : app.name)
                        } icon: {
                            if let icon = delegate.icon(for: app.id) { Image(nsImage: icon) }
                        }
                    }
                }
                if menu.apps.isEmpty { Text("No apps have played audio yet") }
            } label: {
                Label("Listen to", systemImage: "speaker.wave.2")
            }
            // Only speak up when something is wrong. A running app should not
            // narrate itself.
            if let line = menu.statusLine {
                Label(line, systemImage: "exclamationmark.triangle")
            }

            Divider()

            Menu {
                ForEach(menu.installedLanguages) { language in
                    Toggle(
                        isOn: Binding(
                            get: { menu.target == language.code }, set: { _ in delegate.translate(into: language.code) }
                        )
                    ) {
                        Text(language.name)
                    }
                }
                if !menu.installedLanguages.isEmpty { Divider() }
                Button {
                    delegate.showSetup(at: .language)
                } label: {
                    Label("Add Language…", systemImage: "arrow.down.circle")
                }
            } label: {
                Label(menu.languageTitle, systemImage: "character.bubble")
            }

            Menu {
                ForEach(TextSize.allCases, id: \.self) { size in
                    Toggle(
                        isOn: Binding(get: { menu.textSize == size }, set: { _ in delegate.use(size) })
                    ) {
                        Text(size.name)
                    }
                }
            } label: {
                Label("Text Size", systemImage: "textformat.size")
            }

            Divider()

            if menu.showsFixPermission {
                Button {
                    delegate.openPermissionSettings()
                } label: {
                    Label("Fix Permission…", systemImage: "lock.shield")
                }
            }
            Button {
                NSApplication.shared.terminate(nil)
            } label: {
                Label("Quit Bilby", systemImage: "power")
            }
            .keyboardShortcut("q")
        } label: {
            Image(nsImage: BilbyMark.menuBarImage(listening: delegate.isListening))
        }
    }
}

@MainActor
@Observable
final class AppDelegate: NSObject, NSApplicationDelegate {
    private(set) var isListening = false
    private(set) var sources: [AudioApp] = []
    private(set) var languages: [Languages.Entry] = []
    /// Nil until the user has chosen one; setup asks before anything can run.
    private(set) var target: Language? = UserDefaults.standard.string(forKey: "targetLanguage").map(Language.init)
    /// How far the recogniser is. Drives the bar's status line and the
    /// last setup page.
    private(set) var readiness: Readiness = .idle {
        didSet {
            setupModel?.update(readiness: readiness)
            refreshStatus()
        }
    }
    @ObservationIgnored private var warming: Task<Readiness, Never>?
    @ObservationIgnored private let recognition = RecognitionPath(arguments: CommandLine.arguments)
    @ObservationIgnored private var attemptedAt = ContinuousClock.now - .seconds(60)
    /// When the model began loading onto the Neural Engine, which reports
    /// nothing while it does: the estimate counts from here.
    @ObservationIgnored private var loadStarted: ContinuousClock.Instant?
    /// How long the last load took on this Mac, remembered between launches.
    @ObservationIgnored private var loadEstimate = LoadEstimate(
        expected: UserDefaults.standard.object(forKey: "speechModelLoadSeconds")
            .flatMap { $0 as? Double }.map { .seconds($0) })
    /// Which start is current, so a stream that ends late cannot finish a
    /// session that replaced it.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var sessionCancellation: SessionCancellation?
    /// The app being captioned, or the last one, for Start to go back to.
    private(set) var listening: AudioApp?
    /// The pipeline's last reported stage, refreshed when the menu opens
    /// and when a line lands. Diagnostics itself is not observable.
    private(set) var pipeline: Diagnostics.State = .noAudio
    /// How large the captions are drawn.
    private(set) var textSize: TextSize =
        TextSize(rawValue: UserDefaults.standard.string(forKey: "textSize") ?? "") ?? .system

    /// Bar or panel. Modes, not layers: one replaces the other. Chosen with
    /// the buttons on the windows themselves, and remembered.
    private(set) var mode: CaptionMode =
        CaptionMode(rawValue: UserDefaults.standard.string(forKey: "captionMode") ?? "") ?? .bar
    @ObservationIgnored private var setup: SetupWindow?
    @ObservationIgnored private var setupModel: SetupModel?
    @ObservationIgnored private var setupListening: Task<Void, Never>?

    @ObservationIgnored private let model = CaptionModel()
    @ObservationIgnored private var panel: CaptionPanel?
    @ObservationIgnored private var history: HistoryPanel?
    /// Asking AppKit for an app's icon means finding its running process.
    /// The menu redraws far more often than the list of apps changes.
    @ObservationIgnored private var icons: [String: NSImage] = [:]
    @ObservationIgnored private var running: Task<Void, Never>?
    @ObservationIgnored private let diagnostics = Diagnostics()

    var menu: MenuState {
        func app(_ source: AudioApp) -> MenuState.App {
            MenuState.App(id: source.id, name: source.name, isPlaying: source.isPlaying)
        }
        var state = MenuState()
        state.apps = sources.map(app)
        state.listening = isListening ? listening.map(app) : nil
        state.lastListened = listening.map(app)
        state.languages = languages.map {
            MenuState.Language(code: $0.code, name: $0.name, isInstalled: $0.isInstalled)
        }
        state.target = target?.code
        state.readiness = readiness
        state.pipeline = pipeline
        state.textSize = textSize
        return state
    }

    func icon(for id: String) -> NSImage? { icons[id] }

    func use(_ size: TextSize) {
        guard size != textSize else { return }
        textSize = size
        UserDefaults.standard.set(size.rawValue, forKey: "textSize")
        applyTextSize()
    }

    /// Reads the system's caption size and draws at it. Called when the menu
    /// opens as well as at launch, so changing it in Accessibility settings
    /// takes effect without restarting Bilby.
    private func applyTextSize() {
        let type = textSize.type(systemScale: SystemCaptions.scale)
        guard type != model.type else { return }
        model.type = type
        let room = Double(NSScreen.main?.visibleFrame.width ?? 0)
        panel?.setWidth(type.barWidth(within: room > 0 ? room * 0.92 : CaptionType.baseWidth))
    }

    func setMode(_ new: CaptionMode) {
        mode = new
        UserDefaults.standard.set(new.rawValue, forKey: "captionMode")
        present()
    }

    /// The three buttons both caption windows carry. Red stops captioning,
    /// the way closing a document window ends it, rather than hiding a
    /// session that would go on running unseen.
    func perform(_ control: WindowControl) {
        switch control {
        // Keeps what the session has shown. The panel exists to be read
        // back, and this button looks exactly like "close the window":
        // one click used to erase a two-hour meeting with no warning and
        // no way to get it back.
        case .close: stop(keepingHistory: true)
        case .collapse: setMode(.bar)
        case .expand: setMode(.panel)
        }
    }

    /// Puts whichever caption surface the mode calls for on screen, or
    /// neither.
    private func present() {
        guard isListening else {
            panel?.orderOut(nil)
            history?.orderOut(nil)
            return
        }
        if mode == .panel {
            panel?.orderOut(nil)
            history?.orderFrontRegardless()
        } else {
            history?.orderOut(nil)
            panel?.orderFrontRegardless()
            panel?.fitContent()
        }
    }

    /// Shown once at first launch, and afterwards for a language download,
    /// which needs a window for Apple's sheet to appear over.
    func showSetup(at step: SetupModel.Step = .welcome, language: String? = nil) {
        if let setup, step == .welcome {
            setup.present()
            return
        }
        setup?.close()
        let model = SetupModel(
            checkAudio: { await Task.detached { AudioPermission.check() }.value },
            openSettings: { [weak self] in self?.openPermissionSettings() },
            // The last step listens for real: the app proves itself instead of
            // describing itself.
            startListening: { [weak self] in self?.listenToWhateverPlays() },
            opensAtLogin: LoginItem.isEnabled,
            setOpensAtLogin: { LoginItem.set($0) },
            loadLanguages: {
                await Languages.available().map {
                    SetupModel.LanguageChoice(code: $0.code, name: $0.name, isInstalled: $0.isInstalled)
                }
            },
            selectTarget: { [weak self] code in self?.applyTarget(code) },
            warmUp: { [weak self] in self?.warmAndReport() ?? .idle },
            selectedLanguageCode: language ?? target?.code,
            startingAt: step
        )
        setupModel = model
        let content = SetupView(model: model) { [weak self] in
            // Only the last page finishes setup. Opened for a language, the
            // window closes without pretending the first run happened.
            if model.isComplete { self?.markSetUp() }
            self?.setup?.close()
        }
        .background {
            SetupLanguageDownload(model: model)
        }
        let window = SetupWindow(
            content: content,
            onClose: { [weak self] in
                // Closing from the last page is finishing, not abandoning.
                if model.isComplete { self?.markSetUp() }
                model.stopWatching()
                self?.setupListening?.cancel()
                self?.setupListening = nil
                self?.setupModel = nil
                self?.setup = nil
            })
        setup = window
        window.present()
    }

    private func markSetUp() { UserDefaults.standard.set(true, forKey: "didSetUp") }

    /// Starts the recogniser loading if it is not already, and says where it
    /// stands, which may already be ready.
    private func warmAndReport() -> Readiness {
        warm(force: true)
        return readiness
    }

    /// A language chosen in setup: remembered, and applied to a running
    /// session without losing what it has shown so far.
    private func applyTarget(_ code: String) {
        guard code != target?.code else { return }
        chooseTarget(code)
        if isListening, let source = listening { listen(to: source, keepingHistory: true) }
    }

    func openPermissionSettings() {
        if let url = AudioPermission.settingsURL { NSWorkspace.shared.open(url) }
    }

    /// The last setup page listens for real, to whichever app is playing.
    private func listenToWhateverPlays() {
        setupListening?.cancel()
        setupListening = Task { [weak self] in
            while let self, !Task.isCancelled {
                await refreshSourcesOffMain()
                if let source = sources.first(where: \.isPlaying) {
                    listen(to: source)
                    return
                }
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
            }
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Log.start()
        Log.write("app: launched, build \(Bundle.main.bundlePath)")
        // Resolve the resource bundle now, so its log line says where the
        // images came from before any page asks for them.
        _ = UIResources.bundle
        let controls: (WindowControl) -> Void = { [weak self] in self?.perform($0) }
        self.panel = CaptionPanel(content: CaptionBar(model: model, perform: controls))
        model.onTimedChange = { [weak self] in self?.panel?.fitContent() }
        self.history = HistoryPanel(content: HistoryView(model: model, perform: controls))
        applyTextSize()
        refreshSources()
        // Asked for now rather than when the menu opens: an AppKit menu is
        // built from whatever the state holds at the moment it opens, so a
        // list that arrives a heartbeat later arrives to a menu that has
        // already been built, and the submenu shows nothing. It costs 155 ms,
        // measured, and never runs again unless something changes.
        refreshLanguages()
        if !UserDefaults.standard.bool(forKey: "didSetUp") {
            showSetup()
        } else {
            // Set up before, so the model is on this Mac: load it now, while
            // nobody is waiting, instead of when someone opens the menu to
            // use it. Costs ~20 s of background work and the 400 MB the model
            // is kept in anyway; not done before setup, where the first run's
            // 580 MB download is explained and started.
            warm()
        }
    }

    /// Loads the recogniser once. Listening awaits the same task, so pressing
    /// Start during a download waits for it instead of starting a second one.
    /// `force` is for a button. The rate limit below exists to stop the menu
    /// rebuilding itself into a retry loop; a person pressing Retry has just
    /// fixed something and is owed an attempt, and the twenty seconds after a
    /// failure are exactly when they press it.
    @discardableResult
    func warm(force: Bool = false) -> Task<Readiness, Never> {
        if let warming, !readiness.isFailure { return warming }
        // A model that failed is worth trying again, but not on every menu
        // open: each attempt changes the state, and changing the state
        // rebuilds the menu, which opens it, which tries again.
        if let warming, !force, ContinuousClock.now - attemptedAt < .seconds(20) {
            return warming
        }
        attemptedAt = ContinuousClock.now
        readiness = .preparing(nil)
        loadStarted = ContinuousClock.now
        let transcriber = recognition.make()
        // The delegate lives as long as the app, so a strong capture is fine.
        let task = Task.detached { () -> Readiness in
            let final = await transcriber.warmUp { partial in
                Task { @MainActor in
                    guard !self.readiness.isSettled, self.worthShowing(partial) else { return }
                    if case .preparing = partial {
                        // Loading already: the estimate owns the number.
                        if case .preparing = self.readiness { return }
                        // A download just finished, and the load starts now.
                        self.loadStarted = ContinuousClock.now
                    }
                    self.readiness = partial
                }
            }
            await MainActor.run {
                if final == .ready, let started = self.loadStarted {
                    self.learnLoad(ContinuousClock.now - started)
                }
                self.readiness = final
            }
            return final
        }
        warming = task
        // Nothing reports while the model loads, so the estimate moves on its
        // own, in the 5% steps it gives, until the load is over.
        Task { @MainActor in
            while !self.readiness.isSettled {
                if case .preparing = self.readiness, let started = self.loadStarted,
                    let fraction = self.loadEstimate.fraction(after: ContinuousClock.now - started)
                {
                    let next = Readiness.preparing(fraction)
                    if next != self.readiness { self.readiness = next }
                }
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
        return task
    }

    /// This load is the estimate for the next, including after a relaunch.
    private func learnLoad(_ took: Duration) {
        loadEstimate.learn(took)
        let seconds = Double(took.components.seconds) + Double(took.components.attoseconds) / 1e18
        UserDefaults.standard.set(seconds, forKey: "speechModelLoadSeconds")
    }

    /// A download reports progress far more often than a person can read it,
    /// and every report redraws anything watching. Whole percentages only.
    private func worthShowing(_ next: Readiness) -> Bool {
        guard case .downloading(let now) = next, case .downloading(let shown) = readiness else {
            return next != readiness
        }
        return Int(now * 100) != Int(shown * 100)
    }

    /// Opening the menu means the user is about to act. Once Bilby has been
    /// set up it has already started loading at launch, and this finds the
    /// work done; before that, this is where the first load begins.
    func menuOpened() {
        refreshSources()
        refreshLanguages()
        applyTextSize()
        let state = diagnostics.state
        if state != pipeline { pipeline = state }
        warm()
    }

    /// The bar's line while it has no words to show.
    private func refreshStatus() {
        guard isListening, model.lines.isEmpty, model.live.isEmpty else {
            model.status = nil
            return
        }
        model.status = StatusText.waiting(readiness: readiness, app: listening?.name)
        // The hosting view no longer resizes the window by itself, so a
        // status line that appears between sentences has to ask.
        if mode == .bar { panel?.fitContent() }
    }

    func translate(into code: String) {
        guard languages.first(where: { $0.code == code })?.isInstalled == true else {
            showSetup(at: .language, language: code)
            return
        }
        applyTarget(code)
    }

    private func chooseTarget(_ code: String) {
        target = Language(code)
        UserDefaults.standard.set(code, forKey: "targetLanguage")
        Log.write("language: translating into \(code)")
        // A language just downloaded is installed now, and the menu should
        // say so without waiting to be opened twice.
        refreshLanguages()
    }

    /// Which languages Apple can translate English into, and which are
    /// already downloaded.
    func refreshLanguages() {
        Task {
            let found = await Languages.available()
            guard found != languages else { return }
            languages = found
        }
    }

    /// Enumerating audio processes is tens of round trips to coreaudiod, and
    /// the menu path has to pay that inline: an AppKit menu is built from the
    /// state it holds the moment it opens, so a list that arrives a heartbeat
    /// later arrives to a menu that has already been drawn. The once-a-second
    /// poll on the last setup page has no such excuse — see below.
    func refreshSources() { apply(SystemAudioTap.candidates()) }

    /// For the poll. Asks off the main actor and comes back to apply it, so a
    /// page that sits open does not spend a second of main-thread time a
    /// second on Core Audio. The icons are read here, on the main actor,
    /// because `AudioApp.icon` is an NSImage and has no business crossing.
    private func refreshSourcesOffMain() async {
        apply(await Task.detached { SystemAudioTap.candidates() }.value)
    }

    private func apply(_ found: [AudioApp]) {
        for source in found where icons[source.id] == nil { icons[source.id] = source.icon }
        // Only when it changed. An observed property assigned the value it
        // already holds still tells everyone watching that it changed, and
        // the menu is rebuilt from scratch when it hears that — which
        // reopens it, which refreshes again. The submenu flickered and could
        // not be clicked, because it was being thrown away as fast as it
        // was drawn.
        guard found != sources else { return }
        if found.map(\.id) != sources.map(\.id) {
            Log.write("app: sources — \(found.map { "\($0.name)\($0.isPlaying ? " ▶︎" : "")" })")
        }
        sources = found
    }

    /// Chosen from the list. The app being captioned carries the checkmark,
    /// so choosing it again means stop — which is what unchecking a checked
    /// item means everywhere else.
    func chooseApp(_ id: String) {
        if isListening, listening?.id == id {
            stop()
            return
        }
        guard let source = sources.first(where: { $0.id == id }) else { return }
        listen(to: source, keepingHistory: isListening)
    }

    func listen(to app: AudioApp, keepingHistory: Bool = false) {
        guard target != nil else {
            showSetup(at: .language)
            return
        }
        listening = app
        Log.write("app: listening to \(app.name) — \(app.processes.count) audio processes")
        start(app: app, keepingHistory: keepingHistory)
    }

    func stop(keepingHistory: Bool = false) {
        sessionCancellation?.cancel()
        running?.cancel()
        running = nil
        finish(keepingHistory: keepingHistory)
    }

    /// The stream ended, by Stop or by itself. Either way the menu must not
    /// keep offering Stop for something that is no longer running.
    private func finish(keepingHistory: Bool = false) {
        sessionCancellation?.cancel()
        sessionCancellation = nil
        guard isListening else { return }
        isListening = false
        pipeline = diagnostics.state
        model.clear(keepingHistory: keepingHistory)
        present()
    }

    private func start(app: AudioApp, keepingHistory: Bool) {
        guard let chosenTarget = target else { return }
        sessionCancellation?.cancel()
        running?.cancel()
        running = nil
        finish(keepingHistory: keepingHistory)
        diagnostics.reset()
        isListening = true
        present()

        let counter = diagnostics
        generation += 1
        let mine = generation
        let cancellation = SessionCancellation()
        sessionCancellation = cancellation
        running = Task { [weak self] in
            guard let self else { return }
            refreshStatus()
            let ready = await warm().value
            guard ready == .ready, !Task.isCancelled else {
                if generation == mine { finish() }
                return
            }
            // Wall clock against the audio clock: `line.at` is when the words
            // were spoken, so the difference is what the user actually waits.
            func lag(_ spokenAt: Duration) -> String {
                // Measured from the first buffer, which is where the audio
                // clock starts too.
                guard let began = counter.startedAt else { return "?" }
                let elapsed = ContinuousClock.now - began
                let seconds =
                    Double((elapsed - spokenAt).components.seconds)
                    + Double((elapsed - spokenAt).components.attoseconds) / 1e18
                return String(format: "%.2fs", seconds)
            }
            // Counting frames is how the bar knows audio is arriving at all,
            // and when the first buffer landed.
            let failure: @Sendable (TapFailure) -> Void = { [weak self] failure in
                Task { @MainActor in
                    guard let self, self.generation == mine else { return }
                    counter.failed(failure)
                    if failure == .overloaded, self.isListening {
                        self.stop(keepingHistory: true)
                    } else {
                        self.pipeline = counter.state
                    }
                }
            }
            let overflow: @Sendable () -> Void = { failure(.overloaded) }
            let tap = SystemAudioTap(onFailure: failure)
            let id = app.id
            let transcriber = recognition.make(
                onAudio: { counter.audio($0) }, onOverflow: overflow, cancellation: cancellation)
            let utterances = transcriber.utterances(from: {
                // Follow helper processes as browser tabs and audio routes change.
                tap.buffers(
                    of: { SystemAudioTap.candidates().first { $0.id == id }?.processes ?? [] },
                    cancellation: cancellation)
            })
            let session = CaptionSession(
                translator: AppleTranslator(), target: chosenTarget,
                firstLineID: (model.latest?.id ?? -1) + 1,
                onOverflow: overflow, cancellation: cancellation)
            for await event in session.events(from: utterances) {
                guard !Task.isCancelled, generation == mine else { break }
                switch event {
                case .unavailable(let id):
                    if let id, let line = model.lines.last(where: { $0.id == id }) {
                        setupModel?.show(line.source, nil)
                    }
                case .live:
                    diagnostics.heardSomething()
                case .line(let line):
                    Log.write("lag \(lag(line.at)) to line — \(line.source.count) chars")
                    diagnostics.committedLine(
                        needsTranslation: line.sourceLanguage.map { !$0.matches(chosenTarget) } ?? false)
                    pipeline = diagnostics.state
                case .draft(let text, _):
                    Log.write("draft — \(text.count) chars")
                case .translated(let id, let text):
                    // Feed the setup window while it is open, so its empty
                    // state fills with the user's own audio.
                    if let line = model.lines.first(where: { $0.id == id }) {
                        setupModel?.show(line.source, text)
                    }
                    let spokenAt = model.lines.first { $0.id == id }?.at ?? .zero
                    Log.write("lag \(lag(spokenAt)) to translation — \(text.count) chars")
                    diagnostics.translated()
                    pipeline = diagnostics.state
                }
                model.apply(event)
                if mode == .bar { panel?.fitContent() }
            }
            // An unexpected end keeps the captions already delivered, even
            // if its failure notification reaches the main actor afterward.
            // Explicit Stop has already applied its own history policy.
            if generation == mine { finish(keepingHistory: true) }
        }
    }
}

/// Observe request identity inside a View, rather than capturing the initial
/// nil request while AppKit constructs its hosting window.
private struct SetupLanguageDownload: View {
    let model: SetupModel

    var body: some View {
        if let request = model.preparation {
            LanguagePreparation(target: request.code) { error in
                model.completePreparation(request, error: error)
            }
            .id(request.id)
        }
    }
}
