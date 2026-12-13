//
//  SigningIdentityGuard.swift
//  Docky
//
//  A build that is signed differently from the installed app still shares its
//  bundle identifier, so macOS can create or evaluate TCC rows for it. Running
//  such a build and granting Accessibility would bind the grant to the wrong
//  code requirement. Install paths are already guarded; this closes the gap
//  for a build that merely runs (for example an Xcode Run).
//

import Foundation
import Security

enum SigningIdentityGuard {
    static let installedAppURL = URL(fileURLWithPath: "/Applications/Docky.app")

    /// Deliberate escape hatch for developing AX features from an Xcode build.
    /// Exported in the scheme or shell, it must be set before launch.
    static let allowForeignSignedAccessibility =
        ProcessInfo.processInfo.environment["DOCKY_ALLOW_FOREIGN_SIGNED_AX"] == "1"

    /// Compares this process with the installed app once. When the installed
    /// app is absent there is nothing to disagree with, so nothing is blocked.
    static let isForeignSigned: Bool = {
        #if APP_STORE_SANDBOX
        // App Store builds are signed by Apple and never share a Developer ID
        // requirement with a local install.
        return false
        #else
        guard !allowForeignSignedAccessibility else { return false }
        guard FileManager.default.fileExists(atPath: installedAppURL.path) else {
            return false
        }
        return isForeign(
            running: runningDesignatedRequirement,
            installed: designatedRequirement(of: installedAppURL)
        )
        #endif
    }()

    /// Pure decision used by the tests. A missing installed copy means there is
    /// nothing to compare against, so the build is not restricted. Once the
    /// installed copy exists, a running build that cannot prove the same
    /// requirement is treated as foreign.
    static func isForeign(running: String?, installed: String?) -> Bool {
        guard installed != nil else { return false }
        guard let running else { return true }
        return running != installed
    }

    static var runningDesignatedRequirement: String? {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess,
              let staticCode else {
            return nil
        }
        return requirementString(of: staticCode)
    }

    static func designatedRequirement(of url: URL) -> String? {
        var staticCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &staticCode) == errSecSuccess,
              let staticCode else {
            return nil
        }
        return requirementString(of: staticCode)
    }

    private static func requirementString(of staticCode: SecStaticCode) -> String? {
        var requirement: SecRequirement?
        guard SecCodeCopyDesignatedRequirement(staticCode, [], &requirement) == errSecSuccess,
              let requirement else {
            return nil
        }
        var text: CFString?
        guard SecRequirementCopyString(requirement, [], &text) == errSecSuccess,
              let text else {
            return nil
        }
        return text as String
    }
}
