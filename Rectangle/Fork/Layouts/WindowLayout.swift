/// WindowLayout.swift
///
/// Latch: a saved arrangement of windows, and the pure planning that decides
/// which live window goes where when it is restored. Nothing here talks to
/// the Accessibility API, so all of it is unit-tested.
///
/// Frames are in Accessibility coordinates: origin at the top-left of the
/// primary display, y growing downwards, the same space `AccessibilityElement.frame` uses.

import Foundation
import CoreGraphics

struct WindowLayout: Codable, Equatable, Identifiable {
    var id: UUID
    var name: String
    var savedAt: Date
    var windows: [WindowLayoutEntry]
    /// Every display connected when the layout was saved.
    var displays: [LayoutDisplay]
    /// Restore by itself when exactly this set of displays connects.
    var autoRestore: Bool
    /// Open the layout's applications that are not running, then place their windows.
    var openMissingApps: Bool

    init(id: UUID = UUID(), name: String, savedAt: Date = Date(), windows: [WindowLayoutEntry],
         displays: [LayoutDisplay] = [], autoRestore: Bool = false, openMissingApps: Bool = false) {
        self.id = id
        self.name = name
        self.savedAt = savedAt
        self.windows = windows
        self.displays = displays
        self.autoRestore = autoRestore
        self.openMissingApps = openMissingApps
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, savedAt, windows, displays, autoRestore, openMissingApps
    }

    /// Fields added after the first version decode with their defaults.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        savedAt = try container.decode(Date.self, forKey: .savedAt)
        windows = try container.decode([WindowLayoutEntry].self, forKey: .windows)
        displays = try container.decodeIfPresent([LayoutDisplay].self, forKey: .displays) ?? []
        autoRestore = try container.decodeIfPresent(Bool.self, forKey: .autoRestore) ?? false
        openMissingApps = try container.decodeIfPresent(Bool.self, forKey: .openMissingApps) ?? false
    }

    /// Identifies the display setup the layout was saved on; see `LayoutDisplay.setupSignature`.
    var displaySetup: String? {
        displays.isEmpty ? nil : LayoutDisplay.setupSignature(displays)
    }

    /// The bundle identifiers in the layout, in first-seen order.
    var bundleIdentifiers: [String] {
        var seen = Set<String>()
        return windows.compactMap { seen.insert($0.bundleIdentifier).inserted ? $0.bundleIdentifier : nil }
    }

    /// The same layout limited to some applications' windows.
    func restricted(to bundleIdentifiers: Set<String>) -> WindowLayout {
        var copy = self
        copy.windows = windows.filter { bundleIdentifiers.contains($0.bundleIdentifier) }
        return copy
    }

    /// The UserDefaults key holding this layout's restore shortcut.
    var shortcutDefaultsKey: String { Self.shortcutDefaultsKeyPrefix + id.uuidString }

    static let shortcutDefaultsKeyPrefix = "latchLayoutShortcut-"

    /// Names of the applications in the layout, in first-seen order.
    var appNames: [String] {
        var seen = Set<String>()
        return windows.compactMap { seen.insert($0.bundleIdentifier).inserted ? $0.appName : nil }
    }
}

struct WindowLayoutEntry: Codable, Equatable {
    var bundleIdentifier: String
    var appName: String
    /// Nil or empty when the window had no title.
    var title: String?
    /// Position among this application's windows, front to back, at save time.
    var ordinal: Int
    var display: LayoutDisplay
    var frame: CGRect
}

struct LayoutDisplay: Codable, Equatable {
    /// CGDisplayCreateUUIDFromDisplayID: stable for one physical display across reboots.
    var uuid: String?
    var name: String
    /// The display's full frame, Accessibility coordinates.
    var frame: CGRect

    /// One string per set of connected displays, independent of their order
    /// and arrangement: the same monitors plugged in give the same signature.
    static func setupSignature(_ displays: [LayoutDisplay]) -> String {
        displays.map { $0.uuid ?? "name:" + $0.name }.sorted().joined(separator: "|")
    }

    /// "Built-in Retina Display + Studio Display"
    static func setupDescription(_ displays: [LayoutDisplay]) -> String {
        displays.map(\.name).joined(separator: " + ")
    }
}

enum LayoutPlanner {

    /// One window that exists now. `token` is the caller's handle for it.
    struct LiveWindow: Equatable {
        var bundleIdentifier: String
        var title: String?
        var ordinal: Int
        var token: Int
        /// A minimized window comes back only for a saved window with its exact title.
        var isMinimized = false
    }

    struct Move: Equatable {
        var entryIndex: Int
        var token: Int
        var target: CGRect
        var unminimize = false
    }

