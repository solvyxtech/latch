/// LatchNewWindowRulesTests.swift
///
/// Latch: per-app new-window rules on top of upstream's global action.

import XCTest
@testable import Rectangle

final class LatchNewWindowRulesTests: XCTestCase {

    func testStoredRulesParseActionsAndLeaveAlone() {
        let rules = NewWindowRules(global: .maximize,
                                   storedAppRules: ["com.apple.Terminal": .init(action: "left-half"),
                                                    "com.apple.Safari": .init(action: "None"),
                                                    " com.example.spaced ": .init(action: "rightHalf")])
        XCTAssertEqual(rules.action(for: "com.apple.Terminal"), .leftHalf)
        XCTAssertNil(rules.action(for: "com.apple.Safari"), "none exempts the app from the global action")
        XCTAssertEqual(rules.action(for: "com.example.spaced"), .rightHalf)
        XCTAssertEqual(rules.action(for: "com.example.other"), .maximize)
        XCTAssertEqual(rules.action(for: nil), .maximize)
    }

    func testAnInvalidRuleFallsBackToTheGlobalAction() {
        let rules = NewWindowRules(global: .center,
                                   storedAppRules: ["com.example.a": .init(action: "full-screen"), "com.example.b": .init(action: "tile-all"), "": .init(action: "maximize")])
        XCTAssertEqual(rules.action(for: "com.example.a"), .center)
        XCTAssertEqual(rules.action(for: "com.example.b"), .center)
        XCTAssertTrue(rules.perApp.isEmpty)
    }

    func testActiveOnlyWhenSomeWindowCouldGetAnAction() {
        XCTAssertFalse(NewWindowRules().isActive)
        XCTAssertFalse(NewWindowRules(global: nil, storedAppRules: ["com.example.a": .init(action: "none")]).isActive)
        XCTAssertTrue(NewWindowRules(global: nil, storedAppRules: ["com.example.a": .init(action: "maximize")]).isActive)
        XCTAssertTrue(NewWindowRules(global: .maximize, storedAppRules: nil).isActive)
    }

    func testARuleKeepsItsDisplay() {
        let rules = NewWindowRules(global: .maximize, storedAppRules: [
            "com.apple.Terminal": .init(action: "left-half", displayUUID: "U", displayName: "Studio Display")
        ])
        XCTAssertEqual(rules.rule(for: "com.apple.Terminal"),
                       .init(action: .leftHalf, display: .init(uuid: "U", name: "Studio Display")))
        XCTAssertEqual(rules.rule(for: "com.example.other"), .init(action: .maximize, display: nil))
        XCTAssertNil(StoredAppRule(action: "maximize").display)
    }

    func testStoredRulesSurviveEncoding() throws {
        let stored: [String: StoredAppRule] = ["a": .init(action: "left-half", displayUUID: "U", displayName: "N"),
                                               "b": .init(action: "none")]
        let decoded = try JSONDecoder().decode([String: StoredAppRule].self, from: JSONEncoder().encode(stored))
        XCTAssertEqual(decoded, stored)
    }

    func testStoredValuesRoundTrip() {
        for action in NewWindowRules.choosableActions {
            let stored = NewWindowRules.storedValue(for: action)
            XCTAssertEqual(NewWindowActionPolicy.action(named: stored), action, stored)
        }
        XCTAssertEqual(NewWindowRules.storedValue(for: nil), "none")
    }

    func testChoosableActionsExcludeMultiWindowAndDisplayActions() {
        let actions = Set(NewWindowRules.choosableActions)
        XCTAssertTrue(actions.contains(.maximize))
        XCTAssertTrue(actions.contains(.leftHalf))
        XCTAssertFalse(actions.contains(.tileAll))
        XCTAssertFalse(actions.contains(.nextDisplay))
        XCTAssertFalse(actions.contains(.restore))
    }
}

final class LatchNewWindowManagerRulesTests: XCTestCase {

    private final class Box<Value> {
        var value: Value
        init(_ value: Value) { self.value = value }
    }

    private final class Window: AccessibilityElement {
        private let id: CGWindowID
        init(id: CGWindowID) {
            self.id = id
            super.init(AXUIElementCreateSystemWide())
        }
        override var isStandardWindow: Bool? { true }
        override var isSheet: Bool? { false }
        override var isMinimized: Bool? { false }
        override var isFullScreen: Bool? { false }
        override var frame: CGRect { CGRect(x: 0, y: 0, width: 400, height: 300) }
        override func getWindowId() -> CGWindowID? { id }
        override func setMessagingTimeout(_ seconds: Float) {}
    }

    private final class Spy: WindowCreationObserving {
        private final class Token {}
        private(set) var attached = [pid_t]()
        private var handlers = [pid_t: (AccessibilityElement) -> Void]()

