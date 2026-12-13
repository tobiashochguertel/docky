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
    private var candidatesByPath: [String: SpotlightAppCandidate] = [:]
    private var hasFinishedGathering = false
    private var waiters: [CheckedContinuation<[SpotlightAppCandidate], Never>] = []
    private var collectionTask: Task<Void, Never>?
    private var isCollecting = false
    private var isCollectingFullPass = false
    private var pendingMode: CollectionMode?

    /// One notification's item lists, accumulated while a pass is delayed or
    /// running. Patching is idempotent, so duplicate items are harmless.
    private struct UpdateBatch {
        var added: [MetadataItemBox] = []
        var removed: [MetadataItemBox] = []
        var changed: [MetadataItemBox] = []

        var isEmpty: Bool {
            added.isEmpty && removed.isEmpty && changed.isEmpty
        }

        mutating func merge(_ other: UpdateBatch) {
            added.append(contentsOf: other.added)
            removed.append(contentsOf: other.removed)
            changed.append(contentsOf: other.changed)
        }
    }

    /// A full pass re-reads every result after gathering. A patch reads only
    /// the items an update names.
    private enum CollectionMode {
        case full
        case patch(UpdateBatch)
    }

    /// Notifications that arrive in a burst produce one pass. Long enough to
    /// swallow the gather + first-update pair that otherwise reads every
    /// attribute twice at launch, short enough to stay invisible.
    private static let coalescingDelay: Duration = .milliseconds(150)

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
        candidatesByPath = [:]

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
        ) { [weak self] notification in
            let batch = UpdateBatch(
                added: Self.boxedItems(notification, key: NSMetadataQueryUpdateAddedItemsKey),
                removed: Self.boxedItems(notification, key: NSMetadataQueryUpdateRemovedItemsKey),
                changed: Self.boxedItems(notification, key: NSMetadataQueryUpdateChangedItemsKey)
            )
            Task { @MainActor [weak self] in
                self?.receiveUpdate(batch)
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
        request(.full)
    }

    private func receiveUpdate(_ batch: UpdateBatch) {
        DockyLog.write(
            .debug,
            "discovery",
            "spotlight update added=\(batch.added.count) "
                + "removed=\(batch.removed.count) changed=\(batch.changed.count)"
        )
        guard !batch.isEmpty else { return }
        // A patch needs a base to apply to. The first full pass supplies it,
        // so an update that arrives while that pass runs or waits is patched
        // afterwards instead of triggering a second full read.
        if hasFinishedGathering || isCollectingFullPass || isPendingFullPass {
            request(.patch(batch))
        } else {
            request(.full)
        }
    }

    private var isPendingFullPass: Bool {
        pendingMode.map(isFullPass) ?? false
    }

    /// Folds a burst of notifications into one pass. A full pass dominates a
    /// patch because it reads the query's current results. Patches that
    /// accumulate while a pass is delayed or running are merged.
    private func request(_ mode: CollectionMode) {
        switch (pendingMode, mode) {
        case (_, .full):
            pendingMode = .full
        case (.full, _):
            break
        case (.patch(var pending), .patch(let update)):
            pending.merge(update)
            pendingMode = .patch(pending)
        case (nil, .patch(let update)):
            pendingMode = .patch(update)
        }
        startCollectionIfNeeded()
    }

    private func startCollectionIfNeeded() {
        guard pendingMode != nil, collectionTask == nil, !isCollecting else { return }
        collectionTask = Task { @MainActor [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: Self.coalescingDelay)
            guard !Task.isCancelled else { return }
            self.collectionTask = nil
            await self.runCollection()
        }
    }

    private func runCollection() async {
        guard let mode = pendingMode else { return }
        pendingMode = nil
        isCollecting = true
        isCollectingFullPass = isFullPass(mode)
        let changed: Bool
        switch mode {
        case .full:
            changed = await collectResults()
        case .patch(let batch):
            changed = await applyUpdate(batch)
        }
        isCollecting = false
        isCollectingFullPass = false

        let isFirstPass = !hasFinishedGathering
        hasFinishedGathering = true
        if isFirstPass {
            resumeWaiters()
            onCandidatesChanged?()
        } else if changed {
            // A live update that leaves the result set identical must not
            // invalidate the catalog: the cache would be dropped and the
            // whole catalog re-normalized for nothing.
            onCandidatesChanged?()
        }

        startCollectionIfNeeded()
    }

    private func isFullPass(_ mode: CollectionMode) -> Bool {
        if case .full = mode { return true }
        return false
    }

    /// Applies one update by reading only the items it names. At launch this
    /// replaces a second full read of every app, which cost seconds and found
    /// no difference.
    private func applyUpdate(_ batch: UpdateBatch) async -> Bool {
        let startedAt = ContinuousClock.now
        let (removalPaths, upserts) = await Task.detached(priority: .utility) {
            let removalPaths = batch.removed.compactMap {
                $0.item.value(forAttribute: NSMetadataItemPathKey) as? String
            }
            let upserts = (batch.added + batch.changed)
                .compactMap { Self.candidate(from: $0.item) }
            return (removalPaths, upserts)
        }.value

        var byPath = candidatesByPath
        var changed = false
        for path in removalPaths where byPath.removeValue(forKey: path) != nil {
            changed = true
        }
        for candidate in upserts where byPath[candidate.path] != candidate {
            byPath[candidate.path] = candidate
            changed = true
        }
        if changed {
            candidatesByPath = byPath
            candidates = byPath.values.sorted { $0.path < $1.path }
        }

        let suffix = changed ? "" : " (unchanged)"
        DockyLog.timing(
            "discovery",
            "spotlight patch +\(batch.added.count) -\(batch.removed.count) "
                + "~\(batch.changed.count)\(suffix)",
            startedAt.duration(to: .now)
        )
        return changed
    }

    private nonisolated static func boxedItems(
        _ notification: Notification,
        key: String
    ) -> [MetadataItemBox] {
        (notification.userInfo?[key] as? [NSMetadataItem] ?? []).map(MetadataItemBox.init)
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
        candidatesByPath = Dictionary(
            sorted.map { ($0.path, $0) },
            uniquingKeysWith: { _, last in last }
        )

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
        collectionTask?.cancel()
        collectionTask = nil
        pendingMode = nil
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
