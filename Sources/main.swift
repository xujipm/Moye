import AppKit

@MainActor final class ApplicationDelegate: NSObject, NSApplicationDelegate {
    let docs = NSDocumentController.shared
    let updates = AppUpdates()
    var preferences: AppearanceSettings?
    @objc func showPreferences(_ sender: Any?) {
        if preferences == nil { preferences = AppearanceSettings() }
        preferences?.sync()
        preferences?.showWindow(nil)
        preferences?.window?.makeKeyAndOrderFront(nil)
    }
    func applicationDidBecomeActive(_ notification: Notification) { MusicPulse.shared.refresh() }
    // Switching to a player leaves any visible manuscript's tap uninterrupted.
    func applicationDidHide(_ notification: Notification) { MusicPulse.shared.stop() }
    func applicationDidUnhide(_ notification: Notification) { MusicPulse.shared.refresh() }
    func applicationWillTerminate(_ notification: Notification) {
        MusicPulse.shared.stop()
        for window in NSApp.windows { (window.windowController as? Workspace)?.savePosition() }
        DocumentVersions.finishWrites()
    }
    @objc func toggleLocalVersions(_ item: NSMenuItem) {
        Prefs.defaults.set(!DocumentVersions.enabled, forKey: DocumentVersions.preference)
        item.state = DocumentVersions.enabled ? .on : .off
    }
    @objc func toggleRememberReading(_ item: NSMenuItem) {
        Prefs.defaults.set(!ReadingHistory.enabled, forKey: "rememberReading")
        item.state = ReadingHistory.enabled ? .on : .off
    }
    private var voiceOverChange: NSKeyValueObservation?
    func applicationWillFinishLaunching(_ notification: Notification) {
        Prefs.register()
        Prefs.appearance()
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(accessibilityChanged(_:)),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        voiceOverChange = NSWorkspace.shared.observe(\.isVoiceOverEnabled) { _, _ in
            Task { @MainActor in
                for window in NSApp.windows {
                    (window.windowController as? Workspace)?.scrollStyleChanged()
                }
            }
        }
        NSApp.mainMenu = buildMenu()
        #if INTEGRATION
            // Long-running fixtures verify explicit saves and undo boundaries.
            docs.autosavingDelay = 3600
        #else
            docs.autosavingDelay = 12
        #endif
    }
    @objc private func accessibilityChanged(_ note: Notification) {
        for window in NSApp.windows {
            guard let w = window.windowController as? Workspace else { continue }
            w.refreshPointers()
            w.chapterStrip.arrange()
            w.chapterStrip.panel?.refreshAppearance(in: w)
            w.motionPreferenceChanged()
            w.refreshVisibleHeadings()
            for edge in [w.outlineDivider, w.divider, w.instantLeft, w.instantRight] { edge.needsDisplay = true }
            w.sidebar.needsDisplay = true
            w.writer.setNeedsDisplay(w.writer.visibleRect)
        }
        MusicPulse.shared.refresh()
        preferences?.refreshColors()
    }
    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool {
        #if INTEGRATION
            return false
        #else
            if !Prefs.defaults.bool(forKey: "welcomed") {
                if Prefs.theme == "ink" { openInkSample() } else { openSample() }
                return false
            }
            return true
        #endif
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        #if INTEGRATION
            if ProcessInfo.processInfo.environment["MOYE_TEST_RUN"] == "1" {
                Task { await Integration.run() }
            } else {
                exit(0)
            }
        #else
            NSApp.activate(ignoringOtherApps: true)
            updates.controller.startUpdater()
        #endif
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag && docs.documents.isEmpty {
            docs.newDocument(nil)
            return false
        }
        return true
    }
    @objc func openSample() {
        openExample("海边手记.md", resources: ["coast.png"])
    }
    @objc func openTypeSample() {
        openExample("潮汐札记.md", resources: [])
    }
    @objc func openInkSample() {
        openExample("湖上小记.md", resources: [])
    }
    private func openExample(_ filename: String, resources: [String]) {
        do {
            let fm = FileManager.default
            let folder = try fm.url(
                for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
            ).appendingPathComponent("Moye/示例", isDirectory: true)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            for name in [filename] + resources {
                let dest = folder.appendingPathComponent(name)
                if !fm.fileExists(atPath: dest.path) { try fm.copyItem(at: Asset.url(name), to: dest) }
            }
            docs.openDocument(withContentsOf: folder.appendingPathComponent(filename), display: true) {
                doc, _, error in
                if let error { NSApp.presentError(error) }
                if doc != nil { Prefs.defaults.set(true, forKey: "welcomed") }
            }
        } catch {
            NSApp.presentError(error)
            docs.newDocument(nil)
        }
    }
    @objc func about() {
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "墨页", .credits: NSAttributedString(string: "一页素纸，写下所想。"),
        ])
    }
    @objc func license() { NSWorkspace.shared.open(Asset.url("第三方许可.txt")) }
    var guide: ShortcutGuide?
    @objc func shortcuts() {
        if guide == nil { guide = ShortcutGuide() }
        guide?.restyle()
        guide?.showWindow(nil)
        guide?.window?.makeKeyAndOrderFront(nil)
    }
    func buildMenu() -> NSMenu {
        let main = NSMenu()
        let app = main.sub("墨页")
        app.command("关于墨页", #selector(about), target: self)
        app.command("设置…", #selector(showPreferences(_:)), ",", target: self)
        app.divider()
        updates.addItems(to: app)
        app.divider()
        let services = app.sub("服务")
        NSApp.servicesMenu = services
        app.divider()
        app.command("隐藏墨页", #selector(NSApplication.hide(_:)), "h")
        app.command("隐藏其他", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option])
        app.command("全部显示", #selector(NSApplication.unhideAllApplications(_:)))
        app.divider()
        app.command("退出墨页", #selector(NSApplication.terminate(_:)), "q")
        let file = main.sub("文件")
        file.command("新建", #selector(NSDocumentController.newDocument(_:)), "n", target: docs)
        file.command("新建标签页", #selector(Workspace.newTab(_:)), "t")
        file.command("打开…", #selector(NSDocumentController.openDocument(_:)), "o", target: docs)
        let recent = file.sub("打开最近使用")
        recent.delegate = self
        file.divider()
        file.command("关闭", #selector(NSWindow.performClose(_:)), "w")
        file.command("保存", #selector(NSDocument.save(_:)), "s")
        file.command("另存为…", #selector(NSDocument.saveAs(_:)), "s", [.command, .shift])
        file.command("恢复到上次保存", #selector(NSDocument.revertToSaved(_:)))
        file.divider()
        file.command("创建本地快照", #selector(Workspace.createSnapshot))
        file.command("版本历史", #selector(Workspace.showVersions))
        file.command("自动保留本地版本", #selector(toggleLocalVersions(_:)), target: self).state =
            DocumentVersions.enabled ? .on : .off
        file.divider()
        let images = file.sub("图片资源")
        images.delegate = self
        file.divider()
        Workspace.outputs(file)
        let edit = main.sub("编辑")
        edit.command("撤销", Selector(("undo:")), "z")
        edit.command("重做", Selector(("redo:")), "z", [.command, .shift])
        edit.divider()
        edit.command("剪切", #selector(NSText.cut(_:)), "x")
        edit.command("复制", #selector(NSText.copy(_:)), "c")
        edit.command("复制当前代码行", #selector(Workspace.copySourceCode(_:)), "c", [.command, .option], tag: 0)
        edit.command("复制整个代码块", #selector(Workspace.copySourceCode(_:)), "c", [.command, .shift, .option], tag: 1)
        edit.command("粘贴", #selector(NSText.paste(_:)), "v")
        edit.command("粘贴为纯文本", #selector(NSTextView.pasteAsPlainText(_:)), "v", [.command, .shift])
        edit.command("删除", #selector(NSText.delete(_:)))
        edit.command("全选", #selector(NSText.selectAll(_:)), "a")
        edit.divider()
        edit.command(
            "查找…", #selector(Workspace.findText(_:)), "f", tag: NSTextFinder.Action.showFindInterface.rawValue)
        edit.command(
            "查找与替换…", #selector(Workspace.findText(_:)), "f", [.option, .command],
            tag: NSTextFinder.Action.showReplaceInterface.rawValue)
        edit.command("查找下一个", #selector(Workspace.findText(_:)), "g", tag: NSTextFinder.Action.nextMatch.rawValue)
        edit.command(
            "查找上一个", #selector(Workspace.findText(_:)), "g", [.command, .shift],
            tag: NSTextFinder.Action.previousMatch.rawValue)
        let format = main.sub("格式")
        Workspace.headingsMenu(format.sub("段落"))
        format.divider()
        for (i, label) in ["粗体", "斜体", "删除线", "行内代码", "链接"].enumerated() {
            format.command(
                label, #selector(Workspace.format(_:)), ["b", "i", "x", "e", "k"][i],
                i == 2 ? [.command, .shift] : .command, tag: i + 10)
        }
        format.command("插入图片…", #selector(Workspace.insertPhoto), "i", [.shift, .command])
        format.divider()
        Workspace.lists(format)
        let view = main.sub("显示")
        for (i, label) in LayoutPreferences.modes.enumerated() {
            view.command(label, #selector(Workspace.viewMenu(_:)), String(i + 1), tag: i)
        }
        view.divider()
        view.command("文稿目录", #selector(Workspace.toggleOutline), "o", [.command, .option])
        view.command("前往章节…", #selector(Workspace.showChapters), "j", [.command, .option])
        Workspace.toolbarModeMenu(view.sub("工具栏模式"))
        Workspace.addLayoutItems(to: view)
        view.command("同步滚动", #selector(Workspace.toggleSync), "s", [.command, .option])
        view.command("记住每篇文稿的阅读位置", #selector(toggleRememberReading(_:)), target: self).state =
            ReadingHistory.enabled ? .on : .off
        view.command("刷新预览", #selector(Workspace.refresh), "r")
        view.divider()
        Workspace.themes(view.sub("外观与排版"))
        view.command("进入全屏幕", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control])
        let window = main.sub("窗口")
        window.command("最小化", #selector(NSWindow.performMiniaturize(_:)), "m")
        window.command("缩放", #selector(NSWindow.performZoom(_:)))
        window.command("上一个标签页", #selector(NSWindow.selectPreviousTab(_:)), "[", [.command, .shift])
        window.command("下一个标签页", #selector(NSWindow.selectNextTab(_:)), "]", [.command, .shift])
        window.command("将标签页移到新窗口", #selector(NSWindow.moveTabToNewWindow(_:)))
        window.command("合并所有窗口", #selector(NSWindow.mergeAllWindows(_:)))
        window.command("全部置于顶层", #selector(NSApplication.arrangeInFront(_:)))
        NSApp.windowsMenu = window
        let help = main.sub("帮助")
        help.command("湖上小记 · 松烟示例", #selector(openInkSample), target: self)
        help.command("海边手记 · 写作示例", #selector(openSample), target: self)
        help.command("潮汐札记 · 排版示例", #selector(openTypeSample), target: self)
        help.divider()
        help.command("快捷键", #selector(shortcuts), "/", [.command, .shift], target: self)
        help.command("第三方许可", #selector(license), target: self)
        NSApp.helpMenu = help
        return main
    }
}
extension ApplicationDelegate: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if menu.title == "图片资源" {
            if let workspace = (docs.currentDocument as? MoyeDocument)?.workspace {
                workspace.populateImages(menu)
            } else {
                menu.addItem(withTitle: "打开文稿后可查看图片", action: nil, keyEquivalent: "")
            }
            return
        }
        for url in docs.recentDocumentURLs {
            let item = menu.command(url.lastPathComponent, #selector(openRecent(_:)), target: self)
            item.representedObject = url
            item.toolTip = url.path
        }
        if !menu.items.isEmpty { menu.divider() }
        menu.command("清除菜单", #selector(NSDocumentController.clearRecentDocuments(_:)), target: docs)
    }
    @objc func openRecent(_ item: NSMenuItem) {
        if let url = item.representedObject as? URL {
            docs.openDocument(withContentsOf: url, display: true) { _, _, error in
                if let error { NSApp.presentError(error) }
            }
        }
    }
}
MainActor.assumeIsolated {
    let app = NSApplication.shared
    #if INTEGRATION
        // A test must never activate, even when AppKit orders a document window.
        if app.activationPolicy() != .prohibited { app.setActivationPolicy(.prohibited) }
        guard app.activationPolicy() == .prohibited && !app.isActive else { exit(2) }
    #else
        app.setActivationPolicy(.regular)
    #endif
    let appDelegate = ApplicationDelegate()
    app.delegate = appDelegate
    withExtendedLifetime(appDelegate) { app.run() }
}
