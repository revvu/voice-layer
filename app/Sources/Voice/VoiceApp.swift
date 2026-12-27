import AppKit
import AVFoundation
import HotKey
import SwiftUI
import VoiceAudio
import VoiceCore
import VoiceLink
import VoiceUI

/// Voice's entry: `Voice --prepare-voices` prepares every FluidAudio model and exits, before any window, hotkey,
/// menu bar item, audio engine or microphone is touched; otherwise the app runs.
@main
enum Entry {
    static func main() {
        if CommandLine.arguments.contains("--prepare-voices") {
            Task { @MainActor in exit(await PrepareVoices.run()) }
            dispatchMain()
        }
        VoiceApp.main()
    }
}

/// The install step (the Makefile's install target runs it between the copy and `open`): downloads every model on
/// FluidVoice's list if missing, loads it and speaks one line per listed voice, so the Neural Engine's slow first
/// compile lands in Voice's own cache (Core ML keeps it per app) before Voice ever opens. One line per model with its
/// seconds; status 0, or 1 naming the model that failed. It reads and writes no defaults.
enum PrepareVoices {
    @MainActor
    static func run() async -> Int32 {
        let models = FluidModels()
        models.log = { _ in }
        for model in FluidModel.allCases {
            print("Preparing \(model.name)…")
            fflush(stdout)
            do {
                let seconds = try await models.prepare(model)
                print("\(model.name): ready in \(String(format: "%.1f", seconds)) s")
            } catch {
                print("\(model.name) failed to prepare: \(error)")
                return 1
            }
            fflush(stdout)
            models.keep(voices: [])
        }
        return 0
    }
}

struct VoiceApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    // The window is the delegate's panel; an empty Settings scene keeps SwiftUI from opening a second one.
    var body: some Scene {
        Settings { EmptyView() }
    }
}

