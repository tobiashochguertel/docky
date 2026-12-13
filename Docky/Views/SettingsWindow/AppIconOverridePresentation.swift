//
//  AppIconOverridePresentation.swift
//  Docky
//
//  Presentation state for one icon override row. Extracted from the views so
//  the label and padding rules can be verified headlessly.
//

import Foundation

struct AppIconOverridePresentation: Equatable {
    /// Whether a row offers Clear and the padding control.
    let hasOverride: Bool
    /// File name of the chosen image, when one is recorded.
    let overrideName: String?
    /// Padding shown as a whole percentage, clamped to 0–50 %.
    let paddingPercent: Int

    init(override: AppIconOverride?) {
        hasOverride = override != nil

        let iconPath = override?.iconPath ?? ""
        overrideName = iconPath.isEmpty
            ? nil
            : URL(fileURLWithPath: iconPath).lastPathComponent

        let fraction = min(max(override?.paddingFraction ?? 0, 0), 0.5)
        paddingPercent = Int((fraction * 100).rounded())
    }
}
