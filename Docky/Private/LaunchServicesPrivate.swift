//
//  LaunchServicesPrivate.swift
//  Docky
//
//  LaunchServices SPI, the same calls `lsappinfo` uses. Not for App Store submission without review.
//
//  Resolved through `dlopen`/`dlsym`, mirroring `CGSPrivate.swift`, rather
//  than `@_silgen_name`. A `@_silgen_name` binding is a hard undefined
//  reference: if a future macOS removes or renames either symbol, dyld stops
//  the app at launch. With the optional function table below, a missing
//  symbol simply makes `DockBadgeService` fall back to the Dock
//  accessibility reader.
//

import CoreFoundation
import Darwin
import Foundation

enum LaunchServicesPrivate {
    /// `kLSDefaultSessionID`: the current login session.
    nonisolated static let defaultSessionID: Int32 = -2

    private nonisolated static let frameworkPath =
        "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/LaunchServices"

    // `_LSASNCreateWithPid` and `_LSCopyApplicationInformationItem` follow the
    // CoreFoundation Create/Copy rule: the caller owns the returned reference,
    // so the wrappers consume it with `takeRetainedValue()`.
    typealias ASNCreateWithPid = @convention(c) (CFAllocator?, pid_t) -> Unmanaged<CFTypeRef>?
    typealias CopyApplicationInformationItem =
        @convention(c) (Int32, CFTypeRef, CFString) -> Unmanaged<CFTypeRef>?

    struct Functions {
        let asnCreateWithPid: ASNCreateWithPid
        let copyApplicationInformationItem: CopyApplicationInformationItem
    }

    /// Non-nil only when both symbols resolved. A `static let` runs its
    /// initializer once, thread-safely, so the detached badge read can use
    /// this from any thread.
    nonisolated static let functions: Functions? = loadFunctions()

    nonisolated static var isAvailable: Bool { functions != nil }

    private nonisolated static func loadFunctions() -> Functions? {
        // The handle is intentionally never closed: the function pointers stay
        // valid only while the image is loaded, and the process needs them for
        // its lifetime.
        guard let handle = dlopen(frameworkPath, RTLD_LAZY),
              let asn = dlsym(handle, "_LSASNCreateWithPid"),
              let info = dlsym(handle, "_LSCopyApplicationInformationItem")
        else { return nil }

        return Functions(
            asnCreateWithPid: unsafeBitCast(asn, to: ASNCreateWithPid.self),
            copyApplicationInformationItem: unsafeBitCast(info, to: CopyApplicationInformationItem.self)
        )
    }
}

// MARK: - StatusLabel payload

/// Parses the `StatusLabel` LaunchServices payload into a badge string.
///
/// The live value is `["label": <string>]`; the string bridges from
/// `NSTaggedPointerString` / `__NSCFString`, and numeric badges are **not**
/// `NSNumber`. Empty or whitespace-only labels mean "no badge".
///
/// Kept free of the function table so `DockyTests` covers the payload shape
/// without polling a live badged app.
func dockBadgeLabel(fromStatusLabelPayload payload: Any?) -> String? {
    guard let info = payload as? [String: Any],
          let label = info["label"] as? String
    else { return nil }
    let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? nil : trimmed
}
