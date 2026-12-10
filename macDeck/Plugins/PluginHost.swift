import AppKit
import Combine

/// A plugin action shown on the current page.
struct VisibleAction: Equatable {
    var ref: PluginActionRef
    var position: KeyPosition
    var userTitle: String

    var pluginUUID: String { ref.pluginUUID }
    var context: String { ref.context }
    var coordinates: SDKCoordinates { SDKCoordinates(position) }

    /// Plugin actions on a page, keyed by context.
    static func on(_ page: Page) -> [String: VisibleAction] {
        var out: [String: VisibleAction] = [:]
        for (i, key) in page.keys.enumerated() {
            guard let key = key, case .plugin(let ref) = key.action else { continue }
            out[ref.context] = VisibleAction(ref: ref, position: KeyPosition(index: i), userTitle: key.title)
        }
        return out
    }

    struct Diff: Equatable {
        var disappeared: [VisibleAction] = []
        var appeared: [VisibleAction] = []
        var retitled: [VisibleAction] = []
    }

    /// Moved or re-targeted actions disappear and reappear; title edits only re-send title parameters.
    static func diff(old: [String: VisibleAction], new: [String: VisibleAction]) -> Diff {
        var d = Diff()
        for (ctx, o) in old.sorted(by: { $0.key < $1.key }) {
            guard let n = new[ctx], n.position == o.position, n.ref.actionUUID == o.ref.actionUUID, n.pluginUUID == o.pluginUUID else {
                d.disappeared.append(o)
                continue
            }
            if n.userTitle != o.userTitle { d.retitled.append(n) }
        }
        for (ctx, n) in new.sorted(by: { $0.key < $1.key }) {
            if let o = old[ctx], n.position == o.position, n.ref.actionUUID == o.ref.actionUUID, n.pluginUUID == o.pluginUUID { continue }
            d.appeared.append(n)
        }
        return d
    }
}

/// Runs plugins, routes Stream Deck SDK messages between them, their property inspectors and the profile.
/// Main-thread only.
final class PluginHost: ObservableObject {
    enum Status: Equatable {
        case starting(String?)
        case running
        case failed(String)
    }

    @Published private(set) var statuses: [String: Status] = [:]

    let library: PluginLibrary
    let store: ProfileStore
    let appearance: PluginAppearanceStore
    let globalSettings: GlobalSettingsStore
    var transport: PluginTransport?
    let device = SDKDevice.streamDock293S
    var language = PluginLanguage.current
    var openURL: (URL) -> Void = { NSWorkspace.shared.open($0) }
    /// Called (coalesced, on main) when any plugin key's look changed.
    var onAppearanceChanged: (() -> Void)?
    var makeRestartPolicy: () -> RestartPolicy = { RestartPolicy() }
    private let makeRunner: (PluginManifest) -> PluginRunner?

    private final class Instance {
        let manifest: PluginManifest
        let uuid: String
        var runner: PluginRunner?
        var connection: ConnectionID?
        var policy: RestartPolicy
        var startedAt = Date()
        var restartWork: DispatchWorkItem?
        var log: FileHandle?

        init(manifest: PluginManifest, policy: RestartPolicy) {
            self.manifest = manifest
            self.uuid = UUID().uuidString.replacingOccurrences(of: "-", with: "")
            self.policy = policy
        }
    }

    private var instances: [String: Instance] = [:]
    private var pluginConnections: [ConnectionID: String] = [:]
    private var inspectorConnections: [ConnectionID: String] = [:]
    private var inspectorsByContext: [String: ConnectionID] = [:]
    private var openInspectors: Set<String> = []
    private(set) var visible: [String: VisibleAction] = [:]
    private(set) var deviceConnected = false
    private var started = false
    private var appearancePending = false
    private var bag = Set<AnyCancellable>()
    private var observers: [NSObjectProtocol] = []

    init(library: PluginLibrary, store: ProfileStore, transport: PluginTransport? = nil,
         globalSettings: GlobalSettingsStore = GlobalSettingsStore(), appearance: PluginAppearanceStore = PluginAppearanceStore(),
         makeRunner: @escaping (PluginManifest) -> PluginRunner?) {
        self.library = library
        self.store = store
        self.transport = transport
        self.globalSettings = globalSettings
        self.appearance = appearance
        self.makeRunner = makeRunner
        appearance.onChange = { [weak self] in self?.appearanceChanged() }
    }

