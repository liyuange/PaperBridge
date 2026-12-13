import SwiftUI
import AppKit

/// Render the actual SwiftUI views with demo data. Never start the transfer timer.
@main struct Preview {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        NSApp.appearance = NSAppearance(named: .aqua)
        if let icon = NSImage(contentsOfFile:"build/PaperBridge.app/Contents/Resources/PaperBridge.icns") {
            NSApp.applicationIconImage = icon
        }
        let suite = "paperbridge.preview." + UUID().uuidString
        let defaults = UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite) }
        let s = Store(languageDefaults: defaults)
        s.saved = false
        s.draftIP = "192.168.12.34"
        s.savedIP = s.draftIP
        s.headline = Phrase("Connected", "连接正常")
        s.message = Phrase("Connected to the library over Wi-Fi.", "已确认无线书库可用。")
        s.koHasNative = true
        s.nativeBooks = [
            "Architecture / The Language of Cities.pdf", "Field Notes.pdf",
            "Reading / A Room with a View.epub", "Sketchbook / Botanical Studies.pdf"
        ].enumerated().map { Document(id:String($0.offset),title:$0.element,dir:false,size:nil) }
        s.koSelection = ["1"]
        s.koMessage = Phrase("Documents in My files · 4", "从 My files 读取了 4 份文档。")
        s.loaded = true
        s.listing = [
            Document(id:"archive",title:"Architecture",dir:true,size:nil),
            Document(id:"reading",title:"Reading",dir:true,size:nil),
            Document(id:"1",title:"Field Notes.pdf",dir:false,size:nil),
            Document(id:"2",title:"Botanical Studies.pdf",dir:false,size:nil)
        ]
        s.selected = ["1"]
        let date = Calendar.current.date(from:DateComponents(year:2026,month:4,day:7,hour:10,minute:24,second:36))!
        s.lastSuccess = date
        s.logs = [
            Record(when:date,text:Note(code:"PULL_SAVED",text:"Field Notes.pdf",reason:nil).phrase,icon:"arrow.down.doc",warning:false),
            Record(when:date.addingTimeInterval(-204),text:Note(code:"IMPORTED",text:"Botanical Studies.pdf",reason:nil).phrase,icon:"arrow.up.circle",warning:false),
            Record(when:date.addingTimeInterval(-211),text:Note(code:"IMPORTED",text:"Field Notes.pdf",reason:nil).phrase,icon:"arrow.up.circle",warning:false),
            Record(when:date.addingTimeInterval(-245),text:Phrase("Connected to the library over Wi-Fi.", "已确认无线书库可用。"),icon:"wifi",warning:false)
        ]
        for lang in InterfaceLanguage.allCases {
            s.language = lang
            for (index,page) in (Page.allCases + [.settings,.settings,.settings]).enumerated() {
                s.guided=index>=Page.allCases.count
                s.setupStep=index==6 ? .trust:index==7 ? .wireless:.cable
                s.fingerprint="SHA256:ExampleOnly0123456789NotARealKey01234567890"
                s.draftIP = s.guided && s.setupStep != .wireless ? "" : s.savedIP
                s.page = page
                s.busy = page == .sync
                s.transfer = page == .sync ? TransferProgress(stage: "upload", name: "A Room with a View.pdf", index: 2, count: 3, done: 6_400_000, total: 10_000_000) : nil
                s.paired = page != .settings
                s.online = s.paired
                let view = NSHostingView(rootView:RootView(s:s))
                view.frame = NSRect(x:0,y:0,width:944,height:654)
                view.layoutSubtreeIfNeeded()
                let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil, pixelsWide:1888, pixelsHigh:1308,
                    bitsPerSample:8, samplesPerPixel:4, hasAlpha:true, isPlanar:false,
                    colorSpaceName:.deviceRGB, bytesPerRow:0, bitsPerPixel:0)!
                bitmap.size = view.bounds.size
                view.cacheDisplay(in:view.bounds,to:bitmap)
                let png = bitmap.representation(using:.png,properties:[:])!
                try png.write(to:URL(fileURLWithPath:"build/\(lang.rawValue)-\(s.guided ? "setup-"+String(index-4) : String(describing:page)).png"))
            }
        }
    }
}
