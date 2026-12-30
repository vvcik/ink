import SwiftUI
import PhotosUI
import UIKit

// MARK: - 阅读主题配色

struct ReaderPalette {
    var background: Color
    var foreground: Color
    var secondary: Color
}

extension ReaderTheme {
    var palette: ReaderPalette {
        switch self {
        case .xuanzhi:
            return ReaderPalette(
                background: Color(red: 0.957, green: 0.925, blue: 0.847),
                foreground: Color(red: 0.20, green: 0.16, blue: 0.12),
                secondary: Color(red: 0.45, green: 0.38, blue: 0.30)
            )
        case .white:
            return ReaderPalette(
                background: .white,
                foreground: Color(red: 0.12, green: 0.12, blue: 0.12),
                secondary: .gray
            )
        case .eyeCare:
            return ReaderPalette(
                background: Color(red: 0.780, green: 0.898, blue: 0.788),
                foreground: Color(red: 0.16, green: 0.24, blue: 0.18),
                secondary: Color(red: 0.35, green: 0.45, blue: 0.38)
            )
        case .night:
            return ReaderPalette(
                background: Color(red: 0.07, green: 0.07, blue: 0.08),
                foreground: Color(red: 0.78, green: 0.78, blue: 0.80),
                secondary: Color(red: 0.50, green: 0.50, blue: 0.52)
            )
        }
    }
}

// MARK: - 阅读背景（预设底色 + 可选自定义图片）

/// 阅读页背景：先铺预设底色，
/// 开了自定义背景时再把相册图片按设定不透明度叠上去，保证文字可读。
struct ReaderBackgroundView: View {
    @EnvironmentObject private var store: LibraryStore