    /// Begins observing the library, profile and system; starts plugins in use.
    func start() {
        guard !started else { return }
        started = true
        library.$plugins.dropFirst().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.libraryChanged() }.store(in: &bag)
        store.viewChanges.dropFirst().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh() }.store(in: &bag)
        let nc = NSWorkspace.shared.notificationCenter
        observers.append(nc.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] n in
            self?.applicationEvent("applicationDidLaunch", n)
        })
        observers.append(nc.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            self?.applicationEvent("applicationDidTerminate", n)
        })
        observers.append(nc.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.broadcast(SDKOutgoing.systemDidWakeUp())
        })
        refresh()
    }

    func stopAll() {
        bag.removeAll()
        observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        observers.removeAll()
        for inst in instances.values { stop(inst) }
        instances.removeAll()
        statuses.removeAll()
        started = false
    }

    /// Re-syncs running plugins and visible actions with the profile.
    func refresh() {
        syncRunners()
        updateVisible()
        appearance.retain(contexts: Set(store.pluginActions.map(\.context)))
    }

    /// Stops a plugin before its files are replaced or removed; it starts again on the next library reload if still used.
    func stopPlugin(_ uuid: String) {
        guard let inst = instances.removeValue(forKey: uuid) else { return }
        stop(inst)
        statuses[uuid] = nil
    }

    private func libraryChanged() {
        appearance.invalidateManifestImages()
        refresh()
        appearanceChanged()
    }

    // MARK: - Runners

    /// Plugins with at least one placed action are kept running.
    private func syncRunners() {
        let used = Set(store.pluginActions.map(\.pluginUUID))
        let wanted = Dictionary(library.plugins.filter { used.contains($0.uuid) && $0.runtime != .unsupported }.map { ($0.uuid, $0) },
                                uniquingKeysWith: { a, _ in a })
        for (uuid, inst) in instances where wanted[uuid] != inst.manifest {
            stop(inst)
            instances[uuid] = nil
            statuses[uuid] = nil
        }
        for (uuid, manifest) in wanted where instances[uuid] == nil { launch(manifest) }
    }

    private func launch(_ manifest: PluginManifest) {
        let inst = Instance(manifest: manifest, policy: makeRestartPolicy())
        instances[manifest.uuid] = inst
        run(inst)
    }

    private func run(_ inst: Instance) {
        guard instances[inst.manifest.uuid] === inst else { return }
        guard let port = transport?.port, port != 0 else {
            statuses[inst.manifest.uuid] = .failed(L("Plugin server is not running"))
            return
        }
        guard let runner = makeRunner(inst.manifest) else {
            statuses[inst.manifest.uuid] = .failed(L("This plugin can't run on macOS"))
            return
        }
        inst.runner = runner
        runner.onExit = { [weak self, weak inst] reason in
            guard let self = self, let inst = inst else { return }
            self.runnerExited(inst, reason: reason)
        }
        runner.onStatus = { [weak self, weak inst] text in
            guard let self = self, let inst = inst, self.instances[inst.manifest.uuid] === inst else { return }
            self.statuses[inst.manifest.uuid] = .starting(text)
        }
        inst.startedAt = Date()
        statuses[inst.manifest.uuid] = .starting(nil)
        runner.start(port: port, pluginUUID: inst.uuid, info: registrationInfo(inst.manifest).jsonString)
    }

    private func runnerExited(_ inst: Instance, reason: String) {
        guard instances[inst.manifest.uuid] === inst else { return }
        log(inst.manifest.uuid, "plugin stopped: \(reason)")
        dropConnection(of: inst)
        inst.runner?.stop()
        inst.runner = nil
        guard let delay = inst.policy.nextDelay(afterRunning: Date().timeIntervalSince(inst.startedAt)) else {
            statuses[inst.manifest.uuid] = .failed(reason)
            return
        }
        statuses[inst.manifest.uuid] = .starting(L("Restarting…"))
        let work = DispatchWorkItem { [weak self, weak inst] in
            guard let self = self, let inst = inst else { return }
            self.run(inst)
        }
        inst.restartWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func stop(_ inst: Instance) {
        inst.restartWork?.cancel()
        inst.runner?.stop()
        inst.runner = nil
        dropConnection(of: inst)
    }

    private func dropConnection(of inst: Instance) {
        guard let conn = inst.connection else { return }
        inst.connection = nil
        pluginConnections[conn] = nil
        transport?.close(conn)
    }

    func registrationInfo(_ manifest: PluginManifest) -> JSONValue {
        RegistrationInfo.make(manifest: manifest, language: language, device: device)
    }

    /// The instance UUID the plugin must register with (for tests and diagnostics).
    func instanceUUID(for pluginUUID: String) -> String? { instances[pluginUUID]?.uuid }

    func isConnected(_ pluginUUID: String) -> Bool { instances[pluginUUID]?.connection != nil }

    func isInspectorConnected(_ context: String) -> Bool { inspectorsByContext[context] != nil }

    // MARK: - Incoming

    func connectionClosed(_ conn: ConnectionID) {
        if let uuid = pluginConnections.removeValue(forKey: conn), let inst = instances[uuid], inst.connection == conn {
            inst.connection = nil
        }
        if let ctx = inspectorConnections.removeValue(forKey: conn), inspectorsByContext[ctx] == conn {
            inspectorsByContext[ctx] = nil
        }
    }

    func receive(_ text: String, from conn: ConnectionID) {
        guard let msg = SDKMessage.decode(text) else { return NSLog("macDeck plugins: unreadable message on %d", conn) }
        switch msg.event {
        case "registerPlugin":
            registerPlugin(msg.uuid ?? msg.context ?? "", conn)
        case "registerPropertyInspector":
            registerInspector(msg.uuid ?? msg.context ?? "", conn)
        default:
            if let uuid = pluginConnections[conn] {
                handle(msg, from: conn, pluginUUID: uuid, inspectorContext: nil)
            } else if let ctx = inspectorConnections[conn], let loc = store.pluginAction(context: ctx) {
                handle(msg, from: conn, pluginUUID: loc.ref.pluginUUID, inspectorContext: ctx)
            } else {
                NSLog("macDeck plugins: %@ from unregistered connection", msg.event)
            }
        }
    }

    private func registerPlugin(_ uuid: String, _ conn: ConnectionID) {
        guard let inst = instances.values.first(where: { $0.uuid == uuid }) else {
            NSLog("macDeck plugins: unknown plugin registration")
            transport?.close(conn)
            return
        }
        if let old = inst.connection, old != conn { pluginConnections[old] = nil; transport?.close(old) }
        inst.connection = conn
        pluginConnections[conn] = inst.manifest.uuid
        statuses[inst.manifest.uuid] = .running
        log(inst.manifest.uuid, "registered")
        if deviceConnected { send(SDKOutgoing.deviceDidConnect(device), to: conn) }
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        for app in inst.manifest.applicationsToMonitor where running.contains(app) {
            send(SDKOutgoing.applicationEvent("applicationDidLaunch", bundleID: app), to: conn)
        }
        for v in visible.values.sorted(by: { $0.position.index < $1.position.index }) where v.pluginUUID == inst.manifest.uuid {
            sendAppear(v, conn: conn)
        }
        for ctx in openInspectors.sorted() {
            if let loc = store.pluginAction(context: ctx), loc.ref.pluginUUID == inst.manifest.uuid {
                send(SDKOutgoing.propertyInspectorEvent("propertyInspectorDidAppear", action: loc.ref.actionUUID, context: ctx, device: device.id), to: conn)
            }
        }
    }

    private func registerInspector(_ context: String, _ conn: ConnectionID) {
        guard let loc = store.pluginAction(context: context) else {
            NSLog("macDeck plugins: property inspector for unknown context")
            transport?.close(conn)
            return
        }
        inspectorConnections[conn] = context
        inspectorsByContext[context] = conn
        send(didReceiveSettings(loc), to: conn)
    }

    private func handle(_ msg: SDKMessage, from conn: ConnectionID, pluginUUID: String, inspectorContext: String?) {
        let fromInspector = inspectorContext != nil
        // The context an event refers to; inspectors may omit it or use their own UUID (= the action context).
        let context = msg.context.flatMap { store.pluginAction(context: $0) != nil ? $0 : nil } ?? inspectorContext
        let loc = context.flatMap { store.pluginAction(context: $0) }.flatMap { $0.ref.pluginUUID == pluginUUID ? $0 : nil }
        let manifest = library.plugin(uuid: pluginUUID)

        switch msg.event {
        case "setTitle":
            guard let loc = loc else { return }
            appearance.setTitle(msg.payload?["title"]?.titleText, state: msg.payload?["state"]?.intValue, context: loc.ref.context)
        case "setImage", "setAcImgTop":
            // setAcImgTop: Stream Dock's fast image update (animated clocks).
            guard let loc = loc else { return }
            setImage(msg.payload?["image"]?.stringValue, state: msg.payload?["state"]?.intValue, context: loc.ref.context, manifest: manifest)
        case "setState":
            guard let loc = loc, let s = msg.payload?["state"]?.intValue else { return }
            store.updatePluginAction(context: loc.ref.context) { $0.state = max(0, s) }
        case "showOk", "showAlert":
            guard let loc = loc else { return }
            appearance.showOverlay(msg.event == "showOk" ? .ok : .alert, context: loc.ref.context)
        case "setSettings":
            guard let loc = loc else { return }
            let settings = msg.payload ?? .object([:])
            store.updatePluginAction(context: loc.ref.context) { $0.settings = settings }
            guard let fresh = store.pluginAction(context: loc.ref.context) else { return }
            if fromInspector {
                if let pc = instances[pluginUUID]?.connection { send(didReceiveSettings(fresh), to: pc) }
            } else if let ic = inspectorsByContext[loc.ref.context] {
                send(didReceiveSettings(fresh), to: ic)
            }
        case "getSettings":
            guard let loc = loc else { return }
            send(didReceiveSettings(loc), to: conn)
        case "setGlobalSettings":
            let settings = msg.payload ?? .object([:])
            globalSettings.set(settings, for: pluginUUID)
            let note = SDKOutgoing.didReceiveGlobalSettings(settings)
            for c in connections(of: pluginUUID) where c != conn { send(note, to: c) }
        case "getGlobalSettings":
            send(SDKOutgoing.didReceiveGlobalSettings(globalSettings.settings(for: pluginUUID)), to: conn)
        case "sendToPropertyInspector":
            guard let loc = loc, let ic = inspectorsByContext[loc.ref.context] else { return }
            send(SDKOutgoing.sendToPropertyInspector(action: msg.action ?? loc.ref.actionUUID, context: loc.ref.context,
                                                     payload: msg.payload ?? .object([:])), to: ic)
        case "sendToPlugin":
            guard let loc = loc, let pc = instances[pluginUUID]?.connection else { return }
            send(SDKOutgoing.sendToPlugin(action: msg.action ?? loc.ref.actionUUID, context: loc.ref.context,
                                          payload: msg.payload ?? .object([:])), to: pc)
        case "openUrl":
            guard let s = msg.payload?["url"]?.stringValue, let url = URL(string: s),
                  let scheme = url.scheme?.lowercased(), !["file", "javascript"].contains(scheme) else { return }
            openURL(url)
        case "logMessage":
            log(pluginUUID, msg.payload?["message"]?.stringValue ?? "")
        case "switchToProfile", "triggerKey", "setBackground", "setBackGround", "stopBackground", "getUserInfo", "setFeedback",
             "setFeedbackLayout", "setTriggerDescription", "registrationScreenSaverEvent", "unRegistrationScreenSaverEvent",
             "exitFullScreen", "openTouchbarSecondaryMenu", "exitTouchbarSecondaryMenu", "enterGatheringEvent":
            // Touch strips, dials, wallpapers, full-screen modes and vendor profiles don't exist on the 293S.
            break
        default:
            log(pluginUUID, "unsupported event: \(msg.event)")
        }
    }

    private func setImage(_ image: String?, state: Int?, context: String, manifest: PluginManifest?) {
        var folder = manifest?.folder
        // Node SDKs pass paths relative to the script's folder.
        if let s = image, !s.isEmpty, !s.hasPrefix("data:"), !s.hasPrefix("<"), let m = manifest, let code = m.codeURL,
           !FileManager.default.fileExists(atPath: m.folder.appendingPathComponent(s).path) {
            folder = code.deletingLastPathComponent()
        }
        appearance.setImage(string: image, folder: folder, state: state, context: context)
    }

    private func connections(of pluginUUID: String) -> [ConnectionID] {
        var out: [ConnectionID] = []
        if let c = instances[pluginUUID]?.connection { out.append(c) }
        for (ctx, c) in inspectorsByContext where store.pluginAction(context: ctx)?.ref.pluginUUID == pluginUUID { out.append(c) }
        return out
    }

    private func didReceiveSettings(_ loc: ProfileStore.PluginActionLocation) -> String {
        SDKOutgoing.actionEvent("didReceiveSettings", action: loc.ref.actionUUID, context: loc.ref.context, device: device.id,
                                settings: loc.ref.settings, coordinates: SDKCoordinates(loc.position), state: loc.ref.state)
    }

    // MARK: - Outgoing

    private func send(_ text: String, to conn: ConnectionID) { transport?.send(text, to: conn) }

    private func send(_ text: String, toPlugin uuid: String) {
        if let c = instances[uuid]?.connection { send(text, to: c) }
    }

    private func broadcast(_ text: String) {
        for inst in instances.values { if let c = inst.connection { send(text, to: c) } }
    }

    func setDeviceConnected(_ connected: Bool) {
        guard connected != deviceConnected else { return }
        deviceConnected = connected
        broadcast(connected ? SDKOutgoing.deviceDidConnect(device) : SDKOutgoing.deviceDidDisconnect(device))
    }

    /// The 293S reports one event per press: send keyDown and keyUp back to back, then advance multi-state actions.
    func keyPressed(_ ref: PluginActionRef) {
        guard let loc = store.pluginAction(context: ref.context) else { return }
        guard let conn = instances[loc.ref.pluginUUID]?.connection else {
            log(loc.ref.pluginUUID, "key pressed while plugin is not running")
            appearance.showOverlay(.alert, context: loc.ref.context)
            return
        }
        // Pressed by a multi-action while not on screen: the plugin never saw willAppear for it. Many plugins
        // (the common Mirabox template among them) only learn settings there or from didReceiveSettings.
        let events = visible[loc.ref.context] == nil ? ["didReceiveSettings", "keyDown", "keyUp"] : ["keyDown", "keyUp"]
        for event in events {
            send(SDKOutgoing.actionEvent(event, action: loc.ref.actionUUID, context: loc.ref.context, device: device.id,
                                         settings: loc.ref.settings, coordinates: SDKCoordinates(loc.position), state: loc.ref.state), to: conn)
        }
        if let action = library.plugin(uuid: loc.ref.pluginUUID)?.action(uuid: loc.ref.actionUUID),
           action.states.count > 1, !action.disableAutomaticStates {
            store.updatePluginAction(context: loc.ref.context) { $0.state = (loc.ref.state + 1) % action.states.count }
        }
    }

    private func updateVisible() {
        let now = VisibleAction.on(store.currentPage)
        let d = VisibleAction.diff(old: visible, new: now)
        visible = now
        for v in d.disappeared {
            guard let conn = instances[v.pluginUUID]?.connection else { continue }
            let ref = store.pluginAction(context: v.context)?.ref ?? v.ref
            send(SDKOutgoing.actionEvent("willDisappear", action: v.ref.actionUUID, context: v.context, device: device.id,
                                         settings: ref.settings, coordinates: v.coordinates, state: ref.state), to: conn)
        }
        for v in d.appeared { if let conn = instances[v.pluginUUID]?.connection { sendAppear(v, conn: conn) } }
        for v in d.retitled { if let conn = instances[v.pluginUUID]?.connection { sendTitleParameters(v, conn: conn) } }
    }

    private func sendAppear(_ v: VisibleAction, conn: ConnectionID) {
        let ref = store.pluginAction(context: v.context)?.ref ?? v.ref
        send(SDKOutgoing.actionEvent("willAppear", action: ref.actionUUID, context: v.context, device: device.id,
                                     settings: ref.settings, coordinates: v.coordinates, state: ref.state), to: conn)
        sendTitleParameters(v, conn: conn)
    }

    private func sendTitleParameters(_ v: VisibleAction, conn: ConnectionID) {
        let state = library.plugin(uuid: v.pluginUUID)?.action(uuid: v.ref.actionUUID).flatMap { library.plugin(uuid: v.pluginUUID)?.state(v.ref.state, of: $0) }
        send(SDKOutgoing.titleParametersDidChange(action: v.ref.actionUUID, context: v.context, device: device.id, settings: v.ref.settings,
                                                  coordinates: v.coordinates, state: v.ref.state, title: v.userTitle,
                                                  showTitle: state?.showTitle ?? true, titleAlignment: state?.titleAlignment ?? "bottom"), to: conn)
    }

    private func applicationEvent(_ event: String, _ n: Notification) {
        guard let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication, let id = app.bundleIdentifier else { return }
        for inst in instances.values where inst.manifest.applicationsToMonitor.contains(id) {
            if let c = inst.connection { send(SDKOutgoing.applicationEvent(event, bundleID: id), to: c) }
        }
    }

    // MARK: - Property inspectors

    func propertyInspectorDidAppear(context: String) {
        openInspectors.insert(context)
        guard let loc = store.pluginAction(context: context) else { return }
        send(SDKOutgoing.propertyInspectorEvent("propertyInspectorDidAppear", action: loc.ref.actionUUID, context: context, device: device.id),
             toPlugin: loc.ref.pluginUUID)
    }

    func propertyInspectorDidDisappear(context: String) {
        openInspectors.remove(context)
        if let conn = inspectorsByContext.removeValue(forKey: context) { inspectorConnections[conn] = nil; transport?.close(conn) }
        guard let loc = store.pluginAction(context: context) else { return }
        send(SDKOutgoing.propertyInspectorEvent("propertyInspectorDidDisappear", action: loc.ref.actionUUID, context: context, device: device.id),
             toPlugin: loc.ref.pluginUUID)
    }

    /// The JavaScript that connects a property inspector page for `context`.
    func inspectorEntryCall(context: String) -> String? {
        guard let port = transport?.port, port != 0, let loc = store.pluginAction(context: context),
              let manifest = library.plugin(uuid: loc.ref.pluginUUID) else { return nil }
        let actionInfo = RegistrationInfo.actionInfo(ref: loc.ref, coordinates: SDKCoordinates(loc.position), device: device)
        return PluginLaunch.entryCall(port: port, uuid: context, event: "registerPropertyInspector",
                                      info: registrationInfo(manifest).jsonString, actionInfo: actionInfo.jsonString)
    }

    // MARK: - Appearance

    func keyAppearance(for config: KeyConfig) -> PluginKeyAppearance? {
        guard case .plugin(let ref) = config.action else { return nil }
        return appearance.resolve(ref: ref, manifest: library.plugin(uuid: ref.pluginUUID), userTitle: config.title)
    }

    private func appearanceChanged() {
        guard !appearancePending else { return }
        appearancePending = true
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.appearancePending = false
            self.onAppearanceChanged?()
        }
    }

    // MARK: - Logs

    private var logs: [String: FileHandle] = [:]

    private func log(_ pluginUUID: String, _ text: String) {
        if logs[pluginUUID] == nil { logs[pluginUUID] = PluginLogs.open(pluginUUID) }
        PluginLogs.write(text, to: logs[pluginUUID])
    }
}

extension JSONValue {
    /// Titles may arrive as numbers; null / missing resets.
    var titleText: String? {
        switch self {
        case .string(let s): return s
        case .number(let n): return Int(exactly: n).map(String.init) ?? String(n)
        case .bool(let b): return String(b)
        default: return nil
        }
    }
}
