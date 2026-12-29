//
//  DebugSettingsView.swift
//  Docky
//

import AppKit
import SwiftUI

struct DebugSettingsView: View {
    @Bindable private var preferences = DockyPreferences.shared
    @State private var loggingEnabled = DockyDebugLogging.isEnabled
    @State private var isRecordingShortcut = false
    @AppStorage(DockyLog.pathLevelsKey) private var logPathLevels = ""
    @AppStorage("docky.perfHUD") private var showsPerformanceHUD = false
    @Bindable private var recording = PerformanceRecordingService.shared
    @State private var nextGestureArea: PerformanceArea = .dock

    var body: some View {
        Form {
            Section("Logging") {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("Write Debug Log File", isOn: $loggingEnabled)
                        .font(.headline)
                        .onChange(of: loggingEnabled) { enabled in
                            DockyDebugLogging.isEnabled = enabled
                        }

                    Text("Appends diagnostics to ~/Library/Logs/Docky/docky-debug.log, including per-tile geometry whenever the dock layout changes. Takes effect immediately, no restart needed.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    TextField(
                        "Path levels",
                        text: $logPathLevels,
                        prompt: Text("compositor=debug, workspace=off")
                    )
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.body, design: .monospaced))

                    Text("Optional per-component overrides as path=level. A path matches itself and its subtrees; the most specific match wins. Example: compositor=debug enables GPU, blur and window-server measurements while the global log level stays off.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack {
                        Button("Reveal in Finder") {
                            DockyDebugService.shared.revealInFinder()
                        }

                        Button("Clear Log", role: .destructive) {
                            DockyDebugService.shared.clearLog()
                        }
                    }
                }
                .padding(.vertical, 4)
            }

            Section("Performance Inspector") {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("Show Performance Inspector", isOn: $showsPerformanceHUD)
                        .font(.headline)
                        .onChange(of: showsPerformanceHUD) { enabled in
                            PerformanceHUDController.shared.setVisible(enabled)
                        }

                    Text("A floating, non-activating window with one report per Settings action: sidebar, stacked foreground timeline, background lane and steps. Red = SLOW (≥50 ms) on the foreground lane.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack {
                        Button("Show Now") {
                            PerformanceHUDController.shared.show()
                        }
                        Button("Clear Reports") {
                            PerformanceHUDController.shared.clear()
                        }
                        Button("Reveal Report Data") {
                            NSWorkspace.shared.activateFileViewerSelecting([
                                PerformanceReportPersistence.fileURL,
                            ])
                        }
                    }
                }
                .padding(.vertical, 4)
            }

            Section("Dock Performance") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Record dock, folder and display actions as reports. Off by default; Settings reports stay on. Environment override: DOCKY_PERF_AREA=dock,folder,display.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    Toggle("Record Dock gestures (reveal, hide, layout)", isOn: $recording.recordsDock)
                    Toggle("Record Folder opens and reorders", isOn: $recording.recordsFolders)
                    Toggle("Record Display reconfigurations", isOn: $recording.recordsDisplays)

                    HStack {
                        Picker("Next gesture area", selection: $nextGestureArea) {
                            ForEach([PerformanceArea.dock, .folder, .display]) { area in
                                Text(area.title).tag(area)
                            }
                        }
                        .frame(maxWidth: 220)

                        Button(recording.isArmed ? "Armed — Record Next Gesture" : "Record Next Gesture") {
                            recording.armNextGesture(nextGestureArea)
                        }
                        .disabled(recording.isArmed)

                        Button("Clear Dock Reports", role: .destructive) {
                            PerformanceReportStore.shared.clearReports(in: [.dock, .folder, .display, .launch])
                        }
                    }
                }
                .padding(.vertical, 4)
            }

            Section("Layout Overlay") {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("Show Technical Overlay", isOn: $preferences.showsLayoutOverlay)
                        .font(.headline)

                    Text("Paints a blue tile frame, green icon bounds, and yellow label bounds with a baseline guide over every dock tile, plus a metric readout. Updates live.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    ShortcutRecorderControl(
                        shortcut: preferences.debugOverlayShortcut,
                        isRecording: $isRecordingShortcut,
                        resetShortcut: KeyboardShortcut(keyCode: 2, modifierFlags: [.command, .option])
                    ) { shortcut in
                        preferences.debugOverlayShortcut = shortcut
                    }

                    Text("Global shortcut that toggles the overlay from anywhere, even while Docky's panel never holds keyboard focus. Clear it to disable the hotkey.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 4)
            }
        }
        .formStyle(.grouped)
        .onAppear {
            loggingEnabled = DockyDebugLogging.isEnabled
            if showsPerformanceHUD {
                PerformanceHUDController.shared.show()
            }
        }
    }
}
