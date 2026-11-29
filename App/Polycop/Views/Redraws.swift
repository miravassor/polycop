// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Observation

/// APIs added for `RedrawTests`, which state what each change on the page
/// may redraw: the counts of how many times each view that declares the
/// window's structure ran its body, with how often the rows drew where the
/// pointer and the cursor are, which they wait on; `redraw(_:in:)`, which runs
/// one such body alone, for them to wait until SwiftUI skips the views it
/// holds; and the page's pointer, cursor and Find, which they change as the
/// reader does. All work only in the test host, and a release build has
/// neither the counts nor the work.
///
/// Counted by the model the window draws, or the pointer or cursor of its
/// page, so that tests hosting pages at the same time each read their own
/// window's counts.
enum Redraws {
    nonisolated enum Piece: CaseIterable {
        /// `ContentView`: the split view, the window's sheets and its minimum.
        case window
        /// `LibrarySidebar`: the library's column, its search, sections and rows.
        case library
        /// `EntryPage`: the page's title, toolbar, inspector and focused values.
        case page
        /// `EntryTools`: the page's tools in the toolbar.
        case tools
        /// `EntryInspector`: what the inspector's column shows.
        case inspector
    }

    #if DEBUG
        /// What a window counted, in a value its table can hold, and what
        /// runs each of its pieces again.
        private final class Runs {
            var counts: [Piece: Int] = [:]
            var text = 0
            private var requests: [Piece: Requests] = [:]

            func requests(of piece: Piece) -> Requests {
                if let requested = requests[piece] { return requested }
                let requested = Requests()
                requests[piece] = requested
                return requested
            }
        }

        /// Read by the body of one piece alone, so that a change of it runs
        /// that body and nothing else of the window. Not private: the
        /// conformance `@Observable` adds is declared outside `Redraws`.
        @Observable fileprivate final class Requests {
            var count = 0
        }

        /// How often the rows of a page drew what its pointer or cursor holds.
        private final class Draws {
            var drawn = 0
        }

        // On the main actor, as every body: one thread reads and writes them.
        // Their keys are weak: what a window counted goes with its model, and a
        // model made where one gone was starts from nothing.
        private static let runs = NSMapTable<AppModel, Runs>.weakToStrongObjects()
        private static let pointers = NSMapTable<AppModel, ParagraphPointer>.weakToWeakObjects()
        private static let cursors = NSMapTable<AppModel, ParagraphCursor>.weakToWeakObjects()
        private static let navigations = NSMapTable<AppModel, PageNavigationState>
            .weakToWeakObjects()
        private static let finds = NSMapTable<AppModel, TranscriptFind>.weakToWeakObjects()
        private static let draws = NSMapTable<AnyObject, Draws>.weakToStrongObjects()

        /// The runs of each piece of the window of `model` so far.
        static func counts(in model: AppModel) -> [Piece: Int] {
            runs.object(forKey: model)?.counts ?? [:]
        }

        /// How many times `EntryText.body` ran in the window of `model` so far.
        static func textCount(in model: AppModel) -> Int {
            runs.object(forKey: model)?.text ?? 0
        }

        /// Runs the body of `piece` in the window of `model` again, as a change
        /// only it reads would: a piece it holds runs too only if SwiftUI finds
        /// what that piece is given changed.
        static func redraw(_ piece: Piece, in model: AppModel) {
            runs(in: model).requests(of: piece).count += 1
        }

        private static func runs(in model: AppModel) -> Runs {
            if let window = runs.object(forKey: model) { return window }
            let window = Runs()
            runs.setObject(window, forKey: model)
            return window
        }

        /// The pointer of the page the window of `model` shows.
        static func pointer(of model: AppModel) -> ParagraphPointer? {
            pointers.object(forKey: model)
        }

        /// The cursor of the page the window of `model` shows.
        static func cursor(of model: AppModel) -> ParagraphCursor? {
            cursors.object(forKey: model)
        }

        /// The navigation state of the page the window of `model` shows.
        static func navigation(of model: AppModel) -> PageNavigationState? {
            navigations.object(forKey: model)
        }

        /// Find on the page the window of `model` shows.
        static func find(of model: AppModel) -> TranscriptFind? {
            finds.object(forKey: model)
        }

        /// How many times the rows of the page holding `object`, its pointer or
        /// its cursor, drew where it is, or that it is elsewhere.
        static func draws(of object: AnyObject) -> Int {
            draws.object(forKey: object)?.drawn ?? 0
        }
    #endif

    /// Counts a run of the body of `piece` in the window of `model`, and makes
    /// that body observe the requests of `redraw(_:in:)` for it.
    static func count(_ piece: Piece, in model: AppModel) {
        #if DEBUG
            guard TestHost.isRunning else { return }
            let window = runs(in: model)
            window.counts[piece, default: 0] += 1
            // Read, so that `redraw(_:in:)` runs this body again.
            _ = window.requests(of: piece).count
        #endif
    }

    /// Counts a run of `EntryText.body` in the window of `model` so
    /// `RedrawTests` can verify an `EntryPage` update does not rerun its text.
    static func countText(in model: AppModel) {
        #if DEBUG
            guard TestHost.isRunning else { return }
            runs(in: model).text += 1
        #endif
    }

    /// Counts a row drawing what `object` holds, the grey of the pointer or
    /// the edge of the cursor, or its absence: both are drawn by SwiftUI
    /// alone, which a test cannot read from the window.
    static func countDraw(of object: AnyObject) {
        #if DEBUG
            guard TestHost.isRunning else { return }
            let page = draws.object(forKey: object) ?? Draws()
            page.drawn += 1
            draws.setObject(page, forKey: object)
        #endif
    }

    /// Keeps the pointer of the page the window of `model` shows, which a test
    /// moves as the reader's pointer does: the page keeps it to itself.
    static func keep(_ pointer: ParagraphPointer, of model: AppModel) {
        #if DEBUG
            guard TestHost.isRunning else { return }
            pointers.setObject(pointer, forKey: model)
        #endif
    }

    /// Keeps the cursor of the page the window of `model` shows, whose edge a
    /// test waits on after a click: the page keeps it to itself.
    static func keep(_ cursor: ParagraphCursor, of model: AppModel) {
        #if DEBUG
            guard TestHost.isRunning else { return }
            cursors.setObject(cursor, forKey: model)
        #endif
    }

    /// Keeps the navigation state of the page the window of `model` shows, so
    /// `RedrawTests` checks that selecting across paragraphs stops following.
    static func keep(_ navigation: PageNavigationState, of model: AppModel) {
        #if DEBUG
            guard TestHost.isRunning else { return }
            navigations.setObject(navigation, forKey: model)
        #endif
    }

    /// Keeps Find of the page the window of `model` shows, which a test opens
    /// and types in as the toolbar and the find field do: the page keeps it to
    /// itself, and the toolbar item SwiftUI hosts for it offers a test no
    /// button, action or accessibility element to press.
    static func keep(_ find: TranscriptFind, of model: AppModel) {
        #if DEBUG
            guard TestHost.isRunning else { return }
            finds.setObject(find, forKey: model)
        #endif
    }
}