/// Owns the one window, a panel that floats above the app in front and never takes its place there, and the
/// global hotkey, Control-Option-V: level 1's Talk button from any app. The hotkey is Carbon's
/// RegisterEventHotKey through HotKey, so it needs no Accessibility permission; a tap is one key-down, and
/// there is no press-and-hold path.
/// A second key, Control-Option-D, is dictation's (V18): tap, speak, tap, and his words are typed where the cursor
/// is. It never shows or raises the window, so the field he was in keeps the keyboard focus.
/// It also owns Voice's place in the menu bar (V8 to V10, V14, V15): the item whose icon follows the conversation's
/// state, its menu, rebuilt each time it opens, and the pill that floats under the menu bar while Voice listens and
/// thinks, naming the app the turn talks to. All three read the one conversation the window draws, and the one
/// name, AppTurns.nextTurnApp, so they cannot disagree with it.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var model: AppModel?
    private var panel: NSPanel?
    private var hotKey: HotKey?
    /// The dictation key (V18): it changes only here. No recorder and no settings screen.
    private static let dictationKey = KeyCombo(key: .d, modifiers: [.control, .option])
    private var dictationHotKey: HotKey?
    private var statusItem: NSStatusItem?
    private var pillPanel: NSPanel?
    private let pill = PillState()
    private var follower: Task<Void, Never>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let model = AppModel()
        self.model = model
        let panel = MainPanel.make(ContentView(model: model))
        panel.center()
        panel.setFrameAutosaveName("main")
        panel.orderFrontRegardless()
        self.panel = panel
        let hotKey = HotKey(key: .v, modifiers: [.control, .option])
        hotKey.keyDownHandler = { [weak self] in
            Task { @MainActor in
                // While he dictates or an app's take is open the conversation's key does nothing, the window included.
                if self?.model?.dictation.mic.allows(.conversation) == true { self?.panel?.orderFrontRegardless() }
                await self?.model?.hotkey()
            }
        }
        self.hotKey = hotKey
        let dictationHotKey = HotKey(keyCombo: Self.dictationKey)
        dictationHotKey.keyDownHandler = { [weak self] in
            Task { @MainActor in await self?.model?.dictate() }
        }
        self.dictationHotKey = dictationHotKey

        let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = MenuBarIcon(.idle).image
        statusItem.button?.setAccessibilityLabel("Voice")
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        statusItem.menu = menu
        self.statusItem = statusItem
        self.pillPanel = Self.makePillPanel(model: model, pill: pill)
        Task { await model.probe() }
        // The real state, not the window's animated copy of it.
        follower = Task { [weak self] in
            var last = MenuBarShown()
            for await shown in Observations({ model.menuBarShown }) where shown != last {
                self?.follow(from: last, to: shown)
                last = shown
            }
        }
    }

    // MARK: - The menu bar

    /// The icon is the state's shape; the pill shows while it listens and thinks, and while he dictates, fading with
    /// the window's own animation for that change of state. The pill keeps the last thing it showed, so it fades
    /// out as it was.
    private func follow(from old: MenuBarShown, to new: MenuBarShown) {
        statusItem?.button?.image = MenuBarIcon(new.icon).image
        guard let model, let pillPanel else { return }
        let animation = stateAnimation(from: old.icon, to: new.icon, interrupted: model.conversation.interrupted,
                                       reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        let shown = new.pill != .hidden, wasShown = old.pill != .hidden
        if shown { withAnimation(wasShown ? animation : nil) { pill.content = new.pill } }
        // A reply's pill needs a larger panel than a capsule's, so a change between the two places it again.
        func isReply(_ c: PillContent) -> Bool { if case .reply = c { return true } else { return false } }
        let reshaped = shown && wasShown && isReply(new.pill) != isReply(old.pill)
        guard shown != wasShown || reshaped else { return }
        if shown {
            // The screen under the pointer: Voice never becomes the app in front, so its own main screen may not
            // be the one he is looking at.
            let mouse = NSEvent.mouseLocation
            if let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main {
                pillPanel.setFrame(ListeningPill.panelFrame(screen: screen.frame, visible: screen.visibleFrame,
                                                            safeTop: screen.safeAreaInsets.top,
                                                            thickness: NSStatusBar.system.thickness,
                                                            content: new.pill), display: true)
            }
            if reshaped { return }
            pillPanel.orderFrontRegardless()
            withAnimation(animation) { pill.shown = true }
        } else {
            withAnimation(animation) { pill.shown = false } completion: { [pill] in
                if !pill.shown { pillPanel.orderOut(nil) }
            }
        }
    }

    /// A second panel like the window's, for the pill: it never takes focus, clicks pass through it, and it sits
    /// above every app on every Space. The view draws the board's shadow inside a clear margin.
    private static func makePillPanel(model: AppModel, pill: PillState) -> NSPanel {
        let panel = NSPanel(contentRect: ListeningPill.panelFrame(screen: .zero, visible: .zero, safeTop: 0, thickness: 0),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isReleasedWhenClosed = false
        panel.contentView = NSHostingView(rootView: PillView(model: model, pill: pill))
        return panel
    }

    /// The menu is rebuilt each time it opens and never while open: the active app and the rows' states are the
    /// ones known at that moment, and the rows are checked again for the next time.
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard let model else { return }
        menu.removeAllItems()
        for row in MenuBarMenu.rows(picker: model.pickerData, level: model.conversation.level,
                                    attachedName: model.turns.nextTurnApp) {
            menu.addItem(item(row))
        }
        Task { await model.probe() }
    }

    private func item(_ row: MenuRow) -> NSMenuItem {
        switch row.kind {
        case .separator: return .separator()
        case .heading: return .sectionHeader(title: row.title)
        default: break
        }
        let item = NSMenuItem(title: row.title, action: nil, keyEquivalent: "")
        item.target = self
        item.isEnabled = row.enabled
        item.state = row.checked ? .on : .off
        if let trailing = row.trailing { item.badge = NSMenuItemBadge(string: trailing) }
        switch row.kind {
        case .model(let id):
            item.representedObject = id
            item.action = #selector(chooseModel(_:))
        case .openWindow: item.action = #selector(openWindow(_:))
        case .quit: item.action = #selector(quit(_:))
        case .attached, .separator, .heading: break
        }
        return item
    }

    /// The same action as a pick in the window's picker.
    @objc private func chooseModel(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        model?.pickerActions.chooseModel(id)
    }

    @objc private func openWindow(_ sender: NSMenuItem) { panel?.orderFrontRegardless() }

    @objc private func quit(_ sender: NSMenuItem) { NSApp.terminate(nil) }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) { model?.closeLink() }

    /// A click on the Dock icon shows the panel again after it was closed.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        panel?.orderFrontRegardless()
        return false
    }
}

