import AppKit
import Sparkle

/// One updater per application, independent of the number of open documents.
/// Sparkle handles signed feed validation, installation and normal app termination.
@MainActor final class AppUpdates: NSObject, NSMenuItemValidation {
    let controller = SPUStandardUpdaterController(
        startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil)

    func addItems(to menu: NSMenu) {
        menu.command("检查更新…", #selector(SPUStandardUpdaterController.checkForUpdates(_:)), target: controller)
        let settings = menu.sub("自动更新")
        settings.command("每天检查更新", #selector(toggleChecks), target: self)
        settings.command("自动下载并在退出时安装", #selector(toggleDownloads), target: self)
        settings.divider()
        settings.command("查看版本记录…", #selector(showReleases), target: self)
    }

    @objc func toggleChecks() {
        let updater = controller.updater
        if updater.automaticallyChecksForUpdates { updater.automaticallyDownloadsUpdates = false }
        updater.automaticallyChecksForUpdates.toggle()
    }
    @objc func toggleDownloads() {
        let updater = controller.updater
        guard updater.automaticallyChecksForUpdates else { return }
        updater.automaticallyDownloadsUpdates.toggle()
    }
    @objc func showReleases() {
        NSWorkspace.shared.open(URL(string: "https://github.com/xujipm/Moye/releases")!)
    }
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let updater = controller.updater
        switch item.action {
        case #selector(toggleChecks):
            item.state = updater.automaticallyChecksForUpdates ? .on : .off
        case #selector(toggleDownloads):
            item.state = updater.automaticallyDownloadsUpdates ? .on : .off
            return updater.automaticallyChecksForUpdates
        default: break
        }
        return true
    }
}
