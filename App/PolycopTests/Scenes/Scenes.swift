// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Testing

@testable import Polycop

/// The scenes `Tools/scenes.sh` can capture. A pull request that adds a state
/// a reader can meet adds its scene here.
extension AppScene {
    /// The model of the scene shown, for an act that needs what its page keeps to
    /// itself. Scenes are shown one at a time on the main actor, each arranged
    /// just before it acts, so the model kept is the one on screen.
    @MainActor private static var modelShown: AppModel?

    static let all: [AppScene] = [
        AppScene(name: "new-transcription") { $0.model.pane = .new },
        AppScene(name: "no-model") { stage in
            stage.engines.installed = []
            stage.model.refreshInstalled()
            stage.model.pane = .new
        },
        AppScene(name: "transcript") { stage in
            stage.finish(stage.first)
            stage.change(stage.first) { $0.playbackPosition = 700 }
            stage.model.pane = .entry(stage.first)
        },
        // A lecture of an hour and a half, with a paragraph every few points
        // of the player's timeline.
        AppScene(name: "long-lecture") { stage in
            let lengths: [Double] = [18, 42, 27, 65, 33, 51, 22, 74, 38, 46]
            var segments: [Segment] = []
            while (segments.last?.end ?? 0) < 5400 {
                let start = segments.last?.end ?? 0
                segments.append(
                    Segment(
                        start: start, end: start + lengths[segments.count % lengths.count],
                        text: AppScene.sentences[segments.count % 4]))
            }
            stage.change(stage.first) {
                $0.state = .finished
                $0.duration = segments.last?.end
                $0.decoded = segments
                $0.paragraphs = segments.map {
                    Transcript.Paragraph(start: Int($0.start * 1000), text: $0.text)
                }
                $0.playbackPosition = 2000
            }
            stage.model.pane = .entry(stage.first)
        },
        AppScene(name: "transcribing") { stage in
            stage.model.running = stage.first
            stage.change(stage.first) {
                $0.state = .running
                $0.duration = AppScene.length
                $0.paragraphs = Array(AppScene.text.prefix(12))
            }
            stage.model.stage = .transcribing(0.42)
            stage.model.pane = .entry(stage.first)
        },
        AppScene(name: "paused") { stage in
            stage.model.running = stage.first
            stage.change(stage.first) {
                $0.state = .running
                $0.duration = AppScene.length
                $0.paragraphs = Array(AppScene.text.prefix(12))
            }
            stage.model.stage = .paused(0.42)
            stage.model.pane = .entry(stage.first)
        },
        AppScene(name: "waiting-its-turn") { stage in
            stage.model.running = stage.first
            stage.model.scheduled = [stage.second]
            stage.change(stage.first) { $0.state = .running }
            stage.model.stage = .transcribing(0.42)
            stage.model.pane = .entry(stage.second)
        },
        AppScene(name: "stopped") { stage in
            stage.change(stage.first) {
                $0.state = .stopped
                $0.duration = AppScene.length
                $0.decoded = Array(AppScene.segments.prefix(2))
                $0.paragraphs = Array(AppScene.text.prefix(2))
            }
            stage.model.pane = .entry(stage.first)
        },
        AppScene(name: "failed") { stage in
            stage.change(stage.first) { $0.state = .failed("The recording could not be read.") }
            stage.model.pane = .entry(stage.first)
        },
        AppScene(name: "warnings") { stage in
            stage.finish(stage.first)
            stage.change(stage.first) {
                $0.glossaryWarning = "The glossary of this course could not be read."
                $0.resumedAt = [612, 1240]
            }
            stage.model.pane = .entry(stage.first)
        },
        // A transcript whose recording is no longer where it was, which offers to find it.
        AppScene(name: "missing-recording") { stage in
            stage.finish(stage.first)
            if let recording = stage.model.entry(stage.first)?.location {
                try? FileManager.default.removeItem(at: recording)
            }
            stage.model.pane = .entry(stage.first)
        },
        AppScene(
            name: "selection",
            arrange: { stage in
                stage.finish(stage.first)
                stage.model.pane = .entry(stage.first)
            },
            act: { window in
                guard let page = window.contentView, let paragraph = paragraphs(in: page).first
                else { return }
                window.makeFirstResponder(paragraph)
                paragraph.setSelectedRange(NSRange(8..<30))
            }),
        AppScene(
            name: "selection-across-paragraphs",
            arrange: { stage in
                stage.finish(stage.first)
                stage.model.pane = .entry(stage.first)
            },
            act: { window in
                guard let page = window.contentView else { return }
                let shown = paragraphs(in: page)
                guard shown.count > 3 else { return }
                window.makeFirstResponder(shown[1])
                shown[1].setSelectedRange(NSRange(location: 20, length: 0))
                // A Shift-click in the fourth paragraph, as the reader makes one.
                let point = shown[3].convert(NSPoint(x: shown[3].bounds.midX, y: 6), to: nil)
                let click = NSEvent.mouseEvent(
                    with: .leftMouseDown, location: point, modifierFlags: .shift, timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                    clickCount: 1, pressure: 1)
                // Through the application, whose monitors see it first, as the page's does.
                if let click { NSApp.sendEvent(click) }
            }),
        // Find and Replace open on a word the text holds, its results counted.
        AppScene(
            name: "find-bar",
            arrange: { stage in
                stage.finish(stage.first)
                stage.model.pane = .entry(stage.first)
                modelShown = stage.model
            },
            act: { _ in
                // Find and Replace is a command of a toolbar menu, which no key
                // reaches in a window with no menu bar: opened as it opens it,
                // through the page's Find, which only a Debug build exposes. The
                // scenes run in Debug; the benches build this target in Release.
                #if DEBUG
                    let find = try #require(modelShown.flatMap(Redraws.find(of:)))
                    find.isShown = true
                    find.isReplacing = true
                    find.query = "memory"
                #endif
            }),
        AppScene(
            name: "library",
            arrange: { stage in arrangeLibrary(stage) },
            act: { window in makeRoomForLibrary(in: window) }),
        AppScene(name: "library-collapsed") { stage in
            arrangeLibrary(stage)
            if let extra = stage.model.duplicate(stage.second),
                let longCourse = try? stage.model.createFolder(
                    named: "Constitutional History Seminar"),
                let seminars = try? stage.model.createFolder(named: "Seminars", in: longCourse)
            {
                stage.change(extra) { $0.title = "Extra reading" }
                try? stage.model.setFolderColor(longCourse, to: .red)
                stage.model.moveEntry(extra, to: seminars)
                stage.model.clearFlairs(on: [extra])
                stage.model.toggleFlair(.done, on: [extra])
                stage.model.toggleFlair(.exam, on: [extra])
                stage.model.addCustomTag(named: "Midterm", color: .blue, to: [extra])
                stage.model.addCustomTag(named: "Cases", color: .purple, to: [extra])
                stage.model.toggleFlair(
                    TranscriptFlair(kind: nil, title: "", color: .yellow), on: [extra]
                )
            }
            stage.model.layout.openFolders = Set(
                stage.model.folders.filter { $0.name == "Biology" }.map(\.id)
            )
        } act: { window in
            makeRoomForLibrary(in: window)
        },
        AppScene(name: "library-filtered") { stage in
            arrangeLibrary(stage)
            stage.model.layout.filter = .unreviewed
            stage.model.layout.openFolders = []
        } act: { window in
            makeRoomForLibrary(in: window)
        },
        // The states of an update are set by hand, which only a Debug build
        // exposes, as the page's Find above.
        AppScene(name: "update-notice") { stage in
            stage.finish(stage.first)
            stage.model.pane = .entry(stage.first)
            #if DEBUG
                stage.updater.showAvailableForPreview()
            #endif
        },
        AppScene(name: "update-opt-in") { stage in
            stage.finish(stage.first)
            stage.model.pane = .entry(stage.first)
            #if DEBUG
                stage.updater.showOptInForPreview()
            #endif
        },
        AppScene(name: "update-notice-banner") { stage in
            #if DEBUG
                stage.updater.showAvailableForPreview()
            #endif
        },
    ]

