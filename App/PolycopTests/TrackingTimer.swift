// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Runs an action later, even inside AppKit's tracking of a press, which runs
/// the run loop in its event tracking mode: the timer is in the common modes.
/// It calls a target rather than a block, whose closure would have to be
/// `Sendable` to capture the test's views and events.
@MainActor
enum TrackingTimer {
    static func run(after delay: TimeInterval, _ action: @escaping () -> Void) {
        // The timer keeps its target until it fires.
        RunLoop.main.add(
            Timer(
                timeInterval: delay, target: Target(action), selector: #selector(Target.fire),
                userInfo: nil, repeats: false),
            forMode: .common)
    }

    private final class Target: NSObject {
        private let action: () -> Void

        init(_ action: @escaping () -> Void) {
            self.action = action
        }

        @objc func fire() {
            action()
        }
    }
}
