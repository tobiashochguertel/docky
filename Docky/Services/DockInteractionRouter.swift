//
//  DockInteractionRouter.swift
//  Docky
//
//  Picks the panel an overlay should anchor to. In `.allDisplays` that is the
//  visible panel under the pointer; every other mode has one panel, the
//  overlay owner.
//

import CoreGraphics

struct DockPanelCandidate: Equatable {
    let frame: CGRect
    let isVisible: Bool
    let ownsOverlays: Bool
}

enum DockInteractionRouter {
    /// Index into `candidates` for the panel that should host an overlay.
    static func pick(
        point: CGPoint,
        candidates: [DockPanelCandidate],
        allDisplays: Bool
    ) -> Int? {
        guard !candidates.isEmpty else { return nil }
        guard allDisplays else {
            return candidates.firstIndex { $0.ownsOverlays } ?? 0
        }
        return candidates.firstIndex { $0.isVisible && $0.frame.contains(point) }
            ?? candidates.firstIndex { $0.ownsOverlays }
            ?? 0
    }
}