    var body: some View {
        ZStack {
            store.settings.theme.palette.background
            if store.settings.useCustomBackground,
               let data = store.backgroundImageData,
               let image = UIImage(data: data) {
                // 用 Color.clear 承载 overlay：scaledToFill 的图片理想尺寸
                // 会超过容器并撑大整个 ZStack（曾导致工具栏被挤出屏幕），
                // overlay 不参与布局尺寸计算，再 clipped 裁掉溢出部分。
                Color.clear
                    .overlay {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .opacity(store.settings.backgroundImageOpacity)
                    }
                    .clipped()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }
}

// MARK: - 封面

/// 用书名排版的占位封面，配色由导入时确定的下标决定
struct BookCoverView: View {
    var title: String
    var colorIndex: Int = 0
    var width: CGFloat = 72
    var height: CGFloat = 100

    private static let palette: [Color] = [
        Color(red: 0.15, green: 0.27, blue: 0.33),
        Color(red: 0.16, green: 0.62, blue: 0.56),
        Color(red: 0.55, green: 0.25, blue: 0.22),
        Color(red: 0.35, green: 0.30, blue: 0.55),
        Color(red: 0.45, green: 0.35, blue: 0.18),
        Color(red: 0.22, green: 0.40, blue: 0.28)
    ]

    static var paletteCount: Int { palette.count }

    private var coverColor: Color {
        Self.palette[((colorIndex % Self.palette.count) + Self.palette.count) % Self.palette.count]
    }

    var body: some View {
        ZStack {
            coverColor
            Text(title)
                .font(.system(size: max(11, width * 0.17), weight: .semibold))
                .foregroundColor(.white)
                .multilineTextAlignment(.center)
                .lineLimit(4)
                .padding(.horizontal, 6)
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .stroke(Color.black.opacity(0.12), lineWidth: 0.5)
        )
    }
}

// MARK: - 设置界面表单（书架左上角打开）

/// 只保留「阅读 / 屏幕常亮 / 同步」三项。
/// 字体、字号、背景、边距、页脚、章节名、翻页方式/动画、行距、
/// 自定义背景等阅读设置不在这里出现，只在阅读界面底栏的
/// 颜色 / 字体 / 设置面板里调整（ReaderColorPanel / InkFontPanel /
/// ReaderSettingsPanel，三处合起来覆盖全部阅读设置项）。
struct AppSettingsForm: View {
    @EnvironmentObject private var store: LibraryStore
    @ObservedObject private var webdav = WebDAVSyncManager.shared

    var body: some View {
        Form {
            Section("阅读") {
                Toggle("启动后继续上次阅读", isOn: resumeOnLaunchBinding)
            }
            Section {
                Toggle("阅读时屏幕常亮", isOn: keepScreenOnBinding)
            } header: {
                Text("屏幕常亮")
            } footer: {
                Text("开启后，停留在阅读页时屏幕不会自动熄灭；离开阅读页自动恢复。")
            }
            // 同步一级只放自动同步开关与二级入口，账号等细节在二级页面。
            Section {
                Toggle("自动同步", isOn: $webdav.autoSyncEnabled)
                NavigationLink {
                    SyncSettingsForm()
                } label: {
                    HStack {
                        Text("同步设置")
                        Spacer()
                        Text(webdav.isConfigured ? "已配置" : "未配置")
                            .foregroundColor(.secondary)
                    }
                }
            } header: {
                Text("同步")
            } footer: {
                Text("自动同步在启动、退到后台、阅读进度变化后触发。")
            }
        }
    }

    private var resumeOnLaunchBinding: Binding<Bool> {
        Binding(
            get: { store.settings.resumeOnLaunch },
            set: { store.settings.resumeOnLaunch = $0 }
        )
    }

    private var keepScreenOnBinding: Binding<Bool> {
        Binding(
            get: { store.settings.keepScreenOn },
            set: { store.settings.keepScreenOn = $0 }
        )
    }
}

/// 同步二级页面：账号配置、复制/粘贴、测试/立即同步、强制覆盖。
/// 远程目录不在界面显示：内部用已保存目录（默认 book），
/// 复制/粘贴配置仍包含目录字段。
struct SyncSettingsForm: View {
    @ObservedObject private var webdav = WebDAVSyncManager.shared
    @State private var alert: SyncAlert? = nil
    /// 正在执行的强制覆盖方向（转圈只出现在被点的键上）
    @State private var activeOverwrite: ForceOverwriteDirection? = nil

    private enum SyncAlert: Identifiable {
        case message(String)
        case confirmCloudOverwrite
        case confirmLocalOverwrite

        var id: String {
            switch self {
            case .message(let text): return "message-\(text)"
            case .confirmCloudOverwrite: return "confirm-cloud"
            case .confirmLocalOverwrite: return "confirm-local"
            }
        }
    }

    var body: some View {
        Form {
            Section {
                Toggle("自动同步", isOn: $webdav.autoSyncEnabled)
                TextField("服务器地址，如 https://dav.jianguoyun.com/dav/",
                          text: $webdav.serverURL)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("账号", text: $webdav.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("密码（坚果云填应用密码）", text: $webdav.password)
                HStack(spacing: 12) {
                    syncActionButton("复制同步配置") {
                        if let text = webdav.exportConfigText() {
                            UIPasteboard.general.string = text
                            alert = .message("同步配置已复制（含密码，请勿外发），到另一台设备点「粘贴同步配置」即可填入。")
                        } else {
                            alert = .message("请先填写服务器地址和账号，再复制同步配置。")
                        }
                    }
                    syncActionButton("粘贴同步配置") {
                        if let text = UIPasteboard.general.string,
                           let message = webdav.importConfigText(text) {
                            alert = .message(message)
                        } else {
                            alert = .message("剪贴板里没有可识别的同步配置。请先在另一台设备点「复制同步配置」，再回来粘贴。")
                        }
                    }
                }
                HStack(spacing: 12) {
                    // 测试/同步互斥防并发，但不用 .disabled 串联变灰：
                    // 忙碌时只被点的键转圈，另一键外观不变、仅不可点。
                    syncActionButton("测试连接",
                                     isLoading: webdav.isTesting,
                                     isDimmed: !webdav.isConfigured)
                    {
                        guard !webdav.isTesting, !webdav.isSyncing, webdav.isConfigured else { return }
                        Task { @MainActor in
                            do {
                                alert = .message(try await webdav.testConnection())
                            } catch {
                                alert = .message(error.localizedDescription)
                            }
                        }
                    }
                    .allowsHitTesting(!webdav.isTesting && !webdav.isSyncing && webdav.isConfigured)
                    syncActionButton("立即同步",
                                     isLoading: webdav.isSyncing && activeOverwrite == nil,
                                     isDimmed: !webdav.isConfigured)
                    {
                        guard !webdav.isSyncing, !webdav.isTesting, webdav.isConfigured else { return }
                        Task { @MainActor in
                            do {
                                alert = .message(try await webdav.syncNow())
                            } catch {
                                alert = .message(error.localizedDescription)
                            }
                        }
                    }
                    .allowsHitTesting(!webdav.isSyncing && !webdav.isTesting && webdav.isConfigured)
                }
                if let lastSyncAt = webdav.lastSyncAt {
                    HStack {
                        Text("上次同步")
                        Spacer()
                        Text(lastSyncAt, format: .dateTime.month().day().hour().minute())
                            .foregroundColor(.secondary)
                    }
                }
                if !webdav.lastStatus.isEmpty {
                    Text(webdav.lastStatus)
                        .font(.footnote)
                        .foregroundColor(webdav.lastSyncSucceeded == false ? .red : .secondary)
                }
            } header: {
                Text("WebDAV 同步")
            } footer: {
                Text("书本无增减时只同步阅读足迹（进度/书签/设置，轻量省电），增删书时才全量同步书籍内容。自动同步在启动、退到后台、进度变化后触发，无变更自动跳过。密码只存本机钥匙串。坚果云请在官网「账户信息-安全选项」生成应用密码填写，不要填登录密码。http 地址为明文传输，建议用 https。")
            }
            Section {
                HStack(spacing: 12) {
                    syncActionButton("云端覆盖本地",
                                     isLoading: activeOverwrite == .cloudToLocal,
                                     isDimmed: !webdav.isConfigured,
                                     isDestructive: true)
                    {
                        guard !webdav.isSyncing, !webdav.isTesting, webdav.isConfigured else { return }
                        alert = .confirmCloudOverwrite
                    }
                    .allowsHitTesting(!webdav.isSyncing && !webdav.isTesting && webdav.isConfigured)
                    syncActionButton("本地覆盖云端",
                                     isLoading: activeOverwrite == .localToCloud,
                                     isDimmed: !webdav.isConfigured,
                                     isDestructive: true)
                    {
                        guard !webdav.isSyncing, !webdav.isTesting, webdav.isConfigured else { return }
                        alert = .confirmLocalOverwrite
                    }
                    .allowsHitTesting(!webdav.isSyncing && !webdav.isTesting && webdav.isConfigured)
                }
            } header: {
                Text("强制覆盖")
            } footer: {
                Text("不做合并，整份替换：云端覆盖本地会删掉本地独有的书；本地覆盖云端会删掉云端独有的书。操作不可撤销，执行前会再次确认。")
            }
        }
        .navigationTitle("同步设置")
        .navigationBarTitleDisplayMode(.inline)
        .alert(item: $alert) { item in
            switch item {
            case .message(let text):
                return Alert(title: Text("WebDAV 同步"),
                             message: Text(text),
                             dismissButton: .default(Text("好")))
            case .confirmCloudOverwrite:
                return Alert(
                    title: Text("云端覆盖本地？"),
                    message: Text("将以云端数据完全替换本地书架、阅读进度、书签和阅读设置，本地独有的书会被删除。此操作不可撤销。"),
                    primaryButton: .destructive(Text("覆盖本地")) {
                        startOverwrite(.cloudToLocal)
                    },
                    secondaryButton: .cancel(Text("取消"))
                )
            case .confirmLocalOverwrite:
                return Alert(
                    title: Text("本地覆盖云端？"),
                    message: Text("将以本地数据完全替换云端书架、阅读进度、书签和阅读设置，云端独有的书会被删除。此操作不可撤销。"),
                    primaryButton: .destructive(Text("覆盖云端")) {
                        startOverwrite(.localToCloud)
                    },
                    secondaryButton: .cancel(Text("取消"))
                )
            }
        }
    }

    private func startOverwrite(_ direction: ForceOverwriteDirection) {
        guard activeOverwrite == nil else { return }
        activeOverwrite = direction
        Task { @MainActor in
            do {
                alert = .message(try await webdav.forceOverwrite(direction: direction))
            } catch {
                alert = .message(error.localizedDescription)
            }
            activeOverwrite = nil
        }
    }

    /// 同步左右双键：每键独立圆角底、独立点击区与高亮，
    /// borderless 避开 Form 整行点击联动；转圈只在被点的键上。
    private func syncActionButton(_ title: String,
                                  isLoading: Bool = false,
                                  isDimmed: Bool = false,
                                  isDestructive: Bool = false,
                                  action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title)
                if isLoading {
                    ProgressView()
                        .controlSize(.small)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background((isDestructive ? Color.red : Color.accentColor).opacity(0.12))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.borderless)
        .foregroundColor(isDestructive ? .red : .accentColor)
        .opacity(isDimmed ? 0.35 : 1)
    }
}

// MARK: - 阅读器跳转目标

struct ReaderTarget: Identifiable {
    var bookID: UUID
    var chapterIndex: Int
    /// 章内起始页码（0 起），继续上次阅读时恢复到上次的页
    var pageIndex: Int = 0
    var id: String { "\(bookID.uuidString)-\(chapterIndex)-\(pageIndex)" }
}

// MARK: - 自定义背景相册加载（阅读页颜色面板使用）

/// 从相册读图：缩放后转 JPEG 存沙盒，避免原图过大占空间。
/// 成功返回 nil，失败返回提示文案。
@MainActor
func loadCustomBackgroundPhoto(_ item: PhotosPickerItem, store: LibraryStore) async -> String? {
    do {
        guard let data = try await item.loadTransferable(type: Data.self),
              let image = UIImage(data: data) else {
            return "这张图片读不出来，换一张试试。"
        }
        let processed = resizedJPEGData(from: image, maxDimension: 1600) ?? data
        store.setCustomBackground(data: processed)
        return nil
    } catch {
        return "选择图片失败：\(error.localizedDescription)"
    }
}

private func resizedJPEGData(from image: UIImage, maxDimension: CGFloat) -> Data? {
    let size = image.size
    let longest = max(size.width, size.height)
    guard longest > maxDimension, longest > 0 else {
        return image.jpegData(compressionQuality: 0.85)
    }
    let scale = maxDimension / longest
    let targetSize = CGSize(width: size.width * scale, height: size.height * scale)
    let renderer = UIGraphicsImageRenderer(size: targetSize)
    let resized = renderer.image { _ in
        image.draw(in: CGRect(origin: .zero, size: targetSize))
    }
    return resized.jpegData(compressionQuality: 0.85)
}

// MARK: - 阅读底栏面板（香色风格）

/// 面板共用深色底与控件盒底色
private let readerPanelBackground = Color(white: 0.12).opacity(0.97)
private let readerPanelBoxBackground = Color(white: 0.26)

/// 点底栏「颜色」弹出的面板：字体大小、背景色块、亮度调节三组。
/// 深色半透明，改动即时生效（写入 store.settings 自动落盘）。
struct ReaderColorPanel: View {
    @EnvironmentObject private var store: LibraryStore
    @State private var brightness: Double = Double(UIScreen.main.brightness)
    @State private var photoItem: PhotosPickerItem? = nil
    @State private var photoError: String? = nil

    private var boxBackground: Color { readerPanelBoxBackground }

    var body: some View {
        VStack(spacing: 0) {
            fontRow
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 10)
            panelDivider
            backgroundRow
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            panelDivider
            brightnessRow
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 4)
        }
        .background(readerPanelBackground)
        .foregroundColor(.white)
        .environment(\.colorScheme, .dark)
        .onAppear {
            brightness = Double(UIScreen.main.brightness)
        }
        .onChange(of: photoItem) { _, newItem in
            guard let newItem else { return }
            Task { @MainActor in
                photoError = await loadCustomBackgroundPhoto(newItem, store: store)
                photoItem = nil
            }
        }
        .alert("提示", isPresented: photoErrorBinding) {
            Button("好", role: .cancel) {}
        } message: {
            Text(photoError ?? "")
        }
    }