    struct Plan: Equatable {
        var moves: [Move] = []
        /// Applications in the layout with no windows now, by name.
        var missingApps: [String] = []
        /// The same applications, by bundle identifier.
        var missingBundleIdentifiers: [String] = []
        /// Saved windows of running applications that found no live window.
        var unmatchedWindows = 0
    }

    static func plan(_ layout: WindowLayout, windows: [LiveWindow], displays: [LayoutDisplay]) -> Plan {
        var plan = Plan()
        let entriesByApp = Dictionary(grouping: layout.windows.indices, by: { layout.windows[$0].bundleIdentifier })
        let windowsByApp = Dictionary(grouping: windows, by: \.bundleIdentifier)

        // Apps in saved order, so moves and the missing list read like the layout.
        var seenApps = Set<String>()
        for entry in layout.windows where seenApps.insert(entry.bundleIdentifier).inserted {
            let entryIndices = entriesByApp[entry.bundleIdentifier] ?? []
            guard let live = windowsByApp[entry.bundleIdentifier], !live.isEmpty else {
                plan.missingApps.append(entry.appName)
                plan.missingBundleIdentifiers.append(entry.bundleIdentifier)
                continue
            }
            let pairs = match(entries: entryIndices.map { (index: $0, entry: layout.windows[$0]) }, windows: live)
            plan.unmatchedWindows += entryIndices.count - pairs.count
            for (entryIndex, window) in pairs {
                let entry = layout.windows[entryIndex]
                plan.moves.append(Move(entryIndex: entryIndex,
                                       token: window.token,
                                       target: target(for: entry, displays: displays),
                                       unminimize: window.isMinimized))
            }
        }
        plan.moves.sort { $0.entryIndex < $1.entryIndex }
        return plan
    }

    /// Pairs one application's saved windows with its live windows: first by
    /// identical non-empty title, then the rest by front-to-back order. Each
    /// live window is used at most once; extra live windows are left alone.
    /// A minimized window is only taken by an exact title: the user put it
    /// away, and order alone is not enough reason to bring it back.
    static func match(entries: [(index: Int, entry: WindowLayoutEntry)],
                      windows: [LiveWindow]) -> [(Int, LiveWindow)] {
        var remainingWindows = windows.sorted { $0.ordinal < $1.ordinal }
        var remainingEntries = entries.sorted { $0.entry.ordinal < $1.entry.ordinal }
        var pairs = [(Int, LiveWindow)]()

        remainingEntries.removeAll { item in
            guard let title = item.entry.title, !title.isEmpty,
                  let windowIndex = remainingWindows.firstIndex(where: { $0.title == title && !$0.isMinimized })
                    ?? remainingWindows.firstIndex(where: { $0.title == title })
            else { return false }
            pairs.append((item.index, remainingWindows.remove(at: windowIndex)))
            return true
        }
        remainingWindows.removeAll(where: \.isMinimized)
        for (item, window) in zip(remainingEntries, remainingWindows) {
            pairs.append((item.index, window))
        }
        return pairs
    }

    /// Where a saved window goes now. On the same display at the same size it
    /// goes back exactly; on a display that changed size, or a stand-in when
    /// its display is gone, it keeps its proportions within the display.
    static func target(for entry: WindowLayoutEntry, displays: [LayoutDisplay]) -> CGRect {
        guard let display = matchDisplay(entry.display, in: displays) else { return entry.frame }
        if display.frame == entry.display.frame {
            return entry.frame
        }
        return remap(entry.frame, from: entry.display.frame, to: display.frame)
    }

    /// The live display a saved one refers to: the same physical display, then
    /// one with the same name, then the primary display (first in the list).
    static func matchDisplay(_ saved: LayoutDisplay, in displays: [LayoutDisplay]) -> LayoutDisplay? {
        if let uuid = saved.uuid, let display = displays.first(where: { $0.uuid == uuid }) {
            return display
        }
        if let display = displays.first(where: { $0.name == saved.name && $0.frame.size == saved.frame.size })
            ?? displays.first(where: { $0.name == saved.name }) {
            return display
        }
        return displays.first
    }

    static func remap(_ frame: CGRect, from source: CGRect, to destination: CGRect) -> CGRect {
        guard source.width > 0, source.height > 0 else { return frame }
        let scaleX = destination.width / source.width
        let scaleY = destination.height / source.height
        return CGRect(x: (destination.minX + (frame.minX - source.minX) * scaleX).rounded(),
                      y: (destination.minY + (frame.minY - source.minY) * scaleY).rounded(),
                      width: (frame.width * scaleX).rounded(),
                      height: (frame.height * scaleY).rounded())
    }
}
