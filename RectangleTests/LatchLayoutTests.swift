/// LatchLayoutTests.swift
///
/// Latch: layout planning (which window goes where) and the layout store.

import XCTest
@testable import Rectangle

final class LatchLayoutPlannerTests: XCTestCase {

    private let builtIn = LayoutDisplay(uuid: "BUILT-IN", name: "Built-in Retina Display",
                                        frame: CGRect(x: 0, y: 0, width: 1512, height: 982))
    private let studio = LayoutDisplay(uuid: "STUDIO", name: "Studio Display",
                                       frame: CGRect(x: 1512, y: -500, width: 2560, height: 1440))

    private func entry(_ bundle: String, title: String? = nil, ordinal: Int = 0,
                       on display: LayoutDisplay? = nil, frame: CGRect) -> WindowLayoutEntry {
        WindowLayoutEntry(bundleIdentifier: bundle, appName: bundle.components(separatedBy: ".").last ?? bundle,
                          title: title, ordinal: ordinal, display: display ?? builtIn, frame: frame)
    }

    private func live(_ bundle: String, title: String? = nil, ordinal: Int = 0, token: Int,
                      minimized: Bool = false) -> LayoutPlanner.LiveWindow {
        .init(bundleIdentifier: bundle, title: title, ordinal: minimized ? Int.max : ordinal, token: token, isMinimized: minimized)
    }

    // MARK: Matching

    func testWindowsMatchByTitleBeforeOrder() {
        let left = CGRect(x: 0, y: 25, width: 756, height: 957)
        let right = CGRect(x: 756, y: 25, width: 756, height: 957)
        let layout = WindowLayout(name: "Code", windows: [
            entry("com.apple.Terminal", title: "server", ordinal: 0, frame: left),
            entry("com.apple.Terminal", title: "build", ordinal: 1, frame: right)
        ])
        // The windows swapped front-to-back order since saving.
        let plan = LayoutPlanner.plan(layout, windows: [
            live("com.apple.Terminal", title: "build", ordinal: 0, token: 10),
            live("com.apple.Terminal", title: "server", ordinal: 1, token: 11)
        ], displays: [builtIn])

        XCTAssertEqual(plan.moves, [
            .init(entryIndex: 0, token: 11, target: left),
            .init(entryIndex: 1, token: 10, target: right)
        ])
    }

    func testUntitledOrRenamedWindowsFallBackToOrder() {
        let a = CGRect(x: 0, y: 25, width: 500, height: 500)
        let b = CGRect(x: 500, y: 25, width: 500, height: 500)
        let layout = WindowLayout(name: "Docs", windows: [
            entry("com.apple.Safari", title: "Old page", ordinal: 0, frame: a),
            entry("com.apple.Safari", title: nil, ordinal: 1, frame: b)
        ])
        let plan = LayoutPlanner.plan(layout, windows: [
            live("com.apple.Safari", title: "New page", ordinal: 0, token: 1),
            live("com.apple.Safari", title: "Another", ordinal: 1, token: 2),
            live("com.apple.Safari", title: "Third, not in the layout", ordinal: 2, token: 3)
        ], displays: [builtIn])

        XCTAssertEqual(plan.moves.map(\.token), [1, 2], "extra live windows are left alone")
        XCTAssertEqual(plan.unmatchedWindows, 0)
    }

    func testMissingAppsAndMissingWindowsAreReported() {
        let frame = CGRect(x: 0, y: 25, width: 400, height: 400)
        let layout = WindowLayout(name: "Day", windows: [
            entry("com.apple.Notes", ordinal: 0, frame: frame),
            entry("com.apple.Notes", ordinal: 1, frame: frame),
            entry("com.tinyspeck.slackmacgap", ordinal: 0, frame: frame),
            entry("com.apple.Mail", ordinal: 0, frame: frame)
        ])
        let plan = LayoutPlanner.plan(layout, windows: [live("com.apple.Notes", token: 0)], displays: [builtIn])

        XCTAssertEqual(plan.moves.count, 1)
        XCTAssertEqual(plan.unmatchedWindows, 1)
        XCTAssertEqual(plan.missingApps, ["slackmacgap", "Mail"])
    }

