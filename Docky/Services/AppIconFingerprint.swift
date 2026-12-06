//
//  AppIconFingerprint.swift
//  Docky
//
//  A cheap, deterministic snapshot of the files an app's Dock icon is drawn
//  from. LaunchServices updates `NSWorkspace.icon(forFile:)` within about
//  half a second of the bundle changing, but Docky's own NSCache would keep
//  serving the old image for the lifetime of the process. Comparing these
//  fingerprints on workspace notifications is how the cache learns that it
//  should drop an entry.
//
//  Signals, in order of importance:
//  - `Icon\r` at the bundle root is the Finder custom-icon resource. It
//    appears/disappears with Get Info icon edits and `NSWorkspace.setIcon`,
//    and its modification date changes on every write.
//  - the icon files declared by `CFBundleIconFile` / `CFBundleIconName`
//    (`.icns`, the icon-composer `.icon` package, or a bare file name).
//  - `Assets.car`, `Info.plist`, and the bundle directory itself cover app
//    updates that ship a new icon without touching the declared file.
//

import Foundation

struct AppIconFingerprint: Equatable {
    struct Entry: Equatable {
        let path: String
        let exists: Bool
        let size: Int
        let modificationDate: TimeInterval
    }

    let entries: [Entry]

    /// Builds the fingerprint for an `.app` bundle. The result is sorted by
    /// path so two fingerprints compare structurally regardless of how the
    /// icon keys are ordered in `Info.plist`.
    static func make(forBundleURL url: URL) -> AppIconFingerprint {
        let bundleURL = url.standardizedFileURL
        let contentsURL = bundleURL.appendingPathComponent("Contents", isDirectory: true)
        let resourcesURL = contentsURL.appendingPathComponent("Resources", isDirectory: true)

        var paths: Set<String> = [
            bundleURL.path,
            contentsURL.appendingPathComponent("Info.plist").path,
            resourcesURL.appendingPathComponent("Assets.car").path,
            bundleURL.appendingPathComponent("Icon\r").path,
        ]

        let info = Bundle(url: bundleURL)?.infoDictionary

        if let iconFile = info?["CFBundleIconFile"] as? String, !iconFile.isEmpty {
            paths.insert(resourcePath(forIconName: iconFile, in: resourcesURL))
        }

        if let iconName = info?["CFBundleIconName"] as? String, !iconName.isEmpty {
            // Modern bundles declare the same name as both keys; icon-composer
            // bundles use a `.icon` package. Insert every plausible spelling so
            // an update to any of them is visible.
            paths.insert(resourcePath(forIconName: iconName, in: resourcesURL))
            paths.insert(resourcesURL.appendingPathComponent("\(iconName).icon").path)
            paths.insert(resourcesURL.appendingPathComponent(iconName).path)
        }

        let entries = paths
            .map(entry(forPath:))
            .sorted { $0.path < $1.path }
        return AppIconFingerprint(entries: entries)
    }

    /// Paths whose stat differs from `previous`, for the debug log. Entries
    /// only present in one of the two fingerprints also count as changed.
    func changedPaths(since previous: AppIconFingerprint) -> [String] {
        let old = Dictionary(uniqueKeysWithValues: previous.entries.map { ($0.path, $0) })
        return entries
            .filter { old[$0.path] != $0 }
            .map(\.path)
            .sorted()
    }

    private static func resourcePath(forIconName name: String, in resourcesURL: URL) -> String {
        let hasExtension = (name as NSString).pathExtension.isEmpty == false
        let fileName = hasExtension ? name : "\(name).icns"
        return resourcesURL.appendingPathComponent(fileName).path
    }

    private static func entry(forPath path: String) -> Entry {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path) else {
            return Entry(path: path, exists: false, size: 0, modificationDate: 0)
        }
        let size = (attributes[.size] as? NSNumber)?.intValue ?? 0
        let modificationDate = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        return Entry(path: path, exists: true, size: size, modificationDate: modificationDate)
    }
}
