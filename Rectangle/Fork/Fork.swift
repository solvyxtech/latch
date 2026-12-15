/// Fork.swift
///
/// Latch is a private fork of Rectangle (MIT). Everything the fork adds lives
/// under Rectangle/Fork so upstream merges stay simple; the few edits made to
/// upstream files are marked `// Latch:`.

import Foundation

enum Fork {
    static let appName = "Latch"

    /// Sparkle would replace the fork with stock Rectangle from upstream's
    /// feed, so the updater never starts and its menu items stay hidden.
    static let updatesEnabled = false

    /// True when the app was launched only to host the unit tests.
    static let isUnitTestHost = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
}