        func observeWindowCreation(pid: pid_t, onReady: @escaping () -> Void,
                                   onWindowCreated: @escaping (AccessibilityElement) -> Void,
                                   onFailed: @escaping () -> Void) -> AnyObject? {
            attached.append(pid)
            handlers[pid] = onWindowCreated
            onReady()
            return Token()
        }

        func created(_ window: AccessibilityElement, in pid: pid_t) {
            handlers[pid]?(window)
        }
    }

    private typealias App = NewWindowActionManager.Application

    private struct Harness {
        let manager: NewWindowActionManager
        let spy: Spy
        let global: Box<String?>
        let appRules: Box<[String: StoredAppRule]?>
        let executed: Box<[ExecutionParameters]>
        let center: NotificationCenter
    }

    private func makeHarness(global: String?, appRules: [String: StoredAppRule]?,
                             screens: [String: NSScreen] = [:]) -> Harness {
        let spy = Spy()
        let globalBox = Box(global)
        let rulesBox = Box(appRules)
        let executed = Box<[ExecutionParameters]>([])
        let center = NotificationCenter()
        let manager = NewWindowActionManager(
            ownPid: 1,
            delay: 0,
            notificationCenter: center,
            workspaceNotificationCenter: NotificationCenter(),
            observers: spy,
            actionProvider: { NewWindowActionPolicy.action(named: globalBox.value) },
            appRulesProvider: { rulesBox.value },
            screenResolver: { display in display.uuid.flatMap { screens[$0] } },
            runningApplications: { [App(pid: 100, bundleIdentifier: "com.apple.Terminal"),
                                    App(pid: 200, bundleIdentifier: "com.apple.Safari")] },
            existingWindows: { _ in [] },
            isIgnoredApp: { _ in false },
            execute: { executed.value.append($0) },
            schedule: { _, body in body() },
            isPrimaryMouseButtonDown: { false }
        )
        return Harness(manager: manager, spy: spy, global: globalBox, appRules: rulesBox,
                       executed: executed, center: center)
    }

    func testAnAppRuleAloneTurnsObservationOnAndOnlyThatAppIsMoved() {
        let harness = makeHarness(global: nil, appRules: ["com.apple.Terminal": .init(action: "left-half")])

        XCTAssertEqual(Set(harness.spy.attached), [100, 200])
        harness.spy.created(Window(id: 1), in: 100)
        harness.spy.created(Window(id: 2), in: 200)

        XCTAssertEqual(harness.executed.value.map(\.action), [.leftHalf])
        XCTAssertEqual(harness.executed.value.first?.windowId, 1)
    }

    func testLeaveAloneExemptsAnAppFromTheGlobalAction() {
        let harness = makeHarness(global: "maximize", appRules: ["com.apple.Safari": .init(action: "none")])

        harness.spy.created(Window(id: 1), in: 100)
        harness.spy.created(Window(id: 2), in: 200)

        XCTAssertEqual(harness.executed.value.map(\.action), [.maximize])
        XCTAssertEqual(harness.executed.value.first?.windowId, 1)
    }

    func testNothingIsObservedWhenEveryRuleLeavesAppsAlone() {
        let harness = makeHarness(global: nil, appRules: ["com.apple.Safari": .init(action: "none")])

        XCTAssertTrue(harness.spy.attached.isEmpty)
    }

    func testARuleWithAConnectedDisplaySendsTheWindowThere() throws {
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let harness = makeHarness(global: nil,
                                  appRules: ["com.apple.Terminal": .init(action: "left-half", displayUUID: "DISPLAY-A", displayName: "A"),
                                             "com.apple.Safari": .init(action: "maximize", displayUUID: "GONE", displayName: "Gone")],
                                  screens: ["DISPLAY-A": screen])

        harness.spy.created(Window(id: 1), in: 100)
        harness.spy.created(Window(id: 2), in: 200)

        XCTAssertEqual(harness.executed.value.count, 2)
        XCTAssertTrue(harness.executed.value[0].screen === screen)
        XCTAssertNil(harness.executed.value[1].screen, "a display that is not connected falls back to the window's own")
    }

    func testChangedRulesApplyAfterTheRulesChangedNotification() {
        let harness = makeHarness(global: nil, appRules: nil)
        XCTAssertTrue(harness.spy.attached.isEmpty)

        harness.appRules.value = ["com.apple.Safari": .init(action: "right-half")]
        harness.center.post(name: .newWindowRulesChanged, object: nil)

        harness.spy.created(Window(id: 3), in: 200)
        XCTAssertEqual(harness.executed.value.map(\.action), [.rightHalf])
    }
}
