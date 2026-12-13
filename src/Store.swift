import AppKit
import SwiftUI
import Security
import ServiceManagement
import UniformTypeIdentifiers

let home = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("reMarkable",isDirectory:true)
let inbox = home.appendingPathComponent("Inbox",isDirectory:true)
let returns = home.appendingPathComponent("Annotated",isDirectory:true)
let bookFolder = home.appendingPathComponent("KOReader",isDirectory:true)
let bookTypes = Set("epub txt mobi pdf djvu fb2 html htm doc rtf chm cbz cbt md azw docx cbr jpg jpeg png".split(separator:" ").map(String.init))
let prefs = UserDefaults.standard
let fm = FileManager.default
let jade = Color(red:0.035,green:0.47,blue:0.43)
let sea = Color(red:0.11,green:0.72,blue:0.64)

enum Vault {
    static var query:[String:Any] {
        [kSecClass as String:kSecClassGenericPassword, kSecAttrService as String:"local.paperbridge.rm2.device",
         kSecAttrAccount as String:"reMarkable 2 / SSH", kSecAttrSynchronizable as String:false]
    }
    static func store(_ password:String) -> OSStatus {
        var attrs:[String:Any]=[kSecValueData as String:Data(password.utf8), kSecAttrLabel as String:"PaperBridge · reMarkable 2"]
        let result=SecItemUpdate(query as CFDictionary,attrs as CFDictionary)
        if result != errSecItemNotFound { return result }
        attrs.merge(query){a,_ in a}
        return SecItemAdd(attrs as CFDictionary,nil)
    }
    static func get() -> String? {
        var q=query
        q[kSecReturnData as String]=true
        q[kSecMatchLimit as String]=kSecMatchLimitOne
        var item:CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary,&item)==errSecSuccess,let d=item as? Data else{return nil}
        return String(data:d,encoding:.utf8)
    }
    static func remove() -> OSStatus {SecItemDelete(query as CFDictionary)}
}

// Owned by Store on the main thread. Never publish the cached SSH password.
final class CredentialSession {
    private var current = ""
    private let read: () -> String?
    private let write: (String) -> OSStatus
    private let remove: () -> OSStatus

    init(read: @escaping () -> String? = Vault.get,
         write: @escaping (String) -> OSStatus = Vault.store,
         remove: @escaping () -> OSStatus = Vault.remove) {
        self.read=read
        self.write=write
        self.remove=remove
    }

    func resolve(_ action:String, draft:String, saved:Bool) -> String {
        if action=="status" {return ""}
        if action=="pair" && !draft.isEmpty {return draft}
        if !current.isEmpty {return current}
        // Only startup and an explicit connection request may open a Keychain dialog.
        guard saved, action=="verify" || action=="pair" else{return ""}
        current=read() ?? ""
        return current
    }

    func needsKeychain(_ action: String, draft: String, saved: Bool) -> Bool {
        saved && current.isEmpty && (action == "verify" || (action == "pair" && draft.isEmpty))
    }

    // Never block the app's event loop while macOS asks for Keychain access.
    // Store serializes requests using busy. Only the system read runs off-main.
    func resolveAsync(_ action:String, draft:String, saved:Bool, completion:@escaping (String)->Void) {
        guard needsKeychain(action, draft: draft, saved: saved) else {
            completion(resolve(action,draft:draft,saved:saved))
            return
        }
        let fetch = read
        DispatchQueue.global(qos:.userInitiated).async {
            let value = fetch() ?? ""
            DispatchQueue.main.async {
                self.current = value
                completion(value)
            }
        }
    }

    // Commit a typed password only after SSH authentication succeeded.
    func accept(_ key:String, keep:Bool, saved:Bool) -> (saved:Bool, warning:Phrase?) {
        let unchanged=saved && current==key
        current=key
        if keep {
            if unchanged || write(key)==errSecSuccess {return (true,nil)}
            return (false,Phrase("Keychain could not save the password. It will be kept for this session.", "钥匙串未能保存新密码。本次运行会记住密码。"))
        }
        if saved && !deleteSaved() {
            return (false,Phrase("The old entry could not be removed. Check PaperBridge in Keychain Access. The new password is kept for this session.", "本次运行会记住密码。旧记录未能删除，请在「钥匙串访问」中检查 PaperBridge。"))
        }
        return (false,nil)
    }

    func deleteSaved() -> Bool {
        let result=remove()
        return result==errSecSuccess || result==errSecItemNotFound
    }
    func clear() {current=""}
}

struct Document:Codable,Identifiable,Hashable {
    let id:String
    let title:String
    let dir:Bool
    let size:Int?
}
struct Reply:Decodable {
    let fingerprint,address,deviceName:String?
    let ok,login,connected:Bool
    let sent,saved,skipped,failed,unchanged,waiting:Int
    let error:String
    let events:[Note]
    let held:[String]
    let bookWaiting:Int
    let retryIDs:[String]
    let items:[Document]
}
struct Record:Identifiable {let id=UUID(); var when=Date(); let text:Phrase; let icon:String; let warning:Bool}
enum Page:Int,CaseIterable {
    case sync,books,library,test,settings
    var name:Phrase {[Phrase("Sync", "同步中心"),Phrase(verbatim:"KOReader"),Phrase("Annotations", "批注回传"),Phrase("Sleep Test", "休眠测试"),Phrase("Connection", "连接设置")][rawValue]}
    var icon:String {["arrow.triangle.2.circlepath","books.vertical","square.and.arrow.down","moon.stars","gearshape"][rawValue]}
}

