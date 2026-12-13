import SwiftUI
import AppKit
import UniformTypeIdentifiers

extension View {
    func panel(_ pad:CGFloat=16) -> some View {
        self.padding(pad).frame(maxWidth:.infinity,alignment:.leading)
            .background(RoundedRectangle(cornerRadius:13).fill(Color(nsColor:.controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius:13).stroke(Color.secondary.opacity(0.16)))
    }
    func actionButton()->some View { self.buttonStyle(.borderedProminent).tint(jade).controlSize(.large) }
}

struct RootView:View {
    @ObservedObject var s:Store
    private func t(_ en:String, _ zh:String) -> String { s.language.text(en, zh) }
    private func show(_ phrase:Phrase) -> String { phrase.inLanguage(s.language) }
    private var version: String {
        let value = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        return t(value.isEmpty ? "reMarkable 2" : "Version " + value, "PaperBridge " + value)
    }
    var body:some View {
        HStack(spacing:0) {
            rail.frame(width:196)
            Divider()
            VStack(alignment:.leading,spacing:16) {
                header
                if let p = s.transfer { transferRow(p) }
                if s.finder != nil && (!s.paired || s.guided) {
                    HStack {
                        Label(t("Connect to review files from Finder.", "连接后可确认访达选中的文件。"), systemImage: "doc.on.doc")
                        Spacer()
                        Button(t("Cancel", "取消")) { s.finder = nil }
                    }.panel(10)
                }
                if s.issue && s.page != .test {
                    Label(show(s.message),systemImage:"exclamationmark.circle.fill")
                        .foregroundStyle(.orange).font(.callout).fixedSize(horizontal:false,vertical:true)
                }
                switch s.page {
                case .sync:dashboard
                case .books:bookPage
                case .settings:settings
                case .library:library
                case .test:sleepTest
                }
            }.padding(24).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
            .background(Color(nsColor:.windowBackgroundColor))
        }.frame(minWidth:854,minHeight:586)
        .environment(\.locale, s.language.locale)
        .tint(jade)
        .sheet(item: Binding(get: { s.paired && !s.guided && !s.showUpdates ? s.finder : nil },
                              set: { s.finder = $0 })) { batch in
            FinderReview(s: s, batch: batch).id(batch.id).tint(jade)
        }
        .sheet(isPresented: $s.showUpdates) {
            VStack(alignment: .trailing, spacing: 16) {
                UpdatesPanel(checker: s.updates, language: s.language)
                Button(t("Done", "完成")) { s.showUpdates = false }.keyboardShortcut(.defaultAction)
            }.padding(22).frame(width: 452).tint(jade)
        }
        .alert(t("Forget the password on this Mac?", "从本机忘记密码？"),isPresented:$s.confirmForget) {
            Button(t("Cancel", "取消"),role:.cancel){}
            Button(t("Forget and Disconnect", "移除并断开"),role:.destructive){s.forget()}
        } message:{Text(t("Tablet settings, documents and transfer history will stay intact.", "不会修改平板设置、论文或发送记录。"))}
    }
    @Environment(\.colorScheme) var scheme
    var rail:some View {
        VStack(alignment:.leading,spacing:5) {
            HStack(spacing:9) {
                Image(nsImage:NSApplication.shared.applicationIconImage).resizable().frame(width:43,height:43)
                VStack(alignment:.leading,spacing:1){
                    Text(t("PaperBridge", "纸桥")).font(.system(size:18,weight:.semibold)).lineLimit(1).minimumScaleFactor(0.88)
                    Text(version).font(.system(size:11,weight:.medium,design:.rounded)).foregroundStyle(.secondary)
                }
            }.padding(.bottom,24).padding(.horizontal,6)
            ForEach(Page.allCases,id:\.rawValue){item in
                Button {s.page=item} label:{
                    HStack(spacing:10){
                        Image(systemName:item.icon).font(.system(size:15,weight:.medium)).frame(width:20)
                        Text(show(item.name)).font(.system(size:14,weight:s.page==item ? .semibold:.regular))
                        Spacer()
                        if item == .books && s.koCount>0 {Text(String(s.koCount)).font(.caption.monospacedDigit())}
                        if item == .sync && s.queueCount>0 {Text(String(s.queueCount)).font(.caption.monospacedDigit())}
                    }.padding(.horizontal,12).frame(height:38)
                        .foregroundColor(s.page==item ? .white:.primary)
                        .background(RoundedRectangle(cornerRadius:9).fill(s.page==item ? jade:.clear))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).disabled((!s.paired || s.guided) && item != .settings)
            }
            Spacer()
            ReleaseLink(checker: s.updates, language: s.language).padding(.leading, 9)
            HStack(spacing:6) {
                Image(systemName:"globe").foregroundStyle(.secondary).accessibilityHidden(true)
                Picker(t("Language", "界面语言"), selection:$s.language) {
                    ForEach(InterfaceLanguage.allCases) { lang in
                        Text(verbatim:lang.name).tag(lang)
                    }
                }
                .labelsHidden().pickerStyle(.menu).frame(maxWidth:.infinity)
                .accessibilityLabel(t("Language", "界面语言"))
            }.padding(.horizontal,9).padding(.bottom,8)
            if s.paired {
                Button {s.paused.toggle()} label:{
                    Label(s.paused ? t("Resume auto-sync", "恢复自动同步"):t("Pause auto-sync", "暂停自动同步"),systemImage:s.paused ? "play.circle":"pause.circle")
                }.buttonStyle(.plain).foregroundStyle(.secondary).padding(.bottom,8).padding(.leading,9)
                .disabled(s.testActive)
            }
            Divider()
            VStack(alignment:.leading,spacing:7) {
                Label("reMarkable 2",systemImage:"ipad.portrait").font(.subheadline.weight(.semibold))
                Text(s.activeIP.isEmpty ? t("No IP address", "尚未设置 IP") : s.activeIP).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                HStack(spacing:6) {
                    Circle().fill(!s.paired ? Color.gray:s.online ? sea:Color.orange).frame(width:7,height:7)
                    Text(!s.paired ? t("Not connected", "待连接") : s.paused ? t("Auto-sync paused", "自动同步已暂停"):show(s.headline)).font(.caption)
                }
            }.padding(.horizontal,10).padding(.top,13)
        }.padding(.horizontal,13).padding(.vertical,24).frame(maxHeight:.infinity)
        .background(scheme == .dark ? Color(red:0.105,green:0.145,blue:0.145):Color(red:0.936,green:0.962,blue:0.958))
    }
    var header:some View {
        HStack(alignment:.center) {
            VStack(alignment:.leading,spacing:6) {
                Text(show(s.page.name)).font(.system(size:25,weight:.semibold))
                Text(headerText).foregroundStyle(.secondary).font(.callout).lineLimit(2)
            }
            Spacer()
            if (s.testingNow || s.readingKeychain) && s.transfer == nil {ProgressView().controlSize(.small)}
            if s.page == .sync {
                Button{ s.run("send") }label:{Label(t("Send Now", "立即发送"),systemImage:"arrow.up.circle")}.actionButton().disabled(!s.canAct)
            }
            if s.page == .books {
                Button{s.openFolder(bookFolder)}label:{Label(t("Mac Inbox", "Mac 收件夹"),systemImage:"folder")}.controlSize(.large)
            }
            if s.page == .library {
                Button{ s.openFolder(returns) }label:{Label(t("Open Folder", "打开回传目录"),systemImage:"folder")}.controlSize(.large)
            }
        }
    }
    func transferRow(_ p: TransferProgress) -> some View {
        VStack(spacing: 7) {
            HStack(spacing: 10) {
                if p.fraction == nil { ProgressView().controlSize(.small) }
                Text(p.label(s.language)).fontWeight(.semibold).foregroundStyle(jade).fixedSize()
                Text(verbatim: p.name).lineLimit(1).truncationMode(.middle).help(p.name)
                Spacer(minLength: 0)
                Text(p.amount).foregroundStyle(.secondary).fixedSize()
            }.font(.callout.monospacedDigit())
            if let fraction = p.fraction {
                ProgressView(value: fraction).progressViewStyle(.linear)
            }
        }.panel(12)
    }
    var headerText:String {
        if s.readingKeychain {
            return t("Waiting for Keychain. Check for a macOS password prompt.",
                     "正在等待钥匙串授权，请查看 macOS 是否弹出密码提示。")
        }
        if let p = s.transfer {
            switch p.stage {
            case "verify": return t("Waiting for the tablet to confirm receipt.", "等待平板确认接收结果。")
            case "render": return t("The tablet is preparing your PDF with handwriting.", "平板正在生成带笔迹的 PDF。")
            case "download": return t("Receiving from reMarkable 2 over Wi-Fi.", "正在通过 Wi-Fi 从 reMarkable 2 接收。")
            case "extract": return t("Preparing the original for KOReader.", "正在为 KOReader 提取原件。")
            default: return t("Sending to reMarkable 2 over Wi-Fi.", "正在通过 Wi-Fi 发送到 reMarkable 2。")
            }
        }
        switch s.page {
        case .settings:return t("Pair your tablet over USB before connecting over Wi-Fi.", "仅连接已通过 USB 验证过的这台平板。")
        case .sync:return s.testActive ? t("Automatic transfers are on hold during the sleep test.", "正在测试休眠，自动任务暂时等待。"):s.issue ? t("Files will stay queued until the tablet reconnects.", "连接恢复后，待发送文件会继续排队。"):show(s.message)
        case .books:return t("Open books in KOReader on the tablet. Copies stay separate from My files.", "在平板的 KOReader 里打开主目录 → books。这里的副本与原生书库相互独立。")
        case .library:return t("Export PDFs with handwriting while keeping the originals on your Mac.", "平板导出带笔迹的 PDF，Mac 上的原件保持不变。")
        case .test:return t("Check whether a new Wi-Fi connection works while your tablet sleeps.", "断开现有连接后，再用新连接检查休眠收件。")
        }
    }
    var wizard:some View {
        let phases = [t("USB cable","USB 直连"),t("Identity","核对身份"),t("Wi-Fi","无线验证")]
        let step = s.setupStep == .cable ? 0 : s.setupStep == .trust ? 1 : 2
        return VStack(alignment:.leading,spacing:16) {
            HStack {
                Label(t("Set up your tablet", "连接你的平板"),systemImage:"ipad.landscape").font(.title3.bold())
                Spacer()
                Button(t("Manual Settings", "手动设置")){s.manualSetup()}.buttonStyle(.link)
            }
            HStack(spacing:10) {
                ForEach(phases.indices,id:\.self){ i in
                    if i>0 {Rectangle().fill(Color.secondary.opacity(0.25)).frame(height:1)}
                    HStack(spacing:7) {
                        Image(systemName:i < step ? "checkmark.circle.fill" : "\(i+1).circle.fill").font(.title2)
                        Text(phases[i]).font(.headline)
                    }.foregroundStyle(i<=step ? jade:Color.secondary).fixedSize()
                }
            }
            Divider()
            switch s.setupStep {
            case .cable:
                Image(systemName:"cable.connector").font(.system(size:34)).foregroundStyle(jade)
                Text(t("Connect your reMarkable 2 by USB", "用数据线连接 reMarkable 2")).font(.headline)
                Text(t("Unlock the tablet and plug it directly into this Mac. Allow the accessory if prompted. Keep both devices on the same private Wi-Fi.", "唤醒并解锁平板，用 USB 数据线直连 Mac。如有配件提示，请允许连接。两台设备需接入同一个可信的私人 Wi-Fi。"))
                Text(t("PaperBridge checks the USB connection and reads the tablet’s public SSH fingerprint. No password is sent at this step.", "这一步仅检查 USB 连接并读取平板的 SSH 公钥指纹，不发送密码。")).foregroundStyle(.secondary)
            case .trust:
                VStack(alignment:.leading,spacing:5) {
                    Text(t("USB host fingerprint", "USB 主机密钥指纹")).font(.headline)
                    Text(verbatim:s.fingerprint).font(.system(.body,design:.monospaced)).textSelection(.enabled)
                    Text(t("Stop if the device or a previously recorded fingerprint differs.", "若设备不符或与之前记录的指纹不同，请停止。")).foregroundStyle(.secondary)
                }
                Toggle(t("I trust this directly connected tablet and its fingerprint.", "我确认是自己的直连平板，并信任此指纹。"),isOn:$s.trustedUSB)
                SecureField(s.saved ? t("Leave blank to use the saved password","已记住密码，可留空") : t("Tablet SSH password","平板 SSH 密码"),text:$s.password)
                    .textFieldStyle(.roundedBorder).controlSize(.large).disabled(!s.trustedUSB)
                Text("Settings → Help → Copyrights and licenses → GPLv3 Compliance").font(.callout).foregroundStyle(.secondary)
                VStack(alignment:.leading,spacing:5) {
                    Toggle(t("Enable wireless SSH on the tablet", "在平板上开启无线 SSH"),isOn:$s.enableWireless)
                    Text(t("Skip if already enabled. This setting persists and lets other devices on the network attempt a root login. Use only on trusted Wi-Fi.", "已开启可跳过。此设置会持续生效，同一网络的其他设备可以尝试以 root 登录平板。仅在可信网络上开启。"))
                        .font(.callout).foregroundStyle(.secondary)
                }
            case .wireless:
                Label(t("Wi-Fi address · ","无线地址 · ")+s.draftIP,systemImage:"wifi").font(.headline).foregroundStyle(jade)
                Text(t("1. While still connected by USB, enable USB web interface in Settings → Storage on the tablet.", "1. 保持接线，在平板 Settings → Storage 开启 USB web interface。"))
                Text(t("2. Close any browser tab showing the tablet library. Unplug the cable and keep the tablet awake.", "2. 关闭显示平板书库的网页，拔掉数据线，让平板保持唤醒。"))
                Text(t("3. Verify over Wi-Fi. PaperBridge checks the same host key and reads the library without uploading files.", "3. 点击无线验证。纸桥将核对同一设备的主机密钥并读取书库，不上传文件。"))
                Toggle(t("Save password in Keychain after verification", "验证成功后将密码保存到本机钥匙串"),isOn:$s.remember)
            }
            if let notice=s.setupNotice {
                Text(show(notice)).font(.callout).foregroundStyle(.orange)
            }
            HStack {
                if step>0 {Button(t("Start Over","重新检测")){s.beginSetup()}}
                Spacer()
                if s.busy {
                    ProgressView().controlSize(.small)
                    Text(t("Checking…","正在检查…")).foregroundStyle(.secondary)
                }else if step==0 {
                    Button(t("Detect USB", "检测 USB")){s.usbProbe()}.actionButton()
                }else if step==1 {
                    Button(s.enableWireless ? t("Enable and Get Address", "开启并读取地址") : t("Get Wi-Fi Address", "读取无线地址")){s.usbPair()}
                        .actionButton().disabled(!s.trustedUSB || (s.password.isEmpty && !s.saved && !s.paired))
                }else {
                    Button(t("Verify over Wi-Fi","无线验证")){s.run("pair")}.actionButton()
                }
            }
        }.fixedSize(horizontal:false,vertical:true).disabled(s.busy).panel(20)
    }
    var settings:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:14){
                if s.guided {
                    wizard
                }else{
                VStack(alignment:.leading,spacing:14){
                    HStack {
                        Label("reMarkable 2",systemImage:"wifi").font(.headline)
                        Spacer()
                        Button(t("USB Setup", "USB 连接向导")){s.beginSetup()}.disabled(s.busy || s.testActive)
                        Button(t("Find Tablet", "查找平板")){s.run("discover")}.disabled(s.busy || s.testActive || (!s.paired && !s.saved && s.password.isEmpty))
                    }
                    Grid(alignment:.leading,horizontalSpacing:18,verticalSpacing:10) {
                        GridRow {
                            Text(t("Wi-Fi address", "Wi-Fi 地址")).foregroundStyle(.secondary)
                            TextField(t("Tablet’s Wi-Fi IPv4 address", "平板的 Wi-Fi IPv4 地址"),text:$s.draftIP)
                        }
                        GridRow {
                            Text(t("SSH password", "SSH 密码")).foregroundStyle(.secondary)
                            SecureField(s.saved ? t("Leave blank to use the saved password", "已记住，留空可使用原密码"):t("Tablet’s SSH password", "平板的 SSH 密码"),text:$s.password)
                                .onSubmit{if !s.busy && !s.testActive && !s.draftIP.isEmpty{s.run("pair")}}
                        }
                    }.textFieldStyle(.roundedBorder).controlSize(.large).disabled(s.busy || s.testActive)
                    Text(t("Wake the tablet. Find the password under Settings → Help → Copyrights and licenses → GPLv3 Compliance.", "在平板 Settings → Help → Copyrights and licenses 中，找到 GPLv3 Compliance 下方的密码。首次连接请唤醒平板。"))
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    Toggle(t("Save in this Mac’s Keychain and read once per session", "在本机钥匙串中记住密码，下次启动时读取一次"),isOn:$s.remember).disabled(s.busy || s.testActive)
                    HStack {
                        if s.saved || s.paired {Button(t("Forget Password", "忘记密码")){s.confirmForget=true}.disabled(s.busy || s.testActive)}
                        Spacer()
                        Button(s.paired ? t("Save and Verify", "保存并验证"):t("Connect", "连接平板")){s.run("pair")}.actionButton()
                            .disabled(s.busy || s.testActive || s.draftIP.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || (!s.paired && !s.saved && s.password.isEmpty))
                    }
                }.panel()
                VStack(alignment:.leading,spacing:14) {
                    option(t("Find tablet after an address change", "地址变更后自动查找平板"),t("Look up its local name after a connection failure. Verify the USB identity before saving the address.", "连接失败时查询平板的局域网名称，核对 USB 身份后才保存新地址。"), $s.discoveryEnabled)
                    Divider()
                    option(t("Send PDFs automatically", "自动发送新 PDF"),t("Send existing and new PDFs from the top level of ~/reMarkable/Inbox.", "开启后会发送 ~/reMarkable/Inbox 顶层已有及新增的 PDF。"), $s.autoSend)
                    Divider()
                    option(t("Send books automatically", "自动发送电子书"),t("Send existing and new books from the top level of ~/reMarkable/KOReader.", "开启后会发送 ~/reMarkable/KOReader 顶层已有及新增的书籍。"),$s.autoBooks)
                    Divider()
                    option(t("Export annotations automatically", "自动回传批注版"),t("Check sent PDFs every 10 minutes and save changes to Annotated.", "每 10 分钟检查已发送文档，将新版本另存到 Annotated。"), $s.autoReturn)
                    Divider()
                    option(t("Open at login", "登录 Mac 时启动"),t("Reopen PaperBridge from the menu bar after closing the window.", "关闭窗口后可从菜单栏再次打开纸桥。"),Binding(get:{s.loginItem},set:{s.setLogin($0)}))
                }.panel()
                }
                UpdatesPanel(checker: s.updates, language: s.language).panel()
                Text(t("Use a trusted Wi-Fi network. Your tablet’s cloud sync settings still apply.", "请在可信的局域网使用。传输走本地 Wi-Fi，平板自身的云同步设置仍然生效。"))
                    .foregroundStyle(.secondary).font(.caption)
            }.padding(1)
        }
    }
    func option(_ title:String,_ hint:String,_ value:Binding<Bool>)->some View {
        HStack {
            VStack(alignment:.leading,spacing:4) {
                Text(title).font(.body.weight(.medium))
                Text(hint).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
            Spacer()
            Toggle(title,isOn:value).labelsHidden().toggleStyle(.switch).controlSize(.small)
        }
    }
    var dashboard:some View {
        VStack(spacing:13) {
            HStack(spacing:16){
                Image(systemName:s.dropping ? "arrow.down.doc.fill":"doc.badge.plus")
                  .font(.system(size:34,weight:.light)).foregroundStyle(jade).frame(width:52)
                VStack(alignment:.leading,spacing:6){
                    Text(s.dropping ? t("Drop to add to Inbox", "松开以加入收件夹"):t("Drop PDFs here", "将 PDF 拖到这里")).font(.title3.weight(.semibold))
                    Text(s.autoSend && !s.paused ? t("Offline files stay in your inbox until your tablet reconnects.", "平板暂时离线时，文件会留在收件夹等待补传。"):t("Click Send Now to transfer queued PDFs.", "自动发送已暂停，可点击「立即发送」。"))
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    Text(t("Up to 100 MB per PDF  ·  Existing files are never overwritten", "不覆盖同名文档  ·  每份最多 100 MB")).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button(t("Choose PDFs…", "选择 PDF…")){s.choose()}.controlSize(.large)
            }.padding(20).frame(maxWidth:.infinity,minHeight:120)
                .background(RoundedRectangle(cornerRadius:14).fill(jade.opacity(s.dropping ? 0.14:0.052)))
                .overlay(RoundedRectangle(cornerRadius:14).stroke(jade.opacity(0.58),style:StrokeStyle(lineWidth:1.2,dash:[6,5])))
                .dropDestination(for:URL.self){urls,_ in s.add(urls);return true}isTargeted:{s.dropping=$0}
            HStack(spacing:12){
                folderButton(t("PDF Inbox", "收件夹"),s.queueCount>0 ? t("Queued  ·  \(s.queueCount)", "等待发送  ·  \(s.queueCount) 份"):"~/reMarkable/Inbox","tray",inbox)
                folderButton(t("Annotations", "批注副本"),"~/reMarkable/Annotated","folder.badge.plus",returns)
            }
            if !s.held.isEmpty {
                HStack {
                    Text(t("Review  ·  ", "待核对  ·  ")+(s.held.first ?? "")).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Menu(t("Review and Retry", "核对后重试")){ForEach(s.held,id:\.self){name in Button(name){s.askRetry(name)}}}.fixedSize().disabled(!s.canAct)
                }.panel(11)
            }
            VStack(alignment:.leading,spacing:11){
                HStack{
                    Text(t("Activity", "本次活动")).font(.headline)
                    Spacer()
                    if let date=s.lastSuccess {Text(t("Last connected  ", "上次连通  ")+s.language.time(date)).font(.caption).foregroundStyle(.secondary)}
                }
                Divider()
                if s.logs.isEmpty{
                    Spacer()
                    Text(t("Transfer results will appear here.", "添加文件后，这里会显示传输结果。")).foregroundStyle(.secondary)
                    Spacer()
                }else{
                    ScrollView {
                        LazyVStack(spacing:12){
                            ForEach(s.logs){entry in
                                HStack(alignment:.top,spacing:9){
                                    Image(systemName:entry.icon).foregroundStyle(entry.warning ? Color.orange:jade).frame(width:18)
                                    Text(show(entry.text)).lineLimit(3).frame(maxWidth:.infinity,alignment:.leading).textSelection(.enabled)
                                    Text(s.language.time(entry.when)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }.frame(maxHeight:.infinity,alignment:.top).panel()
        }
    }
    func folderButton(_ title:String,_ hint:String,_ icon:String,_ url:URL)->some View {
        Button {s.openFolder(url)} label:{
            HStack(spacing:12){
                Image(systemName:icon).font(.title2).foregroundStyle(jade)
                VStack(alignment:.leading,spacing:4){Text(title).font(.headline);Text(hint).font(.caption).foregroundStyle(.secondary)}
                Spacer()
                Image(systemName:"arrow.up.right").foregroundStyle(.secondary)
            }.contentShape(Rectangle()).panel(14)
        }.buttonStyle(.plain)
    }
    var visibleDocs:[Document] {
        s.listing.filter {s.search.isEmpty || $0.title.localizedCaseInsensitiveContains(s.search)}
    }
    var library:some View {
        VStack(alignment:.leading,spacing:14) {
            HStack(spacing:12) {
                Image(systemName:"pencil.and.outline").font(.title).foregroundStyle(jade)
                VStack(alignment:.leading,spacing:4) {
                    Text(t("Get the latest handwriting", "取回最新手写批注")).font(.headline)
                    Text(t("Close the document on the tablet to save your notes. Only confirmed uploads are included.", "请先在平板上退出文档，让笔迹保存。默认回传已确认发送的 PDF。"))
                        .foregroundStyle(.secondary).font(.callout).fixedSize(horizontal:false,vertical:true)
                }
                Spacer()
                Button(t("Export Sent PDFs", "回传已发送文件")){s.run("pull")}.actionButton().disabled(!s.canAct)
            }.panel()
            HStack {
                Button {s.stack=[];s.loaded=false;s.run("list",folderID:"")} label:{Label(t("Browse Library", "读取书库"),systemImage:"arrow.clockwise")}
                    .disabled(!s.canAct)
                if !s.stack.isEmpty{
                    Button {s.stack.removeLast();s.loaded=false;s.run("list",folderID:s.selectedFolder)}label:{Image(systemName:"chevron.left")}.disabled(!s.canAct)
                }
                Text(s.stack.last?.title ?? "My files").lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                Spacer()
                TextField(t("Search this folder", "搜索当前目录"),text:$s.search).textFieldStyle(.roundedBorder).frame(width:175)
            }
            if !s.loaded || visibleDocs.isEmpty {
                VStack(spacing:12){
                    Spacer()
                    Image(systemName:"doc.text.magnifyingglass").font(.system(size:32,weight:.light)).foregroundStyle(.secondary)
                    Text(s.loaded ? t("No matching PDFs in this folder.", "当前目录没有匹配的 PDF。"):t("Click Browse Library to choose a PDF on your tablet.", "点「读取书库」，选择平板上已有的 PDF。"))
                        .foregroundStyle(.secondary)
                    Spacer()
                }.frame(maxWidth:.infinity,maxHeight:.infinity).panel()
            } else {
                ScrollView {
                    LazyVStack(spacing:1){
                        ForEach(visibleDocs) {doc in
                            Button {
                                if doc.dir {s.stack.append(doc);s.loaded=false;s.run("list",folderID:doc.id)}
                                else if s.selected.contains(doc.id) {s.selected.remove(doc.id)}
                                else if s.selected.count<100 {s.selected.insert(doc.id)}
                            }label:{
                                HStack(spacing:10) {
                                    Image(systemName:doc.dir ? "folder.fill":(s.selected.contains(doc.id) ? "checkmark.square.fill":"square")).foregroundStyle(jade)
                                    Text(doc.title).lineLimit(1).truncationMode(.middle)
                                    Spacer()
                                    Image(systemName:doc.dir ? "chevron.right":"doc.richtext").foregroundStyle(.secondary)
                                }.padding(10).background(s.selected.contains(doc.id) ? jade.opacity(0.07):.clear)
                                .contentShape(Rectangle())
                            }.buttonStyle(.plain).disabled(!s.canAct)
                        }
                    }
                }.frame(maxHeight:.infinity).panel(5)
            }
            HStack {
                Text(s.busy ? t("Working… Keep your tablet awake.", "正在处理，请保持平板唤醒…") : show(s.message)).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                Spacer()
                Button(t("Export Selected (\(s.selected.count))", "回传所选 (\(s.selected.count))")){s.run("fetch")}.actionButton().disabled(!s.canAct || s.selected.isEmpty || !s.loaded)
            }
        }
    }
    var sleepTest:some View {
        VStack(alignment:.leading,spacing:15){
            VStack(spacing:14) {
                ZStack {
                    Circle().fill(jade.opacity(0.065))
                    Circle().stroke(jade.opacity(0.15),lineWidth:3)
                    Circle().trim(from:0,to:s.testActive ? CGFloat(s.testSeconds)/75.0:0).stroke(jade,style:StrokeStyle(lineWidth:3,lineCap:.round)).rotationEffect(.degrees(-90))
                    if s.testActive && s.testSeconds>0 {
                        Text("\(s.testSeconds)s").font(.system(size:27,weight:.medium,design:.rounded)).monospacedDigit()
                    }else{Image(systemName:"moon.stars.fill").font(.system(size:33))}
                }.frame(width:86,height:86).foregroundStyle(jade)
                Text(show(s.testState)).font(.title3.weight(.semibold))
                Text(show(s.testInfo)).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true).multilineTextAlignment(.center)
                if s.testActive {
                    Button(t("Cancel Countdown", "取消倒计时")){s.cancelTest()}.controlSize(.large).disabled(s.busy)
                }else{
                    Button(t("Start 75-Second Test", "开始 75 秒测试")){s.test()}.actionButton().disabled(!s.koCanAct)
                }
            }.frame(maxWidth:.infinity).panel(20)
            VStack(alignment:.leading,spacing:11){
                Toggle(t("Send a one-page PDF to test delivery", "用一页新生成的 PDF 测试实际接收"),isOn:$s.testUpload).disabled(s.testActive)
                Text(t("By default, the test only reads the library. If selected, it sends one PaperBridge-Sleep PDF without retrying.", "默认只检查书库。勾选后会新增一页 PaperBridge-Sleep 测试 PDF，失败不会补传。"))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                Divider()
                Text(t("1. Unplug USB, wake the tablet and close other apps connected to it.\n2. Once the countdown starts, press the power button. Close the cover after the sleep screen appears.\n3. Keep your Mac awake and your tablet asleep until the result appears.", "1. 拔掉 USB，唤醒平板，关闭其他连接平板的应用。\n2. 开始倒计时后，轻按平板电源键，看到休眠画面再合盖。\n3. 保持 Mac 唤醒，结果出来前不要唤醒平板。"))
                    .font(.callout).lineSpacing(5).fixedSize(horizontal:false,vertical:true)
            }.panel()
            Spacer(minLength:0)
        }
    }
}

extension RootView {
    var koRows:[Document] {
        (s.koNative ? s.nativeBooks:s.readerBooks).filter{s.koQuery.isEmpty || $0.title.localizedCaseInsensitiveContains(s.koQuery)}
    }
    var bookPage:some View {
        VStack(alignment:.leading,spacing:13){
            koDropPanel
            HStack(spacing:9){
                Picker(t("Library", "书库"),selection:$s.koNative){
                    Text("My files").tag(true)
                    Text("KOReader").tag(false)
                }.pickerStyle(.segmented).labelsHidden().frame(width:200)
                    .onChange(of:s.koNative){_,_ in s.koQuery=""}
                Button{s.run(s.koNative ? "ko_catalog":"ko_ls")}label:{
                    Label(s.koNative ? t("Load My files", "读取 My files"):t("Load books", "读取 books"),systemImage:"arrow.clockwise")
                }.disabled(!s.koCanAct)
                Spacer()
                TextField(t("Search titles or folders", "搜索书名或目录"),text:$s.koQuery)
                    .textFieldStyle(.roundedBorder).frame(width:175)
            }
            if !(s.koNative ? s.koHasNative : s.koHasRemote) || koRows.isEmpty {
                koEmpty
            }else{
                ScrollView{
                    LazyVStack(spacing:2) {
                        ForEach(koRows){doc in koRow(doc)}
                    }
                }.frame(maxHeight:.infinity).panel(5)
            }
            if s.koNative {koCopyBar}
            Text(show(s.koJob ?? s.koMessage))
                .foregroundStyle(.secondary).font(.callout).lineLimit(2).textSelection(.enabled)
        }
    }
    var koDropPanel:some View {
        VStack(alignment:.leading,spacing:11){
            HStack(spacing:14){
                Image(systemName:"books.vertical").font(.system(size:29,weight:.medium)).foregroundStyle(jade).frame(width:38)
                VStack(alignment:.leading,spacing:4){
                    Text(s.koDropping ? t("Drop to add to Inbox", "松开以加入收件夹"):t("Drop ebooks here", "从 Mac 拖入电子书")).font(.title3.weight(.semibold))
                    Text(t("20 formats including EPUB, TXT, MOBI, PDF and CBZ.", "EPUB、TXT、MOBI、PDF、CBZ 等 20 种格式，原样发送。")).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button(t("Choose Books…", "选择书籍…")){s.chooseBooks()}.controlSize(.large).disabled(!s.koCanAct)
                Button(s.koCount>0 ? t("Send (\(s.koCount))", "发送 (\(s.koCount))"):t("Send", "发送")){s.run("ko_send")}.actionButton().disabled(!s.koCanAct || s.koCount==0)
            }
            Divider()
            HStack(spacing:7){
                Toggle(t("Auto-send", "自动发送"),isOn:$s.autoBooks).toggleStyle(.switch).controlSize(.small)
                Text(s.paused ? t("Auto-sync paused", "自动同步已暂停"):s.autoBooks ? t("Queued books will be sent when the tablet reconnects.", "离线时留在 Mac，连接恢复后补传。"):t("Click Send to transfer books to your tablet.", "手动点「发送」传到平板。"))
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text("books").font(.system(.caption,design:.monospaced)).foregroundStyle(jade)
                    .help("/home/root/books")
            }
        }.padding(16).frame(maxWidth:.infinity)
            .background(RoundedRectangle(cornerRadius:14).fill(jade.opacity(s.koDropping ? 0.15:0.047)))
            .overlay(RoundedRectangle(cornerRadius:14).stroke(jade.opacity(0.57),style:StrokeStyle(lineWidth:1.2,dash:[6,5])))
            .dropDestination(for:URL.self){urls,_ in
                guard !s.testActive && !s.copyingBooks else{return false}
                s.addBooks(urls);return true
            }isTargeted:{s.koDropping=$0}
    }
    var koEmpty:some View {
        let fetched=s.koNative ? s.koHasNative:s.koHasRemote
        return VStack(spacing:9){
            Spacer(minLength:1)
            Image(systemName:s.koNative ? "folder.badge.plus":"books.vertical").font(.system(size:30,weight:.light)).foregroundStyle(jade)
            Text(fetched ? t("No matching books", "没有符合条件的书籍"):s.koNative ? t("Read a document from My files", "想在 KOReader 读已有的论文？"):t("Browse the books folder", "查看平板的 books 目录")).font(.headline)
            Text(fetched ? t("Check your search or reload the library.", "请检查搜索条件，或重新读取书库。"):s.koNative ? t("Click Load My files to choose a PDF or EPUB by title.", "点击「读取 My files」，按标题选择 PDF 或 EPUB。"):t("Click Load books to see your books and document copies.", "点击「读取 books」，查看已发送的书和文档副本。"))
                .font(.callout).foregroundStyle(.secondary)
            Spacer(minLength:1)
        }.frame(maxWidth:.infinity,maxHeight:.infinity).panel(9)
    }
    func koRow(_ doc:Document)->some View {
        let chosen=s.koNative && s.koSelection.contains(doc.id)
        return Button{
            if chosen {s.koSelection.remove(doc.id)}
            else if s.koSelection.count<100 {s.koSelection.insert(doc.id)}
            if !s.koOnlyPDF {s.koInk=false}
        }label:{
            HStack(spacing:10){
                Image(systemName:s.koNative ? (chosen ? "checkmark.square.fill":"square"):"book.closed")
                    .font(.body).foregroundStyle(jade)
                Text(doc.title).lineLimit(1).truncationMode(.middle).help(doc.title)
                Spacer()
                if let bytes=doc.size {
                    Text(Int64(bytes).formatted(.byteCount(style:.file).locale(s.language.locale))).font(.caption).foregroundStyle(.secondary)
                }
                Text((doc.title as NSString).pathExtension.uppercased()).font(.caption.weight(.medium)).foregroundStyle(jade)
            }.padding(.horizontal,10).frame(height:34).contentShape(Rectangle())
                .background(RoundedRectangle(cornerRadius:7).fill(chosen ? jade.opacity(0.085):.clear))
        }.buttonStyle(.plain).allowsHitTesting(s.koNative && s.koCanAct)
    }
    var koCopyBar:some View {
        VStack(alignment:.leading,spacing:7){
            HStack{
                Toggle(t("Include handwriting", "带上手写批注"),isOn:$s.koInk).disabled(!s.koOnlyPDF || !s.koCanAct)
                Spacer()
                if !s.koSelection.isEmpty {
                    Button(t("Clear Selection", "取消选择")){s.koSelection=[];s.koInk=false}.buttonStyle(.plain).foregroundStyle(.secondary).disabled(!s.koCanAct)
                }
                Button(t("Copy to KOReader (\(s.koSelection.count))", "复制到 KOReader (\(s.koSelection.count))")){s.run(s.koInk ? "ko_ink":"ko_copy")}
                    .actionButton().disabled(!s.koCanAct || s.koSelection.isEmpty)
            }
            Text(s.koInk ? t("Close the document to save your notes. Annotated PDFs go to books/Annotated.", "先退出平板上的文档以保存笔迹。批注版 PDF 会放入 books/Annotated。"):t("Originals go to books/My files. Only PDFs can include handwriting.", "原件副本放入 books/My files。只有 PDF 可以选择带上手写批注。"))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
        }
    }
}

private struct FinderReview: View {
    @ObservedObject var s: Store
    let batch: FinderBatch
    private func t(_ en: String, _ zh: String) -> String { s.language.text(en, zh) }
    private var native: Bool { batch.pdfOnly && !s.finderBooks }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Label(t("Send from Finder", "从访达发送"), systemImage: "paperplane")
                .font(.title2.bold())
            HStack {
                Text(t("Destination", "发送到")).foregroundStyle(.secondary)
                if batch.pdfOnly {
                    Picker("", selection: $s.finderBooks) {
                        Text("My files").tag(false)
                        Text("KOReader").tag(true)
                    }.labelsHidden().pickerStyle(.segmented)
                } else { Text("KOReader  ·  books").bold() }
                Spacer()
                Text(t("\(batch.files.count) selected", "已选 \(batch.files.count) 份")).monospacedDigit()
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(batch.files.indices, id: \.self) { i in
                        Label {
                            Text(verbatim: batch.files[i].lastPathComponent)
                                .lineLimit(1).truncationMode(.middle).help(batch.files[i].path)
                        } icon: { Image(systemName: native ? "doc.text" : "book").foregroundStyle(jade) }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(3)
            }.frame(height: min(164, CGFloat(batch.files.count) * 29 + 5)).panel(10)
            if !batch.supported {
                Text(t("Select up to 100 supported files with distinct names. Check for hidden files, long names or unsupported formats.",
                       "请选 1 至 100 份名称不同的支持文件。请检查隐藏文件、过长文件名或不支持的格式。")).foregroundStyle(.orange)
            } else {
                Text(native ?
                    t("PDFs up to 100 MB each. A copy stays in Inbox. Your tablet’s cloud sync settings apply.",
                      "每份 PDF 不超过 100 MB。Mac 收件夹会保留副本，平板的云同步设置仍然生效。") :
                    t("Requires KOReader and a books folder on the tablet. A copy stays in the Mac’s KOReader inbox.",
                      "平板需要已安装 KOReader 并有 books 目录。Mac 的 KOReader 收件夹会保留副本。"))
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if s.readingKeychain {
                    Text(t("Waiting for macOS Keychain…", "等待 macOS 钥匙串授权…")).font(.caption)
                } else if !s.koCanAct {
                    Text(t("Waiting for current task…", "等待当前任务完成…")).font(.caption)
                }
                Spacer()
                Button(t("Cancel", "取消")) { s.finder = nil }.keyboardShortcut(.cancelAction)
                Button(t("Send Selected", "发送所选")) { s.sendSelection(batch, native: native) }
                    .actionButton().disabled(!batch.supported || !s.koCanAct)
            }
        }.padding(24).frame(width: 486)
    }
}

private struct ReleaseLink: View {
    @ObservedObject var checker: UpdateChecker
    let language: InterfaceLanguage
    var body: some View {
        if case .available(let tag) = checker.state {
            Button { checker.showRelease() } label: {
                Label(language.text("View \(tag)", "查看 \(tag)"), systemImage: "arrow.up.right.square")
            }.buttonStyle(.link).padding(.bottom, 8)
        }
    }
}

private struct UpdatesPanel: View {
    @ObservedObject var checker: UpdateChecker
    let language: InterfaceLanguage
    private func t(_ en: String, _ zh: String) -> String { language.text(en, zh) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(t("Updates", "软件更新"), systemImage: "arrow.down.circle").font(.headline)
                Spacer()
                Text(UpdateChecker.installed.isEmpty ? "PaperBridge" : "PaperBridge \(UpdateChecker.installed)").foregroundStyle(.secondary)
            }
            HStack {
                Text(checker.state.message.inLanguage(language)).fixedSize(horizontal: false, vertical: true)
                Spacer()
                if case .available = checker.state {
                    Button(t("View Release", "查看新版")) { checker.showRelease() }
                }
                Button(t("Check Now", "立即检查")) { checker.check() }.disabled(checker.state == .checking)
            }
            Divider()
            Toggle(t("Check for updates daily", "每天自动检查更新"), isOn: $checker.automatic)
                .toggleStyle(.switch).controlSize(.small)
            Text(t("Checks contact GitHub. Documents and tablet details stay local. You choose when to download and install.",
                   "检查时会访问 GitHub，不发送文档或平板信息。下载和安装均由你决定。"))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}
