import AppKit
import Sparkle

/// Sparkle checks appcast.xml now and then and offers new versions.
/// Only release builds carry the signing key, dev builds skip it.
@MainActor
enum Updates {
    static var enabled: Bool { !(Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? "").isEmpty }
    private static var controller: SPUStandardUpdaterController?

    static func start() {
        guard enabled, controller == nil else { return }
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
    }

    static func check() { controller?.checkForUpdates(nil) }

    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev" }
}
