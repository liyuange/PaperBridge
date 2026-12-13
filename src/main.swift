import AppKit
import SwiftUI

final class App: NSObject,NSApplicationDelegate,NSMenuDelegate,NSWindowDelegate {
    let store=Store()
    private func t(_ en:String, _ zh:String) -> String { store.language.text(en, zh) }
    func refreshLanguage() {
        status.button?.toolTip=t("PaperBridge", "纸桥 · PaperBridge")
        window.title=t("PaperBridge", "纸桥    ·    PaperBridge")
        lastIcon=""
        icon()
        installMenu()
    }
    var window:NSWindow!
    var status:NSStatusItem!
    var lastIcon=""
    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.servicesProvider = self
    }
    @objc func sendWithPaperBridge(_ board: NSPasteboard, userData: String?,
                                    error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let files = FinderBatch.read(board)
        guard !files.isEmpty else {
            error.pointee = t("Choose local files in Finder.", "请在访达选择本地文件。") as NSString
            return
        }
        application(NSApp, open: files)
    }
    func application(_ application: NSApplication, open urls: [URL]) {
        guard !urls.isEmpty else { return }
        let previous = store.finder?.files ?? []
        store.finder = FinderBatch(files: previous + urls)
        if !store.paired { store.page = .settings }
        if window != nil { show() }
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        status=NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
        let menu=NSMenu()
        menu.delegate=self
        status.menu=menu
        let host=NSHostingController(rootView:RootView(s:store))
        window=NSWindow(contentViewController:host)
        window.styleMask=[.titled,.closable,.miniaturizable,.resizable]
        window.isReleasedWhenClosed=false
        window.setContentSize(NSSize(width:914,height:638))
        window.minSize=NSSize(width:858,height:630)
        window.center()
        window.delegate=self
        window.setFrameAutosaveName("PaperBridge.Primary")
        store.updateIcon={ [weak self] in self?.icon() }
        store.languageChanged={ [weak self] in self?.refreshLanguage() }
        refreshLanguage()
        NSUpdateDynamicServices()
        show()
        DispatchQueue.main.async {self.store.start()}
    }
    func applicationWillTerminate(_ notification:Notification) {store.clearSession()}
    func installMenu() {
        let main=NSMenu()
        let app=NSMenu()
        main.addItem(withTitle:t("PaperBridge", "纸桥"),action:nil,keyEquivalent:"").submenu=app
        app.addItem(withTitle:t("Check for Updates…", "检查更新…"),action:#selector(updates),keyEquivalent:"").target=self
        app.addItem(.separator())
        app.addItem(withTitle:t("Close Window", "关闭窗口"),action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        app.addItem(withTitle:t("Quit PaperBridge", "退出纸桥"),action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        let edit=NSMenu(title:t("Edit", "编辑"))
        main.addItem(withTitle:t("Edit", "编辑"),action:nil,keyEquivalent:"").submenu=edit
        for (t,k,a) in [(t("Cut", "剪切"),"x","cut:"),(t("Copy", "拷贝"),"c","copy:"),(t("Paste", "粘贴"),"v","paste:"),(t("Select All", "全选"),"a","selectAll:")]{
            edit.addItem(withTitle:t,action:Selector(a),keyEquivalent:k)
        }
        NSApp.mainMenu=main
    }
    func icon(){
        let name=store.testActive ? "moon.stars":(store.testingNow ? "arrow.triangle.2.circlepath":(store.issue ? "exclamationmark.arrow.triangle.2.circlepath":"doc.on.doc"))
        let count=store.totalCount>0 ? " \(store.totalCount)":""
        guard name+count != lastIcon else{return}
        lastIcon=name+count
        status.button?.image=NSImage(systemSymbolName:name,accessibilityDescription:t("PaperBridge", "纸桥")) ?? NSImage(systemSymbolName:"doc",accessibilityDescription:t("PaperBridge", "纸桥"))
        status.button?.imagePosition = .imageLeading
        status.button?.title=count
    }
    func menuNeedsUpdate(_ menu:NSMenu){
        menu.removeAllItems()
        menu.autoenablesItems=false
        func item(_ title:String,_ sel:Selector,_ enabled:Bool=true){
            let m=menu.addItem(withTitle:title,action:sel,keyEquivalent:"")
            m.target=self;m.isEnabled=enabled
        }
        item(t("Open PaperBridge", "打开纸桥"),#selector(show))
        if let p = store.transfer {
            item(p.label(store.language) + "  " + p.amount, #selector(show), false)
        }
        item((store.testActive ? store.testState:store.headline).inLanguage(store.language),#selector(show),false)
        menu.addItem(.separator())
        item(t("Add PDFs…", "添加 PDF…"),#selector(add),store.paired)
        item(t("Add Books to KOReader…", "添加到 KOReader…"),#selector(addBooks),store.koCanAct)
        item(t("Send Now", "立即发送"),#selector(send),store.canAct)
        item(t("Export Sent PDFs", "回传已发送文件"),#selector(pull),store.canAct)
        item(t("Open Inbox", "打开收件夹"),#selector(openIn))
        item(t("Open Annotations", "打开批注副本"),#selector(openOut))
        menu.addItem(.separator())
        item(store.paused ? t("Resume Auto-Sync", "恢复自动同步"):t("Pause Auto-Sync", "暂停自动同步"),#selector(pause),store.paired && !store.testActive)
        item(t("Connection Settings…", "连接设置…"),#selector(settings))
        item(t("Check for Updates…", "检查更新…"),#selector(updates),store.finder == nil)
        item(t("Quit PaperBridge", "退出纸桥"),#selector(quit))
    }
    @objc func show(){NSApp.setActivationPolicy(.regular);window.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps:true)}
    @objc func send(){store.run("send")}
    @objc func pull(){store.run("pull")}
    @objc func add(){show();store.page = .sync;store.choose()}
    @objc func addBooks(){show();store.page = .books;store.chooseBooks()}
    @objc func openIn(){store.openFolder(inbox)}
    @objc func openOut(){store.openFolder(returns)}
    @objc func pause(){store.paused.toggle()}
    @objc func updates() {
        show()
        guard store.finder == nil else { return }
        store.showUpdates = true
        store.updates.check()
    }
    @objc func settings(){store.page = .settings;show()}
    @objc func quit(){NSApp.terminate(nil)}
    func windowWillClose(_ notification:Notification){NSApp.setActivationPolicy(.accessory)}
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool {false}
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool {show();return true}
    func applicationShouldTerminate(_ sender:NSApplication)->NSApplication.TerminateReply {
        if store.testingNow || store.copyingBooks {
            let a=NSAlert();a.messageText=t("Transfer in progress", "正在传输，请稍后退出。");a.informativeText=t("Wait for the current transfer to finish before quitting to avoid an unconfirmed upload.", "当前任务结束后即可退出，避免上传结果无法确认。");a.runModal()
            return .terminateCancel
        }
        return .terminateNow
    }
}
let app=NSApplication.shared
let delegate=App()
app.delegate=delegate
app.setActivationPolicy(.regular)
app.run()