    private var panelDivider: some View {
        Divider().background(Color.white.opacity(0.12))
    }

    private var photoErrorBinding: Binding<Bool> {
        Binding(
            get: { photoError != nil },
            set: { if !$0 { photoError = nil } }
        )
    }

    // MARK: 字号行

    private var fontRow: some View {
        HStack(spacing: 8) {
            fontStepButton(title: "A-", delta: -1)
            Text("\(Int(store.settings.fontSize))")
                .font(.title3)
                .frame(maxWidth: .infinity, minHeight: 40)
                .background(boxBackground)
                .clipShape(RoundedRectangle(cornerRadius: 6))
            fontStepButton(title: "A+", delta: 1)
        }
    }

    private func fontStepButton(title: String, delta: Double) -> some View {
        let target = store.settings.fontSize + delta
        return Button {
            store.settings.fontSize = min(max(target, 14), 30)
        } label: {
            Text(title)
                .font(.title3)
                .frame(maxWidth: .infinity, minHeight: 40)
                .background(boxBackground)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(target < 14 || target > 30)
        .opacity(target < 14 || target > 30 ? 0.4 : 1)
    }

    // MARK: 背景色块行

    private var backgroundRow: some View {
        HStack(spacing: 12) {
            ForEach(ReaderTheme.allCases, id: \.self) { theme in
                Button {
                    store.settings.theme = theme
                    // 选预设底色时关掉自定义图片，效果立即可见；
                    // 图片数据保留，可在「更多」里重新打开。
                    store.settings.useCustomBackground = false
                } label: {
                    swatch(
                        fill: theme.palette.background,
                        name: panelThemeName(theme),
                        selected: store.settings.theme == theme
                            && !store.settings.useCustomBackground
                    )
                }
                .buttonStyle(.plain)
            }
            PhotosPicker(selection: $photoItem, matching: .images) {
                swatch(
                    fill: boxBackground,
                    name: "自定义",
                    selected: store.settings.useCustomBackground
                        && store.backgroundImageData != nil,
                    icon: "photo"
                )
            }
            .buttonStyle(.plain)
        }
    }

    private func panelThemeName(_ theme: ReaderTheme) -> String {
        switch theme {
        case .xuanzhi: return "宣纸"
        case .white: return "纯白"
        case .eyeCare: return "护眼"
        case .night: return "夜间"
        }
    }

    private func swatch(fill: Color, name: String, selected: Bool, icon: String? = nil) -> some View {
        VStack(spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(fill)
                if let icon {
                    Image(systemName: icon)
                        .foregroundColor(.white.opacity(0.85))
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 38)
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(selected ? Color.accentColor : Color.white.opacity(0.15),
                            lineWidth: selected ? 2.5 : 1)
            )
            Text(name)
                .font(.caption)
                .foregroundColor(selected ? .accentColor : .white.opacity(0.75))
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
    }

    // MARK: 亮度行

    private var brightnessRow: some View {
        HStack(spacing: 12) {
            Image(systemName: "sun.min")
                .foregroundColor(.white.opacity(0.8))
            Slider(value: brightnessBinding, in: 0.01...1.0)
            Image(systemName: "sun.max")
                .foregroundColor(.white.opacity(0.8))
        }
    }

    private var brightnessBinding: Binding<Double> {
        Binding(
            get: { brightness },
            set: {
                brightness = $0
                // 直接调系统屏幕亮度；退出阅读不恢复（与香色等阅读器一致，
                // 系统亮度本身就是全局设置，用户可在控制中心调回）。
                UIScreen.main.brightness = CGFloat($0)
            }
        )
    }
}

/// 点底栏「设置」弹出的面板：只含「翻页 / 排版 / 更多」分区及其内容，
/// 字号/背景/亮度在「颜色」面板里。改动即时生效。
struct ReaderSettingsPanel: View {
    @EnvironmentObject private var store: LibraryStore
    @State private var tab: PanelTab = .page