/// Whether the pill is drawn, and what it draws; the delegate sets both inside the state change's animation,
/// so the pill fades.
@MainActor
@Observable
final class PillState {
    var shown = false
    var content = PillContent.turn(.listening)
}

/// The pill panel's content: the pill inside the clear margin that holds its shadow, driven by the microphone level
/// and naming the app the turn talks to, or saying "Dictation".
struct PillView: View {
    let model: AppModel
    let pill: PillState

    var body: some View {
        ListeningPill(content: pill.content, level: model.level, appName: model.turns.nextTurnApp,
                      levels: model.attach.levels)
            .opacity(pill.shown ? 1 : 0)
            .padding(ListeningPill.margin)
            // A reply's panel is taller than its pill may be: the pill keeps its place under the menu bar.
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

struct ContentView: View {
    @Bindable var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VoiceWindow(state: model.shown, level: model.level, modelName: model.chosenRow?.name ?? "No model",
                    line: model.turns.nextTurnApp ?? (model.conversation.lastTurnDropped ? WakeSigns.dropped : nil),
                    reply: model.conversation.shownReply?.text,
                    controls: controls,
                    pickerOpen: $model.pickerOpen, onPress: { Task { await model.press() } }) {
            ScrollView {
                PickerView(data: model.pickerData, actions: model.pickerActions)
            }
            .frame(width: 420)
            .frame(maxHeight: 720)
            .onAppear { Task { await model.probe() } }
        }
        .onChange(of: model.conversation.state) { old, new in
            withAnimation(stateAnimation(from: old, to: new, interrupted: model.conversation.interrupted,
                                         reduceMotion: reduceMotion)) { model.shown = new }
        }
        .task { await model.launch() }
    }

    /// Talk at level 1; the pause control at levels 2 and 3, whose label names the wake mode at level 2 only.
    private var controls: WindowControls {
        let c = model.conversation
        if c.level == .clickToTalk { return .talk }
        return .handsFree(paused: c.paused, wake: c.level == .handsFree ? model.turns.wakeMode : nil)
    }
}

/// The app's glue: the conversation, the audio engine, the picker's choices (kept in UserDefaults).
/// Each place (an app with a config, or the plain conversation) speaks in its own voice, kept by PlaceVoices; the
/// picker's Voice section shows and sets the voice of the place the next turn talks to.
/// A hands-free turn ends when Smart Turn hears it complete (InputTap; no setting: its values are settled), and
/// level 3's trigger (the speech that interrupts) is the UserDefaults key interruptSeconds, from 0.25 to 0.6 s (the
/// pre-roll keeps a second, and the detector decides about 0.1 s late).
/// The prototype wake mode is wakeMode, read at launch: `name` makes a level 2 segment a turn only if it opens with
/// an app's name (AppTurns.wakeMode); unset is off. At level 2 the window's label names it, and a dropped segment
/// with words shows a line under the model control (WakeSigns).
/// The app a level 1 turn talks to is the app in front when the turn starts, through its file in
/// ~/.config/voice-layer/apps (AppTurns); a refused file is logged and that turn is the plain conversation.
/// Each running app with a file has its own instance (AppInstances), started when the app launches and ended when it
/// quits; the Mac's launch and quit notices are wired to it here, and every rule about them lives in VoiceCore.
/// Dictation (V18) has its own listener over the same audio engine and microphone, and its own speech to text:
/// always Parakeet v2 with OpenSuperWhisper's two edge steps, whatever the picker's speech-to-text row is, on the
/// one loaded model the conversation's Parakeet row shares. One take holds the microphone at a time (MicOwner):
/// every entry point here that starts a take asks it.
@MainActor
@Observable
final class AppModel {
    let file: ModelsFile?
    let audio: AudioEngine
    let speaker: SpeechOut
    let listener: SinkListener
    let handsFree: HandsFreeListener
    let conversation: Conversation
    let turns: AppTurns
    let dictation: Dictation
    /// Apps attached through `voice` (docs/voice-layer-apps.md, "Attach an app"): their listens, says and status.
    let attach: Attach
    @ObservationIgnored private var link: LinkServer?
    @ObservationIgnored private let dictationSTT: ParakeetSTT
    /// The Mac's launch and quit notices.
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    var shown: TurnState = .idle
    var level: Double = 0
    var pickerOpen = false
    var states: [String: RowState] = [:]
    /// The model: his one pick, used by every turn in any app or none. Only a picker pick sets it.
    var chosenModel: String { didSet { UserDefaults.standard.set(chosenModel, forKey: "model") } }
    var chosenSTT: String { didSet { UserDefaults.standard.set(chosenSTT, forKey: "stt") } }
    let placeVoices: PlaceVoices
    var chosenLevel: Level { didSet { UserDefaults.standard.set(chosenLevel.rawValue, forKey: "level") } }
    let sttRows: [STTCatalog.Row]
    let voices = SpeechOut.pickerRows()
    @ObservationIgnored private var choice: VoiceChoice!

