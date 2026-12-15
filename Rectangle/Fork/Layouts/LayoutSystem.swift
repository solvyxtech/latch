/// LayoutSystem.swift
///
/// Latch: reads the live windows and displays for a layout and moves windows
/// back. The decisions are LayoutPlanner's; this file only gathers and applies.

import Cocoa

enum LayoutSystem {

    /// Cap on each Accessibility read while gathering windows, so an
    /// application that is not answering costs a quarter second, not seconds.
    static let readTimeout: Float = 0.25
    /// Cap on each move. Moving is two or three AX writes per window.
    static let writeTimeout: Float = 1.0
    /// How far a window may land from its target and still count as placed:
    /// apps with stepped sizes (terminals) or minimum sizes land close, not exact.
    static let placementTolerance: CGFloat = 2

    struct LiveWindow {
        let element: AccessibilityElement
        let isMinimized: Bool
    }

    struct AppWindows {
        let bundleIdentifier: String
        let appName: String
        /// Ordinary windows, front to back as the application lists them.
        let windows: [LiveWindow]
    }

    struct RestoreResult: Equatable {
        var moved = 0
        var failed = 0
        var plan = LayoutPlanner.Plan()
        /// Applications opened because the layout asked for them.
        var opened: [String] = []

        var summary: String {
            var parts = ["Restored \(moved) window\(moved == 1 ? "" : "s")"]
            if failed > 0 { parts.append("\(failed) would not move") }
            if plan.unmatchedWindows > 0 {
                parts.append("\(plan.unmatchedWindows) saved window\(plan.unmatchedWindows == 1 ? " is" : "s are") not open")
            }
            if !opened.isEmpty { parts.append("opening \(opened.joined(separator: ", "))") }
            let stillMissing = plan.missingApps.filter { !opened.contains($0) }
            if !stillMissing.isEmpty { parts.append("not running: \(stillMissing.joined(separator: ", "))") }
            return parts.joined(separator: "; ")
        }
    }

    // MARK: Displays

    /// Every display, primary first, frames in Accessibility coordinates.
    static func liveDisplays() -> [LayoutDisplay] {
        guard let primaryMaxY = NSScreen.screens.first?.frame.maxY else { return [] }
        return NSScreen.screens.map { screen in
            LayoutDisplay(uuid: uuid(of: screen),
                          name: screen.localizedName,
                          frame: screen.frame.screenFlipped(primaryScreenMaxY: primaryMaxY))
        }
    }

    static func uuid(of screen: NSScreen) -> String? {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue()
        else { return nil }
        return CFUUIDCreateString(nil, uuid) as String
    }

    /// The connected screen for a saved display: same physical display, else
    /// the same name. Nil when it is not connected.
    static func screen(uuid: String?, name: String?) -> NSScreen? {
        if let uuid, let screen = NSScreen.screens.first(where: { self.uuid(of: $0) == uuid }) {
            return screen
        }
        if let name {
            return NSScreen.screens.first { $0.localizedName == name }
        }
        return nil
    }

    /// The display a window is on: the one holding most of it, else the nearest.
    static func display(for frame: CGRect, in displays: [LayoutDisplay]) -> LayoutDisplay? {
        let overlaps = displays.map { display -> CGFloat in
            let overlap = display.frame.intersection(frame)
            return overlap.isNull ? 0 : overlap.width * overlap.height
        }
        if let best = overlaps.indices.max(by: { overlaps[$0] < overlaps[$1] }), overlaps[best] > 0 {
            return displays[best]
        }
        let center = CGPoint(x: frame.midX, y: frame.midY)
        return displays.min { distance(center, $0.frame) < distance(center, $1.frame) }
    }

    private static func distance(_ point: CGPoint, _ rect: CGRect) -> CGFloat {
        let dx = max(rect.minX - point.x, 0, point.x - rect.maxX)
        let dy = max(rect.minY - point.y, 0, point.y - rect.maxY)
        return hypot(dx, dy)
    }

    // MARK: Windows

