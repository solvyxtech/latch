/// LatchSettingsSnapshotTests.swift
///
/// Latch: draws the fork's settings pages to PNG files so they can be looked
/// at without opening anything on screen. The window is never ordered in.
/// Runs only when LATCH_SNAPSHOT_DIR is set
/// (xcodebuild: TEST_RUNNER_LATCH_SNAPSHOT_DIR=/some/dir).

import XCTest
import SwiftUI
@testable import Rectangle

final class LatchSettingsSnapshotTests: XCTestCase {

    private var directory: URL!
    private var savedLayouts: String?
    private var savedRules: String?
    private var savedGlobal: String?

    override func setUpWithError() throws {
        guard let path = ProcessInfo.processInfo.environment["LATCH_SNAPSHOT_DIR"], !path.isEmpty else {
            throw XCTSkip("set LATCH_SNAPSHOT_DIR to render the settings pages")
        }
        directory = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        savedLayouts = Defaults.windowLayouts.value
        savedRules = Defaults.newWindowAppRules.value
        savedGlobal = Defaults.newWindowAction.value
    }

    override func tearDown() {
        guard directory != nil else { return }
        for layout in Defaults.windowLayouts.typedValue ?? [] {
            UserDefaults.standard.removeObject(forKey: layout.shortcutDefaultsKey)
        }
        Defaults.windowLayouts.load(from: CodableDefault(string: savedLayouts))
        Defaults.newWindowAppRules.load(from: CodableDefault(string: savedRules))
        Defaults.newWindowAction.value = savedGlobal
        super.tearDown()
    }

    private func render<V: View>(_ view: V, size: CGSize, name: String, dark: Bool) throws {
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        host.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        try png.write(to: directory.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
        window.contentView = nil
    }

    private func seed() {
        let builtIn = LayoutDisplay(uuid: "B", name: "Built-in Retina Display", frame: CGRect(x: 0, y: 0, width: 1512, height: 982))
        let studio = LayoutDisplay(uuid: "S", name: "Studio Display", frame: CGRect(x: 1512, y: -458, width: 2560, height: 1440))
        func w(_ id: String, _ name: String, _ n: Int) -> [WindowLayoutEntry] {
            (0..<n).map { WindowLayoutEntry(bundleIdentifier: id, appName: name, title: "\(name) \($0)", ordinal: $0,
                                            display: builtIn, frame: CGRect(x: 0, y: 25, width: 756, height: 957)) }
        }
        let desk = WindowLayout(name: "Desk", savedAt: Date(timeIntervalSince1970: 1_796_000_000),
                                windows: w("com.apple.Safari", "Safari", 2) + w("com.mitchellh.ghostty", "Ghostty", 3) + w("com.tinyspeck.slackmacgap", "Slack", 1),
                                displays: [builtIn, studio], autoRestore: true, openMissingApps: true)
        let laptop = WindowLayout(name: "Laptop", savedAt: Date(timeIntervalSince1970: 1_796_100_000),
                                  windows: w("com.apple.Safari", "Safari", 1) + w("com.mitchellh.ghostty", "Ghostty", 1),
                                  displays: [builtIn], autoRestore: true)
        let review = WindowLayout(name: "Review", savedAt: Date(timeIntervalSince1970: 1_796_200_000),
                                  windows: w("com.apple.Preview", "Preview", 2), displays: [builtIn, studio], autoRestore: true)
        Defaults.windowLayouts.typedValue = [desk, laptop, review]
        Defaults.newWindowAppRules.typedValue = [
            "com.apple.Terminal": .init(action: "left-half"),
            "com.apple.Safari": .init(action: "maximize", displayUUID: "S", displayName: "Studio Display"),
            "com.apple.finder": .init(action: "none")
        ]
        Defaults.newWindowAction.value = "almost-maximize"
    }

    func testRenderTheForksSettingsPages() throws {
        seed()
        for dark in [false, true] {
            try render(LayoutsSettingsView(), size: CGSize(width: 560, height: 900), name: "layouts", dark: dark)
            try render(AppRulesSettingsView(), size: CGSize(width: 560, height: 560), name: "app-rules", dark: dark)
        }
    }
}
