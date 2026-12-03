// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// The library's width: its own, as the reader dragged it, within what the
/// window leaves it beside the page. A modifier of its own, so that the
/// window's width, which it reads, redraws this alone as the window resizes.
struct LibraryColumn: ViewModifier {
    let layout: WindowLayout

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self) {
                $0.size.width
            } action: {
                layout.recordLibraryWidth($0)
            }
            .navigationSplitViewColumnWidth(
                min: ContentView.libraryWidths.lowerBound,
                ideal: min(CGFloat(layout.libraryWidth), layout.maxLibraryColumnWidth),
                max: layout.maxLibraryColumnWidth
            )
    }
}