    /// Ordinary windows of regular applications, skipping Latch itself and the
    /// apps on the ignore list. Dialogs, sheets and full-screen windows are
    /// never part of a layout; minimized windows are listed and flagged.
    /// `only` limits the read to some applications, so a restore never waits
    /// on an unrelated app that is not answering.
    static func liveAppWindows(only: Set<String>? = nil,
                               isIgnoredApp: (String) -> Bool = LayoutSystem.isIgnoredApp) -> [AppWindows] {
        let ownPid = ProcessInfo.processInfo.processIdentifier
        var seen = Set<String>()
        return NSWorkspace.shared.runningApplications.compactMap { app in
            guard app.activationPolicy == .regular,
                  app.processIdentifier != ownPid,
                  !app.isTerminated,
                  let bundleIdentifier = app.bundleIdentifier,
                  only?.contains(bundleIdentifier) ?? true,
                  !isIgnoredApp(bundleIdentifier),
                  // Two instances of one app: the first one listed stands for it.
                  seen.insert(bundleIdentifier).inserted
            else { return nil }
            let application = AccessibilityElement(app.processIdentifier)
            application.setMessagingTimeout(readTimeout)
            let windows: [LiveWindow] = (application.windowElements ?? []).compactMap { window in
                window.setMessagingTimeout(readTimeout)
                guard window.isStandardWindow == true,
                      window.isSheet != true,
                      window.isFullScreen != true,
                      !window.frame.isNull
                else { return nil }
                return LiveWindow(element: window, isMinimized: window.isMinimized == true)
            }
            guard !windows.isEmpty else { return nil }
            return AppWindows(bundleIdentifier: bundleIdentifier,
                              appName: app.localizedName ?? bundleIdentifier,
                              windows: windows)
        }
    }

    static func isIgnoredApp(_ bundleIdentifier: String) -> Bool {
        Defaults.disabledApps.typedValue?.contains(bundleIdentifier) == true
    }

    // MARK: Save and restore

    /// Where every visible window is now. Minimized windows are not saved:
    /// they have no place on screen to remember.
    static func capture(name: String, id: UUID = UUID()) -> WindowLayout {
        let displays = liveDisplays()
        var entries = [WindowLayoutEntry]()
        for app in liveAppWindows() {
            for (ordinal, window) in app.windows.filter({ !$0.isMinimized }).enumerated() {
                let frame = window.element.frame
                guard let display = display(for: frame, in: displays) else { continue }
                let title = window.element.title
                entries.append(WindowLayoutEntry(bundleIdentifier: app.bundleIdentifier,
                                                 appName: app.appName,
                                                 title: title?.isEmpty == true ? nil : title,
                                                 ordinal: ordinal,
                                                 display: display,
                                                 frame: frame))
            }
        }
        return WindowLayout(id: id, name: name, windows: entries, displays: displays)
    }

    static func restore(_ layout: WindowLayout) -> RestoreResult {
        let apps = liveAppWindows(only: Set(layout.bundleIdentifiers))
        var elements = [AccessibilityElement]()
        var live = [LayoutPlanner.LiveWindow]()
        for app in apps {
            // Ordinals count visible windows only, as capture does.
            var ordinal = 0
            for window in app.windows {
                live.append(.init(bundleIdentifier: app.bundleIdentifier,
                                  title: window.element.title,
                                  ordinal: window.isMinimized ? Int.max : ordinal,
                                  token: elements.count,
                                  isMinimized: window.isMinimized))
                elements.append(window.element)
                if !window.isMinimized { ordinal += 1 }
            }
        }

        var result = RestoreResult()
        result.plan = LayoutPlanner.plan(layout, windows: live, displays: liveDisplays())
        for move in result.plan.moves {
            let window = elements[move.token]
            window.setMessagingTimeout(writeTimeout)
            if move.unminimize {
                window.axElement.setValue(.minimized, false)
            }
            if !isPlaced(window.frame, at: move.target) {
                window.setFrame(move.target)
            }
            if isPlaced(window.frame, at: move.target) {
                result.moved += 1
            } else {
                result.failed += 1
            }
        }
        Logger.log("Layout \"\(layout.name)\": \(result.summary)")
        return result
    }

    static func isPlaced(_ frame: CGRect, at target: CGRect) -> Bool {
        guard !frame.isNull else { return false }
        return abs(frame.minX - target.minX) <= placementTolerance
            && abs(frame.minY - target.minY) <= placementTolerance
    }

    // MARK: Opening applications

    /// Opens the applications in the background, without activating them.
    /// Returns the names of those it could find.
    static func open(bundleIdentifiers: [String], names: [String: String]) -> [String] {
        bundleIdentifiers.compactMap { bundleIdentifier in
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) else {
                Logger.log("Layout: cannot open \(bundleIdentifier), it is not installed")
                return nil
            }
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            configuration.addsToRecentItems = false
            NSWorkspace.shared.openApplication(at: url, configuration: configuration)
            return names[bundleIdentifier] ?? bundleIdentifier
        }
    }
}