    func testATitleIsUsedOnlyOnceWhenTwoWindowsShareIt() {
        let a = CGRect(x: 0, y: 25, width: 300, height: 300)
        let b = CGRect(x: 300, y: 25, width: 300, height: 300)
        let layout = WindowLayout(name: "Same", windows: [
            entry("com.example.app", title: "Untitled", ordinal: 0, frame: a),
            entry("com.example.app", title: "Untitled", ordinal: 1, frame: b)
        ])
        let plan = LayoutPlanner.plan(layout, windows: [
            live("com.example.app", title: "Untitled", ordinal: 0, token: 5),
            live("com.example.app", title: "Untitled", ordinal: 1, token: 6)
        ], displays: [builtIn])

        XCTAssertEqual(plan.moves, [.init(entryIndex: 0, token: 5, target: a), .init(entryIndex: 1, token: 6, target: b)])
    }

    func testAMinimizedWindowComesBackOnlyByTitle() {
        let a = CGRect(x: 0, y: 25, width: 500, height: 500)
        let b = CGRect(x: 500, y: 25, width: 500, height: 500)
        let layout = WindowLayout(name: "Notes", windows: [
            entry("com.apple.Notes", title: "Groceries", ordinal: 0, frame: a),
            entry("com.apple.Notes", title: "Renamed since", ordinal: 1, frame: b)
        ])
        let plan = LayoutPlanner.plan(layout, windows: [
            live("com.apple.Notes", title: "Groceries", token: 1, minimized: true),
            live("com.apple.Notes", title: "Other", token: 2, minimized: true)
        ], displays: [builtIn])

        XCTAssertEqual(plan.moves, [.init(entryIndex: 0, token: 1, target: a, unminimize: true)])
        XCTAssertEqual(plan.unmatchedWindows, 1, "order alone never brings back a minimized window")
    }

    func testAVisibleWindowWinsATitleTieWithAMinimizedOne() {
        let a = CGRect(x: 0, y: 25, width: 500, height: 500)
        let layout = WindowLayout(name: "T", windows: [entry("com.example.app", title: "Doc", frame: a)])
        let plan = LayoutPlanner.plan(layout, windows: [
            live("com.example.app", title: "Doc", token: 1, minimized: true),
            live("com.example.app", title: "Doc", ordinal: 0, token: 2)
        ], displays: [builtIn])

        XCTAssertEqual(plan.moves, [.init(entryIndex: 0, token: 2, target: a, unminimize: false)])
    }

    func testMissingAppsAreAlsoReportedByBundleIdentifier() {
        let frame = CGRect(x: 0, y: 25, width: 400, height: 400)
        let layout = WindowLayout(name: "Day", windows: [
            entry("com.apple.Mail", frame: frame), entry("com.apple.Mail", ordinal: 1, frame: frame),
            entry("com.apple.Notes", frame: frame)
        ])
        let plan = LayoutPlanner.plan(layout, windows: [], displays: [builtIn])
        XCTAssertEqual(plan.missingBundleIdentifiers, ["com.apple.Mail", "com.apple.Notes"])
    }

    // MARK: Displays

    func testSameDisplayRestoresTheExactFrame() {
        let frame = CGRect(x: 1600, y: -400, width: 1200, height: 800)
        let target = LayoutPlanner.target(for: entry("a", on: studio, frame: frame), displays: [builtIn, studio])
        XCTAssertEqual(target, frame)
    }

    func testDisplayMatchesByUuidThenNameThenPrimary() {
        let movedStudio = LayoutDisplay(uuid: "STUDIO", name: "Renamed", frame: CGRect(x: -2560, y: 0, width: 2560, height: 1440))
        XCTAssertEqual(LayoutPlanner.matchDisplay(studio, in: [builtIn, movedStudio]), movedStudio)

        let sameName = LayoutDisplay(uuid: "OTHER", name: "Studio Display", frame: studio.frame)
        XCTAssertEqual(LayoutPlanner.matchDisplay(studio, in: [builtIn, sameName]), sameName)

        XCTAssertEqual(LayoutPlanner.matchDisplay(studio, in: [builtIn]), builtIn)
        XCTAssertNil(LayoutPlanner.matchDisplay(studio, in: []))
    }

