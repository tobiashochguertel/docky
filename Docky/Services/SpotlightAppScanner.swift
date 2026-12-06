//
//  SpotlightAppScanner.swift
//  Docky
//
//  The only application candidate source. It runs one NSMetadataQuery over
//  the configured roots and publishes raw metadata candidates. It never
//  enumerates the filesystem and never loads a bundle.
//

import Foundation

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
        collectResults()
        hasFinishedGathering = true
        resumeWaiters()
        onCandidatesChanged?()
    }

    private func receiveUpdate() {
        collectResults()
        if hasFinishedGathering {
            onCandidatesChanged?()
        } else {
            hasFinishedGathering = true
            resumeWaiters()
        }
    }

    private func collectResults() {
        guard let query else { return }
        let startedAt = ContinuousClock.now
        query.disableUpdates()
        defer { query.enableUpdates() }

        var next: [SpotlightAppCandidate] = []
        next.reserveCapacity(query.resultCount)

        for raw in query.results {
            guard let item = raw as? NSMetadataItem,
                  let path = item.value(forAttribute: NSMetadataItemPathKey) as? String else {
                continue
            }
            next.append(SpotlightAppCandidate(
                path: path,
                displayName: item.value(forAttribute: NSMetadataItemDisplayNameKey) as? String,
                bundleIdentifier: item.value(forAttribute: "kMDItemCFBundleIdentifier") as? String,
                kind: item.value(forAttribute: "kMDItemKind") as? String,
                createdAt: item.value(forAttribute: "kMDItemFSCreationDate") as? Date,
                modifiedAt: item.value(forAttribute: "kMDItemContentModificationDate") as? Date,
                lastUsedAt: item.value(forAttribute: "kMDItemLastUsedDate") as? Date
            ))
        }

        candidates = next
        let elapsed = startedAt.duration(to: .now)
        let message = "spotlight \(next.count) candidates "
            + String(format: "%.2f ms", elapsed.milliseconds)
        DockyLog.write(elapsed >= DockyLog.slowThreshold ? .info : .debug, "discovery", message)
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
