# ink（自建 iOS 小说阅读应用）

自建的原生 iOS 小说阅读应用，只做本地导入阅读，底部两栏：书架 / 设置。
同一仓库同时构建两个版本，功能一致，按设备系统选装：

| 版本 | 技术 | 最低系统 | 适合设备 | 构建产物 |
| --- | --- | --- | --- | --- |
| iOS 17 版 | SwiftUI | iOS 17 | 新设备 | `ink-ios17-unsigned.ipa` |
| iOS 12 版 | UIKit | iOS 12 | 旧设备、iOS 15 的 iPad | `ink-ios12-unsigned.ipa` |

两个版本显示名都是 ink，Bundle ID 都是 `com.ink.novelreader`，
装在不同设备上互不冲突；同一台设备只能装其中一个（后装的会覆盖先装的）。

- 导入小说：书架页点「导入小说」选择本地 TXT，支持多选导入；
  UTF-8 / GBK（GB_18030）/ UTF-16 自动识别，按「第X章/节/卷/回」等标题自动切章，
  无章节标题时按字数切分。iOS 17 版还可在「文件」等 App 里用 ink 打开 TXT 直接导入
- 书架：网格/列表切换、继续阅读、进度百分比、书籍详情（目录/书签/删除）、长按删除
- 阅读器（iOS 17 版）：全屏沉浸阅读，点屏幕中央调出/收起工具栏；
  翻页模式左右滑动或点屏幕左右两侧翻页（跨章自动衔接，底部显示页码与章节进度），
  也可切换上下滚动模式；目录跳转、书签、进度自动保存；
  宣纸/纯白/护眼/夜间四种预设背景，或从相册选图片做自定义背景（不透明度可调）；
  字号/行距可调（固定系统字体）；可设置阅读时屏幕常亮
- 阅读器（iOS 12 版）：上下章、目录跳转、书签、进度自动保存；
  宣纸/纯白/护眼/夜间四种背景，字号/行距/字体可调
- 数据全部存在本机 Documents（JSON），可通过「文件」App 备份

> 本仓库通过 GitHub Actions 在 macOS runner 上构建**未签名** `.ipa`，
> 再由你自己用 TrollStore / AltStore / SideStore 等工具签名侧载。
> 未签名 IPA 不能直接安装，必须先签名（TrollStore 除外，见下）。

## 一、通过 GitHub Actions 构建 IPA

1. 在 GitHub 新建一个仓库（私有即可），把本工程全部文件推上去（`main` 分支）。
2. 打开仓库的 **Actions** 页签，找到 **Build Unsigned IPA** 工作流。
   - 推送到 `main`/`master` 会自动触发；
   - 也可以点 **Run workflow** 手动触发。
3. 工作流里有两个并行 job：`build-ios17` 与 `build-ios12`，各构建一个版本。
   等构建完成（约几分钟），点进这次运行记录，在页面底部 **Artifacts** 里按设备下载：
   - 新设备（iOS 17+）：`ink-ios17-unsigned-ipa`，解压得到 `ink-ios17-unsigned.ipa`
   - 旧设备 / iOS 15 的 iPad：`ink-ios12-unsigned-ipa`，解压得到 `ink-ios12-unsigned.ipa`

构建过程（`.github/workflows/build-ipa.yml`）：两个 job 并行 →
各自 `brew install xcodegen` → `xcodegen generate` 生成工程 →
`xcodebuild` 以 `CODE_SIGNING_ALLOWED=NO` 构建 Release iphoneos →
把 `.app` 打成 `Payload/` 结构的未签名 IPA 并上传。
其中 iOS 17 版在 macos-latest runner 上构建（scheme `XiangSeReader`），
iOS 12 版在 macos-15 runner 上构建（scheme `InkLegacy`，
该镜像默认 Xcode 16.4，仍支持 iOS 12 部署目标）。

## 二、签名并安装到手机

先按设备系统选对 IPA（iOS 17 版装不到旧系统上），再任选一种签名方式：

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

工程里有两个 target：`XiangSeReader`（SwiftUI，iOS 17+）与
`InkLegacy`（UIKit，iOS 12+）。在 Xcode 里选中要运行的 target →
Signing & Capabilities → 勾选 Automatically manage signing 并选择你的 Team，
连接设备后 Run 即可。注意新版 Xcode（26+）最低部署目标为 iOS 15，
本地构建 iOS 12 版需要 Xcode 16.x。
工程由 `project.yml`（XcodeGen）定义，`.xcodeproj` 不入库，改配置请改 `project.yml` 后重新生成。

## 四、导入说明与已知限制

- 只支持导入本地 TXT 小说（可多选），不支持在线书源与 EPUB。
- 书名取文件名；同名文件重复导入会生成两本，可在书架长按删除多余的。
- 未签名 IPA 必须自行签名侧载（见上）；无开发者账号时 7 天需续签。
- 应用图标：深色底 + 打开的书 + ink 字样，两个版本共用。
  图标 PNG 以 base64 文本存在 `Resources/icon-1024.png.b64`，
  `xcodegen generate` 后由 `project.yml` 的 postGenCommand 自动解码到
  `Resources/Assets.xcassets/AppIcon.appiconset/icon-1024.png`；
  换图标时把新 PNG（1024×1024）base64 编码覆盖该 .b64 文件即可。

## 工程结构

```
project.yml                     XcodeGen 工程定义（双 target、显式源文件清单、Info.plist 属性）
.github/workflows/build-ipa.yml GitHub Actions 双 job 构建两个未签名 IPA
Sources/                        SwiftUI 版（iOS 17+）
  App/                          入口与两栏 Tab（书架/设置）
  Models/                       书籍/章节/书签/阅读设置
  Services/                     持久化、TXT 导入（解码+切章）、全局状态
  Views/                        书架/详情/设置/阅读器
Legacy/Sources/                 UIKit 版（iOS 12+，独立实现，不与 SwiftUI 版共享源码）
Legacy/Resources/               UIKit 版启动屏
Resources/Assets.xcassets       图标与强调色（两个版本共用）
```

- 应用名：ink；Bundle ID：`com.ink.novelreader`（两个版本相同）
- 部署目标：SwiftUI 版 iOS 17，UIKit 版 iOS 12
- 无第三方依赖
- 持久化：Codable + JSON 文件（Documents），未用 SwiftData/CoreData
