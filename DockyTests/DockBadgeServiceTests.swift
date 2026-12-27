//
//  DockBadgeServiceTests.swift
//  DockyTests
//
//  Covers the LaunchServices `StatusLabel` payload parse without a live
//  badged app: the live value is `["label": <string>]`, where the string
//  bridges from `NSTaggedPointerString` / `__NSCFString` and numeric badges
//  are not `NSNumber`.
//

import Foundation
import Testing
@testable import Docky

@Suite("DockBadgeService")
struct DockBadgeServiceTests {

    @Test("Default LaunchServices session id matches kLSDefaultSessionID")
    func sessionID() {
        #expect(LaunchServicesPrivate.defaultSessionID == -2)
    }

    @Test("Parses a short ASCII label bridged from NSTaggedPointerString")
    func numericLabel() {
        // `NSString(string:)` for a short ASCII value is a tagged-pointer
        // string; bridging to `String` must still succeed.
        let payload: [String: Any] = ["label": NSString(string: "7")]
        #expect(dockBadgeLabel(fromStatusLabelPayload: payload) == "7")
    }

    @Test("Parses string labels unchanged")
    func stringLabels() {
        #expect(dockBadgeLabel(fromStatusLabelPayload: ["label": "99+"]) == "99+")
        #expect(dockBadgeLabel(fromStatusLabelPayload: ["label": "•"]) == "•")
    }

    @Test("Trims surrounding whitespace")
    func trimming() {
        #expect(dockBadgeLabel(fromStatusLabelPayload: ["label": "  12  "]) == "12")
        #expect(dockBadgeLabel(fromStatusLabelPayload: ["label": "\n5\t"]) == "5")
    }

    @Test("Empty and whitespace-only labels mean no badge")
    func emptyLabels() {
        #expect(dockBadgeLabel(fromStatusLabelPayload: ["label": ""]) == nil)
        #expect(dockBadgeLabel(fromStatusLabelPayload: ["label": "   "]) == nil)
        #expect(dockBadgeLabel(fromStatusLabelPayload: ["label": "\n\t "]) == nil)
    }

    @Test("Numeric badges are not NSNumber")
    func numericIsNotNSNumber() {
        #expect(dockBadgeLabel(fromStatusLabelPayload: ["label": NSNumber(value: 7)]) == nil)
    }

    @Test("Malformed payloads mean no badge")
    func malformedPayloads() {
        #expect(dockBadgeLabel(fromStatusLabelPayload: [:]) == nil)
        #expect(dockBadgeLabel(fromStatusLabelPayload: ["label": ["nested": 1]]) == nil)
        #expect(dockBadgeLabel(fromStatusLabelPayload: ["other": "7"]) == nil)
        #expect(dockBadgeLabel(fromStatusLabelPayload: "7") == nil)
        #expect(dockBadgeLabel(fromStatusLabelPayload: nil) == nil)
    }

    @Test("The live read path returns without crashing")
    func liveRead() {
        // Environment-dependent content; the assertion is that the read
        // completes and returns a map (SPI path, or AX fallback).
        _ = DockBadgeService.readBadgeMap()
    }

    @Test("Primary source wins and fallback fills missing bundles")
    func mergePrimaryWinsFallbackFills() {
        let merged = DockBadgeService.mergeBadgeMaps(
            primary: ["com.apple.mail": "5"],
            fallback: [
                "com.apple.mail": "99",
                "net.whatsapp.WhatsApp": "3",
                "org.whisperSignal.signal": "2",
            ]
        )
        #expect(merged["com.apple.mail"] == "5")
        #expect(merged["net.whatsapp.WhatsApp"] == "3")
        #expect(merged["org.whisperSignal.signal"] == "2")
    }

    @Test("Bundle keys match case-insensitively across sources")
    func mergeCaseInsensitiveKeys() {
        let merged = DockBadgeService.mergeBadgeMaps(
            primary: ["net.whatsapp.WhatsApp": ""],
            fallback: ["net.whatsapp.whatsapp": "4"]
        )
        // Primary value is empty so it is dropped; fallback fills the badge.
        #expect(merged.count == 1)
        #expect(merged.values.first == "4")
    }

    @Test("Normalization trims values and drops empty entries and duplicates")
    func normalizeDropsEmptyAndDuplicates() {
        let normalized = DockBadgeService.normalizeBadgeMap([
            "com.example.b": "  7  ",
            "com.example.empty": "   ",
            "com.example.B": "9",
        ])
        // Case-only duplicates collapse to one entry (deterministic key
        // order picks the uppercase key first), and empty values drop.
        #expect(normalized.count == 1)
        #expect(normalized.values.first == "9")
        #expect(normalized["com.example.empty"] == nil)
        #expect(normalized.keys.allSatisfy { $0.lowercased() == "com.example.b" })
    }
}
