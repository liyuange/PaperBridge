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
    var body:some View {
        HStack(spacing:0) {
            rail.frame(width:187)
            Divider()
            VStack(alignment:.leading,spacing:16) {
                header
                if s.issue && s.page != .test {
                    Label(s.message,systemImage:"exclamationmark.circle.fill")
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
        .tint(jade)
        .alert("从本机忘记密码？",isPresented:$s.confirmForget) {
            Button("取消",role:.cancel){}
            Button("移除并断开",role:.destructive){s.forget()}
        } message:{Text("不会修改平板设置、论文或发送记录。")}
    }
    @Environment(\.colorScheme) var scheme
    var rail:some View {
        VStack(alignment:.leading,spacing:5) {
            HStack(spacing:9) {
                Image(nsImage:NSApplication.shared.applicationIconImage).resizable().frame(width:43,height:43)
                VStack(alignment:.leading,spacing:1){
                    Text("纸桥").font(.system(size:19,weight:.semibold))
                    Text("PaperBridge " + (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")).font(.system(size:11,weight:.medium,design:.rounded)).foregroundStyle(.secondary)
                }
            }.padding(.bottom,24).padding(.horizontal,6)
            ForEach(Page.allCases,id:\.rawValue){item in
                Button {s.page=item} label:{
                    HStack(spacing:10){
                        Image(systemName:item.icon).font(.system(size:15,weight:.medium)).frame(width:20)
                        Text(item.name).font(.system(size:14,weight:s.page==item ? .semibold:.regular))
                        Spacer()
                        if item == .books && s.koCount>0 {Text(String(s.koCount)).font(.caption.monospacedDigit())}
                        if item == .sync && s.queueCount>0 {Text(String(s.queueCount)).font(.caption.monospacedDigit())}
                    }.padding(.horizontal,12).frame(height:38)
                        .foregroundColor(s.page==item ? .white:.primary)
                        .background(RoundedRectangle(cornerRadius:9).fill(s.page==item ? jade:.clear))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(!s.paired && item != .settings)
            }
            Spacer()
            if s.paired {
                Button {s.paused.toggle()} label:{
                    Label(s.paused ? "恢复自动同步":"暂停自动同步",systemImage:s.paused ? "play.circle":"pause.circle")
                }.buttonStyle(.plain).foregroundStyle(.secondary).padding(.bottom,8).padding(.leading,9)
                .disabled(s.testActive)
            }
            Divider()
            VStack(alignment:.leading,spacing:7) {
                Label("reMarkable 2",systemImage:"ipad.portrait").font(.subheadline.weight(.semibold))
                Text(s.activeIP.isEmpty ? "尚未设置 IP" : s.activeIP).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                HStack(spacing:6) {
                    Circle().fill(!s.paired ? Color.gray:s.online ? sea:Color.orange).frame(width:7,height:7)
                    Text(!s.paired ? "待连接" : s.paused ? "自动同步已暂停":s.headline).font(.caption)
                }
            }.padding(.horizontal,10).padding(.top,13)
        }.padding(.horizontal,13).padding(.vertical,24).frame(maxHeight:.infinity)
        .background(scheme == .dark ? Color(red:0.105,green:0.145,blue:0.145):Color(red:0.936,green:0.962,blue:0.958))
    }
    var header:some View {
        HStack(alignment:.center) {
            VStack(alignment:.leading,spacing:6) {
                Text(s.page.name).font(.system(size:25,weight:.semibold))
                Text(headerText).foregroundStyle(.secondary).font(.callout).lineLimit(2)
            }
            Spacer()
            if s.testingNow {ProgressView().controlSize(.small)}
            if s.page == .sync {
                Button{ s.run("send") }label:{Label("立即发送",systemImage:"arrow.up.circle")}.actionButton().disabled(!s.canAct)
            }
            if s.page == .books {
                Button{s.openFolder(bookFolder)}label:{Label("Mac 收件夹",systemImage:"folder")}.controlSize(.large)
            }
            if s.page == .library {
                Button{ s.openFolder(returns) }label:{Label("打开回传目录",systemImage:"folder")}.controlSize(.large)
            }
        }
    }
    var headerText:String {
        switch s.page {
        case .settings:return "仅连接已通过 USB 验证过的这台平板。"
        case .sync:return s.testActive ? "正在测试休眠，自动任务暂时等待。":s.issue ? "连接恢复后，待发送文件会继续排队。":s.message
        case .books:return "在平板的 KOReader 里打开主目录 → books。这里的副本与原生书库相互独立。"
        case .library:return "平板导出带笔迹的 PDF，Mac 上的原件保持不变。"
        case .test:return "断开现有连接后，再用新连接检查休眠收件。"
        }
    }
    var settings:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:14){
                VStack(alignment:.leading,spacing:14){
                    Label("reMarkable 2",systemImage:"wifi").font(.headline)
                    Grid(alignment:.leading,horizontalSpacing:18,verticalSpacing:10) {
                        GridRow {
                            Text("Wi-Fi 地址").foregroundStyle(.secondary)
                            TextField("平板的 Wi-Fi IPv4 地址",text:$s.draftIP)
                        }
                        GridRow {
                            Text("SSH 密码").foregroundStyle(.secondary)
                            SecureField(s.saved ? "已记住，留空可使用原密码":"平板的 SSH 密码",text:$s.password)
                                .onSubmit{if !s.busy && !s.testActive && !s.draftIP.isEmpty{s.run("pair")}}
                        }
                    }.textFieldStyle(.roundedBorder).controlSize(.large).disabled(s.busy || s.testActive)
                    Text("在平板 Settings → Help → Copyrights and licenses 中，找到 GPLv3 Compliance 下方的密码。首次连接请唤醒平板。")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    Toggle("在本机钥匙串中记住密码，下次启动时读取一次",isOn:$s.remember).disabled(s.busy || s.testActive)
                    HStack {
                        if s.saved || s.paired {Button("忘记密码"){s.confirmForget=true}.disabled(s.busy || s.testActive)}
                        Spacer()
                        Button(s.paired ? "保存并验证":"连接平板"){s.run("pair")}.actionButton()
                            .disabled(s.busy || s.testActive || s.draftIP.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || (!s.paired && !s.saved && s.password.isEmpty))
                    }
                }.panel()
                VStack(alignment:.leading,spacing:14) {
                    option("自动发送新 PDF","开启后会发送 ~/reMarkable/Inbox 顶层已有及新增的 PDF。", $s.autoSend)
                    Divider()
                    option("自动发送电子书","开启后会发送 ~/reMarkable/KOReader 顶层已有及新增的书籍。",$s.autoBooks)
                    Divider()
                    option("自动回传批注版","每 10 分钟检查已发送文档，将新版本另存到 Annotated。", $s.autoReturn)
                    Divider()
                    option("登录 Mac 时启动","关闭窗口后可从菜单栏再次打开纸桥。",Binding(get:{s.loginItem},set:{s.setLogin($0)}))
                }.panel()
                Text("请在可信的局域网使用。传输走本地 Wi-Fi，平板自身的云同步设置仍然生效。")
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
                    Text(s.dropping ? "松开以加入收件夹":"将 PDF 拖到这里").font(.title3.weight(.semibold))
                    Text(s.autoSend && !s.paused ? "平板暂时离线时，文件会留在收件夹等待补传。":"自动发送已暂停，可点击「立即发送」。")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    Text("不覆盖同名文档  ·  每份最多 100 MB").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("选择 PDF…"){s.choose()}.controlSize(.large)
            }.padding(20).frame(maxWidth:.infinity,minHeight:120)
                .background(RoundedRectangle(cornerRadius:14).fill(jade.opacity(s.dropping ? 0.14:0.052)))
                .overlay(RoundedRectangle(cornerRadius:14).stroke(jade.opacity(0.58),style:StrokeStyle(lineWidth:1.2,dash:[6,5])))
                .dropDestination(for:URL.self){urls,_ in s.add(urls);return true}isTargeted:{s.dropping=$0}
            HStack(spacing:12){
                folderButton("收件夹",s.queueCount>0 ? "等待发送  ·  \(s.queueCount) 份":"Inbox","tray",inbox)
                folderButton("批注副本","Annotated","folder.badge.plus",returns)
            }
            if !s.held.isEmpty {
                HStack {
                    Text("待核对  ·  "+(s.held.first ?? "")).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Menu("核对后重试"){ForEach(s.held,id:\.self){name in Button(name){s.askRetry(name)}}}.fixedSize().disabled(!s.canAct)
                }.panel(11)
            }
            VStack(alignment:.leading,spacing:11){
                HStack{
                    Text("本次活动").font(.headline)
                    Spacer()
                    if let date=s.lastSuccess {Text("上次连通  "+date.formatted(date:.omitted,time:.standard)).font(.caption).foregroundStyle(.secondary)}
                }
                Divider()
                if s.logs.isEmpty{
                    Spacer()
                    Text("添加文件后，这里会显示传输结果。").foregroundStyle(.secondary)
                    Spacer()
                }else{
                    ScrollView {
                        LazyVStack(spacing:12){
                            ForEach(s.logs){entry in
                                HStack(alignment:.top,spacing:9){
                                    Image(systemName:entry.icon).foregroundStyle(entry.warning ? Color.orange:jade).frame(width:18)
                                    Text(entry.text).lineLimit(3).frame(maxWidth:.infinity,alignment:.leading).textSelection(.enabled)
                                    Text(entry.when.formatted(date:.omitted,time:.standard)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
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
                    Text("取回最新手写批注").font(.headline)
                    Text("请先在平板上退出文档，让笔迹保存。默认回传已确认发送的 PDF。")
                        .foregroundStyle(.secondary).font(.callout).fixedSize(horizontal:false,vertical:true)
                }
                Spacer()
                Button("回传已发送文件"){s.run("pull")}.actionButton().disabled(!s.canAct)
            }.panel()
            HStack {
                Button {s.stack=[];s.loaded=false;s.run("list",folderID:"")} label:{Label("读取书库",systemImage:"arrow.clockwise")}
                    .disabled(!s.canAct)
                if !s.stack.isEmpty{
                    Button {s.stack.removeLast();s.loaded=false;s.run("list",folderID:s.selectedFolder)}label:{Image(systemName:"chevron.left")}.disabled(!s.canAct)
                }
                Text(s.stack.last?.title ?? "My files").lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                Spacer()
                TextField("搜索当前目录",text:$s.search).textFieldStyle(.roundedBorder).frame(width:175)
            }
            if !s.loaded || visibleDocs.isEmpty {
                VStack(spacing:12){
                    Spacer()
                    Image(systemName:"doc.text.magnifyingglass").font(.system(size:32,weight:.light)).foregroundStyle(.secondary)
                    Text(s.loaded ? "当前目录没有匹配的 PDF。":"点「读取书库」，选择平板上已有的 PDF。")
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
                Text(s.busy ? "正在处理，请保持平板唤醒…" : s.message).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                Spacer()
                Button("回传所选 (\(s.selected.count))"){s.run("fetch")}.actionButton().disabled(!s.canAct || s.selected.isEmpty || !s.loaded)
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
                Text(s.testState).font(.title3.weight(.semibold))
                Text(s.testInfo).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true).multilineTextAlignment(.center)
                if s.testActive {
                    Button("取消倒计时"){s.cancelTest()}.controlSize(.large).disabled(s.busy)
                }else{
                    Button("开始 75 秒测试"){s.test()}.actionButton().disabled(!s.koCanAct)
                }
            }.frame(maxWidth:.infinity).panel(20)
            VStack(alignment:.leading,spacing:11){
                Toggle("用一页新生成的 PDF 测试实际接收",isOn:$s.testUpload).disabled(s.testActive)
                Text("默认只检查书库。勾选后会新增一页 PaperBridge-Sleep 测试 PDF，失败不会补传。")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                Divider()
                Text("1. 拔掉 USB，唤醒平板，关闭其他连接平板的应用。\n2. 开始倒计时后，轻按平板电源键，看到休眠画面再合盖。\n3. 保持 Mac 唤醒，结果出来前不要唤醒平板。")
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
                Picker("书库",selection:$s.koNative){
                    Text("My files").tag(true)
                    Text("KOReader").tag(false)
                }.pickerStyle(.segmented).labelsHidden().frame(width:200)
                    .onChange(of:s.koNative){_,_ in s.koQuery=""}
                Button{s.run(s.koNative ? "ko_catalog":"ko_ls")}label:{
                    Label(s.koNative ? "读取 My files":"读取 books",systemImage:"arrow.clockwise")
                }.disabled(!s.koCanAct)
                Spacer()
                TextField("搜索书名或目录",text:$s.koQuery)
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
            Text(s.koJob.isEmpty ? s.koMessage:s.koJob)
                .foregroundStyle(.secondary).font(.callout).lineLimit(2).textSelection(.enabled)
        }
    }
    var koDropPanel:some View {
        VStack(alignment:.leading,spacing:11){
            HStack(spacing:14){
                Image(systemName:"books.vertical").font(.system(size:29,weight:.medium)).foregroundStyle(jade).frame(width:38)
                VStack(alignment:.leading,spacing:4){
                    Text(s.koDropping ? "松开以加入收件夹":"从 Mac 拖入电子书").font(.title3.weight(.semibold))
                    Text("EPUB、TXT、MOBI、PDF、CBZ 等 20 种格式，原样发送。").font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button("选择书籍…"){s.chooseBooks()}.controlSize(.large).disabled(!s.koCanAct)
                Button(s.koCount>0 ? "发送 (\(s.koCount))":"发送"){s.run("ko_send")}.actionButton().disabled(!s.koCanAct || s.koCount==0)
            }
            Divider()
            HStack(spacing:7){
                Toggle("自动发送",isOn:$s.autoBooks).toggleStyle(.switch).controlSize(.small)
                Text(s.paused ? "自动同步已暂停":s.autoBooks ? "离线时留在 Mac，连接恢复后补传。":"手动点「发送」传到平板。")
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
            Text(fetched ? "没有符合条件的书籍":s.koNative ? "想在 KOReader 读已有的论文？":"查看平板的 books 目录").font(.headline)
            Text(fetched ? "请检查搜索条件，或重新读取书库。":s.koNative ? "点击「读取 My files」，按标题选择 PDF 或 EPUB。":"点击「读取 books」，查看已发送的书和文档副本。")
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
                    Text(ByteCountFormatter.string(fromByteCount:Int64(bytes),countStyle:.file)).font(.caption).foregroundStyle(.secondary)
                }
                Text((doc.title as NSString).pathExtension.uppercased()).font(.caption.weight(.medium)).foregroundStyle(jade)
            }.padding(.horizontal,10).frame(height:34).contentShape(Rectangle())
                .background(RoundedRectangle(cornerRadius:7).fill(chosen ? jade.opacity(0.085):.clear))
        }.buttonStyle(.plain).allowsHitTesting(s.koNative && s.koCanAct)
    }
    var koCopyBar:some View {
        VStack(alignment:.leading,spacing:7){
            HStack{
                Toggle("带上手写批注",isOn:$s.koInk).disabled(!s.koOnlyPDF || !s.koCanAct)
                Spacer()
                if !s.koSelection.isEmpty {
                    Button("取消选择"){s.koSelection=[];s.koInk=false}.buttonStyle(.plain).foregroundStyle(.secondary).disabled(!s.koCanAct)
                }
                Button("复制到 KOReader (\(s.koSelection.count))"){s.run(s.koInk ? "ko_ink":"ko_copy")}
                    .actionButton().disabled(!s.koCanAct || s.koSelection.isEmpty)
            }
            Text(s.koInk ? "先退出平板上的文档以保存笔迹。批注版 PDF 会放入 books/Annotated。":"原件副本放入 books/My files。只有 PDF 可以选择带上手写批注。")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
        }
    }
}
