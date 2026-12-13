//
//  LyricsLoadStateTests.swift
//  DockyTests
//

import Foundation
import Testing
@testable import Docky

@Suite("Lyrics load state")
@MainActor
struct LyricsLoadStateTests {
    private func content(_ line: String) -> LyricsContent {
        LyricsContent(plain: line, lines: [])
    }

    @Test("A successful fetch loads the content under its track key")
    func loaded() async {
        let service = MediaPlaybackService.shared
        let key = "test|loaded|\(UUID().uuidString)"
        let lyrics = content("hello")
        await service.loadLyrics(forKey: key) { lyrics }
        #expect(service.lyricsByTrackKey[key] == .loaded(lyrics))
    }

    @Test("A failed fetch marks the track unavailable")
    func unavailable() async {
        let service = MediaPlaybackService.shared
        let key = "test|unavailable|\(UUID().uuidString)"
        await service.loadLyrics(forKey: key) { nil }
        #expect(service.lyricsByTrackKey[key] == .unavailable)
    }

    @Test("An existing state is not overwritten by a second request")
    func noDuplicateFetch() async {
        let service = MediaPlaybackService.shared
        let key = "test|duplicate|\(UUID().uuidString)"
        let first = content("first")
        await service.loadLyrics(forKey: key) { first }

        var fetched = false
        await service.loadLyrics(forKey: key) {
            fetched = true
            return self.content("second")
        }
        #expect(fetched == false)
        #expect(service.lyricsByTrackKey[key] == .loaded(first))
    }

    @Test("The key is loading while the fetch is in flight")
    func loadingWhileFetching() async {
        let service = MediaPlaybackService.shared
        let key = "test|loading|\(UUID().uuidString)"
        let gate = FetchGate()
        let task = Task { @MainActor in
            await service.loadLyrics(forKey: key) { await gate.value() }
        }
        await gate.waitUntilStarted()
        #expect(service.lyricsByTrackKey[key] == .loading)
        await gate.resume(with: content("done"))
        await task.value
        #expect(service.lyricsByTrackKey[key] == .loaded(content("done")))
    }
}

private actor FetchGate {
    private var started: CheckedContinuation<Void, Never>?
    private var resume: CheckedContinuation<LyricsContent?, Never>?

    func value() async -> LyricsContent? {
        await withCheckedContinuation { continuation in
            resume = continuation
            started?.resume()
            started = nil
        }
    }

    func waitUntilStarted() async {
        await withCheckedContinuation { continuation in
            if resume != nil {
                continuation.resume()
            } else {
                started = continuation
            }
        }
    }

    func resume(with content: LyricsContent?) {
        resume?.resume(returning: content)
        resume = nil
    }
}
