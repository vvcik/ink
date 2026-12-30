# ink（自建 iOS 小说阅读应用）

自建的原生 iOS 小说阅读应用（SwiftUI，最低 iOS 17），只做本地导入阅读，
书架全屏，左上角齿轮打开设置界面（只保留启动继续阅读、屏幕常亮与 WebDAV 同步；其余阅读设置在阅读界面底栏面板里调）。显示名 ink，Bundle ID `com.ink.novelreader`。

> iOS 12 UIKit 版已停更，不再构建；源码保留在 `Legacy/` 目录备查。

- 导入小说：书架页点「导入小说」选择本地 TXT / EPUB，支持多选导入；
  TXT 的 UTF-8 / GBK（GB_18030）/ UTF-16 编码自动识别，
  按「第X章/节/卷/回」等标题自动切章，无章节标题时按字数切分；
  EPUB 按自带目录（nav / ncx）切章，书名与作者取自元数据。
  也可在「文件」等 App 里用 ink 打开 TXT / EPUB 直接导入。
  mobi / azw3 / pdf 等格式暂不支持，选到时会明确提示
- 书架：网格/列表切换、继续阅读、进度百分比、书籍详情（目录/书签/删除）、长按删除
- 阅读器：全屏沉浸阅读，点屏幕中央调出/收起工具栏；
  翻页模式左右滑动或点屏幕左右两侧翻页（跨章自动衔接，底部显示页码与章节进度），
  也可切换上下滚动模式；目录跳转、书签、进度自动保存；
  宣纸/纯白/护眼/夜间四种预设背景，或从相册选图片做自定义背景（不透明度可调）；
  字号/行距可调；字体可选系统/华康苹方/宋体/仿宋，也可导入 ttf/otf
  字体文件（阅读界面底栏「字体」）；
  可设置阅读时屏幕常亮
- 数据全部存在本机 Documents（JSON），可通过「文件」App 备份
- WebDAV 同步（设置界面「同步」节，账号细节在二级「同步设置」页）：
  一级只有自动同步开关与二级入口；填服务器地址/账号/密码后同步到远程目录
  （默认 `book/`）。同步分两档更省电：书本无增减时只同步轻量足迹文件
  `footprint.json`（阅读进度/书签/阅读设置，几 KB，不传章节文件）；
  增删书或章节内容变化时才全量同步（清单 `sync.json` + `books/` 下每本书的
  章节文件）。本机无变更时自动同步直接跳过不发请求，启动时做条件请求
  拉其他设备的足迹变化，进度变化防抖 60 秒合并，失败指数退避不频繁重试；
  手动「立即同步」做完整检查。删书/删书签会同步删除，不会复活；
  旧版设备只写 `sync.json` 时新版启动/手动同步也能合并其进度，不丢数据。
  二级页还有「云端覆盖本地 / 本地覆盖云端」强制覆盖（不合并、整份替换，
  二次确认后执行；云端无数据时云端覆盖本地会报错，不会清空本地）。
  密码只存本机钥匙串（Keychain）。「复制同步配置」可把地址/账号/密码/
  远程目录打包复制，另一台设备「粘贴同步配置」自动填入（含密码，勿外发）。坚果云需填官网生成的「应用密码」，
  不是登录密码。支持 http 服务器（Info.plist 已开 ATS 例外
  `NSAllowsArbitraryLoads`），但 http 是明文传输，建议优先用 https。
  自定义背景图片与导入的字体文件不同步（字体选择会同步，
  另一台没导入同款字体时自动回退系统字体，导入后自动生效）

> 本仓库通过 GitHub Actions 在 macOS runner 上构建**未签名** `.ipa`，
> 再由你自己用 TrollStore / AltStore / SideStore 等工具签名侧载。
> 未签名 IPA 不能直接安装，必须先签名（TrollStore 除外，见下）。

## 一、通过 GitHub Actions 构建 IPA

1. 在 GitHub 新建一个仓库（私有即可），把本工程全部文件推上去（`main` 分支）。
2. 打开仓库的 **Actions** 页签，找到 **Build Unsigned IPA** 工作流。
   - 推送到 `main`/`master` 会自动触发；
   - 也可以点 **Run workflow** 手动触发。
