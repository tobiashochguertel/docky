//
//  PerformanceInspectorView.swift
//  Docky
//
//  The Performance Inspector: a reports sidebar, one report detail with a
//  stacked foreground timeline, a separate background lane, the steps table
//  and a glossary. Rendered from PerformanceReportStore only.
//

import AppKit
import SwiftUI

struct PerformanceInspectorView: View {
    @Bindable var store: PerformanceReportStore
    @State private var areaFilter: PerformanceArea?

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            Group {
                if let report = displayedReport {
                    ReportDetailView(report: report)
                } else {
                    ContentUnavailableView(
                        "No reports yet",
                        systemImage: "stopwatch",
                        description: Text("Open Settings or switch a pane; each action creates a report.")
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background {
            // A full-window material makes WindowServer re-blur everything
            // behind the floating inspector whenever the user works behind
            // it. Keep the material only when glass is enabled; with glass
            // disabled the inspector is a solid window with no backdrop cost.
            if DockyPreferences.shared.effectiveDisablesGlassLook {
                Color(nsColor: .windowBackgroundColor)
            } else {
                Rectangle().fill(.regularMaterial)
            }
        }
    }

    private var filteredReports: [PerformanceReport] {
        store.reports(in: areaFilter)
    }

    private var displayedReport: PerformanceReport? {
        if let selected = store.selectedReport, areaFilter == nil || selected.area == areaFilter {
            return selected
        }
        return filteredReports.first
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("REPORTS")
                .font(.system(size: 9.5, weight: .semibold))
                .tracking(1.3)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 14)
                .padding(.top, 16)
                .padding(.bottom, 6)

            areaFilterPicker
                .padding(.horizontal, 10)
                .padding(.bottom, 6)

            if filteredReports.isEmpty {
                Text("No reports yet")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 14)
                    .padding(.top, 4)
                Spacer(minLength: 0)
            } else {
                List(selection: $store.selectedID) {
                    ForEach(filteredReports) { report in
                        reportRow(report)
                            .tag(report.id)
                    }
                }
                .listStyle(.sidebar)
            }

            Divider()
            Button("Clear") {
                store.clear()
            }
            .buttonStyle(.link)
            .font(.system(size: 10.5))
            .padding(10)
        }
        .frame(width: 190)
    }

    private var areaFilterPicker: some View {
        Picker("Area", selection: $areaFilter) {
            Text("All areas").tag(Optional<PerformanceArea>.none)
            ForEach(PerformanceArea.allCases) { area in
                Text(area.title).tag(Optional(area))
            }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .font(.system(size: 10.5))
        .onChange(of: areaFilter) { filter in
            if let selected = store.selectedReport, filter == nil || selected.area == filter {
                return
            }
            if let first = store.reports(in: filter).first {
                store.select(first.id)
            }
        }
    }

    private func reportRow(_ report: PerformanceReport) -> some View {
        HStack(spacing: 5) {
            Circle()
                .fill(stateColor(report.state))
                .frame(width: 5, height: 5)
            Text(PerformanceFormat.clock(report.startedAt))
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundStyle(.secondary)
            Text(report.title)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
            Spacer(minLength: 0)
            if report.area != .settings {
                Text(report.area.title.lowercased())
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(.quaternary.opacity(0.6)))
            }
        }
        .padding(.vertical, 2)
    }

    private func stateColor(_ state: PerformanceReportState) -> Color {
        switch state {
        case .running: .orange
        case .complete: .green
        case .failed: .red
        }
    }
}

// MARK: - Detail

private struct ReportDetailView: View {
    let report: PerformanceReport

    @State private var hoveredStepID: UUID?
    @State private var glossaryPresented = false

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(report.title)
                        .font(.system(size: 24, weight: .bold))
                    Text(report.context)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .padding(.top, 4)

                    chips
                        .padding(.top, 10)

                    if report.state == .failed {
                        failedState
                    } else {
                        Text(report.summary)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 10)

