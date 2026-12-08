//
//  PerformanceHUD.swift
//  Docky
//
//  A floating, non-activating window that lists the latest Settings and
//  discovery timings with a plain-language explanation of each number.
//  Fed by `DockyLog.measurementSink`, so it works even when the log level is
//  `off` (Release default).
//

import AppKit
import SwiftUI

@MainActor
@Observable
final class PerformanceHUDModel {
    struct Row: Identifiable {
        let id: String
        let label: String
        let explanation: String
        let category: String
        let isBackground: Bool
        var milliseconds: Double
        var isSlow: Bool
        var updates: Int
        var updatedAt: Date
    }

    private static let maximumRows = 40
    private static let pinnedOrder = [
        "window prewarmed",
        "window shown",
        "window became key",
    ]

    private(set) var rows: [Row] = []

    /// The click path stays at the top; pane switches and data phases follow
    /// in most-recent order. Without this, cycling every pane pushes the
    /// numbers that answer "why is Settings slow" out of view.
    var orderedRows: [Row] {
        let pinned = Self.pinnedOrder.compactMap { prefix in
            rows.first { $0.id.hasPrefix(prefix) }
        }
        let pinnedIDs = Set(pinned.map(\.id))
        return pinned + rows.filter { !pinnedIDs.contains($0.id) }
    }

    /// Categories shown for every measurement. Dock-side categories are
    /// included only when they are slow, so per-window/per-icon noise cannot
    /// push the Settings numbers out of the panel.
    private static let alwaysCategories: Set<String> = ["settings", "discovery"]
    private static let slowOnlyCategories: Set<String> = [
        "icons", "registry", "ax", "tiles", "workspace",
    ]

    func ingest(_ measurement: DockyMeasurement) {
        let always = Self.alwaysCategories.contains(measurement.category)
        let slowOnly = Self.slowOnlyCategories.contains(measurement.category)
            && measurement.isSlow
        guard always || slowOnly else { return }

        let id = measurement.name
        if let index = rows.firstIndex(where: { $0.id == id }) {
            rows[index].milliseconds = measurement.milliseconds
            rows[index].isSlow = measurement.isSlow
            rows[index].updates += 1
            rows[index].updatedAt = Date()
            let updated = rows.remove(at: index)
            rows.insert(updated, at: 0)
        } else {
            rows.insert(
                Row(
                    id: id,
                    label: Self.label(for: measurement.name),
                    explanation: Self.explanation(for: measurement.name),
                    category: measurement.category,
                    isBackground: Self.isBackground(measurement.name),
                    milliseconds: measurement.milliseconds,
                    isSlow: measurement.isSlow,
                    updates: 1,
                    updatedAt: Date()
                ),
                at: 0
            )
        }

        if rows.count > Self.maximumRows {
            rows.removeLast(rows.count - Self.maximumRows)
        }
    }

    func clear() {
        rows.removeAll()
    }

    private static func isBackground(_ name: String) -> Bool {
        name.hasPrefix("window prewarmed")
            || name.hasPrefix("background refresh")
            || name.hasPrefix("normalize ")
            || name.hasPrefix("spotlight ")
            || name.hasPrefix("snapshot ")
    }

    // MARK: - Plain language

    private static func label(for name: String) -> String {
        if name.hasPrefix("window prewarmed") { return "Settings prewarm" }
        if name.hasPrefix("window shown") { return "Settings show (sync)" }
        if name.hasPrefix("window policy regular") { return "Switch to regular app" }
        if name.hasPrefix("window controller") { return "Create window controller" }
        if name.hasPrefix("window order front") { return "Order window front" }
        if name.hasPrefix("window make key") { return "Make window key" }
        if name.hasPrefix("window activate") { return "Activate app" }
        if name.hasPrefix("window became key") { return "Click → usable" }
        if name.hasPrefix("window requested") { return "Window requested" }
        if name.hasPrefix("pane requested") { return "Pane requested" }
        if name.hasPrefix("pane "), name.hasSuffix(" appeared") {
            let pane = name
                .replacingOccurrences(of: "pane ", with: "")
                .replacingOccurrences(of: " appeared", with: "")
            return "Pane: \(pane)"
        }
        if name.hasPrefix("app icons build entries") { return "App Icons rows" }
        if name.hasPrefix("app icons theme map") { return "App Icons theme map" }
        if name.hasPrefix("app icons folder entries") { return "App Icons folders" }
        if name.hasPrefix("snapshot ") { return "Catalog snapshot" }
        if name.hasPrefix("app icons snapshot") { return "Other Apps catalog" }
        if name.hasPrefix("background refresh") { return "Catalog refresh (bg)" }
        if name.hasPrefix("app icons task total") { return "App Icons task" }
        if name.hasPrefix("spotlight ") { return "Spotlight candidates" }
        if name.hasPrefix("normalize ") { return "Normalize catalog" }
        return name
    }

