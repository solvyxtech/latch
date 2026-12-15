/// LayoutManager.swift
///
/// Latch: keeps the saved layouts, binds their restore shortcuts and serves
/// the Layouts submenu of the status menu.

import Cocoa
import MASShortcut

final class LayoutManager: NSObject {

    static let shared = LayoutManager()

    private let store: JSONDefault<[WindowLayout]>
    private let notificationCenter: NotificationCenter

    private var shortcutBindingsSessionActive = true
    private var shortcutBindingsSuspended = false
    private var boundDefaultsKeys = Set<String>()

    /// Applications a restore opened, with when to stop following them.
    /// New-window rules leave their windows to the layout meanwhile.
    private var placing = [String: Date]()
    /// Bumped by every restore, so an older restore's follow-ups stop.
    private var restoreGeneration = 0
    /// Retry times, in seconds after opening, for windows of opened apps.
    static let followUpDelays: [TimeInterval] = [1, 2, 3.5, 5.5, 8, 12, 16]

    private var lastDisplaySetup: String?
    private var displayChangeWork: DispatchWorkItem?
    /// Displays take a moment to settle after a change: wait for quiet.
    static let displaySettleDelay: TimeInterval = 2

    init(store: JSONDefault<[WindowLayout]> = Defaults.windowLayouts,
         notificationCenter: NotificationCenter = .default) {
        self.store = store
        self.notificationCenter = notificationCenter
        super.init()
    }

    // MARK: Layouts

    var layouts: [WindowLayout] {
        store.typedValue ?? []
    }

    private func setLayouts(_ layouts: [WindowLayout]) {
        store.typedValue = layouts
        rebindShortcuts()
        Notification.Name.windowLayoutsChanged.post(center: notificationCenter)
    }

    func layout(id: UUID) -> WindowLayout? {
        layouts.first { $0.id == id }
    }

    /// A name not yet used: "Layout 1", "Layout 2", ...
    func nextDefaultName() -> String {
        let names = Set(layouts.map(\.name))
        var number = layouts.count + 1
        while names.contains("Layout \(number)") { number += 1 }
        return "Layout \(number)"
    }

    @discardableResult
    func add(_ layout: WindowLayout) -> WindowLayout {
        setLayouts(layouts + [layout])
        return layout
    }

    @discardableResult
    func saveCurrent(name: String) -> WindowLayout {
        add(LayoutSystem.capture(name: name))
    }

    /// Replaces a layout's windows and displays with the current arrangement,
    /// keeping its name, id, shortcut and options.
    func updateToCurrent(id: UUID) {
        guard let existing = layout(id: id) else { return }
        replace(Self.updated(existing, with: LayoutSystem.capture(name: existing.name, id: id)))
    }

    static func updated(_ existing: WindowLayout, with captured: WindowLayout) -> WindowLayout {
        var layout = existing
        layout.windows = captured.windows
        layout.displays = captured.displays
        layout.savedAt = captured.savedAt
        return layout
    }

    func replace(_ layout: WindowLayout) {
        var all = layouts
        guard let index = all.firstIndex(where: { $0.id == layout.id }) else { return }
        all[index] = layout
        setLayouts(all)
    }

    func rename(id: UUID, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, var layout = layout(id: id), layout.name != name else { return }
        layout.name = name
        replace(layout)
    }

    func delete(id: UUID) {
        guard let layout = layout(id: id) else { return }
        breakBinding(layout.shortcutDefaultsKey)
        UserDefaults.standard.removeObject(forKey: layout.shortcutDefaultsKey)
        setLayouts(layouts.filter { $0.id != id })
    }

