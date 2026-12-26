# 香色阅读（自建 iOS 小说阅读应用）

参考香色闺阁形态自建的原生 iOS 小说阅读应用：SwiftUI，iOS 17+。
底部四栏：书架 / 搜索 / 书源 / 设置。

- 书架：网格/列表切换、继续阅读、进度百分比、书籍详情（目录/书签/刷新目录/删除）、长按删除
- 本地 TXT 导入：UTF-8 与 GBK（GB_18030）自动识别，按「第X章/节/卷/回」等标题自动切章
- 书源：导入 Legado/阅读格式书源 JSON（文件或粘贴），跨书源并发搜索，抓目录与正文并缓存
- 阅读器：上下章、目录跳转、书签、进度自动保存；宣纸/纯白/护眼/夜间四种背景，字号/行距/字体（系统/宋体/黑体）可调
- 数据全部存在本机 Documents（JSON + 正文缓存文件），可通过「文件」App 备份

> 本仓库通过 GitHub Actions 在 macOS runner 上构建**未签名** `.ipa`，
> 再由你自己用 TrollStore / AltStore / SideStore 等工具签名侧载。
> 未签名 IPA 不能直接安装，必须先签名（TrollStore 除外，见下）。

## 一、通过 GitHub Actions 构建 IPA

1. 在 GitHub 新建一个仓库（私有即可），把本工程全部文件推上去（`main` 分支）。
2. 打开仓库的 **Actions** 页签，找到 **Build Unsigned IPA** 工作流。
   - 推送到 `main`/`master` 会自动触发；
   - 也可以点 **Run workflow** 手动触发。
3. 等构建完成（约几分钟），点进这次运行记录，在页面底部 **Artifacts** 里下载
   `XiangSeReader-unsigned-ipa`，解压得到 `XiangSeReader-unsigned.ipa`。

构建过程（`.github/workflows/build-ipa.yml`）：macos-14 runner →
`brew install xcodegen` → `xcodegen generate` 生成工程 →
`xcodebuild` 以 `CODE_SIGNING_ALLOWED=NO` 构建 Release iphoneos →
把 `.app` 打成 `Payload/` 结构的未签名 IPA 并上传。

## 二、签名并安装到手机

任选一种，取决于你的设备系统与工具：

### TrollStore（免签名，永久有效）

设备已装 TrollStore 的话，直接把 `XiangSeReader-unsigned.ipa` 传到手机，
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

在 Xcode 里选中 XiangSeReader target → Signing & Capabilities →
勾选 Automatically manage signing 并选择你的 Team，连接 iPhone 后 Run 即可。
工程由 `project.yml`（XcodeGen）定义，`.xcodeproj` 不入库，改配置请改 `project.yml` 后重新生成。

## 四、书源导入说明

- 支持 **Legado/阅读** 格式书源 JSON：单个对象或对象数组。
  在「书源」页点右上角 `+`，从文件导入或粘贴 JSON 导入；
  同名同址的书源会覆盖旧的。
- 解析字段：`bookSourceName`、`bookSourceUrl`、`searchUrl`（支持 `{{key}}`、`{{page}}`
  占位及 `,{...}` 请求选项中的 method/body/headers）、
  `ruleSearch`（bookList/name/author/bookUrl/coverUrl/intro/lastChapter）、
  `ruleBookInfo`（intro/coverUrl/lastChapter/tocUrl）、
  `ruleToc`（chapterList/chapterName/chapterUrl）、
  `ruleContent`（content/nextContentUrl）。
- 规则语法支持常用子集：CSS 选择器、`class.`/`id.`/`tag.` 前缀链、
  `@text`/`@html`/`@href`/`@src` 等后缀、`text.关键词`、`##正则##替换` 清理、
  `||` 备选规则、相对链接自动补全；网页按 Content-Type / meta 判断
  UTF-8 或 GBK 解码。
- **香色 .xbs 加密书源不能直接导入**，需先用转换工具转成 Legado JSON。
  香色的 XPath 书源暂不支持。
- 含 `@js:` / `<js>` 脚本、JSONPath（`$...`）的书源暂不支持，
  这类书源导入后可能搜不到或抓不到正文，换一个纯 CSS 规则的书源即可。

## 五、已知限制

- 未签名 IPA 必须自行签名侧载（见上）；无开发者账号时 7 天需续签。
- 书源规则只实现 Legado 常用子集（见上），复杂书源可能不兼容。
- 搜索只取第 1 页结果；正文分页最多跟 10 页。
- 刷新目录会清除该书旧正文缓存（防章号错位），需联网重新抓取。
- 封面图直接加载书源站点的图片地址，站点防盗链时显示占位封面。
- 应用图标为占位图，替换 `Resources/Assets.xcassets/AppIcon.appiconset/icon-1024.png`
  （1024×1024 PNG）即可换成自己的图标。

## 工程结构

```
project.yml                     XcodeGen 工程定义（SwiftSoup 依赖、Info.plist 属性）
.github/workflows/build-ipa.yml GitHub Actions 构建未签名 IPA
Sources/
  App/                          入口与四栏 Tab
  Models/                       书籍/章节/书签/设置、书源模型与 Legado JSON 解析
  Services/                     持久化、网络、规则引擎、书源抓取、TXT 导入、全局状态
  Views/                        书架/详情/搜索/书源/设置/阅读器
Resources/Assets.xcassets       图标与强调色
```

- 应用名：香色阅读；Bundle ID：`com.ink.novelreader`；部署目标 iOS 17
- HTML 解析：[SwiftSoup](https://github.com/scinfu/SwiftSoup)（SPM，from 2.6.0）
- 持久化：Codable + JSON 文件（Documents），未用 SwiftData/CoreData