    private static func explanation(for name: String) -> String {
        if name.hasPrefix("window prewarmed") {
            return "Builds the Settings window controller ~3 s after launch. "
                + "It is background work; the click does not wait for it."
        }
        if name.hasPrefix("window shown") {
            return "Synchronous part of showing Settings: switch to a regular app, "
                + "order the window front, make it key, activate. Expect well under 50 ms "
                + "once the window is prewarmed."
        }
        if name.hasPrefix("window became key") {
            return "Click → usable. From the menu action until the window accepts input. "
                + "This is the number behind “Settings takes a while”."
        }
        if name.hasPrefix("window requested") {
            return "The menu action was received; starts the click clock."
        }
        if name.hasPrefix("window policy regular") {
            return "Docky switches from an accessory app to a regular app so Settings "
                + "behaves like a normal window."
        }
        if name.hasPrefix("window controller") {
            return "Builds the SwiftUI hosting controller and NSWindow. Prewarmed, so this "
                + "is ~0 on the click."
        }
        if name.hasPrefix("window order front") {
            return "Places the window on screen."
        }
        if name.hasPrefix("window make key") {
            return "Makes the window the key window so it can receive keyboard input."
        }
        if name.hasPrefix("window activate") {
            return "Brings Docky to the front."
        }
        if name.hasPrefix("pane requested") {
            return "Sidebar selection recorded; starts the pane switch clock."
        }
        if name.hasPrefix("pane "), name.hasSuffix(" appeared") {
            return "Selection until the pane view is installed. The pane's data may still "
                + "be loading after this number."
        }
        if name.hasPrefix("app icons build entries") {
            return "Builds the Overrides rows from dock apps and saved overrides. "
                + "Expect roughly 15–25 ms for ~140 rows."
        }
        if name.hasPrefix("app icons theme map") {
            return "Resolves the active theme's per-app icon URLs once, instead of per row."
        }
        if name.hasPrefix("app icons folder entries") {
            return "Builds the folder rows shown in the pane. Cheap; repeated lines mean "
                + "the view body re-evaluated."
        }
        if name.hasPrefix("snapshot ") {
            return "Builds a catalog snapshot for a policy (search roots + requested properties). "
                + "At launch this is the prefetch; it is background work. The App Icons pane's "
                + "own wait is reported as Other Apps catalog."
        }
        if name.hasPrefix("app icons snapshot") {
            return "Time to return the Other Apps catalog: installed apps that are not in "
                + "your dock. It is the full catalog minus the apps in Overrides. With "
                + "stale-while-revalidate it should be a cache hit (<1 ms); SLOW means the pane "
                + "waited."
        }
        if name.hasPrefix("background refresh") {
            return "Refreshes the catalog after a stale read. The Other Apps section is "
                + "already visible; this runs in the background and is not part of the click."
        }
        if name.hasPrefix("app icons task total") {
            return "The whole App Icons data task: dock rows, theme map, folders and the "
                + "Other Apps catalog. ~20 ms when the catalog is cached."
        }
        if name.hasPrefix("spotlight ") {
            return "Reads Spotlight metadata for every installed app bundle (background). "
                + "This feeds the catalog after a refresh or at launch."
        }
        if name.hasPrefix("normalize ") {
            return "Filters, enriches and dedupes the scan into the catalog (background). "
                + "Shows how many candidates became how many apps."
        }
        return "Timing reported by DockyLog."
    }
}