    /// A window with room for the library beside the page at its own width:
    /// the smallest folds it, and would show no library.
    private static func makeRoomForLibrary(in window: NSWindow) {
        let minimum =
            ContentView.idealLibraryWidth + ContentView.libraryInset + ContentView.pageMinimumWidth
        if (window.contentView?.frame.width ?? 0) < minimum {
            window.setContentSize(NSSize(width: minimum, height: 600))
        }
    }

    private static func arrangeLibrary(_ stage: Stage) {
        stage.finish(stage.first)
        stage.finish(stage.second)
        stage.change(stage.first) { $0.title = "Lecture 10" }
        stage.change(stage.second) { $0.title = "Lecture 2" }
        let third = stage.model.duplicate(stage.second)
        if let third {
            stage.change(third) { $0.title = "Seminar notes" }
        }
        do {
            let law = try stage.model.createFolder(named: "Law")
            try stage.model.setFolderColor(law, to: .purple)
            let history = try stage.model.createFolder(named: "History")
            try stage.model.setFolderColor(history, to: .orange)
            let biology = try stage.model.createFolder(named: "Biology")
            try stage.model.setFolderColor(biology, to: .green)
            let lectures = try stage.model.createFolder(named: "Lectures", in: biology)
            try stage.model.setFolderColor(lectures, to: .blue)
            stage.model.moveEntry(stage.first, to: history)
            stage.model.moveEntry(stage.second, to: history)
            if let third {
                stage.model.moveEntry(third, to: lectures)
                stage.model.setPinned([third], to: true)
                stage.model.toggleFlair(.urgent, on: [third])
            }
            stage.model.toggleFlair(.done, on: [stage.second])
            stage.model.toggleFlair(.exam, on: [stage.second])
            stage.model.toggleFlair(.todo, on: [stage.first])
            stage.model.addCustomTag(named: "Midterm", color: .blue, to: [stage.first])
            stage.model.layout.openFolders = [biology, lectures, history]
        } catch {
            assertionFailure("\(error)")
        }
        stage.model.layout.sort = .name
        stage.model.layout.showsLibrary = true
        stage.model.pane = .entry(stage.second)
    }

    /// The paragraphs on screen, from the top of the page down.
    private static func paragraphs(in view: NSView) -> [WordTextView] {
        func all(_ view: NSView) -> [WordTextView] {
            (view as? WordTextView).map { [$0] } ?? view.subviews.flatMap(all)
        }
        return all(view)
            .filter { !$0.isHiddenOrHasHiddenAncestor }
            .sorted { $0.convert($0.bounds, to: nil).maxY > $1.convert($1.bounds, to: nil).maxY }
    }
}
