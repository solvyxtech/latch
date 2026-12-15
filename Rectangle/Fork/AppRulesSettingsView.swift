/// AppRulesSettingsView.swift
///
/// Latch: the App Rules settings tab. Each rule decides where an app's new
/// windows open; "All other apps" is upstream's hidden newWindowAction.

import AppKit
import SwiftUI
import UniformTypeIdentifiers

class AppRulesSettingsViewController: NSViewController {
    override func loadView() {
        view = NSView()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        embed(NSHostingController(rootView: AppRulesSettingsView()), in: self)
    }
}

struct AppRuleRow: Identifiable, Equatable {
    var id: String { bundleIdentifier }
    var bundleIdentifier: String
    var appName: String
    /// Stored action name, or "none" to leave the app's windows alone.
    var value: String
    var display: NewWindowRules.DisplayRef?

    var stored: StoredAppRule {
        StoredAppRule(action: value, displayUUID: display?.uuid, displayName: display?.name)
    }
}

/// A display the rules can name: the connected ones, plus any a rule names
/// that is not connected now, so the rule still reads correctly.
struct DisplayChoice: Identifiable, Hashable {
    var id: String { tag }
    var ref: NewWindowRules.DisplayRef?
    var label: String
    var tag: String { ref.map { $0.uuid ?? "name:" + ($0.name ?? "") } ?? "any" }
}

@Observable
final class AppRulesSettingsModel {
    var rules: [AppRuleRow] = []
    /// Stored action name for apps without a rule, or "none".
    var globalValue: String = NewWindowRules.leaveAloneValue

    let actions: [WindowAction] = NewWindowRules.choosableActions

    init() {
        reload()
    }

    func reload() {
        let stored = Defaults.newWindowAppRules.typedValue ?? [:]
        rules = stored.map { bundleIdentifier, rule in
            AppRuleRow(bundleIdentifier: bundleIdentifier,
                       appName: Self.appName(for: bundleIdentifier),
                       value: Self.normalized(rule.action),
                       display: rule.display)
        }
        .sorted { $0.appName.localizedCaseInsensitiveCompare($1.appName) == .orderedAscending }
        globalValue = Self.normalized(Defaults.newWindowAction.value ?? NewWindowRules.leaveAloneValue)
    }

    /// The picker's tag for a stored value: an action's URL name, or "none".
    static func normalized(_ value: String) -> String {
        if NewWindowRules.isLeaveAlone(value) { return NewWindowRules.leaveAloneValue }
        return NewWindowActionPolicy.action(named: value).map { NewWindowRules.storedValue(for: $0) }
            ?? NewWindowRules.leaveAloneValue
    }

    func setGlobal(_ value: String) {
        globalValue = value
        Defaults.newWindowAction.value = NewWindowRules.isLeaveAlone(value) ? nil : value
        Notification.Name.newWindowRulesChanged.post()
    }

    func set(_ value: String, for bundleIdentifier: String) {
        guard let index = rules.firstIndex(where: { $0.bundleIdentifier == bundleIdentifier }) else { return }
        rules[index].value = value
        persist()
    }

    /// A display column is shown with more than one display, or when a rule
    /// names a display that is not connected now.
    var showsDisplayColumn: Bool {
        NSScreen.screens.count > 1 || rules.contains { $0.display != nil }
    }

    func setDisplay(_ tag: String, for bundleIdentifier: String) {
        guard let index = rules.firstIndex(where: { $0.bundleIdentifier == bundleIdentifier }) else { return }
        rules[index].display = displayChoices(for: rules[index]).first { $0.tag == tag }?.ref
        persist()
    }

    /// "Display it opened on", each connected display, and the rule's own
    /// display if it is not connected now.
    func displayChoices(for rule: AppRuleRow) -> [DisplayChoice] {
        var choices = [DisplayChoice(ref: nil, label: "Any display")]
        var connected = Set<String>()
        for screen in NSScreen.screens {
            let ref = NewWindowRules.DisplayRef(uuid: LayoutSystem.uuid(of: screen), name: screen.localizedName)
            let choice = DisplayChoice(ref: ref, label: screen.localizedName)
            connected.insert(choice.tag)
            choices.append(choice)
        }
        if let display = rule.display {
            let own = DisplayChoice(ref: display, label: "\(display.name ?? "Display") (off)")
            if !connected.contains(own.tag) { choices.append(own) }
        }
        return choices
    }

    func add(bundleIdentifier: String) {
        guard !rules.contains(where: { $0.bundleIdentifier == bundleIdentifier }),
              bundleIdentifier != Bundle.main.bundleIdentifier
        else { return }
        let firstAction = actions.first { $0 == .maximize } ?? actions.first
        rules.append(AppRuleRow(bundleIdentifier: bundleIdentifier,
                                appName: Self.appName(for: bundleIdentifier),
                                value: NewWindowRules.storedValue(for: firstAction)))
        rules.sort { $0.appName.localizedCaseInsensitiveCompare($1.appName) == .orderedAscending }
        persist()
    }