    func testAWindowFollowsItsDisplayWhenTheDisplayMoves() {
        let frame = CGRect(x: 1512, y: -500, width: 1280, height: 1440) // left half of the studio
        let movedStudio = LayoutDisplay(uuid: "STUDIO", name: "Studio Display",
                                        frame: CGRect(x: -2560, y: 0, width: 2560, height: 1440))
        let target = LayoutPlanner.target(for: entry("a", on: studio, frame: frame), displays: [builtIn, movedStudio])
        XCTAssertEqual(target, CGRect(x: -2560, y: 0, width: 1280, height: 1440))
    }

    func testAWindowKeepsItsProportionsOnAStandInDisplay() {
        let frame = CGRect(x: 1512 + 1280, y: -500, width: 1280, height: 720) // top-right quarter of the studio
        let target = LayoutPlanner.target(for: entry("a", on: studio, frame: frame), displays: [builtIn])
        XCTAssertEqual(target, CGRect(x: 756, y: 0, width: 756, height: 491))
    }

    func testRemapRoundsToWholePoints() {
        let mapped = LayoutPlanner.remap(CGRect(x: 1, y: 1, width: 3, height: 3),
                                         from: CGRect(x: 0, y: 0, width: 3, height: 3),
                                         to: CGRect(x: 0, y: 0, width: 4, height: 4))
        XCTAssertEqual(mapped, CGRect(x: 1, y: 1, width: 4, height: 4))
    }

    func testADisplaySetupIgnoresOrderAndArrangement() {
        let movedStudio = LayoutDisplay(uuid: "STUDIO", name: "Studio Display", frame: CGRect(x: -2560, y: 0, width: 2560, height: 1440))
        XCTAssertEqual(LayoutDisplay.setupSignature([builtIn, studio]), LayoutDisplay.setupSignature([movedStudio, builtIn]))
        XCTAssertNotEqual(LayoutDisplay.setupSignature([builtIn, studio]), LayoutDisplay.setupSignature([builtIn]))
        let noUuid = LayoutDisplay(uuid: nil, name: "Projector", frame: .zero)
        XCTAssertEqual(LayoutDisplay.setupSignature([noUuid]), "name:Projector")
        XCTAssertEqual(LayoutDisplay.setupDescription([builtIn, studio]), "Built-in Retina Display + Studio Display")
    }

    func testAutoRestorePicksTheFirstEnabledLayoutForExactlyThoseDisplays() {
        let docked = [builtIn, studio]
        let off = WindowLayout(name: "Off", windows: [], displays: docked, autoRestore: false)
        let laptop = WindowLayout(name: "Laptop", windows: [], displays: [builtIn], autoRestore: true)
        let desk = WindowLayout(name: "Desk", windows: [], displays: docked, autoRestore: true)
        let desk2 = WindowLayout(name: "Desk 2", windows: [], displays: docked, autoRestore: true)
        let legacy = WindowLayout(name: "Legacy", windows: [], displays: [], autoRestore: true)
        let all = [legacy, off, laptop, desk, desk2]

        XCTAssertEqual(LayoutManager.autoRestoreLayout(for: LayoutDisplay.setupSignature(docked), in: all)?.name, "Desk")
        XCTAssertEqual(LayoutManager.autoRestoreLayout(for: LayoutDisplay.setupSignature([builtIn]), in: all)?.name, "Laptop")
        XCTAssertNil(LayoutManager.autoRestoreLayout(for: LayoutDisplay.setupSignature([studio]), in: all))
    }

    func testPlacementToleratesSteppedSizesButNotMisses() {
        let target = CGRect(x: 100, y: 100, width: 800, height: 600)
        XCTAssertTrue(LayoutSystem.isPlaced(CGRect(x: 101, y: 98, width: 793, height: 590), at: target))
        XCTAssertFalse(LayoutSystem.isPlaced(CGRect(x: 110, y: 100, width: 800, height: 600), at: target))
        XCTAssertFalse(LayoutSystem.isPlaced(.null, at: target))
    }

