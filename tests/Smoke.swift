import Foundation
import Security
// A malformed address stops before home-folder access or any connection.
// This tests the packaged Swift -> Python -> Swift protocol and the error map.
@main struct Smoke {
  static func credentials() {
    var reads=0, writes=0, deletes=0
    var item:String?="example"
    var allow=true
    let session=CredentialSession(
        read:{reads+=1;return allow ? item:nil},
        write:{value in writes+=1;if !allow {return errSecAuthFailed};item=value;return errSecSuccess},
        remove:{deletes+=1;if !allow {return errSecAuthFailed};item=nil;return errSecSuccess})
    func request(_ action:String,_ draft:String="",saved:Bool=true)->String {
        session.resolve(action,draft:draft,saved:saved)
    }
    let transfers=["send","pull","fetch","refresh","auto_pull","list","retry","baseline","sleep",
                   "sleep_read","ko_catalog","ko_copy","ko_send","ko_ls","ko_ink"]
    precondition(request("status").isEmpty && reads==0)
    precondition(request("verify")=="example")
    // Cached before any network result. Offline retries use the same session.
    for _ in 0..<10 {
        for action in transfers {precondition(request(action,"ignored")=="example")}
    }
    precondition(request("status").isEmpty && request("pair")=="example")
    precondition(session.accept("example",keep:true,saved:true).saved)
    precondition(reads==1 && writes==0 && deletes==0)
    print("150 operations, 1 simulated Keychain read, 0 writes")
    precondition(request("pair","draft")=="draft" && request("send")=="example")
    session.clear()
    allow=false
    precondition(request("verify").isEmpty && reads==2)
    for action in transfers {precondition(request(action).isEmpty)}
    precondition(reads==2)
    allow=true
    precondition(request("pair")=="example" && reads==3)
    precondition(session.accept("new",keep:true,saved:true).saved && writes==1)
    precondition(request("send")=="new" && reads==3)
    precondition(!session.accept("new",keep:false,saved:true).saved && deletes==1)
    precondition(request("ko_ls",saved:false)=="new")
    session.clear()
    precondition(request("verify",saved:false).isEmpty && reads==3)
    precondition(request("pair","fresh",saved:false)=="fresh" && reads==3)
    precondition(session.accept("fresh",keep:true,saved:false).saved && writes==2)
    precondition(request("pull")=="fresh" && reads==3)
    allow=false
    precondition(session.accept("changed",keep:true,saved:true).warning != nil)
    precondition(request("send",saved:false)=="changed")
    precondition(session.accept("changed",keep:false,saved:true).warning != nil)
    session.clear()
    precondition(request("send").isEmpty && reads==3)
    print("Session reset, denied access, retry, pairing and changes OK")
  }
  static func languages() {
    let suite = "paperbridge.smoke." + UUID().uuidString
    let defaults = UserDefaults(suiteName:suite)!
    defer { defaults.removePersistentDomain(forName:suite) }
    for identifier in ["zh-Hans-CN", "zh-Hant-HK", "zh_TW", "zh"] {
        precondition(InterfaceLanguage.initial(in:defaults,preferred:[identifier]) == .chinese)
    }
    defaults.set("unsupported",forKey:InterfaceLanguage.preferenceKey)
    precondition(InterfaceLanguage.initial(in:defaults,preferred:["fr-FR","zh"]) == .english)
    precondition(InterfaceLanguage.initial(in:defaults,preferred:[]) == .english)

    let s = Store(languageDefaults:defaults)
    s.language = .english
    s.page = .books
    s.koSelection = ["1"]
    s.queueCount = 2
    s.log(Note(code:"IMPORTED",text:"论文.pdf",reason:nil).phrase)
    let event = s.logs[0].id
    var refreshes = 0
    s.languageChanged = { refreshes += 1 }
    s.language = .chinese
    precondition(refreshes == 1 && Store(languageDefaults:defaults).language == .chinese)
    precondition(s.logs[0].text.inLanguage(s.language) == "论文.pdf  ·  已在 My files 确认。")
    s.language = .english
    precondition(refreshes == 2 && InterfaceLanguage.initial(in:defaults,preferred:["zh"]) == .english)
    precondition(s.logs.count == 1 && s.logs[0].id == event)
    precondition(s.logs[0].text.inLanguage(s.language) == "论文.pdf  ·  Added to My files.")
    precondition(s.page == .books && s.koSelection == ["1"] && s.queueCount == 2)
    let failure = Note(code:"PULL_FAILED",text:"书.pdf",reason:"EXPORT_SPACE").phrase
    precondition(failure.en.contains("disk space") && failure.zh.contains("空间不足"))
    print("Language defaults, live switching, persistence and document names OK")
  }
  static func asyncCredentials() {
    var replies = 0
    let session = CredentialSession(read:{
        precondition(!Thread.isMainThread)
        return "demo"
    })
    precondition(session.needsKeychain("verify",draft:"",saved:true))
    precondition(!session.needsKeychain("send",draft:"",saved:true))
    session.resolveAsync("verify",draft:"",saved:true){ key in
        precondition(Thread.isMainThread && key=="demo")
        replies+=1
    }
    let deadline=Date().addingTimeInterval(5)
    while replies==0 && Date()<deadline {
        RunLoop.main.run(until:Date().addingTimeInterval(0.01))
    }
    precondition(!session.needsKeychain("verify",draft:"",saved:true))
    precondition(replies==1 && session.resolve("discover",draft:"",saved:true)=="demo")
    print("Background Keychain read and cached discovery OK")
  }
  static func updates() {
    let suite = "paperbridge.updates." + UUID().uuidString
    let defaults = UserDefaults(suiteName:suite)!
    defer { defaults.removePersistentDomain(forName:suite) }
    let checker = UpdateChecker(defaults: defaults)
    let now = Date()
    precondition(!checker.automatic && !checker.due(now))
    checker.automatic = true
    precondition(checker.due(now))
    defaults.set(now, forKey: "lastUpdateCheck")
    precondition(!checker.due(now.addingTimeInterval(86399)))
    precondition(UpdateChecker(defaults: defaults).due(now.addingTimeInterval(86400)))
    func check(_ tag: String, draft: Bool = false, preview: Bool = false) -> UpdateState {
        let data = try! JSONSerialization.data(withJSONObject: ["tag_name": tag, "draft": draft, "prerelease": preview])
        return StableRelease.evaluate(data, installed: "1.9.3")
    }
    precondition(check("v1.9.4") == .available("v1.9.4"))
    precondition(check("v1.10.0") == .available("v1.10.0"))
    precondition(check("v1.9.3") == .current && check("v1.8.50") == .current)
    precondition(check("v2.0.0", draft: true) == .failed && check("v2.0.0", preview: true) == .failed)
    for bad in ["v2..0","v2.0.0-rc1","2.0.0","v2.0.0/../../","v02.0.0","v-2.3.4","v2.0.0\n"] {
        precondition(check(bad) == .failed)
    }
    print("Update opt-in, daily scheduling, stable versions and malformed releases OK")
  }
  static func transfers() throws {
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer {try? fm.removeItem(at: root)}
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    let target = root.appendingPathComponent("Inbox")
    let file = root.appendingPathComponent("论文.pdf")
    let ebook = root.appendingPathComponent("sample.epub")
    let link = root.appendingPathComponent("link.pdf")
    try Data("sample".utf8).write(to: file)
    try Data("ebook".utf8).write(to: ebook)
    try fm.createSymbolicLink(at: link, withDestinationURL: file)
    let batch = FinderBatch(files: [file])
    let mixed = FinderBatch(files: [file, ebook])
    precondition(batch.supported && batch.pdfOnly && mixed.supported && !mixed.pdfOnly)
    precondition(!FinderBatch(files: []).supported && !FinderBatch(files: [file,file]).supported)
    precondition(!FinderBatch(files: [URL(string: "https://example.org/file.pdf")!]).supported)
    precondition(mixed.stage(in: target, native: true).names.isEmpty)
    precondition(!fm.fileExists(atPath: target.path))
    precondition(batch.stage(in: target, native: true).names == ["论文.pdf"])
    precondition(batch.stage(in: target, native: true).names == ["论文.pdf"])
    try Data("different".utf8).write(to: file)
    precondition(batch.stage(in: target, native: true).names.isEmpty)
    precondition(FinderBatch(files: [link]).stage(in: target, native: true).names.isEmpty)
    let copy = try Data(contentsOf: target.appendingPathComponent("论文.pdf"))
    precondition(copy == Data("sample".utf8))
    let raw = Data("{\"stage\":\"upload\",\"name\":\"论文.pdf\",\"index\":1,\"count\":2,\"done\":10,\"total\":20}\n".utf8)
    var reader = EngineReader()
    var seen = [TransferProgress]()
    for byte in raw { reader.feed(Data([byte])) { seen.append($0) } }
    reader.feed(raw + raw) { seen.append($0) }
    precondition(seen.count == 3 && seen[0].fraction == 0.5 && seen[0].name == "论文.pdf")
    print("Finder selection, conflicts, symlinks and fragmented UTF-8 messages OK")
  }
  static func main() throws {
    updates()
    try transfers()
    asyncCredentials()
    languages()
    credentials()
    for (query, expected) in [
        (["mode":"verify", "ip":"0.0.0.0","password":"测试，不是密码"],"WIFI_IP_INVALID"),
        (["mode":"list", "ip":"10.11.99.1","password":"dummy"],"WIFI_IP_INVALID"),
        (["mode":"discover","deviceName":"example.org"],"NOT_FOUND"),
        (["mode":"unknown", "ip":"0.0.0.0"],"BAD_REQUEST")] {
        guard let answer=Engine.execute(query), !answer.ok, !answer.login,
          !answer.connected, answer.events.isEmpty, answer.error==expected else {
            fatalError("JSON bridge test failed")
        }
    }
    print("Swift ↔ Python OK")
  }
}