    func remove(_ bundleIdentifier: String) {
        rules.removeAll { $0.bundleIdentifier == bundleIdentifier }
        persist()
    }

    private func persist() {
        let stored = Dictionary(uniqueKeysWithValues: rules.map { ($0.bundleIdentifier, $0.stored) })
        Defaults.newWindowAppRules.typedValue = stored.isEmpty ? nil : stored
        Notification.Name.newWindowRulesChanged.post()
    }

    /// Running apps with a Dock icon that have no rule yet.
    var addableRunningApps: [(bundleIdentifier: String, name: String)] {
        let existing = Set(rules.map(\.bundleIdentifier))
        var seen = Set<String>()
        return NSWorkspace.shared.runningApplications.compactMap { app in
            guard app.activationPolicy == .regular,
                  let id = app.bundleIdentifier,
                  id != Bundle.main.bundleIdentifier,
                  !existing.contains(id),
                  seen.insert(id).inserted
            else { return nil }
            return (id, app.localizedName ?? id)
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func chooseApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            if let id = Bundle(url: url)?.bundleIdentifier {
                add(bundleIdentifier: id)
            }
        }
    }

    static func appName(for bundleIdentifier: String) -> String {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) {
            return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        }
        return bundleIdentifier
    }

    static func icon(for bundleIdentifier: String) -> NSImage? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }
}

struct AppRulesSettingsView: View {
    @State private var model = AppRulesSettingsModel()
    private static let removeButtonWidth: CGFloat = 22

    var body: some View {
        Form {
            Section {
                Text("Choose where an app's new windows open. A rule applies to windows opened after it is set, and to the windows an app restores when it launches; windows already open stay where they are. Dialogs, sheets, palettes and full-screen windows are never moved.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section("Rules") {
                if model.rules.isEmpty {
                    Text("No app rules yet.").foregroundStyle(.secondary)
                }
                ForEach(model.rules) { rule in
                    HStack {
                        if let icon = AppRulesSettingsModel.icon(for: rule.bundleIdentifier) {
                            Image(nsImage: icon).resizable().frame(width: 20, height: 20)
                        }
                        VStack(alignment: .leading, spacing: 0) {
                            Text(rule.appName)
                            Text(rule.bundleIdentifier).font(.caption2).foregroundStyle(.tertiary)
                                .lineLimit(1).truncationMode(.middle)
                        }
                        Spacer()
                        actionPicker(selection: Binding(
                            get: { rule.value },
                            set: { model.set($0, for: rule.bundleIdentifier) }
                        ), noneLabel: "Leave alone")
                        if model.showsDisplayColumn {
                            Group {
                                if NewWindowRules.isLeaveAlone(rule.value) {
                                    Color.clear
                                } else {
                                    Picker("", selection: Binding(
                                        get: { DisplayChoice(ref: rule.display, label: "").tag },
                                        set: { model.setDisplay($0, for: rule.bundleIdentifier) }
                                    )) {
                                        ForEach(model.displayChoices(for: rule)) { choice in
                                            Text(choice.label).tag(choice.tag)
                                        }
                                    }
                                    .labelsHidden()
                                    .help("The display this app's new windows go to")
                                }
                            }
                            .frame(width: 170, height: 22, alignment: .leading)
                        }
                        Button {
                            model.remove(rule.bundleIdentifier)
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .frame(width: Self.removeButtonWidth)
                        .help("Remove this rule")
                    }
                }
                HStack {
                    Menu("Add App") {
                        let apps = model.addableRunningApps
                        if !apps.isEmpty {
                            Section("Running") {
                                ForEach(apps, id: \.bundleIdentifier) { app in
                                    Button(app.name) { model.add(bundleIdentifier: app.bundleIdentifier) }
                                }
                            }
                        }
                        Button("Choose from Applications…") { model.chooseApp() }
                    }
                    .fixedSize()
                    Spacer()
                }
            }

            Section {
                HStack {
                    Text("All other apps")
                    Spacer()
                    actionPicker(selection: Binding(
                        get: { model.globalValue },
                        set: { model.setGlobal($0) }
                    ), noneLabel: "Leave alone")
                    // Keeps this picker in the rules' action column.
                    if model.showsDisplayColumn {
                        Color.clear.frame(width: 170, height: 1)
                    }
                    Color.clear.frame(width: Self.removeButtonWidth, height: 1)
                }
                Text("Apps on the ignore list are never moved. An app rule set to Leave alone exempts that app from this.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func actionPicker(selection: Binding<String>, noneLabel: String) -> some View {
        Picker("", selection: selection) {
            Text(noneLabel).tag(NewWindowRules.leaveAloneValue)
            Divider()
            ForEach(model.actions, id: \.self) { action in
                Text(action.displayName ?? action.name).tag(NewWindowRules.storedValue(for: action))
            }
        }
        .labelsHidden()
        .frame(width: 160, alignment: .leading)
    }
}