struct PerformanceHUDView: View {
    @Bindable var model: PerformanceHUDModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            if model.rows.isEmpty {
                ContentUnavailableView(
                    "No measurements yet",
                    systemImage: "stopwatch",
                    description: Text("Open Settings or the App Icons pane and this fills in.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(model.orderedRows) { row in
                            rowView(row)
                        }
                    }
                    .padding(12)
                }
            }
            Divider()
            footer
        }
        .frame(width: 460, height: 560)
        .background(.regularMaterial)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Performance — live").font(.headline)
                Spacer()
                Button("Clear") { model.clear() }
                    .buttonStyle(.link)
            }
            Text(
                "Click → usable = menu action until the window accepts input. "
                    + "Pane = sidebar selection until the view is installed. "
                    + "Catalog = all installed apps; Other Apps = the catalog minus your dock. "
                    + "Refreshes and scans are background work."
            )
            .font(.caption)
            .foregroundStyle(.secondary)
            Text(
                "Red = SLOW (≥50 ms) on the click path · gray = background work "
                    + "you do not wait for"
            )
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
        .padding(12)
    }

    private func rowView(_ row: PerformanceHUDModel.Row) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(row.label)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(String(format: "%.2f ms", row.milliseconds))
                    .font(.system(.body, design: .monospaced).weight(.semibold))
                    .foregroundStyle(color(for: row))
                if row.isBackground {
                    Text("BG")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                } else if row.isSlow {
                    Text("SLOW")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.red)
                }
            }
            Text(row.explanation)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("\(row.id) · \(row.updates) measurement\(row.updates == 1 ? "" : "s")")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .padding(10)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
    }

    private var footer: some View {
        Text("Toggle in Settings → Debug → Performance HUD.")
            .font(.caption2)
            .foregroundStyle(.secondary)
            .padding(10)
    }

    private func color(for row: PerformanceHUDModel.Row) -> Color {
        if row.isBackground { return .secondary }
        return row.isSlow ? .red : .green
    }
}

@MainActor
final class PerformanceHUDController {
    static let shared = PerformanceHUDController()

    private let model = PerformanceHUDModel()
    private var panel: NSPanel?
    private var hostingController: NSHostingController<PerformanceHUDView>?

    private init() {
        DockyLog.measurementSink = { [weak self] measurement in
            Task { @MainActor [weak self] in
                self?.model.ingest(measurement)
            }
        }
    }

    var isVisible: Bool {
        panel?.isVisible == true
    }

    func setVisible(_ visible: Bool) {
        if visible {
            show()
        } else {
            hide()
        }
    }

    func show() {
        if panel == nil {
            panel = makePanel()
        }
        position()
        panel?.orderFrontRegardless()

        #if DEBUG
        // Documentation/probe hook: render the panel itself to a PNG without
        // needing Screen Recording permission for the terminal.
        if let path = ProcessInfo.processInfo.environment["DOCKY_HUD_SNAPSHOT"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 14) { [weak self] in
                self?.writeSnapshot(to: path)
            }
        }
        #endif
    }

    #if DEBUG
    private func writeSnapshot(to path: String) {
        guard let view = panel?.contentView,
              let representation = view.bitmapImageRepForCachingDisplay(in: view.bounds)
        else { return }
        view.cacheDisplay(in: view.bounds, to: representation)
        guard let data = representation.representation(using: .png, properties: [:]) else {
            return
        }
        try? data.write(to: URL(fileURLWithPath: path))
    }
    #endif

    func hide() {
        panel?.orderOut(nil)
    }

    func clear() {
        model.clear()
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 560),
            styleMask: [.titled, .closable, .utilityWindow, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.title = "Performance"
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        // Use contentView, not contentViewController: a hosting controller
        // makes the panel adopt the SwiftUI view's fitting size, which is 0
        // before layout, collapsing it to a 0x24 title-bar strip.
        let hosting = NSHostingController(rootView: PerformanceHUDView(model: model))
        hosting.view.frame = NSRect(x: 0, y: 0, width: 460, height: 560)
        hosting.view.autoresizingMask = [.width, .height]
        hostingController = hosting
        panel.contentView = hosting.view
        panel.setContentSize(NSSize(width: 460, height: 560))
        return panel
    }

    private func position() {
        guard let panel else { return }

        // Follow the pointer: the panel should appear on the display the user
        // is working on, not on whichever screen happens to be "main".
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        guard let screen else { return }

        let visible = screen.visibleFrame
        var size = panel.frame.size
        if size.width < 100 || size.height < 100 {
            size = NSSize(width: 460, height: 560)
        }
        let margin: CGFloat = 16

        // Top-right, clamped so the whole panel is always inside the visible
        // area. Without the clamp a small or rearranged display can leave the
        // panel partly off-screen.
        let origin = NSPoint(
            x: max(visible.minX + margin, visible.maxX - size.width - margin),
            y: max(visible.minY + margin, visible.maxY - size.height - margin)
        )
        panel.setFrameOrigin(origin)

        // Diagnostics for screenshots and bug reports.
        let screenIndex = (NSScreen.screens.firstIndex { $0 === screen } ?? 0) + 1
        let defaults = UserDefaults.standard
        defaults.set("\(panel.frame)", forKey: "docky.perfHUD.lastFrame")
        defaults.set("\(visible)", forKey: "docky.perfHUD.visibleFrame")
        defaults.set("\(screen.frame)", forKey: "docky.perfHUD.screenFrame")
        defaults.set(screenIndex, forKey: "docky.perfHUD.screenIndex")
    }
}
