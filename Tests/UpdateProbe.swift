import AppKit
import Sparkle

/// Standalone, information-only check against a loopback fixture. This file
/// is never linked into Moye or its interactive integration-test executable.
@MainActor final class Probe: NSObject, SPUUpdaterDelegate, NSApplicationDelegate {
    var updater: SPUUpdater?
    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool { false }
    func applicationDidFinishLaunching(_ notification: Notification) {
        do { try run() } catch {
            print("Updater could not start:", error)
            exit(7)
        }
    }
    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        print("Found \(item.displayVersionString) build \(item.versionString)")
        let env = ProcessInfo.processInfo.environment
        let matches =
            item.versionString == env["TEST_BUILD"] && item.displayVersionString == env["TEST_VERSION"]
            && item.fileURL?.absoluteString == env["TEST_FILE"]
        exit(matches ? 0 : 2)
    }
    func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: Error) {
        print("No update:", error)
        exit(3)
    }
    func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
        print("Update check failed:", error)
        exit(4)
    }
    func run() throws {
        let bundle = Bundle.main
        guard let feed = bundle.object(forInfoDictionaryKey: "SUFeedURL") as? String,
            URL(string: feed)?.host == "127.0.0.1",
            bundle.object(forInfoDictionaryKey: "SUEnableAutomaticChecks") as? Bool == false,
            bundle.object(forInfoDictionaryKey: "SURequireSignedFeed") as? Bool == true,
            bundle.object(forInfoDictionaryKey: "SURequireFeedBundleIdentifier") as? Bool == true
        else { exit(5) }
        let driver = SPUStandardUserDriver(hostBundle: bundle, delegate: nil)
        let client = SPUUpdater(hostBundle: bundle, applicationBundle: bundle, userDriver: driver, delegate: self)
        self.updater = client
        try client.start()
        client.checkForUpdateInformation()
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) {
            print("Probe timed out")
            exit(6)
        }
    }
}

@main struct UpdateProbe {
    @MainActor static func main() throws {
        setbuf(stdout, nil)
        NSApplication.shared.setActivationPolicy(.prohibited)
        let probe = Probe()
        NSApp.delegate = probe
        withExtendedLifetime(probe) { NSApp.run() }
    }
}
