// SPDX-License-Identifier: GPL-3.0-or-later

// What it reads of the page exists in Debug builds alone (`Redraws`).
#if DEBUG

    import AppKit
    import Testing

    @testable import Polycop

    /// Four paragraphs, all shown at once.
    @MainActor
    private func lesson() -> Entry {
        let segments = (0..<4).map { index in
            Segment(
                start: Double(index) * 3, end: Double(index) * 3 + 1.2,
                text: " Paragraphe \(index + 1), le concept et ses causes.")
        }
        var entry = Entry(
            recording: HostedPage.clipFR, modelFile: ModelCatalog.recommended.id, glossary: nil,
            skipsSilence: false, subtitles: false)
        entry.publish(segments, partial: false)
        entry.state = .finished
        return entry
    }

    /// A click in the text stops following on Page and leaves it alone on Off,
    /// whichever choice the rows on screen were drawn with: a row is compared
    /// by what it shows, not by its actions, so its actions must not keep the
    /// choice of an earlier draw.
    @MainActor
    @Test(arguments: [(Following.off, Following.page), (.page, .off)])
    func aClickInTheTextActsOnTheLastFollowChoice(drawn: Following, chosen: Following)
        async throws
    {
        try await withHostedPage(lesson()) { page in
            let (model, player) = (page.model, page.model.player)
            model.reading.following = drawn
            try await page.open()
            model.replay(page.id, from: 0.3, leadIn: 0)
            for _ in 0..<100 where !player.isOpen || player.isPreparing {
                try await Task.sleep(for: .milliseconds(50))
            }
            try #require(player.isOpen)
            if player.isPlaying { player.toggle() }
            model.reading.following = chosen
            await turns(2)
            let navigation = try #require(Redraws.navigation(of: model))
            try #require(!navigation.isFollowSuspended)

            let clicked = try page.textView(of: 2)
            page.window.makeFirstResponder(clicked)
            clicked.setSelectedRange(NSRange(location: 5, length: 0))
            #expect(navigation.isFollowSuspended == (chosen == .page))
        }
    }

#endif
