/// NewWindowRules.swift
///
/// Latch: which action a new window gets, per application. Upstream has one
/// hidden `newWindowAction` for every app; the fork adds per-app rules on top.
/// A rule names an action for one bundle id, optionally on a chosen display,
/// or "none" to leave that app's windows alone even when the global action is set.

import Foundation

/// One app rule as stored in `Defaults.newWindowAppRules`.
struct StoredAppRule: Codable, Equatable {
    /// An action name (`left-half`, `leftHalf`, an alias) or "none".
    var action: String
    /// The display the window goes to. Unset: the display the window opened on.
    var displayUUID: String?
    var displayName: String?

    init(action: String, displayUUID: String? = nil, displayName: String? = nil) {
        self.action = action
        self.displayUUID = displayUUID
        self.displayName = displayName
    }

    var display: NewWindowRules.DisplayRef? {
        guard displayUUID != nil || displayName != nil else { return nil }
        return .init(uuid: displayUUID, name: displayName)
    }
}

struct NewWindowRules: Equatable {

    /// The value that exempts an application from the global action.
    static let leaveAloneValue = "none"

    struct DisplayRef: Equatable, Hashable {
        var uuid: String?
        var name: String?
    }

    struct Rule: Equatable {
        var action: WindowAction
        /// Nil: the display the window opened on.
        var display: DisplayRef?
    }

    /// Applied to applications without a rule of their own.
    var global: WindowAction?
    /// A nil rule means "leave this application's windows alone".
    var perApp: [String: Rule?]

    init(global: WindowAction? = nil, perApp: [String: Rule?] = [:]) {
        self.global = global
        self.perApp = perApp
    }

    /// Builds the rules from stored values. A rule whose action name is not
    /// valid for a new window is dropped, so the global action still applies
    /// to that app rather than silently nothing.
    init(global: WindowAction?, storedAppRules: [String: StoredAppRule]?) {
        self.global = global
        var perApp = [String: Rule?]()
        for (bundleIdentifier, stored) in storedAppRules ?? [:] {
            let bundleIdentifier = bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !bundleIdentifier.isEmpty else { continue }
            if Self.isLeaveAlone(stored.action) {
                perApp[bundleIdentifier] = .some(nil)
            } else if let action = NewWindowActionPolicy.action(named: stored.action) {
                perApp[bundleIdentifier] = .some(Rule(action: action, display: stored.display))
            } else {
                Logger.log("Ignoring the new-window rule for \(bundleIdentifier): \"\(stored.action)\" is not an action for new windows")
            }
        }
        self.perApp = perApp
    }

    static func isLeaveAlone(_ value: String) -> Bool {
        value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == leaveAloneValue
    }

    /// The rule for a new window of `bundleIdentifier`, or nil to leave it alone.
    func rule(for bundleIdentifier: String?) -> Rule? {
        if let bundleIdentifier, let rule = perApp[bundleIdentifier] {
            return rule
        }
        return global.map { Rule(action: $0, display: nil) }
    }

    func action(for bundleIdentifier: String?) -> WindowAction? {
        rule(for: bundleIdentifier)?.action
    }

    /// Whether any window could get an action, which is what decides
    /// whether applications are observed at all.
    var isActive: Bool {
        global != nil || perApp.values.contains { $0 != nil }
    }

    /// The stored form of one rule's action.
    static func storedValue(for action: WindowAction?) -> String {
        guard let action else { return leaveAloneValue }
        return NewWindowActionPolicy.urlName(action.name)
    }

    /// The actions offered when choosing a rule, in menu order.
    static var choosableActions: [WindowAction] {
        WindowAction.active.filter { action in
            !NewWindowActionPolicy.notForNewWindows.contains(action)
                && action.classification != .display
                && NewWindowActionPolicy.action(named: action.name) == action
        }
    }
}