    func testTheRestoreSummaryNamesWhatHappened() {
        var result = LayoutSystem.RestoreResult(moved: 1, failed: 1)
        result.plan.unmatchedWindows = 2
        result.plan.missingApps = ["Mail", "Slack"]
        result.opened = ["Mail"]
        XCTAssertEqual(result.summary,
                       "Restored 1 window; 1 would not move; 2 saved windows are not open; opening Mail; not running: Slack")
        XCTAssertEqual(LayoutSystem.RestoreResult(moved: 3).summary, "Restored 3 windows")
    }

    // MARK: Model

    func testALayoutSavedBeforeTheNewFieldsStillDecodes() throws {
        let json = """
        [{"id":"8F14E45F-CEEA-4E7A-9F3B-2D3C1A0B9E11","name":"Old","savedAt":800000000,
          "windows":[{"bundleIdentifier":"com.apple.Terminal","appName":"Terminal","ordinal":0,
                      "display":{"name":"Built-in","frame":[[0,0],[1512,982]]},"frame":[[0,25],[756,957]]}]}]
        """
        let layouts = try JSONDecoder().decode([WindowLayout].self, from: Data(json.utf8))
        XCTAssertEqual(layouts.first?.name, "Old")
        XCTAssertEqual(layouts.first?.windows.first?.frame, CGRect(x: 0, y: 25, width: 756, height: 957))
        XCTAssertEqual(layouts.first?.displays, [])
        XCTAssertEqual(layouts.first?.autoRestore, false)
        XCTAssertEqual(layouts.first?.openMissingApps, false)
        XCTAssertNil(layouts.first?.displaySetup)
    }

    func testRestrictingALayoutKeepsOnlyThoseApps() {
        let frame = CGRect(x: 0, y: 0, width: 10, height: 10)
        let layout = WindowLayout(name: "n", windows: [
            entry("com.apple.Terminal", frame: frame), entry("com.apple.Safari", frame: frame)
        ], displays: [builtIn], openMissingApps: true)
        let restricted = layout.restricted(to: ["com.apple.Safari"])
        XCTAssertEqual(restricted.windows.map(\.bundleIdentifier), ["com.apple.Safari"])
        XCTAssertEqual(restricted.id, layout.id)
        XCTAssertEqual(restricted.displays, [builtIn])
    }

    func testALayoutSurvivesEncoding() throws {
        let layout = WindowLayout(name: "Round trip", savedAt: Date(timeIntervalSince1970: 1_800_000_000), windows: [
            entry("com.apple.Terminal", title: "zsh", ordinal: 2, on: studio, frame: CGRect(x: 1.5, y: -2, width: 3, height: 4))
        ])
        let decoded = try JSONDecoder().decode(WindowLayout.self, from: JSONEncoder().encode(layout))
        XCTAssertEqual(decoded, layout)
    }

    func testAppNamesAreListedOnceInSavedOrder() {
        let frame = CGRect(x: 0, y: 0, width: 10, height: 10)
        let layout = WindowLayout(name: "n", windows: [
            entry("com.apple.Terminal", frame: frame), entry("com.apple.Safari", frame: frame),
            entry("com.apple.Terminal", ordinal: 1, frame: frame)
        ])
        XCTAssertEqual(layout.appNames, ["Terminal", "Safari"])
    }

    func testDisplayForAWindowPrefersTheLargestOverlapThenTheNearest() {
        let straddling = CGRect(x: 1400, y: 100, width: 600, height: 400) // mostly on the studio
        XCTAssertEqual(LayoutSystem.display(for: straddling, in: [builtIn, studio]), studio)

        let offscreen = CGRect(x: -900, y: 100, width: 600, height: 400)
        XCTAssertEqual(LayoutSystem.display(for: offscreen, in: [builtIn, studio]), builtIn)
    }
}

final class LatchLayoutManagerTests: XCTestCase {

    private var key: String!
    private var store: JSONDefault<[WindowLayout]>!
    private var manager: LayoutManager!

