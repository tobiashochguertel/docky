//
//  AXTreeDump.swift
//  Docky
//
//  Debug-only dump of Docky's own Accessibility tree. Used to confirm that
//  tiles and folder cells are addressable by label and position before the
//  e2e folder probe drives them.
//

#if DEBUG
import AppKit
import ApplicationServices

@MainActor
enum AXTreeDump {
    static let outputURL: URL = FileManager.default
        .homeDirectoryForCurrentUser
        .appending(path: "Library/Logs/Docky", directoryHint: .isDirectory)
        .appending(path: "ax-tree.txt", directoryHint: .notDirectory)

    static func start() {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            write()
            try? await Task.sleep(for: .milliseconds(300))
            NSApp.terminate(nil)
        }
    }

    private static func write() {
        let app = AXUIElementCreateApplication(getpid())
        var lines: [String] = ["# Docky AX tree"]
        var budget = Budget(remaining: 4_000)
        walk(app, depth: 0, lines: &lines, budget: &budget)
        try? FileManager.default.createDirectory(
            at: outputURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? lines.joined(separator: "\n").appending("\n").write(
            to: outputURL,
            atomically: true,
            encoding: .utf8
        )
    }

    private struct Budget {
        var remaining: Int
    }

    private static func walk(
        _ element: AXUIElement,
        depth: Int,
        lines: inout [String],
        budget: inout Budget
    ) {
        guard depth <= 8, budget.remaining > 0 else { return }
        budget.remaining -= 1

        let role = attribute(element, kAXRoleAttribute) as? String ?? "?"
        let title = attribute(element, kAXTitleAttribute) as? String ?? ""
        let description = attribute(element, kAXDescriptionAttribute) as? String ?? ""
        let identifier = attribute(element, kAXIdentifierAttribute) as? String ?? ""
        let value = attribute(element, kAXValueAttribute) as? String ?? ""
        let position = pointAttribute(element, kAXPositionAttribute)
        let size = sizeAttribute(element, kAXSizeAttribute)
        let frame = if let position, let size {
            " (\(Int(position.x)),\(Int(position.y)) \(Int(size.width))x\(Int(size.height)))"
        } else {
            ""
        }
        let label = [title, description, identifier, value]
            .filter { !$0.isEmpty }
            .joined(separator: " | ")
        lines.append("\(String(repeating: "  ", count: depth))\(role) \(label)\(frame)")

        let children = attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
        for child in children {
            walk(child, depth: depth + 1, lines: &lines, budget: &budget)
        }
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else {
            return nil
        }
        return value
    }

    private static func pointAttribute(_ element: AXUIElement, _ name: String) -> CGPoint? {
        guard let raw = attribute(element, name),
              CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        return AXValueGetValue(raw as! AXValue, .cgPoint, &point) ? point : nil
    }

    private static func sizeAttribute(_ element: AXUIElement, _ name: String) -> CGSize? {
        guard let raw = attribute(element, name),
              CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
        var size = CGSize.zero
        return AXValueGetValue(raw as! AXValue, .cgSize, &size) ? size : nil
    }
}
#endif