    private enum PanelTab: CaseIterable {
        case page, layout, more
        var title: String {
            switch self {
            case .page: return "翻页"
            case .layout: return "排版"
            case .more: return "更多"
            }
        }
    }

    private var boxBackground: Color { readerPanelBoxBackground }

    var body: some View {
        VStack(spacing: 0) {
            tabRow
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 10)
            Divider().background(Color.white.opacity(0.12))
            ScrollView {
                tabContent
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
            }
            .frame(height: 150)
        }
        .background(readerPanelBackground)
        .foregroundColor(.white)
        .environment(\.colorScheme, .dark)
    }

    // MARK: 分区按钮行

    private var tabRow: some View {
        HStack(spacing: 8) {
            ForEach(PanelTab.allCases, id: \.self) { item in
                Button {
                    tab = item
                } label: {
                    Text(item.title)
                        .font(.body)
                        .foregroundColor(tab == item ? .accentColor : .white)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(tab == item ? Color(white: 0.34) : boxBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: 分区内容

    @ViewBuilder
    private var tabContent: some View {
        switch tab {
        case .page:
            pageTabContent
        case .layout:
            layoutTabContent
        case .more:
            moreTabContent
        }
    }

    private var pageTabContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            labeledPicker(title: "翻页方式") {
                Picker("翻页方式", selection: binding(\.pageMode)) {
                    ForEach(ReaderPageMode.allCases, id: \.self) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            labeledPicker(title: "翻页动画") {
                Picker("翻页动画", selection: binding(\.pageAnimation)) {
                    ForEach(ReaderPageAnimation.allCases, id: \.self) { animation in
                        Text(animation.displayName).tag(animation)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .disabled(store.settings.pageMode != .page)
                .opacity(store.settings.pageMode != .page ? 0.4 : 1)
            }
            toggleRow(title: "阅读时屏幕常亮", isOn: binding(\.keepScreenOn))
        }
    }

    private var layoutTabContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            labeledSlider(title: "行距", value: binding(\.lineSpacing), range: 2...20)
            labeledSlider(title: "左右边距", value: binding(\.sideMargin), range: 8...48)
            labeledSlider(title: "上边距", value: binding(\.topMargin), range: 0...60)
            labeledSlider(title: "下边距", value: binding(\.bottomMargin), range: 0...60)
            toggleRow(title: "显示章节名（左上角）", isOn: binding(\.showChapterHeader))
            if store.settings.showChapterHeader {
                labeledSlider(title: "章节名左右位置", value: binding(\.chapterHeaderOffsetX), range: -20...200)
                labeledSlider(title: "章节名上下位置", value: binding(\.chapterHeaderOffsetY), range: -40...80)
                if store.settings.chapterHeaderOffsetX != 0 || store.settings.chapterHeaderOffsetY != 0 {
                    Button("恢复章节名默认位置") {
                        store.settings.chapterHeaderOffsetX = 0
                        store.settings.chapterHeaderOffsetY = 0
                    }
                    .font(.subheadline)
                }
            }
            toggleRow(title: "显示底部页脚", isOn: binding(\.showFooter))
            if store.settings.showFooter {
                HStack {
                    Text("页脚内容")
                    Spacer()
                    Picker("页脚内容", selection: binding(\.footerContent)) {
                        ForEach(ReaderFooterContent.allCases, id: \.self) { content in
                            Text(content.displayName).tag(content)
                        }
                    }
                    .pickerStyle(.menu)
                }
                labeledSlider(title: "页脚字号", value: binding(\.footerFontSize), range: 9...16)
            }
        }
    }

    private var moreTabContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            toggleRow(title: "启动后继续上次阅读", isOn: binding(\.resumeOnLaunch))
            if store.backgroundImageData != nil {
                toggleRow(title: "使用自定义背景图片", isOn: binding(\.useCustomBackground))
                if store.settings.useCustomBackground {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("图片不透明度")
                            Spacer()
                            Text("\(Int(store.settings.backgroundImageOpacity * 100))%")
                                .foregroundColor(.white.opacity(0.7))
                        }
                        Slider(value: binding(\.backgroundImageOpacity), in: 0.1...1.0, step: 0.05)
                    }
                }
                Button(role: .destructive) {
                    store.removeCustomBackground()
                } label: {
                    Label("移除自定义背景", systemImage: "trash")
                }
            } else {
                Text("自定义背景：点底栏「颜色」里的「自定义」从相册选图。")
                    .font(.caption)
                    .foregroundColor(.white.opacity(0.7))
            }
        }
    }

    // MARK: 小控件

    private func labeledPicker<Content: View>(
        title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.subheadline)
                .foregroundColor(.white.opacity(0.85))
            content()
        }
    }

    private func labeledSlider(
        title: String,
        value: Binding<Double>,
        range: ClosedRange<Double>
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text("\(Int(value.wrappedValue))")
                    .foregroundColor(.white.opacity(0.7))
            }
            Slider(value: value, in: range, step: 1)
        }
    }

    private func toggleRow(title: String, isOn: Binding<Bool>) -> some View {
        HStack {
            Text(title)
            Spacer()
            Toggle(title, isOn: isOn)
                .labelsHidden()
        }
    }

    /// store.settings 字段的通用绑定，改动走 LibraryStore 自动落盘
    private func binding<Value>(_ keyPath: WritableKeyPath<ReaderSettings, Value>) -> Binding<Value> {
        Binding(
            get: { store.settings[keyPath: keyPath] },
            set: { store.settings[keyPath: keyPath] = $0 }
        )
    }
}
