# 纸桥 PaperBridge 使用指南

纸桥通过局域网在 Mac 和 reMarkable 2 之间传文件，无需订阅 Connect。平板原生书库 My files 仍会按你的账号设置同步。若只想传 PDF 和取回手写批注，可以跳过 KOReader。

以下步骤在 reMarkable 2 固件 `3.29.1.0` 上验证过。其他版本的菜单、无线 SSH 和拔线后的书库服务可能不同。

## 安装

在 [GitHub Releases](https://github.com/liyuange/PaperBridge/releases/latest) 下载适用于 Apple 芯片的 DMG 和校验文件。需要 macOS 14 或更高版本。升级前先按 ⌘Q 退出旧版。打开磁盘映像，把纸桥拖进「应用程序」，推出映像后打开安装好的纸桥。安装包内置运行环境，无需另装 Python 或开发工具。

当前版本使用本地签名，未通过 Apple 公证。首次打开时 macOS 可能会拦截，请先核对来源及 SHA-256 校验值。已有的配对可以继续使用，升级后可能需要再次确认钥匙串授权。

## 从源码构建

适用于 Apple Silicon Mac，系统需为 macOS 14 或更新版本。若尚未安装 Xcode Command Line Tools，在终端运行 `xcode-select --install` 并完成安装。然后运行以下命令。

```sh
git clone https://github.com/liyuange/PaperBridge.git
cd PaperBridge
./build.sh
open build/PaperBridge.app
```

构建会生成图标并在本机签名，未做 Apple 公证。此方式构建的应用依赖 `/usr/bin/python3` 和系统 SSH，无需安装第三方 Python 包。

## 切换界面语言

点击左侧栏下方地球图标旁的语言菜单，选择 **简体中文** 或 **English**。不用先连接平板，也不用重启纸桥。切换时，当前页面、勾选的文档和传输队列都会保留。活动记录会切换语言，文件名保持原样。

首次打开时，如果 Mac 的首选语言是中文，纸桥会显示简体中文，其他情况默认显示英文。手动选择后，纸桥会记住这台 Mac 上的设置。钥匙串等系统对话框仍跟随 macOS 的语言。

## 首次连接

第一次打开会显示连接向导，也可从「连接设置 → USB 连接向导」进入。

1. **USB 直连**。让两台设备加入同一可信私人 Wi-Fi，唤醒并解锁平板，用数据线直连 Mac。如果是打开纸桥后才接线，点「检测 USB」。
2. **核对身份**。确认是自己的设备，若与已知指纹不一致请停止。在平板 Settings → Help → Copyrights and licenses → GPLv3 Compliance 找到 SSH 密码，在纸桥输入并点「读取无线地址」。如果无线 SSH 尚未启用，先勾选「在平板上开启无线 SSH」再点「开启并读取地址」。这项设置持续生效，同一网络中的其他设备可以尝试以 root 登录平板，仅在可信网络开启。
3. **无线验证**。保持接线，在平板的 Storage 设置中打开 USB web interface，关闭书库网页，拔掉数据线，点「无线验证」。纸桥核对同一台设备的主机密钥并读取书库。验证本身不会上传文档。勾选钥匙串后，验证成功才保存密码。

## 平板地址改变后

在「连接设置」点「查找平板」。连接超时等情况下，纸桥也会自动查询已配对平板的局域网名称。仅当找到唯一的私网 IPv4 地址并通过身份、无线地址及书库验证后，才会更新保存的地址。可在连接设置关闭自动查找。若设备没有广播名称或路由器不支持该功能，可接线使用向导重新读取地址，或手动输入新地址。主机密钥不匹配时请停止。

## 可选的手动配对方式

在向导中点「手动设置」。以下步骤适用于希望自行通过终端完成配对的用户。

### 1. 用 USB 确认平板身份

唤醒并解锁平板，用数据线直连 Mac。若 macOS 询问是否允许连接配件，确认是自己的平板后允许。把两台设备接入同一个可信的私人 Wi-Fi。

在平板 **Settings → Help → Copyrights and licenses → GPLv3 Compliance** 找到 SSH 密码。打开 Mac 的「终端」，用下面的命令登录平板。

```sh
ssh -F /dev/null root@10.11.99.1
```

`10.11.99.1` 是平板的 USB 地址。第一次连接时，确认直连的是自己的设备，核对并记下终端显示的主机密钥指纹，再输入 `yes`。Mac 会将主机密钥记录在 `~/.ssh/known_hosts`。密码提示出现后输入**平板的 SSH 密码**，终端不会显示输入字符。登录成功后输入 `exit`，回到 Mac 终端。

> 如果出现 `REMOTE HOST IDENTIFICATION HAS CHANGED`，立即停止。先核对设备和原先记录的指纹，不要直接删除旧记录或关闭校验。纸桥通过 Wi-Fi 连接时，仍会用这个 USB 地址登记的密钥核对平板身份。

### 2. 开启无线 SSH，查找 Wi-Fi 地址

保持 USB 连接。开启无线 SSH 后，同一网络中的其他设备也能尝试登录平板。只在可信网络上启用。以下命令都在 **Mac 终端**运行，每次会校验刚才记录的主机密钥。

```sh
ssh -F /dev/null -o StrictHostKeyChecking=yes root@10.11.99.1 rm-ssh-over-wlan on
```

看到 `ssh over WLAN enabled` 后，用下面的命令查询平板的无线地址。

```sh
ssh -F /dev/null -o StrictHostKeyChecking=yes root@10.11.99.1 'ip -4 addr show wlan0'
```

找到以 `inet` 开头的一行，记下斜杠前的 IPv4 地址。稍后填入纸桥。若没有这一行，先在平板确认 Wi-Fi 已连接。若平板提示找不到 `rm-ssh-over-wlan`，请先核对固件对应的 [SSH 访问说明](https://remarkable.guide/guide/access/ssh.html)。

### 3. 打开 My files 的原生接口

1. 保持 USB 连接，在平板 **Settings → General settings → Storage** 打开 **USB web interface**。部分版本可直接进入 **Settings → Storage**。
2. 在 Mac 浏览器打开 [http://10.11.99.1](http://10.11.99.1)，确认能看到书库后关掉网页。传输期间请勿同时通过浏览器上传文件。
3. 在平板退出文档，回到 My files。拔掉 USB 线，保持平板唤醒。

纸桥通过 SSH 隧道访问平板上的书库服务。原生 PDF 导入、批注回传和从 My files 复制到 KOReader 都需要这个服务。固件升级或重启后，可能需要接线重新打开它。详见 [reMarkable 官方导入和导出说明](https://support.remarkable.com/articles/Knowledge/Importing-and-exporting-files)。

### 4. 在纸桥中验证

打开纸桥的「连接设置」。首次使用时「Wi-Fi 地址」为空，填入刚查到的无线 IPv4 地址，输入平板的 SSH 密码，点「连接平板」。如果 macOS 询问本地网络权限，允许纸桥访问。看到「连接正常」后即可开始传输。

默认勾选本机钥匙串。验证成功后，纸桥会保存平板密码，下次启动读取一次，本次运行期间在内存中复用。若希望只记到退出，取消勾选后再验证。

若出现钥匙串授权框，核对请求来自 **PaperBridge**，项目为 **PaperBridge · reMarkable 2**。只在系统弹窗中输入 Mac 登录密码。选「允许一次」可供本次运行使用。信任这份应用且希望以后启动时也免输，可对这一项选「始终允许」。升级或重新构建后，系统可能再次询问。

## 发送 PDF 和回传批注

新安装时，「自动发送新 PDF」「自动发送电子书」「自动回传批注版」均默认关闭。建议先用一份小 PDF 试通以下流程。

1. 在「同步中心」拖入 PDF 或点「选择 PDF…」，再点「立即发送」。纸桥将文件复制到 Mac 的 `~/reMarkable/Inbox`，然后发送到 My files 根目录。每份最多 100 MB。
2. 在平板打开这份 PDF，写下批注后退出文档，让笔迹保存。
3. 在 Mac 点「批注回传 → 回传已发送文件 → 打开回传目录」。在 `~/reMarkable/Annotated` 查看带批注的独立 PDF 副本。Mac 原件保持不变。

「回传已发送文件」只处理本机发送记录中已确认的文档 ID。其他 PDF 可用「读取书库」进入相应目录，勾选后点「回传所选」，一次最多选 100 份。纸桥不会按标题猜测原文档，也不会在两端同步删除。

开启自动发送前，先检查对应收件夹顶层的文件，已有文件也可能加入发送队列。开启自动回传后，纸桥约每 10 分钟检查一次已确认的文档。要立即取得最新笔迹，可手动回传。导出结果与已有副本字节相同时会跳过。

## 在 KOReader 中阅读

KOReader 需另行安装。纸桥不提供安装程序。平板上须已有真实目录 `/home/root/books`，不能使用符号链接。若尚未创建，可在平板的文件管理器里进入 `/home/root`，新建 `books` 文件夹。

| 目的 | Mac 上的操作 | 平板上的位置 |
| --- | --- | --- |
| 直接传书 | 在「KOReader」页拖入电子书或点「选择书籍…」，再点「发送」 | `/home/root/books` |
| 复制原件 | 在「KOReader → My files」点「读取 My files」，选择 PDF 或 EPUB，点「复制到 KOReader」 | `/home/root/books/My files` |
| 复制带笔迹的 PDF | 先退出平板上的文档，只选 PDF，勾选「带上手写批注」后复制 | `/home/root/books/Annotated` |

Mac 的电子书收件夹是 `~/reMarkable/KOReader`。直接传书只需要无线 SSH 和平板上的 `books` 目录。纸桥原样传输文件，不转换格式或移除 DRM。能否正常阅读由 KOReader 决定。

从 My files 复制时，每次最多选 100 份。云端文档请先在平板下载。原件副本不含平板单独保存的笔迹和新增页。新增批注后可再复制一份批注版。KOReader 中的标记不会写回 My files。要检查传输结果，在纸桥的「KOReader」页切换到「KOReader」并点「读取 books」。

## 休眠和离线

关闭纸桥窗口后，应用仍在菜单栏运行。按 ⌘Q 才会完全退出。平板离线时，文件留在 Mac 收件夹。Mac 保持唤醒、纸桥运行且相应自动发送已开启并未暂停时，纸桥会在连接恢复后继续尝试。手动模式下请重新点发送。

在「休眠测试」中，拔掉 USB，保持两台设备唤醒，点「开始 75 秒测试」。看到倒计时后轻按平板电源键，确认显示休眠画面再合盖。保持 Mac 唤醒，等结果出来再开盖。

默认只读书库。勾选「用一页新生成的 PDF 测试实际接收」才会尝试新增测试页，该页可能随账号同步。一次成功仅表示测试当时可连接。纸桥无法唤醒已断网或关机的平板。

## 常见问题

| 现象 | 处理办法 |
| --- | --- |
| Wi-Fi 连接超时或被拒绝 | 唤醒平板，确认无线 SSH 已开启。重新查询无线地址，检查 Mac「系统设置 → 隐私与安全性 → 本地网络」以及路由器是否隔离了局域网设备。 |
| SSH 已登录，书库仍无法读取 | 接回 USB，重复第 3 步。若仅拔线后失效，保持接线再验证，确认当前固件是否会在拔线后关闭服务。 |
| 取消了钥匙串授权 | 在「连接设置」留空已保存的 SSH 密码，点「连接平板」重试。若平板密码已变更，输入新的 SSH 密码再验证。 |
| 文件未发送或提示同名 | 确认文件已下载完整，放在对应收件夹顶层。已确认发送的相同 PDF 内容会跳过。新版文件与旧版同名时，请改名后再发送。 |
| 文件显示「待核对」 | 上次上传的结果不确定。先检查平板，包括可能已移动到其他目录的文档。确认没有收到后，才使用「核对后重试」。 |
| KOReader 看不到新文件 | 在纸桥点「读取 books」核对位置，再在平板退出并重新进入对应目录。检查目录是否真实存在、可写，并确认剩余空间充足。 |

## 停用无线访问

在「连接设置」点「忘记密码」可断开连接并移除纸桥保存的钥匙串记录。这个操作和退出应用都会保留平板的无线 SSH 设置。若不再使用无线传输，接回 USB，在 Mac 终端用下面的命令关闭无线 SSH。

```sh
pin="$HOME/Library/Application Support/rM2-PDF-Sync/tablet_known_hosts"
if [ -f "$pin" ]; then
    ssh -F /dev/null -o StrictHostKeyChecking=yes -o 'UserKnownHostsFile="~/Library/Application Support/rM2-PDF-Sync/tablet_known_hosts"' -o GlobalKnownHostsFile=/dev/null root@10.11.99.1 rm-ssh-over-wlan off
else
    ssh -F /dev/null -o StrictHostKeyChecking=yes root@10.11.99.1 rm-ssh-over-wlan off
fi
```

如不再使用原生网页接口，也可在平板的 Storage 设置中关闭 **USB web interface**。
