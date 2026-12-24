import AppKit

@MainActor final class ApplicationDelegate: NSObject, NSApplicationDelegate {
    let docs = NSDocumentController.shared
    func applicationWillFinishLaunching(_ notification: Notification) {
        Prefs.register()
        Prefs.appearance()
        NSApp.mainMenu = buildMenu()
        docs.autosavingDelay = 12
    }
    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool {
        #if INTEGRATION
            return false
        #else
            if !Prefs.defaults.bool(forKey: "welcomed") {
                openSample()
                return false
            }
            return true
        #endif
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.activate(ignoringOtherApps: true)
        #if INTEGRATION
            if ProcessInfo.processInfo.environment["MOYE_TEST_RUN"] == "1" {
                Task { await Integration.run() }
            } else {
                exit(0)
            }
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
        do {
            let fm = FileManager.default
            let folder = try fm.url(
                for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
            ).appendingPathComponent("Moye/示例", isDirectory: true)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            for name in ["海边手记.md", "coast.png"] {
                let dest = folder.appendingPathComponent(name)
                if !fm.fileExists(atPath: dest.path) { try fm.copyItem(at: Asset.url(name), to: dest) }
            }
            docs.openDocument(withContentsOf: folder.appendingPathComponent("海边手记.md"), display: true) {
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
            .applicationName: "墨页", .credits: NSAttributedString(string: "为 Mac 打造的 Markdown 编辑器"),
        ])
    }
    @objc func license() { NSWorkspace.shared.open(Asset.url("第三方许可.txt")) }
    @objc func shortcuts() {
        let alert = NSAlert()
        alert.messageText = "墨页 · 快捷键"
        alert.informativeText = """
            ⌘N  新建文稿　　　  ⌘O  打开文稿
            ⌘S  保存　　　　　  ⇧⌘S  另存为
            ⌘1  仅编辑　　　　  ⌘2  双栏
            ⌘3  仅预览　　　　  ⌘4  即时渲染
            ⌥⌘O  切换大纲　　  ⌥⌘S  同步滚动
            ⌥⌘T  切换工具栏　   ⌥⌘/  切换状态栏
            ⌥⌘[  收窄正文　　   ⌥⌘]  加宽正文
            ⌘B  粗体　　　　　  ⌘I  斜体　　　  ⌘K  链接
            ⌃⌘1–6  设置标题　   ⌃⌘0  恢复正文
            ⇧⌘L  任务列表　　   ⇧⌘T  插入表格
            ⌘F  查找　　　　　  ⌥⌘F  替换
            ⇧⌘P  导出 PDF　　  ⇧⌘H  导出 HTML

            拖动中线调整分栏，拖动预览正文两侧调整行宽。
            松手自动保存，Esc 取消拖动，双击边界复位。
            已保存的文稿支持粘贴图片，图片存入同级 images 目录。
            """
        alert.runModal()
    }
    func buildMenu() -> NSMenu {
        let main = NSMenu()
        let app = main.sub("墨页")
        app.command("关于墨页", #selector(about), target: self)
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
        file.command("打开…", #selector(NSDocumentController.openDocument(_:)), "o", target: docs)
        let recent = file.sub("打开最近使用")
        recent.delegate = self
        file.divider()
        file.command("关闭", #selector(NSWindow.performClose(_:)), "w")
        file.command("保存", #selector(NSDocument.save(_:)), "s")
        file.command("另存为…", #selector(NSDocument.saveAs(_:)), "s", [.command, .shift])
        file.command("恢复到上次保存", #selector(NSDocument.revertToSaved(_:)))
        file.divider()
        Workspace.outputs(file)
        let edit = main.sub("编辑")
        edit.command("撤销", Selector(("undo:")), "z")
        edit.command("重做", Selector(("redo:")), "z", [.command, .shift])
        edit.divider()
        edit.command("剪切", #selector(NSText.cut(_:)), "x")
        edit.command("复制", #selector(NSText.copy(_:)), "c")
        edit.command("粘贴", #selector(NSText.paste(_:)), "v")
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
        view.command("文稿大纲", #selector(Workspace.toggleOutline), "o", [.command, .option])
        Workspace.addLayoutItems(to: view)
        view.command("同步滚动", #selector(Workspace.toggleSync), "s", [.command, .option])
        view.command("刷新预览", #selector(Workspace.refresh), "r")
        view.divider()
        Workspace.themes(view.sub("外观与排版"))
        view.command("进入全屏幕", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control])
        let window = main.sub("窗口")
        window.command("最小化", #selector(NSWindow.performMiniaturize(_:)), "m")
        window.command("缩放", #selector(NSWindow.performZoom(_:)))
        window.command("合并所有窗口", #selector(NSWindow.mergeAllWindows(_:)))
        window.command("全部置于顶层", #selector(NSApplication.arrangeInFront(_:)))
        NSApp.windowsMenu = window
        let help = main.sub("帮助")
        help.command("打开示例文稿", #selector(openSample), target: self)
        help.command("快捷键", #selector(shortcuts), "/", [.command, .shift], target: self)
        help.command("第三方许可", #selector(license), target: self)
        NSApp.helpMenu = help
        return main
    }
}
extension ApplicationDelegate: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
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
    let appDelegate = ApplicationDelegate()
    app.setActivationPolicy(.regular)
    app.delegate = appDelegate
    withExtendedLifetime(appDelegate) { app.run() }
}