                        sectionLabel("Foreground · what you waited for")
                        if report.steps.isEmpty {
                            Text("No foreground steps recorded.")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.tertiary)
                                .padding(.vertical, 4)
                        } else {
                            StackedTimelineView(report: report, hoveredStepID: $hoveredStepID)
                                .zIndex(hoveredStepID == nil ? 0 : 10)
                        }

                        if !report.background.isEmpty {
                            sectionLabel("Background · not part of the click")
                            backgroundLanes
                        }

                        if !report.steps.isEmpty {
                            sectionLabel("Steps")
                            StepsTableView(steps: report.steps, report: report)
                        }
                    }
                }
                .padding(.horizontal, 22)
                .padding(.top, 18)
                .padding(.bottom, 12)
            }

            Divider()
            footer
                .padding(.horizontal, 22)
                .padding(.vertical, 10)
        }
        #if DEBUG
        .onAppear {
            guard let wanted = ProcessInfo.processInfo.environment["DOCKY_INSPECTOR_HOVER"]
            else { return }
            hoveredStepID = report.steps.first {
                $0.name.localizedCaseInsensitiveContains(wanted)
            }?.id
        }
        #endif
    }

    private var chips: some View {
        HStack(spacing: 8) {
            ReportChip(label: "Started", value: PerformanceFormat.timestamp(report.startedAt))
            ReportChip(label: "Total", value: PerformanceFormat.duration(totalMilliseconds))
            if report.area != .settings {
                ReportChip(label: "Area", value: report.area.title)
            }
            if let budget = report.budget {
                ReportChip(
                    label: "Budget",
                    value: "\(budget.label) · \(PerformanceFormat.milliseconds(budget.milliseconds))"
                )
            }
            StatusChip(state: report.state)
        }
    }

    private var totalMilliseconds: Double {
        max(
            report.totalMilliseconds,
            report.steps.map { $0.end.timeIntervalSince(report.startedAt) * 1_000 }.max() ?? 0
        )
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 9.5, weight: .semibold))
            .tracking(1.3)
            .foregroundStyle(.secondary)
            .padding(.top, 18)
            .padding(.bottom, 8)
    }

    private var failedState: some View {
        VStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 28))
                .foregroundStyle(.red)
            Text("Report failed")
                .font(.system(size: 16, weight: .semibold))
            Text(
                "The Settings window did not accept input and its first pane did not install within "
                    + "\(PerformanceFormat.duration(report.totalMilliseconds))."
            )
            .font(.system(size: 11.5))
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 360)

            HStack(spacing: 8) {
                Button("Try again") {
                    (NSApp.delegate as? AppDelegate)?.retrySettingsReport()
                }
                .buttonStyle(.borderedProminent)

                Button("Copy details") {
                    copyDetails()
                }
                .buttonStyle(.bordered)
            }
            .controlSize(.small)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 48)
    }

    private func copyDetails() {
        var lines = [
            "\(report.title) — \(report.state.rawValue.capitalized)",
            report.context,
            "Total: \(PerformanceFormat.duration(report.totalMilliseconds))",
        ]
        for step in report.steps {
            lines.append(
                "\(step.index). \(step.name)  \(PerformanceFormat.milliseconds(step.durationMilliseconds))"
                    + "  \(PerformanceFormat.timestamp(step.start)) → \(PerformanceFormat.timestamp(step.end))"
            )
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
    }

    private var backgroundLanes: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(report.background) { step in
                VStack(alignment: .leading, spacing: 4) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 5)
                            .fill(.quaternary)
                            .frame(height: 24)
                        HStack(spacing: 6) {
                            Text(step.name)
                                .font(.system(size: 10.5))
                            Text(PerformanceFormat.duration(step.durationMilliseconds))
                                .font(.system(size: 10.5, design: .monospaced))
                            Spacer()
                            Text("separate scale")
                                .font(.system(size: 9))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 10)
                    }
                    Text("Cause: \(step.cause ?? "—")")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var footer: some View {
        HStack(alignment: .bottom, spacing: 12) {
            Text("Hover a bar for its definition and exact start/end.")
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)

            Spacer(minLength: 8)

            HStack(spacing: 8) {
                legendDot(.blue, "foreground")
                legendDot(.secondary, "background")
                Button("Glossary") {
                    glossaryPresented = true
                }
                .buttonStyle(.link)
                .font(.system(size: 10))
                .popover(isPresented: $glossaryPresented, arrowEdge: .bottom) {
                    GlossaryView()
                }
            }
        }
    }

    private func legendDot(_ color: Color, _ label: String) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(color)
                .frame(width: 8, height: 8)
            Text(label)
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Timeline

