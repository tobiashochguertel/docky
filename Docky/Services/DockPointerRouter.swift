//
//  DockPointerRouter.swift
//  Docky
//
//  One set of global/local pointer monitors for every dock panel. Before this,
//  each panel installed its own monitors for reveal and screen-change events,
//  so `.allDisplays` with autohide multiplied the system-wide monitors by the
//  number of displays.
//

import AppKit

@MainActor
final class DockPointerRouter {
    static let shared = DockPointerRouter()

    enum Channel: Hashable {
        case reveal
        case screenChange
    }

    private struct Registration {
        weak var panel: MainWindow?
        let mask: NSEvent.EventTypeMask
        let handler: (NSEvent) -> Void
    }

    private let installsMonitors: Bool
    private var registrations: [ObjectIdentifier: [Channel: Registration]] = [:]
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private(set) var currentMask: NSEvent.EventTypeMask = []

    init(installsMonitors: Bool = true) {
        self.installsMonitors = installsMonitors
    }

    /// Replaces one channel's interest for a panel. An empty mask removes it.
    func setMask(
        _ mask: NSEvent.EventTypeMask,
        channel: Channel,
        for panel: MainWindow,
        handler: @escaping (NSEvent) -> Void
    ) {
        let key = ObjectIdentifier(panel)
        if mask.isEmpty {
            registrations[key]?[channel] = nil
            if registrations[key]?.isEmpty == true {
                registrations[key] = nil
            }
        } else {
            registrations[key, default: [:]][channel] = Registration(
                panel: panel,
                mask: mask,
                handler: handler
            )
        }
        rebuild()
    }

    func remove(_ panel: MainWindow) {
        registrations[ObjectIdentifier(panel)] = nil
        rebuild()
    }

    /// Delivers an event to every live registration whose mask contains its
    /// type. Exposed for tests; the monitors call this on the main thread.
    func dispatch(_ event: NSEvent) {
        let snapshot = registrations.values.flatMap(\.values)
        for registration in snapshot {
            guard registration.panel != nil else { continue }
            guard registration.mask.contains(Self.mask(for: event.type)) else { continue }
            registration.handler(event)
        }
    }

    /// `NSEvent.EventTypeMask` stores one bit per event type.
    private static func mask(for type: NSEvent.EventType) -> NSEvent.EventTypeMask {
        NSEvent.EventTypeMask(rawValue: 1 << UInt64(type.rawValue))
    }

    private func rebuild() {
        pruneDeadPanels()
        let union = registrations.values
            .flatMap(\.values)
            .reduce(NSEvent.EventTypeMask()) { $0.union($1.mask) }
        guard installsMonitors else {
            currentMask = union
            return
        }
        guard union != currentMask else { return }

        removeMonitors()
        currentMask = union
        guard !union.isEmpty else { return }

        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: union) { [weak self] event in
            self?.dispatch(event)
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: union) { [weak self] event in
            self?.dispatch(event)
            return event
        }
    }

    private func pruneDeadPanels() {
        for (key, channels) in registrations where channels.values.allSatisfy({ $0.panel == nil }) {
            registrations[key] = nil
        }
    }

    private func removeMonitors() {
        if let globalMonitor {
            NSEvent.removeMonitor(globalMonitor)
        }
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
        }
        globalMonitor = nil
        localMonitor = nil
    }
}