    init() {
        // Only the models Voice offers: a saved pick of any other row opens on the start model.
        let file = (try? Resources.modelsFile())?.offeredOnly()
        self.file = file
        let d = UserDefaults.standard
        let modelID = file?.pick(saved: d.string(forKey: "model")) ?? ""
        let rows = file.map(STTCatalog.rows) ?? []
        let sttID = STTCatalog.pick(saved: d.string(forKey: "stt"), rows: rows, defaultID: file?.defaultSTT) ?? ""
        chosenModel = modelID
        chosenSTT = sttID
        sttRows = rows
        let placeVoices = SpeechOut.placeVoices(defaults: d)
        self.placeVoices = placeVoices
        chosenLevel = Level(rawValue: d.integer(forKey: "level")) ?? .clickToTalk
        func setting(_ key: String) -> Double? { d.object(forKey: key) != nil ? d.double(forKey: key) : nil }
        let audio = AudioEngine()
        self.audio = audio
        let speaker = SpeechOut(audio: audio)
        self.speaker = speaker
        // No row only when the bundled models.json is missing, a build defect: Parakeet still listens.
        let stt = rows.first { $0.id == sttID }.map(STTCatalog.make) ?? ParakeetSTT()
        let listener = SinkListener(audio: audio, stt: stt,
                                    startFrames: { try audio.startMicrophone() },
                                    stopFrames: { audio.stopMicrophone() })
        self.listener = listener
        let handsFree = HandsFreeListener(audio: audio, stt: stt, tap: InputTap(),
                                          startFrames: { try audio.startMicrophone(voiceProcessing: $0) },
                                          stopFrames: { audio.stopMicrophone() })
        if let s = setting("interruptSeconds") { handsFree.interruptMinSpeech = min(max(s, 0.25), 0.6) }
        self.handsFree = handsFree
        let systemPrompt = (try? Resources.systemPrompt()) ?? ""
        let instances = AppInstances(makeModel: Self.makeModel(file?.model(modelID), systemPrompt: systemPrompt))
        instances.lookup = { HostApp.lookup(bundleID: $0) }
        instances.running = { Self.runningApps() }
        instances.voice = { placeVoices.voice(for: $0) }
        instances.loadVoice = { id in Task { await speaker.warm(id) } }
        let conversation = Conversation(instances: instances, systemPrompt: systemPrompt,
                                        listener: listener, speaker: speaker, watcher: handsFree)
        self.conversation = conversation
        let turns = AppTurns(conversation: conversation)
        turns.configs = { HostApp.configs() }
        turns.mayListen = { await AVCaptureDevice.requestAccess(for: .audio) }
        if let t = setting("jevThreshold"), t > 0, t <= 1 { turns.jevThreshold = t }
        turns.wakeMode = d.string(forKey: "wakeMode").flatMap(AppTurns.WakeMode.init(rawValue:))
        self.turns = turns
        // Dictation: the conversation's microphone path, never a second engine.
        let dictationSTT = ParakeetSTT.dictation()
        self.dictationSTT = dictationSTT
        let writer = DictationWriter()
        let dictation = Dictation(listener: SinkListener(audio: audio, stt: dictationSTT,
                                                         startFrames: { try audio.startMicrophone() },
                                                         stopFrames: { audio.stopMicrophone() }))
        dictation.conversationState = { conversation.state }
        dictation.mayListen = { await AVCaptureDevice.requestAccess(for: .audio) }
        dictation.deliver = { writer.write($0) }
        self.dictation = dictation
        // An app's take: the same microphone path again, and the one loaded Parakeet.
        let attach = Attach(taker: SinkTake(audio: audio, mayListen: { await AVCaptureDevice.requestAccess(for: .audio) },
                                            startFrames: { try audio.startMicrophone() },
                                            stopFrames: { audio.stopMicrophone() }))
        attach.mic = { MicOwner(conversation: conversation.state, dictation: dictation.state) }
        attach.microphone = { AttachSpeech.microphoneStatus() }
        attach.live = LiveSpeech()
        let attachSpeech = AttachSpeech(audio: audio, speaker: speaker)
        attachSpeech.voice = { placeVoices.voice(for: $0) }
        attachSpeech.holder = { MicOwner(conversation: conversation.state, dictation: dictation.state, listen: attach.taking) }
        dictation.appHolds = { attach.holds }
        turns.mic = { dictation.mic }
        self.attach = attach
        conversation.setLevel(chosenLevel)
        turns.onLevel = { [weak self] l in self?.chosenLevel = l }
        conversation.onState = { [weak self] s in self?.entered(s) }
        audio.onInputLevel = { [weak self] l in
            if self?.conversation.state == .listening || self?.dictation.state == .recording { self?.level = l }
        }
        audio.onOutputLevel = { [weak self] l in if self?.conversation.state == .speaking { self?.level = l } }
        choice = VoiceChoice(voices: placeVoices, speaker: speaker, name: SpeechOut.name)
        speaker.onPreviewEnd = { [weak self] in
            guard let self else { return }
            speaker.fluid.keep(voices: placeVoices.held)
            self.restIfIdle()
        }
        attach.speak = { text, app in try await attachSpeech.say(text, for: app) }
        attach.onTake = { [weak self] take in self?.tookMic(take) }
        attach.onSaid = { [weak self] in self?.restIfIdle() }
        observeApps()
        instances.reconcile(running: Self.runningApps(), reason: .voiceStart)
        turns.activated(NSWorkspace.shared.frontmostApplication?.bundleIdentifier, .start)
    }

