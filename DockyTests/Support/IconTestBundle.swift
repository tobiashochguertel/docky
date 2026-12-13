//
//  IconTestBundle.swift
//  DockyTests
//

import Foundation

struct TestBundle {
    let root: URL
    let app: URL
    let infoPlist: URL
    let icns: URL
    let assets: URL

    var customIcon: URL {
        app.appendingPathComponent("Icon\r")
    }
}

@MainActor
func makeTestBundle(iconName: String = "AppIcon") throws -> TestBundle {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("DockyIconFingerprintTests-\(UUID().uuidString)", isDirectory: true)
    let app = root.appendingPathComponent("Test.app", isDirectory: true)
    let contents = app.appendingPathComponent("Contents", isDirectory: true)
    let resources = contents.appendingPathComponent("Resources", isDirectory: true)
    try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)

    let infoPlist = contents.appendingPathComponent("Info.plist")
    let plist: [String: Any] = [
        "CFBundleIdentifier": "com.example.dockytest",
        "CFBundleName": "Test",
        "CFBundleIconFile": iconName,
        "CFBundleIconName": iconName,
    ]
    let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
    try data.write(to: infoPlist)

    let icns = resources.appendingPathComponent("\(iconName).icns")
    try Data([0x69, 0x63, 0x6E, 0x73]).write(to: icns)
    let assets = resources.appendingPathComponent("Assets.car")
    try Data([0x61, 0x73, 0x73, 0x65, 0x74]).write(to: assets)

    return TestBundle(root: root, app: app, infoPlist: infoPlist, icns: icns, assets: assets)
}

func removeTestBundle(_ bundle: TestBundle) {
    try? FileManager.default.removeItem(at: bundle.root)
}

