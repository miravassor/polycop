// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

nonisolated extension FormatStyle where Self == Duration.UnitsFormatStyle {
    /// Abbreviated duration in up to two units (hours, minutes, seconds), used
    /// for recording lengths, playback positions and elapsed times.
    static var shortDuration: Self {
        .units(allowed: [.hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 2)
    }
}