enum Engine {
    // Secrets are passed only through an anonymous stdin pipe.
    static func execute(_ request:[String:Any], progress: ((TransferProgress) -> Void)? = nil) -> Reply? {
        var request = request
        request["stream"] = progress != nil
        guard let dir=Bundle.main.resourceURL?.appendingPathComponent("Engine"),
              let bytes=try? JSONSerialization.data(withJSONObject:request) else{return nil}
        let input=Pipe(),output=Pipe(),p=Process()
        let embedded=dir.appendingPathComponent("pb-engine")
        if fm.isExecutableFile(atPath:embedded.path) {
            p.executableURL=embedded
        } else {
            p.executableURL=URL(fileURLWithPath:"/usr/bin/python3")
            p.arguments=["-I","-B",dir.appendingPathComponent("engine.py").path]
        }
        p.standardInput=input;p.standardOutput=output;p.standardError=FileHandle.nullDevice
        p.currentDirectoryURL=dir
        p.environment=["HOME":fm.homeDirectoryForCurrentUser.path,"PATH":"/usr/bin:/bin:/usr/sbin:/sbin",
                       "LANG":"en_US.UTF-8","LC_CTYPE":"UTF-8","TMPDIR":NSTemporaryDirectory()]
        do {
            try p.run()
            try input.fileHandleForWriting.write(contentsOf:bytes)
            try input.fileHandleForWriting.close()
            var reader = EngineReader()
            while true {
                let data = output.fileHandleForReading.availableData
                if data.isEmpty { break }
                reader.feed(data) { event in progress?(event) }
            }
            p.waitUntilExit()
            guard p.terminationStatus==0 else{return nil}
            return reader.result
        } catch {
            try? input.fileHandleForWriting.close()
            if p.isRunning {p.terminate()}
            return nil
        }
    }
}

final class Store:ObservableObject {
    private let languageDefaults: UserDefaults
    var languageChanged: (() -> Void)?
    @Published var language: InterfaceLanguage {
        didSet {
            guard language != oldValue else { return }
            languageDefaults.set(language.rawValue, forKey: InterfaceLanguage.preferenceKey)
            languageChanged?()
        }
    }

    init(languageDefaults: UserDefaults = .standard) {
        self.languageDefaults = languageDefaults
        updates = UpdateChecker(defaults: languageDefaults)
        language = InterfaceLanguage.initial(in: languageDefaults)
    }

    let updates: UpdateChecker
    @Published var showUpdates = false
    @Published var readingKeychain = false
    @Published var transfer: TransferProgress?
    @Published var finderBooks = false
    @Published var finder: FinderBatch? { didSet { finderBooks = false } }
    @Published var dropping=false
    @Published var confirmForget=false
    @Published var page:Page = .sync
    @Published var paired=false
    @Published var draftIP=prefs.string(forKey:"ip") ?? ""
    @Published var password=""
    @Published var remember=true
    enum SetupStep { case cable, trust, wireless }
    @Published var guided=false
    @Published var setupStep:SetupStep = .cable
    @Published var fingerprint=""
    @Published var trustedUSB=false
    @Published var enableWireless=false
    @Published var setupNotice:Phrase?
    @Published var discoveryEnabled = prefs.object(forKey:"discover") as? Bool ?? true {
        didSet {prefs.set(discoveryEnabled,forKey:"discover")}
    }
    private var deviceName=prefs.string(forKey:"deviceName") ?? "remarkable"
    private var newDeviceName:String?
    private var rediscoverAfter:Date?
    private var lastLookup=Date.distantPast
    @Published var saved=prefs.bool(forKey:"saved")
    @Published var online=false
    @Published var busy=false
    @Published var paused=false
    @Published var headline=Phrase("Preparing to connect", "准备连接")
    @Published var message=Phrase("Connect your tablet to send PDFs.", "连接后可自动发送 PDF。")
    @Published var issue=false
    @Published var queueCount=0
    @Published var koCount=0
    @Published var koDropping=false
    @Published var koSelection=Set<String>()
    @Published var nativeBooks=[Document]()
    @Published var readerBooks=[Document]()
    @Published var koNative=true
    @Published var koHasNative=false
    @Published var koHasRemote=false
    @Published var koQuery=""
    @Published var koInk=false
    @Published var koMessage=Phrase("Send books from your Mac or select a document below.", "可直接传书，或从下方选择平板上已有的文档。")
    @Published var koJob:Phrase?
    @Published var copyingBooks=false
    @Published var autoBooks = prefs.bool(forKey:"autoBooks") {
        didSet {prefs.set(autoBooks,forKey:"autoBooks");needScan=true;bookTry=Date()}
    }
    var koOnlyPDF:Bool {
        !nativeBooks.contains {koSelection.contains($0.id) && !$0.title.lowercased().hasSuffix(".pdf")}
    }
    var koCanAct:Bool { canAct && !copyingBooks }
    var totalCount:Int {queueCount+koCount}
    private var bookTry=Date()
    private var bookDelay=15.0
    @Published var held=[String]()
    @Published var logs=[Record]()
    @Published var autoSend = prefs.bool(forKey:"send") {didSet{prefs.set(autoSend,forKey:"send");needScan=true;nextTry=Date()}}
    @Published var autoReturn = prefs.bool(forKey:"pull") {didSet{prefs.set(autoReturn,forKey:"pull");nextPull=Date()}}
    @Published var loginItem=SMAppService.mainApp.status == .enabled
    @Published var selected=Set<String>()
    @Published var listing=[Document]()
    @Published var stack=[Document]()
    @Published var loaded=false
    @Published var search=""
    @Published var testState=Phrase("Ready to test", "未测试")
    @Published var testInfo=Phrase("Compare Wi-Fi access while your tablet is awake and asleep.", "在同一 Wi-Fi 下比较清醒和休眠两种状态。")
    @Published var testSeconds=0
    @Published var testActive=false
    @Published var testUpload=false
    @Published var lastSuccess:Date?
    @Published var testingNow=false
    var savedIP=prefs.string(forKey:"ip") ?? ""
    private let credentials=CredentialSession()
    private var inventory=Set<String>()
    private var needScan=true
    private var nextTry=Date()
    private var nextPull=Date().addingTimeInterval(90)
    private var backoff=15.0
    private var timer:Timer?
    private var testDeadline=Date()
    private var pulse=0
    private var testWrite=false
    var updateIcon:(()->Void)?
    var selectedFolder:String {stack.last?.id ?? ""}
    var canAct:Bool { !busy && !testActive && paired && !guided }
    var activeIP:String {paired ? savedIP:draftIP}