    func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        var all = layouts
        let moving = source.map { all[$0] }
        for index in source.sorted(by: >) { all.remove(at: index) }
        let insertAt = destination - source.filter { $0 < destination }.count
        all.insert(contentsOf: moving, at: max(0, min(insertAt, all.count)))
        setLayouts(all)
    }

    /// Puts the layout's windows back. With `openMissingApps`, applications
    /// that are not running (or have no window) are opened in the background
    /// and their windows placed as they appear, for up to 16 seconds.
    @discardableResult
    func restore(id: UUID, beepIfNothingMoved: Bool = true) -> LayoutSystem.RestoreResult? {
        guard let layout = layout(id: id) else { return nil }
        restoreGeneration += 1
        var result = LayoutSystem.restore(layout)

        if layout.openMissingApps {
            let names = Dictionary(layout.windows.map { ($0.bundleIdentifier, $0.appName) }, uniquingKeysWith: { a, _ in a })
            let toOpen = result.plan.missingBundleIdentifiers
            result.opened = LayoutSystem.open(bundleIdentifiers: toOpen, names: names)
            let opened = Set(toOpen.filter { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil })
            if !opened.isEmpty {
                let until = Date().addingTimeInterval((Self.followUpDelays.last ?? 0) + 1)
                for bundleIdentifier in opened { placing[bundleIdentifier] = until }
                followUp(layout.restricted(to: opened), generation: restoreGeneration, step: 0)
            }
        }
        if beepIfNothingMoved, result.moved == 0, result.opened.isEmpty {
            NSSound.beep()
        }
        return result
    }

    /// Places windows of opened applications as they appear. Stops once every
    /// saved window found its place, after the last retry, or when a newer
    /// restore starts.
    private func followUp(_ layout: WindowLayout, generation: Int, step: Int) {
        guard step < Self.followUpDelays.count else {
            finishPlacing(layout)
            return
        }
        let delay = Self.followUpDelays[step] - (step > 0 ? Self.followUpDelays[step - 1] : 0)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            // A newer restore took over; it keeps its own list of what it is placing.
            guard let self, generation == self.restoreGeneration else { return }
            let result = LayoutSystem.restore(layout)
            let done = result.plan.missingApps.isEmpty && result.plan.unmatchedWindows == 0 && result.failed == 0
            if done {
                self.finishPlacing(layout)
            } else {
                self.followUp(layout, generation: generation, step: step + 1)
            }
        }
    }

    private func finishPlacing(_ layout: WindowLayout) {
        for bundleIdentifier in layout.bundleIdentifiers { placing.removeValue(forKey: bundleIdentifier) }
    }

    /// Whether a restore is placing this application's windows right now.
    func isPlacing(_ bundleIdentifier: String) -> Bool {
        guard let until = placing[bundleIdentifier] else { return false }
        return until > Date()
    }

    func setAutoRestore(id: UUID, _ enabled: Bool) {
        guard var layout = layout(id: id), layout.autoRestore != enabled else { return }
        layout.autoRestore = enabled
        replace(layout)
    }

    func setOpenMissingApps(id: UUID, _ enabled: Bool) {
        guard var layout = layout(id: id), layout.openMissingApps != enabled else { return }
        layout.openMissingApps = enabled
        replace(layout)
    }

    // MARK: Display changes

    /// The layout to restore by itself for a display setup: the first, in
    /// list order, saved on exactly these displays with auto-restore on.
    static func autoRestoreLayout(for setup: String, in layouts: [WindowLayout]) -> WindowLayout? {
        layouts.first { $0.autoRestore && $0.displaySetup == setup }
    }

    private func displaysChanged() {
        displayChangeWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.displaysSettled() }
        displayChangeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.displaySettleDelay, execute: work)
    }

    /// Runs once the displays have been quiet for a moment. Only a change of
    /// the set of displays counts: a resolution change or wake from sleep
    /// with the same monitors restores nothing.
    private func displaysSettled() {
        let setup = LayoutDisplay.setupSignature(LayoutSystem.liveDisplays())
        guard setup != lastDisplaySetup else { return }
        lastDisplaySetup = setup
        guard let layout = Self.autoRestoreLayout(for: setup, in: layouts) else { return }
        Logger.log("Displays changed: restoring layout \"\(layout.name)\"")
        restore(id: layout.id, beepIfNothingMoved: false)
    }

    // MARK: Shortcuts

    /// Every layout's shortcut key, for config export and conflict checks.
    static var defaultsKeys: [String] {
        shared.layouts.map(\.shortcutDefaultsKey)
    }

    static func displayName(forDefaultsKey defaultsKey: String) -> String? {
        guard defaultsKey.hasPrefix(WindowLayout.shortcutDefaultsKeyPrefix),
              let layout = shared.layouts.first(where: { $0.shortcutDefaultsKey == defaultsKey })
        else { return nil }
        return "Restore layout \"\(layout.name)\""
    }

    /// Binds each layout's shortcut, unless shortcuts are off for the session
    /// or suspended while one is being recorded. A shortcut that collides with
    /// another of the app's shortcuts is left unbound, as Todo's are.
    func rebindShortcuts() {
        for key in boundDefaultsKeys { breakBinding(key) }
        guard shortcutBindingsSessionActive, !shortcutBindingsSuspended else { return }
        for layout in layouts {
            let key = layout.shortcutDefaultsKey
            if let shortcut = ShortcutCycle.shortcut(forDefaultsKey: key),
               AppShortcutConflict.conflict(for: shortcut, ignoringDefaultsKey: key) != nil {
                continue
            }
            let id = layout.id
            MASShortcutBinder.shared()?.bindShortcut(withDefaultsKey: key, toAction: { [weak self] in
                self?.restore(id: id)
            })
            boundDefaultsKeys.insert(key)
        }
    }

    private func breakBinding(_ key: String) {
        MASShortcutBinder.shared()?.breakBinding(withDefaultsKey: key)
        boundDefaultsKeys.remove(key)
    }

    static func setShortcutBindingsSessionActive(_ isActive: Bool) {
        guard shared.shortcutBindingsSessionActive != isActive else { return }
        shared.shortcutBindingsSessionActive = isActive
        shared.rebindShortcuts()
    }

    static func setShortcutBindingsSuspended(_ suspended: Bool) {
        guard shared.shortcutBindingsSuspended != suspended else { return }
        shared.shortcutBindingsSuspended = suspended
        shared.rebindShortcuts()
    }

    func start() {
        rebindShortcuts()
        lastDisplaySetup = LayoutDisplay.setupSignature(LayoutSystem.liveDisplays())
        notificationCenter.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                       object: nil, queue: .main) { [weak self] _ in
            self?.displaysChanged()
        }
        notificationCenter.addObserver(forName: .configImported, object: nil, queue: .main) { [weak self] _ in
            self?.rebindShortcuts()
            Notification.Name.windowLayoutsChanged.post(center: self?.notificationCenter ?? .default)
        }
    }

    // MARK: Saving from the menu

    /// Asks for a name, then saves the current arrangement under it.
    func promptAndSaveCurrent() {
        let alert = NSAlert()
        alert.messageText = "Save Current Layout"
        alert.informativeText = "Saves where every open window is now. Restore it later from the menu, a shortcut or latch://restore-layout?name=…"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = nextDefaultName()
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        saveCurrent(name: name.isEmpty ? nextDefaultName() : name)
    }
}