3. 等构建完成（约几分钟），点进这次运行记录，在页面底部 **Artifacts** 里
   下载 `ink-unsigned-ipa`，解压得到 `ink-unsigned.ipa`。

构建过程（`.github/workflows/build-ipa.yml`）：单 job 在 macos-latest runner 上
`brew install xcodegen` → `xcodegen generate` 生成工程 →
`xcodebuild` 以 `CODE_SIGNING_ALLOWED=NO` 构建 Release iphoneos
（scheme `XiangSeReader`）→ 把 `.app` 打成 `Payload/` 结构的未签名 IPA 并上传。

## 二、签名并安装到手机

设备需 iOS 17 或更高系统。任选一种签名方式：

### TrollStore（免签名，永久有效）

设备已装 TrollStore 的话，直接把 IPA 传到手机，
用 TrollStore 打开安装即可，无需签名、不会过期。
（TrollStore 支持的系统版本有限，以其官网说明为准。）

### AltStore / SideStore（免费 Apple ID 签名，7 天续签）

1. 电脑装 AltServer（AltStore）或手机装 SideStore，按其指引登录你的 Apple ID。
2. 把 IPA 导入 AltStore/SideStore 安装。
3. 免费签名有效期 7 天，到期前在同一 Wi-Fi 下刷新续签即可；
   免费账号同时最多 3 个自签应用。

### 爱思助手等电脑工具

电脑连接手机，用爱思助手的「IPA 签名」功能以你的 Apple ID 签名后安装，
同样是 7 天有效期，需要定期重签。签名时 Bundle ID 保持
`com.ink.novelreader` 不变，重签后数据不会丢。

> 提示：7 天签名过期只是应用打不开，重新签名安装（不卸载）数据还在。
> 卸载应用会删除书架与缓存，重要数据请先在「文件」App 里备份 Documents。

## 三、有 Mac 时本地运行（可选）

```bash
brew install xcodegen
xcodegen generate
open XiangSeReader.xcodeproj
```

工程只有一个 target：`XiangSeReader`（SwiftUI，iOS 17+）。
在 Xcode 里选中该 target → Signing & Capabilities →
勾选 Automatically manage signing 并选择你的 Team，连接设备后 Run 即可。
工程由 `project.yml`（XcodeGen）定义，`.xcodeproj` 不入库，改配置请改 `project.yml` 后重新生成。

## 四、导入说明与已知限制

- 只支持导入本地 TXT / EPUB 小说（可多选），不支持在线书源；
  mobi / azw3 / pdf 等格式需先转成 TXT 或 EPUB。带 DRM 的 EPUB 无法导入。
- TXT 书名取文件名，EPUB 书名/作者取自元数据；
  同名文件重复导入会生成两本，可在书架长按删除多余的。
- 未签名 IPA 必须自行签名侧载（见上）；无开发者账号时 7 天需续签。
- 应用图标：深色底 + 打开的书（无文字）。
  图标 PNG 以 base64 文本存在 `Resources/icon-1024.png.b64`，
  `xcodegen generate` 后由 `project.yml` 的 postGenCommand 自动解码到
  `Resources/Assets.xcassets/AppIcon.appiconset/icon-1024.png`；
  换图标时把新 PNG（1024×1024）base64 编码覆盖该 .b64 文件即可。

## 工程结构

```
project.yml                     XcodeGen 工程定义（单 target、显式源文件清单、Info.plist 属性）
.github/workflows/build-ipa.yml GitHub Actions 单 job 构建未签名 IPA
Sources/                        SwiftUI 版（iOS 17+）
  App/                          入口与根视图（书架全屏）
  Models/                       书籍/章节/书签/阅读设置
  Services/                     持久化、TXT/EPUB 导入、全局状态、WebDAV 同步
  Views/                        书架/详情/设置/阅读器/文件选择器
Legacy/                         iOS 12 UIKit 版源码（已停更，不再构建）
Resources/Assets.xcassets       图标与强调色
```

- 应用名：ink；Bundle ID：`com.ink.novelreader`
- 部署目标：iOS 17
- 无第三方依赖
- 持久化：Codable + JSON 文件（Documents），未用 SwiftData/CoreData