/// Pure geometry for the stacked timeline. Kept out of the view so exact
/// offsets and widths can be tested without rendering.
enum PerformanceTimelineGeometry {
    static func frame(
        for step: PerformanceStep,
        reportStartedAt: Date,
        totalMilliseconds: Double,
        availableWidth: Double
    ) -> (x: Double, width: Double) {
        let total = max(totalMilliseconds, 1)
        let x = step.start.timeIntervalSince(reportStartedAt) * 1_000 / total * availableWidth
        let rawWidth = step.durationMilliseconds / total * availableWidth
        return (x, min(max(2, rawWidth), max(2, availableWidth - x)))
    }
}

private struct StackedTimelineView: View {
    let report: PerformanceReport
    @Binding var hoveredStepID: UUID?

    private var total: Double {
        max(
            report.totalMilliseconds,
            report.steps.map { $0.end.timeIntervalSince(report.startedAt) * 1_000 }.max() ?? 0,
            1
        )
    }

    private static let nameWidth: Double = 132
    private static let durationWidth: Double = 62
    private static let columnSpacing: Double = 10

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .topLeading) {
                VStack(spacing: 2) {
                    ForEach(report.steps) { step in
                        row(step)
                        if let series = step.series {
                            seriesRow(series, step: step)
                        }
                    }
                }

                if let budget = report.budget {
                    budgetLine(budget, availableWidth: proxy.size.width, height: proxy.size.height)
                }
            }
        }
        .frame(height: timelineHeight)
    }

    private var timelineHeight: Double {
        var height: Double = 0
        for step in report.steps {
            height += 22 + 2
            if step.series != nil {
                height += 18 + 2
            }
        }
        return max(height, 22)
    }

    @ViewBuilder
    private func budgetLine(_ budget: PerformanceBudget, availableWidth: Double, height: Double) -> some View {
        let timelineWidth = max(
            0,
            availableWidth - Self.nameWidth - Self.durationWidth - Self.columnSpacing * 2
        )
        let xOffset = Self.nameWidth + Self.columnSpacing
            + min(max(0, budget.milliseconds / total), 1) * timelineWidth
        let atRightEdge = xOffset > availableWidth - 60
        Path { path in
            path.move(to: CGPoint(x: xOffset, y: 0))
            path.addLine(to: CGPoint(x: xOffset, y: height))
        }
        .stroke(
            Color.orange.opacity(0.85),
            style: StrokeStyle(lineWidth: 1, dash: [3, 3])
        )
        .allowsHitTesting(false)
        Text("\(budget.label) \(PerformanceFormat.milliseconds(budget.milliseconds))")
            .font(.system(size: 8, weight: .medium, design: .monospaced))
            .foregroundStyle(.orange)
            .padding(.horizontal, 3)
            .background(Color(nsColor: .windowBackgroundColor).opacity(0.8))
            .offset(x: atRightEdge ? max(0, xOffset - 120) : xOffset + 3, y: 0)
            .allowsHitTesting(false)
    }

    private func seriesRow(_ series: PerformanceSeries, step: PerformanceStep) -> some View {
        HStack(spacing: 10) {
            Text("n=\(series.count) · min \(PerformanceFormat.milliseconds(series.min)) · p50 \(PerformanceFormat.milliseconds(series.p50)) · p95 \(PerformanceFormat.milliseconds(series.p95)) · max \(PerformanceFormat.milliseconds(series.max))")
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundStyle(report.exceedsBudget(step) ? .red : .secondary)
                .lineLimit(1)
                .padding(.leading, Self.nameWidth + Self.columnSpacing + CGFloat(step.depth) * 10)
            Spacer(minLength: 0)
        }
        .frame(height: 18)
    }

    private func row(_ step: PerformanceStep) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: 4) {
                if step.depth > 0 {
                    Image(systemName: "arrow.turn.down.right")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                Text(step.name)
                    .font(.system(size: 11.5, weight: .medium))
                    .lineLimit(1)
                if report.exceedsBudget(step) {
                    SlowTag()
                }
            }
            .padding(.leading, CGFloat(step.depth) * 10)
            .frame(width: Self.nameWidth, alignment: .leading)

            GeometryReader { geometry in
                let frame = PerformanceTimelineGeometry.frame(
                    for: step,
                    reportStartedAt: report.startedAt,
                    totalMilliseconds: total,
                    availableWidth: geometry.size.width
                )
                let x = frame.x
                ZStack(alignment: .topLeading) {
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(.quaternary)
                        RoundedRectangle(cornerRadius: 3)
                            .fill(color(step))
                            .frame(width: frame.width)
                            .offset(x: x)
                    }

                    if hoveredStepID == step.id {
                        StepHoverCard(step: step)
                            .offset(
                                x: min(max(0, x), max(0, geometry.size.width - 300)),
                                y: 22
                            )
                            .transition(.opacity)
                            .zIndex(10)
                    }
                }
            }
            .frame(height: 12)

            Text(PerformanceFormat.milliseconds(step.durationMilliseconds))
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(report.exceedsBudget(step) ? .red : .secondary)
                .frame(width: Self.durationWidth, alignment: .trailing)
        }
        .frame(height: 22)
        .zIndex(hoveredStepID == step.id ? 10 : 0)
        .contentShape(Rectangle())
        .onHover { hovering in
            if hovering {
                hoveredStepID = step.id
            } else if hoveredStepID == step.id {
                hoveredStepID = nil
            }
        }
    }

    private func color(_ step: PerformanceStep) -> Color {
        if report.exceedsBudget(step) { return .red }
        if step.durationMilliseconds == 0 { return .secondary }
        switch step.lane {
        case .pointer: return .pink
        case .layout: return .teal
        case .icons: return .orange
        case .animation: return .purple
        case .workspace: return .green
        case .ax: return .indigo
        case .background: return .secondary
        case .foreground:
            // Preserve the shipped Settings colours for the flat Settings
            // reports; dock/folder reports carry an explicit lane instead.
            let name = step.name.lowercased()
            if name.contains("shown") { return .blue.opacity(0.6) }
            if name.contains("ready") { return .blue }
            if name.contains("installed") || name.contains("appear") { return .purple }
            return .blue
        }
    }
}