// MARK: - Status menu

extension LayoutManager: NSMenuDelegate {

    static let menuItemTag = 7301

    func makeMenuItem() -> NSMenuItem {
        let item = NSMenuItem(title: "Layouts", action: nil, keyEquivalent: "")
        item.tag = Self.menuItemTag
        item.image = NSImage(systemSymbolName: "rectangle.3.group", accessibilityDescription: nil)
        let submenu = NSMenu(title: "Layouts")
        submenu.delegate = self
        submenu.autoenablesItems = false
        item.submenu = submenu
        return item
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for layout in layouts {
            let item = NSMenuItem(title: layout.name, action: #selector(restoreFromMenu(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = layout.id
            item.toolTip = "\(layout.windows.count) windows: \(layout.appNames.joined(separator: ", "))"
            if let shortcut = ShortcutCycle.shortcut(forDefaultsKey: layout.shortcutDefaultsKey),
               let key = shortcut.keyCodeStringForKeyEquivalent?.lowercased() {
                item.keyEquivalent = key
                item.keyEquivalentModifierMask = shortcut.modifierFlags
            }
            menu.addItem(item)
        }
        if !layouts.isEmpty { menu.addItem(.separator()) }

        let save = NSMenuItem(title: "Save Current Layout…", action: #selector(saveFromMenu(_:)), keyEquivalent: "")
        save.target = self
        menu.addItem(save)
        let manage = NSMenuItem(title: "Manage Layouts…", action: #selector(manageFromMenu(_:)), keyEquivalent: "")
        manage.target = self
        menu.addItem(manage)
    }

    @objc private func restoreFromMenu(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        // Let the menu close and focus return before windows move.
        DispatchQueue.main.async { self.restore(id: id) }
    }

    @objc private func saveFromMenu(_ sender: NSMenuItem) {
        DispatchQueue.main.async { self.promptAndSaveCurrent() }
    }

    @objc private func manageFromMenu(_ sender: NSMenuItem) {
        SettingsTabViewController.currentTab = .layouts
        AppDelegate.instance.openPreferences(sender)
    }
}
