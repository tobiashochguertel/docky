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
        policy: NSApplication.ActivationPolicy = .regular
    ) -> WorkspaceRunningApp {
        WorkspaceRunningApp(
            bundleIdentifier: bundleIdentifier,
            localizedName: name,
            processIdentifier: pid,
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
}