    func start() {
        guard timer==nil else{return}
        timer=Timer.scheduledTimer(withTimeInterval:1,repeats:true){[weak self]_ in self?.tick()}
        if saved && !savedIP.isEmpty {
            paired=true
            headline=Phrase("Ready", "准备就绪")
            message=Phrase("Waiting for files.", "等待同步任务。")
            run("verify")
        } else {
            page = .settings
            if savedIP.isEmpty {beginSetup()}
        }
    }
    func beginSetup() {
        guard !busy && !testActive else{return}
        guided=true;setupStep = .cable;page = .settings
        fingerprint="";trustedUSB=false;enableWireless=false;setupNotice=nil
        password="";newDeviceName=nil;issue=false
        usbProbe()
    }
    func manualSetup() {
        guard !busy else{return}
        guided=false;setupStep = .cable;trustedUSB=false;enableWireless=false
        setupNotice=nil;issue=false;fingerprint="";newDeviceName=nil;password=""
    }
    func usbProbe() {
        guard !busy && guided && setupStep == .cable else{return}
        usbRequest(["mode":"usb_probe"])
    }
    func usbPair() {
        guard !busy && guided && setupStep == .trust && trustedUSB && !fingerprint.isEmpty else{return}
        busy=true
        credentials.resolveAsync("pair",draft:password,saved:saved){[weak self] key in
            guard let s=self else{return}
            guard !key.isEmpty else {
                s.busy=false;s.setupNotice=s.explain("NO_PASSWORD");return
            }
            s.usbRequest(["mode":"usb_setup","fingerprint":s.fingerprint,"trust":true,
                          "enable":s.enableWireless,"password":key])
        }
    }
    private func usbRequest(_ request:[String:Any]) {
        busy=true;testingNow=true;setupNotice=nil;issue=false
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            let result=Engine.execute(request)
            DispatchQueue.main.async {
                guard let s=self else{return}
                defer {s.busy=false;s.testingNow=false}
                guard let r=result, r.ok else {
                    let error=result?.error ?? "LOCAL_IO"
                    s.setupNotice=s.explain(error)
                    if ["HOST_KEY","USB_MISSING","USB_LINK","WRONG_MODEL"].contains(error) {
                        s.setupStep = .cable;s.trustedUSB=false;s.enableWireless=false
                        s.fingerprint="";s.password=""
                    }
                    if error=="AUTH" {s.password=""}
                    return
                }
                if let addr=r.address {
                    s.draftIP=addr;s.newDeviceName=r.deviceName
                    s.setupStep = .wireless
                }else if let key=r.fingerprint {
                    s.fingerprint=key;s.setupStep = .trust
                }else{s.setupNotice=s.explain("USB_LINK")}
            }
        }
    }
    func log(_ text:Phrase,_ icon:String="checkmark.circle",warn:Bool=false) {
        logs.insert(Record(text:text,icon:icon,warning:warn),at:0)
        if logs.count>80 {logs.removeLast()}
    }
    func alert(_ text:Phrase) {
        issue=true;message=text
        log(text,"exclamationmark.triangle",warn:true)
    }
    func openFolder(_ url:URL) {
        do {
            guard !unsafe(url) else{throw CocoaError(.fileWriteNoPermission)}
            try fm.createDirectory(at:url,withIntermediateDirectories:true)
            NSWorkspace.shared.open(url)
        } catch { alert(Phrase("Check this Mac’s folder permissions and try again.", "无法打开文件夹，请检查 Mac 上的目录权限。")) }
    }
    func unsafe(_ u:URL)->Bool {
        for f in [u,u.deletingLastPathComponent()] {
            if (try? f.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink)==true{return true}
        }
        return false
    }
    func add(_ urls:[URL]) {
        guard !unsafe(inbox) else {alert(Phrase("The inbox cannot be a symbolic link.", "收件夹不能使用符号链接。"));return}
        do {try fm.createDirectory(at:inbox,withIntermediateDirectories:true)} catch {alert(Phrase("Could not create the inbox.", "无法创建收件夹。"));return}
        var count=0
        for url in urls {
            guard url.pathExtension.lowercased()=="pdf", !url.lastPathComponent.hasPrefix("."),
                  let values=try? url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey]),
                  values.isRegularFile==true,values.isSymbolicLink != true,(values.fileSize ?? 0)<=100000000 else {
                alert(Phrase("Choose a local PDF up to 100 MB.", "请选用不超过 100 MB 的本地 PDF。"));continue
            }
            let dest=inbox.appendingPathComponent(url.lastPathComponent)
            if url.standardizedFileURL == dest.standardizedFileURL {needScan=true;continue}
            guard !fm.fileExists(atPath:dest.path) else{alert(Phrase("Already in your inbox · ", "收件夹已有同名文件，已跳过 ") + Phrase(verbatim:url.lastPathComponent));continue}
            let part=inbox.appendingPathComponent(".paperbridge-"+UUID().uuidString)
            do {
                try fm.copyItem(at:url,to:part)
                try fm.moveItem(at:part,to:dest)
                count+=1
            }catch{try? fm.removeItem(at:part);alert(Phrase("Could not add ", "无法添加 ") + Phrase(verbatim:url.lastPathComponent))}
        }
        if count>0 {
            needScan=true; nextTry=Date()
            log(Phrase("PDFs added to Inbox · \(count)", "已加入收件夹 · \(count) 份 PDF"),"tray.and.arrow.down")
        }
    }
    func choose(){
        let panel=NSOpenPanel()
        panel.allowedContentTypes=[.pdf];panel.allowsMultipleSelection=true;panel.canChooseDirectories=false
        panel.prompt=language.text("Add to Inbox", "加入收件夹")
        if panel.runModal() == .OK {add(panel.urls)}
    }
    func chooseBooks(){
        let panel=NSOpenPanel()
        panel.allowedContentTypes=bookTypes.sorted().compactMap{UTType(filenameExtension:$0)}
        panel.allowsMultipleSelection=true;panel.canChooseDirectories=false
        panel.prompt=language.text("Add to KOReader Inbox", "加入 KOReader 收件夹")
        if panel.runModal() == .OK {addBooks(panel.urls)}
    }
    func addBooks(_ urls:[URL]){
        guard paired && !copyingBooks && !testActive else{return}
        guard !unsafe(bookFolder) else{alert(Phrase("The KOReader inbox cannot be a symbolic link.", "KOReader 收件夹不能使用符号链接。"));return}
        copyingBooks=true
        koMessage=Phrase("Copying to the KOReader inbox on this Mac…", "正在复制到 Mac 的 KOReader 收件夹…")
        DispatchQueue.global(qos:.userInitiated).async {
            var count=0,errors=[Phrase]()
            for url in urls {
                guard url.isFileURL, bookTypes.contains(url.pathExtension.lowercased()),
                      !url.lastPathComponent.hasPrefix("."),url.lastPathComponent.utf8.count<=240,
                      let v=try? url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey]),
                      v.isRegularFile==true, v.isSymbolicLink != true,(v.fileSize ?? 0)>0 else{
                    errors.append(Phrase("Check the file type, size and name · ", "格式、大小或文件名不符合要求 · ") + Phrase(verbatim:url.lastPathComponent));continue
                }
                let dest=bookFolder.appendingPathComponent(url.lastPathComponent)
                let part=bookFolder.appendingPathComponent(".copy-"+UUID().uuidString)
                do {
                    try fm.createDirectory(at:bookFolder,withIntermediateDirectories:true)
                    if url.standardizedFileURL != dest.standardizedFileURL {
                        if fm.fileExists(atPath:dest.path){errors.append(Phrase("Already in your inbox · ", "收件夹已有同名文件 · ") + Phrase(verbatim:url.lastPathComponent));continue}
                        try fm.copyItem(at:url,to:part)
                        try fm.moveItem(at:part,to:dest)
                    }
                    count+=1
                }catch{
                    try? fm.removeItem(at:part)
                    errors.append(Phrase("Could not copy · ", "无法复制 · ") + Phrase(verbatim:url.lastPathComponent))
                }
            }
            let n=count,problems=errors
            DispatchQueue.main.async {
                self.copyingBooks=false
                self.koMessage=Phrase("Files added · \(n). ", "已加入 \(n) 份文件。") + (self.autoBooks && !self.paused ? Phrase("They’ll be sent when connected.", "联网后自动发送。"):Phrase("Click Send to start.", "请点「发送」开始传输。"))
                if n>0 {
                    self.log(Phrase(verbatim:"KOReader · ") + self.koMessage,"books.vertical")
                    self.needScan=true;self.bookTry=Date()
                }
                if let first=problems.first {
                    self.koMessage=first+(problems.count>1 ? Phrase("  ·  \(problems.count) issues", " 等 \(problems.count) 项。"):Phrase(verbatim:""))
                    self.alert(self.koMessage)
                }
            }
        }
    }
    func setLogin(_ enabled:Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() }else{try SMAppService.mainApp.unregister()}
            if SMAppService.mainApp.status == .requiresApproval {SMAppService.openSystemSettingsLoginItems()}
        }catch {alert(Phrase("Move PaperBridge to Applications, then add it under Login Items in System Settings.", "请将应用放入「应用程序」，再到系统设置的登录项中添加 PaperBridge。"))}
        loginItem=SMAppService.mainApp.status == .enabled
    }
    func clearSession() {
        credentials.clear();password="";paired=false;online=false
    }
    func forget() {
        guard !busy && !testActive else{return}
        busy=true
        defer {busy=false}
        clearSession()
        saved=false;prefs.set(false,forKey:"saved")
        rediscoverAfter=nil;resetDiscovery()
        paused=false;listing=[];stack=[];selected=[];logs=[]
        koSelection=[];nativeBooks=[];readerBooks=[];koHasRemote=false;koHasNative=false;koQuery="";koCount=0;koInk=false
        headline=Phrase("Disconnected", "已断开");issue=false;message=Phrase("Password removed from this Mac. Tablet settings are unchanged.", "Mac 已移除本应用保存的密码。平板原有设置保持不变。");page = .settings
        if !credentials.deleteSaved() {alert(Phrase("Disconnected. Check PaperBridge in Keychain Access to remove the saved password.", "已断开，钥匙串记录未能删除。请在「钥匙串访问」中检查 PaperBridge。"))}
    }
    private func resetDiscovery() {
        deviceName="remarkable";prefs.removeObject(forKey:"deviceName")
    }
    func askRetry(_ name:String) {
        let a=NSAlert()
        a.messageText=language.text("Have you checked that this file is missing?", "已确认平板没有这份文件？")
        a.informativeText=name+language.text("\nRetrying may create a duplicate if the file was moved to another folder.", "\n若已移动到其他文件夹，重试可能会生成副本。")
        a.addButton(withTitle:language.text("Cancel", "取消"));a.addButton(withTitle:language.text("Retry", "确认重试"))
        if a.runModal() == .alertSecondButtonReturn {run("retry",file:name)}
    }
    func test() {
        guard koCanAct else{return}
        testActive=true;testWrite=testUpload
        testState=Phrase("Checking the awake tablet", "正在检查清醒状态");testInfo=Phrase("Keep the tablet awake and unplug USB.", "请让平板保持唤醒，并拔掉数据线。")
        run("baseline")
    }
    func cancelTest() {
        testActive=false;testSeconds=0;testState=Phrase("Canceled", "已取消");testInfo=Phrase("Normal syncing has resumed.", "日常同步已恢复。");nextTry=Date()
    }
    func sendSelection(_ batch: FinderBatch, native: Bool) {
        guard koCanAct, finder?.id == batch.id, batch.supported, !native || batch.pdfOnly else { return }
        finder = nil
        busy = true
        testingNow = true
        page = native ? .sync : .books
        let note = Phrase("Copying Finder selection…", "正在复制访达所选文件…")
        message = note
        if !native { koMessage = note }
        DispatchQueue.global(qos: .userInitiated).async {
            let result = batch.stage(in: native ? inbox : bookFolder, native: native)
            DispatchQueue.main.async {
                self.busy = false
                self.testingNow = false
                self.needScan = true
                for name in result.skipped {
                    self.log(Phrase("Skipped local file · ", "跳过本地文件 · ") + Phrase(verbatim: name),
                             "exclamationmark.circle", warn: true)
                }
                guard !result.names.isEmpty else {
                    let failure = Phrase("Nothing copied. Check for a name conflict, size limit or unreadable file.",
                                         "未能复制。请检查是否有同名文件、文件过大或无读取权限。")
                    self.alert(failure)
                    if !native { self.koMessage = failure }
                    return
                }
                self.run(native ? "send" : "ko_send", names: result.names, localSkipped: result.skipped.count)
            }
        }
    }
    func tick(){
        if updates.due(Date()) { updates.check() }
        updateIcon?()
        guard !busy else{return}
        if testActive {
            testSeconds=max(0,Int(ceil(testDeadline.timeIntervalSinceNow)))
            if testSeconds==0 {
                if testDeadline.timeIntervalSinceNow < -12 {cancelTest();testState=Phrase("Mac sleep interrupted the test", "Mac 休眠打断了测试");return}
                testState=Phrase("Reconnecting", "正在重新连接");testInfo=Phrase("Keep the tablet asleep until the test finishes.", "请保持平板休眠，等待检测结束。")
                run(testWrite ? "sleep":"sleep_read")
            }
            return
        }
        guard paired && !guided && finder == nil else{return}
        pulse+=1
        if pulse%4==1 {
            let keys:Set<URLResourceKey>=[.contentModificationDateKey,.fileSizeKey,.isRegularFileKey]
            let rows=(try? fm.contentsOfDirectory(at:inbox,includingPropertiesForKeys:Array(keys),options:[.skipsHiddenFiles])) ?? []
            var now=Set(rows.compactMap {url -> String? in
                guard url.pathExtension.lowercased()=="pdf",let v=try? url.resourceValues(forKeys:keys),v.isRegularFile==true else{return nil}
                return "\(url.lastPathComponent)|\(v.fileSize ?? -1)|\(v.contentModificationDate?.timeIntervalSince1970 ?? 0)"
            })
            if !unsafe(bookFolder),let extra=try? fm.contentsOfDirectory(at:bookFolder,includingPropertiesForKeys:Array(keys),options:[.skipsHiddenFiles]){
                for url in extra where bookTypes.contains(url.pathExtension.lowercased()) {
                    if let v=try? url.resourceValues(forKeys:keys),v.isRegularFile==true {
                        now.insert("ko/\(url.lastPathComponent)|\(v.fileSize ?? -1)|\(v.contentModificationDate?.timeIntervalSince1970 ?? 0)")
                    }
                }
            }
            if now != inventory {inventory=now;needScan=true;nextTry=Date();bookTry=Date()}
        }
        if needScan {needScan=false;run("status",automatic:true);return}
        guard !paused else{return}
        if discoveryEnabled, let due=rediscoverAfter, Date()>=due {
            rediscoverAfter=nil;run("discover",automatic:true);return
        }
        if autoBooks && koCount>0 && !copyingBooks && Date()>=bookTry {run("ko_send",automatic:true);return}
        guard Date()>=nextTry else{return}
        if autoSend && queueCount>0 {run("send",automatic:true)}
        else if autoReturn && Date()>=nextPull {run("auto_pull",automatic:true)}
    }
    func explain(_ code:String)->Phrase {
        switch code {
        case "USB_MISSING":return Phrase("Connect the awake tablet directly with a USB data cable, then try again.", "请唤醒平板，用 USB 数据线直连 Mac 后重试。")
        case "USB_CHECK","USB_LINK":return Phrase("Wait for the USB network to appear. Check the cable and allow the accessory on your Mac.", "请允许 Mac 连接配件，检查数据线，等 USB 网络就绪后再试。")
        case "WRONG_MODEL":return Phrase("Only a directly attached reMarkable 2 can be paired.", "仅支持直连的 reMarkable 2。")
        case "NO_WIFI":return Phrase("Join the same private Wi-Fi on the tablet and Mac, then retry.", "请让平板和 Mac 加入同一私人 Wi-Fi 后重试。")
        case "WLAN_ENABLE":return Phrase("The tablet could not enable wireless SSH. Check your firmware.", "平板未能开启无线 SSH，请检查固件支持情况。")
        case "UNPLUG":return Phrase("Unplug the USB cable, then verify over Wi-Fi.", "请拔掉 USB 线后再验证 Wi-Fi。")
        case "NOT_FOUND":return Phrase("No unique local address found. Wake the tablet, use USB Setup or enter its Wi-Fi address.", "未找到唯一的本地地址。请唤醒平板，用 USB 向导读取地址或手动填写。")
        case "AUTH":return Phrase("The tablet rejected the SSH password. Enter it again.", "平板未接受 SSH 密码，请重新输入。")
        case "HOST_KEY":return Phrase("SSH host key missing or changed. Connection stopped. Verify your tablet over USB first.", "设备密钥不匹配或未配对。已停止连接，请先通过 USB 核对平板身份。")
        case "NO_PASSWORD":return Phrase("Keychain access failed. Reconnect in Connection settings.", "无法读取钥匙串，请在连接设置中重新验证。")
        case "IMPORT_HTTP_UNAVAILABLE","IMPORT_ADDRESS_ABSENT":return Phrase("Connect USB and enable USB web interface in Storage on your tablet. Unplug USB and try again.", "请接回 USB，在平板存储设置里打开 USB web interface，再拔线重试。")
        case "WIFI_IP_INVALID","WLAN_IP_MISMATCH","SSH_ADDRESS_MISMATCH":return Phrase("Check the tablet’s Wi-Fi address.", "请核对平板的 Wi-Fi 地址。")
        case "SSH_REFUSED" where guided:return Phrase("Check that wireless SSH is enabled. Reconnect USB and use Start Over to enable it.", "请确认已开启无线 SSH。可接回 USB，点「重新检测」，在向导中勾选开启。")
        case "USB_CONNECTED":return Phrase("Unplug USB before starting the sleep test.", "休眠测试需先拔下 USB 线。")
        case "ALREADY_RUNNING":return Phrase("Another sync is running. Wait for it to finish or stop the older script in Terminal.", "旧版同步脚本仍在运行，请先在终端按 Ctrl+C 结束。")
        case "LAN_ACCESS":return Phrase("Allow PaperBridge under System Settings → Privacy & Security → Local Network, then retry.", "请在 Mac 系统设置的「隐私与安全性 → 本地网络」允许纸桥访问局域网，再重试。")
        case "OFFLINE","SSH_REFUSED","SSH_NO_LOGIN_REPLY","SSH_DISCONNECTED","SSH_TIMEOUT":return Phrase("Wake your tablet. Check its address, wireless SSH and that both devices are on the same Wi-Fi.", "平板可能正在休眠。请确认两台设备在同一 Wi-Fi，地址正确且无线 SSH 已开启。")
        case "KO_DIR":return Phrase("Create /home/root/books on the tablet first. Symbolic links are unsupported.", "请先在平板上创建 /home/root/books 目录，不支持符号链接。")
        case "KO_SPACE":return Phrase("Free up storage on the tablet and retry.", "平板可用空间不足，请先释放空间再重试。")
        case "KO_NAME","KO_FILE":return Phrase("Check the filename and format. Wait for the download to finish.", "请检查文件名、格式和内容，等待下载完成后再发。")
        case "KO_IO":return Phrase("Cannot access books. Check the connection and available storage.", "平板未能读写 books。请核对可用空间和连接。")
        case "LIST_TOO_LARGE":return Phrase("Too many library entries to load at once.", "书库条目过多，本次读取未完成。")
        case "BAD_SELECTION":return Phrase("Reload the library and select 1 to 100 documents.", "请刷新书库并选择 1 至 100 份文档。")
        case "LOCAL_IO":return Phrase("Check local folder permissions and the app installation.", "无法读写本地文件或启动组件，请检查目录权限。")
        case "SLEEP_UNCERTAIN":return Phrase("Check My files for the test page. It won’t be sent again automatically.", "未确认测试页是否到达，请查看 My files。不会自动重发。")
        default:return Phrase("Check the connection and retry. Error code ", "操作没有完成，请检查连接。错误码 ") + Phrase(verbatim:code)
        }
    }
    func run(_ what:String,automatic:Bool=false,file:String="",folderID:String?=nil,names:[String]?=nil,localSkipped:Int=0) {
        guard !busy, !guided || (what=="pair" && setupStep == .wireless) else{return}
        if testActive && !["baseline","sleep","sleep_read"].contains(what){return}
        let pairing=what=="pair"
        let addr=pairing ? draftIP.trimmingCharacters(in:.whitespacesAndNewlines):savedIP
        guard !addr.isEmpty || what=="discover" else{page = .settings;alert(explain("WIFI_IP_INVALID"));return}
        busy=true
        if what=="discover" {lastLookup=Date();rediscoverAfter=nil}
        let authAction = what=="discover" && !paired ? "pair" : what
        readingKeychain = credentials.needsKeychain(authAction, draft: password, saved: saved)
        credentials.resolveAsync(authAction,draft:password,saved:saved){ [weak self] secret in
            self?.readingKeychain = false
            self?.execute(what,addr:addr,secret:secret,automatic:automatic,file:file,folderID:folderID,names:names,localSkipped:localSkipped)
        }
    }
    private func execute(_ what:String,addr:String,secret:String,automatic:Bool,file:String,folderID:String?,names:[String]?,localSkipped:Int) {
        let pairing=what=="pair" || (what=="discover" && !paired)
        if what != "status" && secret.isEmpty {
            testActive=false;clearSession();page = .settings;headline=Phrase("Waiting for access", "等待授权")
            if guided {setupStep = .trust}
            alert(explain("NO_PASSWORD"));busy=false;return
        }
        let mode=what=="pair" ? (guided ? "pair_wireless" : "verify") : what
        let isKO=what.hasPrefix("ko_")
        if isKO {
            koJob=["ko_catalog":Phrase("Loading My files…", "正在读取 My files…"),"ko_ls":Phrase("Loading books…", "正在读取 books…"),"ko_copy":Phrase("Copying originals…", "正在复制原件…"),"ko_ink":Phrase("Rendering PDFs with handwriting…", "正在生成带笔迹的 PDF…"),"ko_send":Phrase("Sending to KOReader…", "正在发送到 KOReader…")][what]
        }
        var payload:[String:Any]=["mode":mode,"ip":addr,"deviceName":deviceName,"password":secret,"folder":folderID ?? selectedFolder,"ids":Array(isKO ? koSelection : selected),"file":file]
        if let names { payload["names"] = names }
        let req = payload
        let keep=remember
        if what == "verify" {
            headline = Phrase("Connecting", "正在连接")
            message = Phrase("Checking the tablet over Wi-Fi…", "正在通过 Wi-Fi 验证平板…")
        }
        if what != "status" {testingNow=true}
        let key=secret
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            let result=Engine.execute(req) { [weak self] event in
                DispatchQueue.main.async { [weak self] in self?.transfer = event }
            }
            DispatchQueue.main.async { [weak self] in
                guard let s=self else{return}
                defer {s.busy=false;s.testingNow=false;s.koJob=nil;s.transfer=nil}
                guard let r=result else{
                    s.nextTry=Date().addingTimeInterval(120);s.bookTry=s.nextTry;if s.testActive {s.testState=Phrase("Test interrupted", "测试中断");s.testInfo=Phrase("The sync engine did not respond. Check the app installation.", "本地同步组件没有响应，请检查应用是否完整。")};s.testActive=false
                    s.alert(Phrase("The sync engine did not respond. Check the app installation.", "同步组件没有返回结果，请检查应用是否完整。"))
                    return
                }
                if what=="discover" && !r.ok && automatic && ["NOT_FOUND","OFFLINE","SSH_TIMEOUT","SSH_REFUSED","SSH_NO_LOGIN_REPLY"].contains(r.error) {
                    s.rediscoverAfter=Date().addingTimeInterval(180)
                    return
                }
                if what=="discover" && r.ok && r.login, let found=r.address {
                    s.draftIP=found;s.savedIP=found;prefs.set(found,forKey:"ip")
                    s.log(Phrase("Verified Wi-Fi address · ","已验证无线地址 · ") + Phrase(verbatim:found),"wifi")
                    s.needScan=true
                }
                if r.ok && r.login, let name=r.deviceName ?? (s.guided ? s.newDeviceName : nil) {
                    s.deviceName=name;prefs.set(name,forKey:"deviceName")
                }
                if r.ok || what=="status" {
                    s.queueCount=r.waiting;s.held=r.held;s.koCount=r.bookWaiting
                }
                var keychainWarning:Phrase?
                let invalidSession=["AUTH","HOST_KEY","WLAN_IP_MISMATCH","SSH_ADDRESS_MISMATCH"].contains(r.error)
                if pairing && r.login && !invalidSession && (r.ok || (!s.guided && what=="pair")) {
                    let verified=r.address ?? addr
                    s.savedIP=verified;s.draftIP=verified;prefs.set(verified,forKey:"ip")
                    s.password="";s.paired=true
                    s.guided=false;s.setupStep = .cable;s.trustedUSB=false;s.enableWireless=false
                    s.fingerprint="";s.setupNotice=nil;s.newDeviceName=nil
                    let outcome=s.credentials.accept(key,keep:keep,saved:s.saved)
                    s.saved=outcome.saved;prefs.set(outcome.saved,forKey:"saved")
                    keychainWarning=outcome.warning
                    s.log(s.saved ? Phrase("Tablet verified. Password saved in Keychain.", "已验证平板，密码保存在本机钥匙串。"):Phrase("Tablet verified. Password kept for this session only.", "已验证平板，仅在本次运行中记住密码。"),"lock.fill")
                    s.needScan=true
                    if r.ok {s.page = .sync}
                }
                for e in r.events {
                    let warned=["BOOK_FAILED","BOOK_CONFLICT","PULL_FAILED","REVIEW","PULL_MISSING","SKIP_SIZE","SKIP_NAME","SKIP_INCOMPLETE","SKIP_TITLE","SKIP_VERSION"].contains(e.code)
                    let symbol=warned ? "exclamationmark.circle":(e.code=="PULL_SAVED" ? "arrow.down.circle":"arrow.up.circle")
                    s.log(e.phrase,symbol,warn:warned)
                }
                if what=="status" {
                    if !r.ok && !s.issue {s.alert(s.explain(r.error))}
                    return
                }
                if r.ok {
                    s.rediscoverAfter=nil
                    if r.connected {s.online=true;s.lastSuccess=Date()}
                    s.issue=false;if r.connected {s.headline=Phrase("Connected", "连接正常")}
                    if isKO {
                        s.bookDelay=15;s.bookTry=Date().addingTimeInterval(r.bookWaiting>0 ? 4:0)
                    }else{s.backoff=15;s.nextTry=Date().addingTimeInterval(r.waiting>0 ? 6:0)}
                    if ["auto_pull","refresh","pull"].contains(what){s.nextPull=Date().addingTimeInterval(600)}
                    switch what {
                    case "ko_ls":
                        s.readerBooks=r.items;s.koHasRemote=true;s.koQuery=""
                        s.koMessage=Phrase("Files in books and its subfolders · \(r.items.count)", "books 及其副本目录中有 \(r.items.count) 份文件。")
                        s.message=s.koMessage
                    case "ko_catalog":
                        s.nativeBooks=r.items;s.koHasNative=true;s.koSelection=[];s.koQuery="";s.koInk=false
                        s.koMessage=Phrase("Documents in My files · \(r.items.count)", "从 My files 读取了 \(r.items.count) 份文档。")
                        s.message=s.koMessage
                    case "ko_send","ko_copy","ko_ink":
                        let dest=what=="ko_ink" ? "books/Annotated":what=="ko_copy" ? "books/My files":"books"
                        var line=Phrase("\(dest)  ·  Added \(r.sent)", "\(dest)  ·  新增 \(r.sent) 份")
                        if r.unchanged>0 {line+=Phrase("  ·  Already there \(r.unchanged)", "，已有 \(r.unchanged) 份")}
                        if r.skipped>0 {line+=Phrase("  ·  Name conflicts \(r.skipped)", "，同名跳过 \(r.skipped) 份")}
                        if r.failed>0 {line+=Phrase("  ·  Failed \(r.failed)", "，失败 \(r.failed) 份")}
                        if r.sent+r.unchanged+r.skipped+r.failed==0 {line=Phrase("No new books to send.", "没有待传新书。")}
                        if what != "ko_send" {s.koSelection=Set(r.retryIDs)}
                        if r.sent>0 || r.unchanged>0 {s.readerBooks=[];s.koHasRemote=false}
                        s.koMessage=line;s.message=line
                        s.issue=r.failed+r.skipped>0
                        if s.issue,let detail=r.events.first(where:{["BOOK_FAILED","BOOK_CONFLICT"].contains($0.code)}) {
                            s.message=detail.phrase
                        }
                        s.log(line,"books.vertical",warn:s.issue)
                    case "baseline":
                        s.testSeconds=75;s.testDeadline=Date().addingTimeInterval(75)
                        s.testState=Phrase("Put your tablet to sleep now", "现在请让平板休眠");s.testInfo=Phrase("Press the power button. Wait for the sleep screen before closing the cover. Keep your Mac awake.", "轻按电源键，确认显示休眠画面再合盖。保持 Mac 唤醒。")
                        s.message=Phrase("Awake check passed. SSH disconnected.", "基准检查通过，已断开 SSH。");s.log(s.message,"moon")
                        NSSound.beep()
                    case "sleep","sleep_read":
                        s.testActive=false;s.testState=what=="sleep" ? Phrase("Test page received", "已确认新测试页"):Phrase("Library reached", "成功读取书库")
                        s.testInfo=what=="sleep" ? Phrase("A new connection uploaded the test page and verified its ID. If the tablet stayed asleep, it received the page in sleep mode.", "新连接已完成上传并核对文档 ID。若平板全程保持休眠，此次休眠收件成功。"):Phrase("A new connection read the library. No files were sent.", "新连接可以读取书库。此次没有发送文件。")
                        s.message=s.testState;s.log(s.message,"moon.stars")
                    case "list":
                        s.listing=r.items;s.loaded=true;s.selected=[];s.search=""
                        s.message=Phrase("Folder loaded.", "已读取当前目录。")
                    case "pull","auto_pull","fetch","refresh":
                        s.message=Phrase("Sent \(r.sent)  ·  Exported \(r.saved)  ·  Skipped \(r.unchanged + r.skipped)", "发送 \(r.sent) 份，回传 \(r.saved) 份，跳过 \(r.unchanged + r.skipped) 份。")
                        if r.failed>0{s.issue=true;s.message+=Phrase("  ·  Export failures \(r.failed)", " 另有 \(r.failed) 份回传失败。")}
                        if !automatic || r.saved>0 || r.failed>0 {s.log(s.message,"arrow.down.doc",warn:s.issue)}
                        if what=="fetch" {s.selected=[]}
                    case "send","retry":
                        s.message=Phrase("PDFs added \(r.sent)  ·  Skipped \(r.skipped)", "新增 \(r.sent) 份 PDF，跳过 \(r.skipped) 份。")
                        if !r.held.isEmpty {s.message+=Phrase("  Check the tablet for unconfirmed uploads.", " 有未确认记录，请检查平板。");s.issue=true}
                        if r.sent==0 && r.skipped==0 && !automatic && r.held.isEmpty {s.message=Phrase("No new files to send.", "没有等待发送的新文件。")}
                    default:
                        s.message=Phrase("Connected to the library over Wi-Fi.", "已确认无线书库可用。")
                        s.log(s.message,"wifi")
                    }
                    if localSkipped > 0 {
                        s.issue = true
                        s.message += Phrase("  ·  Local files skipped \(localSkipped)", "  ·  本地跳过 \(localSkipped) 份")
                        if isKO { s.koMessage = s.message }
                    }
                    if let warning=keychainWarning {s.alert(warning)}
                } else {
                    s.online=false;s.headline=Phrase("Waiting to connect", "等待连接")
                    let reason=s.explain(r.error)
                    if invalidSession {
                        s.clearSession();s.page = .settings;s.rediscoverAfter=nil
                        if s.guided {s.setupStep = .cable;s.enableWireless=false;s.trustedUSB=false;s.fingerprint=""}
                    } else if s.paired && !s.testActive && !s.guided && !pairing &&
                                ["OFFLINE","SSH_REFUSED","SSH_NO_LOGIN_REPLY","SSH_TIMEOUT","SSH_DISCONNECTED","NOT_FOUND"].contains(r.error) {
                        s.rediscoverAfter=max(Date(),s.lastLookup.addingTimeInterval(180))
                    }
                    if s.testActive {
                        s.testActive=false
                        s.testState=what=="baseline" ? Phrase("Awake check failed", "清醒时未连通"):Phrase("Sleep test inconclusive", "本次没有确认休眠接收")
                        s.testInfo=reason + Phrase(verbatim:"  "+r.error)
                    }
                    if what=="auto_pull" {s.nextPull=Date().addingTimeInterval(120)}
                    if isKO {
                        s.koMessage=reason
                        s.bookTry=Date().addingTimeInterval(s.bookDelay);s.bookDelay=min(90,s.bookDelay*2)
                    }else{s.nextTry=Date().addingTimeInterval(s.backoff);s.backoff=min(90,s.backoff*2)}
                    if !automatic || s.message != reason {s.alert(reason)}
                    if localSkipped > 0 {
                        s.issue = true
                        s.message += Phrase("  ·  Local files skipped \(localSkipped)", "  ·  本地跳过 \(localSkipped) 份")
                        if isKO { s.koMessage = s.message }
                    }
                    if let warning=keychainWarning {s.alert(reason + Phrase(verbatim:" ") + warning)}
                }
            }
        }
    }
}