    override func setUp() {
        super.setUp()
        key = "latchTestLayouts-\(UUID().uuidString)"
        store = JSONDefault<[WindowLayout]>(key: key)
        manager = LayoutManager(store: store, notificationCenter: NotificationCenter())
    }

    override func tearDown() {
        for layout in manager.layouts {
            UserDefaults.standard.removeObject(forKey: layout.shortcutDefaultsKey)
        }
        UserDefaults.standard.removeObject(forKey: key)
        super.tearDown()
    }

    private func layout(_ name: String) -> WindowLayout {
        WindowLayout(name: name, windows: [])
    }

    func testAddRenameReorderDelete() {
        let a = manager.add(layout("A"))
        let b = manager.add(layout("B"))
        let c = manager.add(layout("C"))

        manager.rename(id: b.id, to: "  Work  ")
        manager.rename(id: a.id, to: "   ")
        XCTAssertEqual(manager.layouts.map(\.name), ["A", "Work", "C"])

        manager.move(fromOffsets: [2], toOffset: 0)
        XCTAssertEqual(manager.layouts.map(\.id), [c.id, a.id, b.id])

        UserDefaults.standard.set(["keyCode": 18, "modifierFlags": 786432], forKey: a.shortcutDefaultsKey)
        manager.delete(id: a.id)
        XCTAssertEqual(manager.layouts.map(\.id), [c.id, b.id])
        XCTAssertNil(UserDefaults.standard.object(forKey: a.shortcutDefaultsKey), "a deleted layout's shortcut goes too")
    }

    func testLayoutsPersistInTheStore() {
        manager.add(layout("Kept"))
        let reloaded = JSONDefault<[WindowLayout]>(key: key)
        XCTAssertEqual(reloaded.typedValue?.map(\.name), ["Kept"])
    }

    func testTogglesPersistAndNothingIsBeingPlacedAtRest() {
        let a = manager.add(layout("A"))
        manager.setAutoRestore(id: a.id, true)
        manager.setOpenMissingApps(id: a.id, true)
        let reloaded = JSONDefault<[WindowLayout]>(key: key).typedValue?.first
        XCTAssertEqual(reloaded?.autoRestore, true)
        XCTAssertEqual(reloaded?.openMissingApps, true)
        XCTAssertFalse(manager.isPlacing("com.apple.Terminal"))
    }

    func testUpdatingToCurrentKeepsNameIdAndOptions() {
        let display = LayoutDisplay(uuid: "B", name: "Built-in", frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        let existing = WindowLayout(name: "Desk", savedAt: Date(timeIntervalSince1970: 0), windows: [],
                                    displays: [], autoRestore: true, openMissingApps: true)
        let entry = WindowLayoutEntry(bundleIdentifier: "a", appName: "A", title: nil, ordinal: 0,
                                      display: display, frame: .zero)
        let captured = WindowLayout(id: existing.id, name: "Desk", savedAt: Date(timeIntervalSince1970: 10),
                                    windows: [entry], displays: [display])
        let updated = LayoutManager.updated(existing, with: captured)
        XCTAssertEqual(updated.id, existing.id)
        XCTAssertEqual(updated.windows, [entry])
        XCTAssertEqual(updated.displays, [display])
        XCTAssertEqual(updated.savedAt, Date(timeIntervalSince1970: 10))
        XCTAssertTrue(updated.autoRestore)
        XCTAssertTrue(updated.openMissingApps)
    }

    func testDefaultNamesSkipTakenOnes() {
        XCTAssertEqual(manager.nextDefaultName(), "Layout 1")
        manager.add(layout("Layout 2"))
        XCTAssertEqual(manager.nextDefaultName(), "Layout 3")
        manager.add(layout("Layout 3"))
        XCTAssertEqual(manager.nextDefaultName(), "Layout 4")
    }

    func testShortcutKeysAreUniquePerLayout() {
        let a = layout("A"), b = layout("B")
        XCTAssertNotEqual(a.shortcutDefaultsKey, b.shortcutDefaultsKey)
        XCTAssertTrue(a.shortcutDefaultsKey.hasPrefix(WindowLayout.shortcutDefaultsKeyPrefix))
    }
}