// MARK: - Steps table

private struct StepsTableView: View {
    let steps: [PerformanceStep]
    let report: PerformanceReport

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ForEach(Array(steps.enumerated()), id: \.element.id) { index, step in
                row(step)
                if index < steps.count - 1 {
                    Divider()
                }
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 7)
                .fill(.quaternary.opacity(0.15))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7)
                .stroke(.quaternary)
        )
        .clipShape(RoundedRectangle(cornerRadius: 7))
    }

    private var header: some View {
        HStack(spacing: 10) {
            cell("#", width: 20, alignment: .leading)
            cell("STEP", alignment: .leading)
            cell("START", width: 82, alignment: .leading)
            cell("DURATION", width: 62, alignment: .trailing)
            cell("END", width: 82, alignment: .leading)
            cell("LANE", width: 30, alignment: .leading)
        }
        .font(.system(size: 8.5, weight: .semibold))
        .tracking(1.0)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(.quaternary.opacity(0.25))
    }

    private func row(_ step: PerformanceStep) -> some View {
        HStack(spacing: 10) {
            Text("\(step.index)")
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 20, alignment: .leading)
            Text(step.name)
                .font(.system(size: 10.5, weight: .medium))
                .padding(.leading, CGFloat(step.depth) * 10)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(PerformanceFormat.timestamp(step.start))
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 82, alignment: .leading)
            Text(PerformanceFormat.milliseconds(step.durationMilliseconds))
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(report.exceedsBudget(step) ? .red : .secondary)
                .frame(width: 62, alignment: .trailing)
            Text(PerformanceFormat.timestamp(step.end))
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 82, alignment: .leading)
            Text(step.lane.shortLabel)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(step.lane == .background ? Color.secondary : Color.blue)
                .frame(width: 30, alignment: .leading)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
    }

    @ViewBuilder
    private func cell(
        _ text: String,
        width: CGFloat? = nil,
        alignment: Alignment
    ) -> some View {
        if let width {
            Text(text).frame(width: width, alignment: alignment)
        } else {
            Text(text).frame(maxWidth: .infinity, alignment: alignment)
        }
    }
}

