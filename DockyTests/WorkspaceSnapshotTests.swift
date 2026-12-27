//
//  WorkspaceSnapshotTests.swift
//  DockyTests
//

import AppKit
import Testing
@testable import Docky

@Suite("Workspace snapshot")
struct WorkspaceSnapshotTests {
    private let base = Date(timeIntervalSince1970: 1_700_000_000)

    private func app(
        _ bundleIdentifier: String?,
        name: String? = nil,
        pid: pid_t = 42,
        launched: Date? = nil,
        hidden: Bool = false,
        policy: NSApplication.ActivationPolicy = .regular,
        bundleURL: URL? = nil
    ) -> WorkspaceRunningApp {
        WorkspaceRunningApp(
            bundleIdentifier: bundleIdentifier,
            localizedName: name,
            processIdentifier: pid,
            bundleURL: bundleURL,
            launchDate: launched,
            isHidden: hidden,
            activationPolicy: policy
        )
    }

    @Test("Background and accessory apps are excluded")
    func filtersActivationPolicy() {
        let apps = WorkspaceSnapshot.runningApps(
            from: [
                app("com.example.regular"),
                app("com.example.agent", policy: .accessory),
                app("com.example.prohibited", policy: .prohibited),
            ],
            excludingBundleIdentifier: nil
        )
        #expect(apps.map(\.bundleIdentifier) == ["com.example.regular"])
    }

    @Test("The excluded bundle and apps without a bundle id are dropped")
    func excludesSelfAndUnidentified() {
        let apps = WorkspaceSnapshot.runningApps(
            from: [app("gt.quintero.Docky"), app(nil), app("com.example.other")],
            excludingBundleIdentifier: "gt.quintero.Docky"
        )
        #expect(apps.map(\.bundleIdentifier) == ["com.example.other"])
    }

    @Test("One row survives per bundle identifier")
    func oneRowPerBundle() {
        let apps = WorkspaceSnapshot.runningApps(
            from: [
                app("com.example.dupe", name: "First", pid: 1),
                app("com.example.dupe", name: "Second", pid: 2),
            ],
            excludingBundleIdentifier: nil
        )
        #expect(apps.count == 1)
        #expect(apps.first?.localizedName == "Second")
        #expect(apps.first?.processIdentifier == 2)
    }

    @Test("The bundle identifier stands in for a missing localized name")
    func localizedNameFallback() {
        let apps = WorkspaceSnapshot.runningApps(
            from: [app("com.example.nameless")],
            excludingBundleIdentifier: nil
        )
        #expect(apps.first?.localizedName == "com.example.nameless")
    }

    @Test("Apps sort oldest first, missing dates lead, ties break by bundle id")
    func ordering() {
        let apps = WorkspaceSnapshot.runningApps(
            from: [
                app("com.example.newest", launched: base.addingTimeInterval(20)),
                app("com.example.oldest", launched: base),
                app("com.example.tied-b", launched: base.addingTimeInterval(10)),
                app("com.example.tied-a", launched: base.addingTimeInterval(10)),
                app("com.example.undated"),
            ],
            excludingBundleIdentifier: nil
        )
        #expect(
            apps.map(\.bundleIdentifier) == [
                "com.example.undated",
                "com.example.oldest",
                "com.example.tied-a",
                "com.example.tied-b",
                "com.example.newest",
            ]
        )
    }

    @Test("Hidden state and bundle URL survive the mapping")
    func preservesFields() {
        let url = URL(fileURLWithPath: "/Applications/Example.app")
        let apps = WorkspaceSnapshot.runningApps(
            from: [
                WorkspaceRunningApp(
                    bundleIdentifier: "com.example.hidden",
                    localizedName: "Hidden",
                    processIdentifier: 7,
                    bundleURL: url,
                    launchDate: base,
                    isHidden: true
                )
            ],
            excludingBundleIdentifier: nil
        )
        #expect(apps.first?.isHidden == true)
        #expect(apps.first?.bundleURL == url)
    }

    @Test("A quit request maps to terminate or force terminate")
    func quitAction() {
        #expect(WorkspaceQuitAction.action(force: false) == .terminate)
        #expect(WorkspaceQuitAction.action(force: true) == .forceTerminate)
    }

    // MARK: - Background process opt-in

    private let appBundle = URL(fileURLWithPath: "/Applications/Example.app")
    private let systemBundle = URL(fileURLWithPath: "/System/Applications/Mail.app")

    @Test("Background processes are excluded unless the opt-in is on")
    func backgroundExcludedByDefault() {
        let observed = [app("com.example.background", name: "Example", policy: .accessory, bundleURL: appBundle)]
        #expect(WorkspaceSnapshot.runningApps(from: observed, excludingBundleIdentifier: nil).isEmpty)
        let included = WorkspaceSnapshot.runningApps(
            from: observed,
            excludingBundleIdentifier: nil,
            includeBackgroundProcesses: true
        )
        #expect(included.map(\.bundleIdentifier) == ["com.example.background"])
        #expect(included.first?.processKind == .background)
    }

    @Test("Background eligibility requires a user-facing bundle outside system paths")
    func backgroundEligibilityMatrix() {
        let candidates = [
            app("com.example.accessory", name: "Accessory", policy: .accessory, bundleURL: appBundle),
            app("com.example.prohibited", name: "Prohibited", policy: .prohibited, bundleURL: appBundle),
            app("com.example.nameless", name: nil, policy: .accessory, bundleURL: appBundle),
            app("com.example.no-url", name: "No URL", policy: .accessory),
            app("com.apple.mail", name: "Mail", policy: .accessory, bundleURL: systemBundle),
            app("com.apple.dock", name: "Dock", policy: .accessory, bundleURL: appBundle),
            app("com.example.regular", name: "Regular", policy: .regular, bundleURL: appBundle),
        ]
        let eligible = WorkspaceSnapshot.runningApps(
            from: candidates,
            excludingBundleIdentifier: nil,
            includeBackgroundProcesses: true
        )
        #expect(
            eligible.map(\.bundleIdentifier) == [
                "com.example.accessory",
                "com.example.prohibited",
                "com.example.regular",
            ]
        )
        #expect(eligible.first { $0.bundleIdentifier == "com.example.regular" }?.processKind == .regular)
        #expect(eligible.first { $0.bundleIdentifier == "com.example.accessory" }?.processKind == .background)
    }

    @Test("A regular process wins over a background process of the same bundle")
    func regularWinsOverBackgroundDuplicate() {
        let observed = [
            app("com.example.mixed", name: "Mixed", pid: 1, launched: base, policy: .accessory, bundleURL: appBundle),
            app("com.example.mixed", name: "Mixed", pid: 2, launched: base.addingTimeInterval(5), policy: .regular, bundleURL: appBundle),
        ]
        let included = WorkspaceSnapshot.runningApps(
            from: observed,
            excludingBundleIdentifier: nil,
            includeBackgroundProcesses: true
        )
        #expect(included.count == 1)
        #expect(included.first?.processKind == .regular)
        #expect(included.first?.processIdentifier == 2)
    }

    @Test("Docky itself is excluded from background entries")
    func backgroundExcludesDocky() {
        let observed = [app(
            "gt.quintero.Docky",
            name: "Docky",
            policy: .accessory,
            bundleURL: URL(fileURLWithPath: "/Applications/Docky.app")
        )]
        let included = WorkspaceSnapshot.runningApps(
            from: observed,
            excludingBundleIdentifier: "gt.quintero.Docky",
            includeBackgroundProcesses: true
        )
        #expect(included.isEmpty)
    }
}
