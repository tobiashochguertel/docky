//
//  SpotlightAppScanner.swift
//  Docky
//
//  The only application candidate source. It runs one NSMetadataQuery over
//  the configured roots and publishes raw metadata candidates. It never
//  enumerates the filesystem and never loads a bundle.
//

import Foundation

/// NSMetadataItem is an immutable snapshot of one metadata record, so reading
/// its attribute values is safe off the main actor. The box carries that
/// guarantee across the detached-task boundary.
private struct MetadataItemBox: @unchecked Sendable {
    let item: NSMetadataItem
}

@MainActor
final class SpotlightAppScanner {
    private var query: NSMetadataQuery?
    private var observers: [NSObjectProtocol] = []
    private var scopeSignature = ""
    private var candidates: [SpotlightAppCandidate] = []
    private var hasFinishedGathering = false
    private var waiters: [CheckedContinuation<[SpotlightAppCandidate], Never>] = []

    /// Called after a gathering completes and after live updates.
    var onCandidatesChanged: (() -> Void)?

    deinit {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    func start(searchScopes: [Any]) {
        let signature = Self.signature(for: searchScopes)
        if query != nil, signature == scopeSignature {
            return
        }

        stop(resumeWaiters: false)
        scopeSignature = signature
        hasFinishedGathering = false
        candidates = []

        let query = NSMetadataQuery()
        query.predicate = NSPredicate(format: "kMDItemContentType == 'com.apple.application-bundle'")
        query.searchScopes = searchScopes
        query.notificationBatchingInterval = 0.5
        self.query = query

        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: .NSMetadataQueryDidFinishGathering,
            object: query,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.finishGathering()
            }
        })
        observers.append(center.addObserver(
            forName: .NSMetadataQueryDidUpdate,
            object: query,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.receiveUpdate()
            }
        })

        query.start()
    }

    func currentCandidates(searchScopes: [Any]) async -> [SpotlightAppCandidate] {
        start(searchScopes: searchScopes)
        if hasFinishedGathering {
            return candidates
        }
        return await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    private func finishGathering() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            _ = await self.collectResults()
            self.hasFinishedGathering = true
            self.resumeWaiters()
            self.onCandidatesChanged?()
        }
    }

    private func receiveUpdate() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let changed = await self.collectResults()
            if self.hasFinishedGathering {
                // A live update that leaves the result set identical must not
                // invalidate the catalog: the cache would be dropped and the
                // whole catalog re-normalized for nothing.
                if changed { self.onCandidatesChanged?() }
            } else {
                self.hasFinishedGathering = true
                self.resumeWaiters()
            }
        }
    }

    /// Reads the query's results twice: the item references are copied on the
    /// main actor, and the metadata attribute reads — the expensive part, over
    /// a second for ~600 apps — run off it so the dock never stalls.
    @discardableResult
    private func collectResults() async -> Bool {
        guard let query else { return false }
        let startedAt = ContinuousClock.now
        query.disableUpdates()
        let items = query.results
            .compactMap { $0 as? NSMetadataItem }
            .map(MetadataItemBox.init)
        query.enableUpdates()

        let next = await Task.detached(priority: .utility) {
            items.compactMap { Self.candidate(from: $0.item) }
        }.value

        // NSMetadataQuery does not guarantee a stable result order, so compare
        // by path order. Without this an unchanged catalog looks changed on
        // every batch and the cache is dropped for nothing.
        let sorted = next.sorted { $0.path < $1.path }
        let changed = sorted != candidates
        candidates = sorted

        let elapsed = startedAt.duration(to: .now)
        let suffix = changed ? "" : " (unchanged)"
        DockyLog.timing(
            "discovery",
            "spotlight \(next.count) candidates\(suffix)",
            elapsed
        )
        return changed
    }

    private nonisolated static func candidate(from item: NSMetadataItem) -> SpotlightAppCandidate? {
        guard let path = item.value(forAttribute: NSMetadataItemPathKey) as? String else {
            return nil
        }
        return SpotlightAppCandidate(
            path: path,
            displayName: item.value(forAttribute: NSMetadataItemDisplayNameKey) as? String,
            bundleIdentifier: item.value(forAttribute: "kMDItemCFBundleIdentifier") as? String,
            kind: item.value(forAttribute: "kMDItemKind") as? String,
            createdAt: item.value(forAttribute: "kMDItemFSCreationDate") as? Date,
            modifiedAt: item.value(forAttribute: "kMDItemContentModificationDate") as? Date,
            lastUsedAt: item.value(forAttribute: "kMDItemLastUsedDate") as? Date
        )
    }

    private func resumeWaiters() {
        let pending = waiters
        waiters.removeAll()
        for continuation in pending {
            continuation.resume(returning: candidates)
        }
    }

    private func stop(resumeWaiters: Bool) {
        query?.stop()
        query = nil
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        observers.removeAll()
        if resumeWaiters {
            self.resumeWaiters()
        }
    }

    private static func signature(for scopes: [Any]) -> String {
        scopes.map { scope in
            if let url = scope as? URL {
                return url.standardizedFileURL.path
            }
            return String(describing: scope)
        }
        .joined(separator: "|")
    }
}