// MARK: - Small parts

private struct ReportChip: View {
    let label: String
    let value: String

    var body: some View {
        HStack(spacing: 5) {
            Text(label)
                .foregroundStyle(.secondary)
            Text(value)
        }
        .font(.system(size: 10.5))
        .padding(.horizontal, 10)
        .frame(height: 24)
        .overlay(Capsule().stroke(.quaternary))
    }
}

private struct StatusChip: View {
    let state: PerformanceReportState

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            Text(label)
        }
        .font(.system(size: 10.5))
        .foregroundStyle(color)
        .padding(.horizontal, 10)
        .frame(height: 24)
        .background(Capsule().fill(color.opacity(0.10)))
        .overlay(Capsule().stroke(color.opacity(0.25)))
    }

    private var color: Color {
        switch state {
        case .running: .orange
        case .complete: .green
        case .failed: .red
        }
    }

    private var label: String {
        switch state {
        case .running: "Running"
        case .complete: "Complete"
        case .failed: "Failed"
        }
    }
}

private struct StepHoverCard: View {
    let step: PerformanceStep

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(step.name)
                .font(.system(size: 11, weight: .semibold))
            Text(
                "\(PerformanceFormat.milliseconds(step.durationMilliseconds)) · "
                    + "\(PerformanceFormat.timestamp(step.start)) → "
                    + "\(PerformanceFormat.timestamp(step.end))"
            )
            .font(.system(size: 9.5, design: .monospaced))
            .foregroundStyle(.secondary)
            Text(step.definition)
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(9)
        .frame(width: 300, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color(nsColor: .windowBackgroundColor))
        )
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(.quaternary))
        .shadow(color: .black.opacity(0.30), radius: 8, y: 4)
    }
}

private struct SlowTag: View {
    var body: some View {
        Text("SLOW")
            .font(.system(size: 7.5, weight: .bold))
            .tracking(0.4)
            .foregroundStyle(.red)
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .background(Capsule().fill(.red.opacity(0.12)))
            .overlay(Capsule().stroke(.red.opacity(0.25)))
    }
}

private struct GlossaryView: View {
    private let terms: [(String, String)] = [
        ("Report", "One action, from its trigger until the result is usable."),
        ("Foreground", "Work the user waits for; drawn as normal bars."),
        ("Background", "Work that continues outside the click; drawn on a separate lane."),
        ("Window ready", "The Settings window accepts keyboard input."),
        ("Prewarm", "The Settings controller built before the first click."),
        ("Catalog", "The full normalized list of installed apps discovered through Spotlight."),
        ("Other Apps", "The catalog minus the apps in your dock."),
        ("SLOW", "A foreground step at or above 50 ms."),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("GLOSSARY")
                .font(.system(size: 9, weight: .semibold))
                .tracking(1.2)
                .foregroundStyle(.secondary)

            ForEach(Array(terms.enumerated()), id: \.offset) { item in
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.element.0)
                        .font(.system(size: 11, weight: .semibold))
                    Text(item.element.1)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(14)
        .frame(width: 320)
    }
}

// MARK: - Formatting

@MainActor
enum PerformanceFormat {
    private static let clockFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    private static let timestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()

    private static let millisecondFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 2
        return formatter
    }()

    static func milliseconds(_ value: Double) -> String {
        "\(millisecondFormatter.string(from: NSNumber(value: value)) ?? "0") ms"
    }

    static func wholeMilliseconds(_ value: Double) -> String {
        String(format: "%.0f ms", value)
    }

    static func duration(_ value: Double) -> String {
        if value >= 1_000 {
            return String(format: "%.2f s", value / 1_000)
        }
        return milliseconds(value)
    }

    static func clock(_ date: Date) -> String {
        clockFormatter.string(from: date)
    }

    static func timestamp(_ date: Date) -> String {
        timestampFormatter.string(from: date)
    }
}
