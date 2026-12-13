import AppKit
import SwiftUI

final class App: NSObject,NSApplicationDelegate,NSMenuDelegate,NSWindowDelegate {
    let store=Store()
    var window:NSWindow!
    var status:NSStatusItem!
    var lastIcon=""
    func applicationDidFinishLaunching(_ notification: Notification) {
        status=NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
        let menu=NSMenu()
        menu.delegate=self
        status.menu=menu
        status.button?.toolTip="纸桥 · PaperBridge"
        let host=NSHostingController(rootView:RootView(s:store))
        window=NSWindow(contentViewController:host)
        window.styleMask=[.titled,.closable,.miniaturizable,.resizable]
        window.title="纸桥    ·    PaperBridge"
        window.isReleasedWhenClosed=false
        window.setContentSize(NSSize(width:914,height:638))
        window.minSize=NSSize(width:858,height:630)
        window.center()
        window.delegate=self
        window.setFrameAutosaveName("PaperBridge.Primary")
        store.updateIcon={ [weak self] in self?.icon() }
        icon()
        installMenu()
        show()
        DispatchQueue.main.async {self.store.start()}
    }
    func applicationWillTerminate(_ notification:Notification) {store.clearSession()}
    func installMenu() {
        let main=NSMenu()
        let app=NSMenu()
        main.addItem(withTitle:"纸桥",action:nil,keyEquivalent:"").submenu=app
        app.addItem(withTitle:"关闭窗口",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        app.addItem(withTitle:"退出纸桥",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        let edit=NSMenu(title:"编辑")
        main.addItem(withTitle:"编辑",action:nil,keyEquivalent:"").submenu=edit
        for (t,k,a) in [("剪切","x","cut:"),("拷贝","c","copy:"),("粘贴","v","paste:"),("全选","a","selectAll:")]{
            edit.addItem(withTitle:t,action:Selector(a),keyEquivalent:k)
        }
        NSApp.mainMenu=main
    }
    func icon(){
        let name=store.testActive ? "moon.stars":(store.testingNow ? "arrow.triangle.2.circlepath":(store.issue ? "exclamationmark.arrow.triangle.2.circlepath":"doc.on.doc"))
        let count=store.totalCount>0 ? " \(store.totalCount)":""
        guard name+count != lastIcon else{return}
        lastIcon=name+count
        status.button?.image=NSImage(systemSymbolName:name,accessibilityDescription:"纸桥") ?? NSImage(systemSymbolName:"doc",accessibilityDescription:"纸桥")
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
        item("打开纸桥",#selector(show))
        item(store.testActive ? store.testState:store.headline,#selector(show),false)
        menu.addItem(.separator())
        item("添加 PDF…",#selector(add),store.paired)
        item("添加到 KOReader…",#selector(addBooks),store.koCanAct)
        item("立即发送",#selector(send),store.canAct)
        item("回传已发送文件",#selector(pull),store.canAct)
        item("打开收件夹",#selector(openIn))
        item("打开批注副本",#selector(openOut))
        menu.addItem(.separator())
        item(store.paused ? "恢复自动同步":"暂停自动同步",#selector(pause),store.paired && !store.testActive)
        item("连接设置…",#selector(settings))
        item("退出纸桥",#selector(quit))
    }
    @objc func show(){NSApp.setActivationPolicy(.regular);window.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps:true)}
    @objc func send(){store.run("send")}
    @objc func pull(){store.run("pull")}
    @objc func add(){show();store.page = .sync;store.choose()}
    @objc func addBooks(){show();store.page = .books;store.chooseBooks()}
    @objc func openIn(){store.openFolder(inbox)}
    @objc func openOut(){store.openFolder(returns)}
    @objc func pause(){store.paused.toggle()}
    @objc func settings(){store.page = .settings;show()}
    @objc func quit(){NSApp.terminate(nil)}
    func windowWillClose(_ notification:Notification){NSApp.setActivationPolicy(.accessory)}
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool {false}
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool {show();return true}
    func applicationShouldTerminate(_ sender:NSApplication)->NSApplication.TerminateReply {
        if store.testingNow || store.copyingBooks {
            let a=NSAlert();a.messageText="正在传输，请稍后退出。";a.informativeText="当前任务结束后即可退出，避免上传结果无法确认。";a.runModal()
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