    /// Each instance's model: the picked row's, started for the instance's app. With no row that builds (only when
    /// the bundled models.json is missing) every turn fails, saying so, as a model that is not running does.
    static func makeModel(_ row: ModelsFile.Model?, systemPrompt: String) -> AppInstances.MakeModel {
        { app in row.flatMap { ModelFactory.make($0, for: app, systemPrompt: systemPrompt) } ?? NoModel() }
    }

    /// The running apps' bundle identifiers, leaving out any that has ended (`except`: the one a quit notice names).
    static func runningApps(except pid: pid_t? = nil) -> Set<String> {
        Set(NSWorkspace.shared.runningApplications.compactMap { a in
            a.isTerminated || a.processIdentifier == pid ? nil : a.bundleIdentifier
        })
    }

    /// The Mac's launch and quit notices, on NSWorkspace's own notification center, call the instances' check; its
    /// notice that an app came to the front sets the active app.
    private func observeApps() {
        let center = NSWorkspace.shared.notificationCenter
        func app(_ n: Notification) -> NSRunningApplication? {
            n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        }
        observers.append(center.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil,
                                            queue: .main) { [weak self] n in
            guard let id = app(n)?.bundleIdentifier else { return }
            MainActor.assumeIsolated { self?.conversation.instances.launched(id) }
        })
        observers.append(center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil,
                                            queue: .main) { [weak self] n in
            let id = app(n)?.bundleIdentifier
            MainActor.assumeIsolated { self?.turns.activated(id) }
        })
        observers.append(center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil,
                                            queue: .main) { [weak self] n in
            // Another copy of the same app keeps its instance: only this process is left out of the running list.
            let pid = app(n)?.processIdentifier
            MainActor.assumeIsolated {
                self?.conversation.instances.reconcile(running: Self.runningApps(except: pid), reason: .quit)
            }
        })
    }

    var chosenRow: ModelsFile.Model? { file?.model(chosenModel) }

    func launch() async {
        // Dictation's model loads in the background from launch, so the first dictation is not the slow one; with a
        // Parakeet row chosen for the conversation it is the same load.
        Task { [dictationSTT] in try? await dictationSTT.prepare() }
        if let plain = placeVoices.voice(for: nil) { await speaker.warm(plain) }
        try? await listener.stt.prepare()
        openLink()
        if conversation.level != .clickToTalk { await press() }
    }

    /// Starts answering on the attach socket. A failure leaves Voice running without it, saying why in the log.
    private func openLink() {
        guard link == nil else { return }
        let server = LinkServer(path: VoiceLink.socketPath())
        let attach = self.attach
        do {
            try server.start { connection in Task { @MainActor in attach.serve(connection) } }
            link = server
            NSLog("Voice: attach socket at \(server.path)")
        } catch {
            NSLog("Voice: no attach socket: \(error.localizedDescription)")
        }
    }

    func closeLink() {
        link?.stop()
        link = nil
    }

    /// An app's take started or ended: its engine runs while it records, and stops once nothing else uses it.
    private func tookMic(_ take: Attach.Take) {
        level = 0
        // A preview still playing would be heard in the take.
        if take == .recording { speaker.stopPreview() }
        if take == .idle { restIfIdle() }
    }

    /// The engine stops once the conversation, dictation and every take are at rest.
    private func restIfIdle() {
        guard conversation.state == .idle, dictation.state == .idle, !attach.taking, !attach.saying else { return }
        level = 0
        audio.stop()
    }

    /// Talk / Stop at level 1; the pause control at levels 2 and 3. AppTurns refuses it, saying who holds the
    /// microphone, while dictation or an attached app holds it (V18).
    func press() async {
        if turns.mic().allows(.conversation) {
            speaker.stopPreview()
            if conversation.state == .idle, conversation.level == .clickToTalk { pickerOpen = false }
        }
        await turns.press()
    }

    /// The global hotkey: level 1's Talk button from any app.
    func hotkey() async {
        if turns.mic().allows(.conversation) {
            speaker.stopPreview()
            if conversation.state == .idle { pickerOpen = false }
        }
        await turns.hotkey()
    }

    /// The dictation key: one tap records, the next types his words where the cursor is. The engine stops once the
    /// take is written, as it does when the conversation comes to rest.
    func dictate() async {
        await dictation.tap()
        restIfIdle()
    }

    /// What the menu bar shows: the icon's state and the pill, for the conversation and for dictation.
    var menuBarShown: MenuBarShown {
        MenuBarShown(conversation: conversation.state, dictation: dictation.state, notice: dictation.notice,
                     take: attach.take, takeApp: attach.takeApp, appDrawsWaveform: attach.appDrawsWaveform,
                     reply: conversation.shownReply, waiting: conversation.phase == .waiting)
    }

    private func entered(_ s: TurnState) {
        switch s {
        case .idle:
            restIfIdle()
        case .thinking:
            level = 0
            // A failed start leaves the player stopped; the speaker then lets this reply's sound go unplayed.
            do { try audio.start() } catch { NSLog("Voice: the audio output did not start: \(error.localizedDescription)") }
        default:
            break
        }
    }

    func probe() async {
        guard let file else { return }
        let probe = Probe(hasKey: { KeyStore.read($0) != nil })
        await withTaskGroup(of: (String, RowState).self) { g in
            for m in file.models { g.addTask { (m.id, await probe.state(of: m)) } }
            for await (id, s) in g { states[id] = s }
        }
    }

    var pickerData: PickerData {
        PickerData(models: file?.models ?? [], states: states, chosenModel: chosenModel, recommended: file?.recommended,
                   stt: sttRows.map { .init(id: $0.id, label: $0.name) }, chosenSTT: chosenSTT,
                   voices: voices.map { .init(id: $0.id, label: $0.label) },
                   chosenVoice: placeVoices.voice(for: turns.voicePlace) ?? "", voicePlace: turns.nextTurnApp,
                   voiceHolders: placeVoices.holderNames(besides: turns.voicePlace) { [conversation] id in
                       guard let id else { return PickerData.plainConversation }
                       return conversation.instances.apps[id]?.app?.name
                           ?? HostApp.configs().first { $0.id == id }?.name ?? id
                   },
                   keySaved: chosenRow?.key.flatMap(KeyStore.read) != nil, level: chosenLevel)
    }

    var pickerActions: PickerActions {
        PickerActions(
            chooseModel: { [weak self] id in self?.chooseModel(id) },
            chooseSTT: { [weak self] id in self?.chooseSTT(id) },
            chooseVoice: { [weak self] id in self?.chooseVoice(id) },
            saveKey: { [weak self] account, key in
                KeyStore.save(key.trimmingCharacters(in: .whitespacesAndNewlines), account: account)
                self?.reloadModel()
                Task { await self?.probe() }
            },
            chooseLevel: { [weak self] l in self?.chooseLevel(l) })
    }

    /// Takes effect once the conversation is idle or waiting for speech; picking Level 2 or 3 starts listening, and
    /// Level 3 turns on echo cancellation as the microphone starts.
    private func chooseLevel(_ l: Level) {
        guard l != chosenLevel else { return }
        chosenLevel = l
        conversation.setLevel(l)
        if l != .clickToTalk, conversation.level == l, conversation.phase == .idle {
            Task { await press() }
        }
    }

    /// A pick is saved and is the model of every turn from now, in any app or none: every instance starts again fresh
    /// on it.
    private func chooseModel(_ id: String) {
        guard id != chosenModel else { return }
        conversation.stopReply()
        chosenModel = id
        reloadModel()
    }

    private func reloadModel() {
        guard let row = chosenRow else { return }
        conversation.instances.restart(makeModel: Self.makeModel(row, systemPrompt: conversation.systemPrompt))
    }

    private func chooseSTT(_ id: String) {
        guard let row = sttRows.first(where: { $0.id == id }) else { return }
        chosenSTT = id
        let stt = STTCatalog.make(row)
        listener.stt = stt
        handsFree.stt = stt
        Task { try? await stt.prepare() }
    }

    /// Sets the voice of the place the next turn talks to; a voice another place holds is refused, as its grey row
    /// shows.
    private func chooseVoice(_ id: String) {
        // During a say or a take the voice is set with no preview line, as while waiting: a preview would cut the say
        // short, or be heard in the take.
        let busy = attach.saying || attach.taking
        guard choice.choose(id, for: turns.voicePlace, phase: busy ? .waiting : conversation.phase) else { return }
        speaker.fluid.keep(voices: placeVoices.held)
        Task { await speaker.warm(id) }
    }
}

/// The model when no row builds: every reply fails with this error, so the turn ends as any failed turn does.
struct NoModel: LanguageModel {
    struct Missing: Error, CustomStringConvertible {
        var description: String { "no model: the app's models.json is missing" }
    }

    func reply(to messages: [ChatMessage], tools: [ToolSpec]) -> AsyncThrowingStream<ModelEvent, Error> {
        AsyncThrowingStream { $0.finish(throwing: Missing()) }
    }
}
