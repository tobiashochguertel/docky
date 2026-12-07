//
//  AppUpdateService.swift
//  Docky
//

import Combine
import Foundation
import Sparkle

private final class AppUpdateFeedDelegate: NSObject, SPUUpdaterDelegate {
    let fallbackFeedURLString: String

    /// Hosts whose update payloads this fork accepts. Installing an update
    /// signed by another identity changes the app's designated requirement,
    /// which resets Accessibility, Screen Recording, Input Monitoring and
    /// Full Disk Access. The host is the only trust signal available before
    /// download, so only a feed this fork controls is accepted; the upstream
    /// feed (getdocky.com) is deliberately absent.
    static let trustedUpdateHosts = ["hochguertel.work"]

    init(fallbackFeedURLString: String) {
        self.fallbackFeedURLString = fallbackFeedURLString
    }

    func feedURLString(for updater: SPUUpdater) -> String? {
        if let feedURL = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String,
           !feedURL.isEmpty {
            return feedURL
        }

        return fallbackFeedURLString
    }

    func updater(
        _ updater: SPUUpdater,
        shouldProceedWithUpdate updateItem: SUAppcastItem,
        updateCheck: SPUUpdateCheck,
        error: NSErrorPointer
    ) -> Bool {
        let updateHost = updateItem.fileURL?.host?.lowercased()
        let isTrusted = updateHost.map { host in
            Self.trustedUpdateHosts.contains { host == $0 || host.hasSuffix("." + $0) }
        } ?? false

        guard isTrusted else {
            let shownHost = updateHost ?? "an unknown host"
            let allowed = Self.trustedUpdateHosts.joined(separator: ", ")
            error?.pointee = NSError(
                domain: "gt.quintero.Docky.updates",
                code: 1,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "Docky only installs updates from its own feed (\(allowed)), not "
                        + "\(shownHost). An update signed by another team would reset "
                        + "Accessibility, Screen Recording and Full Disk Access."
                ]
            )
            DockyLog.write(.info, "updates", "rejected update from \(shownHost)")
            return false
        }

        DockyLog.write(.info, "updates", "accepting update from \(updateHost ?? "unknown")")
        return true
    }
}

final class AppUpdateService: ObservableObject {
    static let shared = AppUpdateService()
    static let feedURLString = "https://getdocky.com/releases/appcast.xml"

    @Published private(set) var canCheckForUpdates: Bool
    @Published var automaticallyChecksForUpdates: Bool {
        didSet {
            guard automaticallyChecksForUpdates != oldValue else { return }
            updater.automaticallyChecksForUpdates = automaticallyChecksForUpdates
        }
    }

    @Published var automaticallyDownloadsUpdates: Bool {
        didSet {
            guard automaticallyDownloadsUpdates != oldValue else { return }
            updater.automaticallyDownloadsUpdates = automaticallyDownloadsUpdates
        }
    }

    @Published var updateCheckInterval: TimeInterval {
        didSet {
            guard updateCheckInterval != oldValue else { return }
            updater.updateCheckInterval = updateCheckInterval
        }
    }

    let updaterController: SPUStandardUpdaterController
    private let feedDelegate: AppUpdateFeedDelegate

    private var updater: SPUUpdater {
        updaterController.updater
    }

    private var cancellables = Set<AnyCancellable>()

    private init() {
        feedDelegate = AppUpdateFeedDelegate(fallbackFeedURLString: Self.feedURLString)

        updaterController = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: feedDelegate,
            userDriverDelegate: nil
        )

        let updater = updaterController.updater
        canCheckForUpdates = updater.canCheckForUpdates
        automaticallyChecksForUpdates = updater.automaticallyChecksForUpdates
        automaticallyDownloadsUpdates = updater.automaticallyDownloadsUpdates
        updateCheckInterval = updater.updateCheckInterval

        updater.publisher(for: \.canCheckForUpdates)
            .receive(on: RunLoop.main)
            .sink { [weak self] canCheckForUpdates in
                self?.canCheckForUpdates = canCheckForUpdates
            }
            .store(in: &cancellables)

        updater.publisher(for: \.automaticallyChecksForUpdates)
            .receive(on: RunLoop.main)
            .sink { [weak self] automaticallyChecksForUpdates in
                self?.automaticallyChecksForUpdates = automaticallyChecksForUpdates
            }
            .store(in: &cancellables)

        updater.publisher(for: \.automaticallyDownloadsUpdates)
            .receive(on: RunLoop.main)
            .sink { [weak self] automaticallyDownloadsUpdates in
                self?.automaticallyDownloadsUpdates = automaticallyDownloadsUpdates
            }
            .store(in: &cancellables)

        updater.publisher(for: \.updateCheckInterval)
            .receive(on: RunLoop.main)
            .sink { [weak self] updateCheckInterval in
                self?.updateCheckInterval = updateCheckInterval
            }
            .store(in: &cancellables)
    }

    func checkForUpdates() {
        updater.checkForUpdates()
    }

    func checkForUpdatesInBackground() {
        guard automaticallyChecksForUpdates, canCheckForUpdates else { return }
        updater.checkForUpdatesInBackground()
    }
}
