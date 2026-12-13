import SwiftUI
import AppKit
@main struct Preview {
 @MainActor static func main() {
   _ = NSApplication.shared
   if let icon=NSImage(contentsOfFile:"build/PaperBridge.app/Contents/Resources/PaperBridge.icns"){NSApp.applicationIconImage=icon}
   let s=Store()
   s.remember=true
   s.draftIP="192.168.12.34"
   s.savedIP=s.draftIP
   for page in [Page.settings,Page.sync,Page.books,Page.library,Page.test] {
     s.page=page
     if page == .books && CommandLine.arguments.contains("--sample") {
        s.koHasNative=true
        s.nativeBooks=["Papers / On the Complexity of Proofs.pdf","Design notebook.pdf","Reading / 读书笔记.epub","Lecture notes / Week 12.pdf"].enumerated().map { Document(id:String($0.offset),title:$0.element,dir:false,size:nil) }
        s.koSelection=["1"]
        s.koMessage="从 My files 读取了 4 份文档。"
     }
     s.paired=(page != .settings)
     s.online=s.paired
     s.headline=s.paired ? "连接正常":"待连接"
     s.message="已确认无线书库可用。"
     s.logs=[]
     if s.paired {
        s.log("已验证平板，密码保存在本机钥匙串。","lock.fill")
        s.log("已确认无线书库可用。","wifi")
     }
     let v=NSHostingView(rootView:RootView(s:s))
     v.frame=NSRect(x:0,y:0,width:914,height:638)
     v.layoutSubtreeIfNeeded()
     guard let rep=v.bitmapImageRepForCachingDisplay(in:v.bounds) else{continue}
     v.cacheDisplay(in:v.bounds,to:rep)
     if let png=rep.representation(using:.png,properties:[:]){try? png.write(to:URL(fileURLWithPath:"build/preview-\(page.rawValue).png"))}
   }
 }
}
