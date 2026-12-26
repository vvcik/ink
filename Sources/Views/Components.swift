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

// MARK: - 阅读设置表单（设置页与阅读器共用）

struct ReaderSettingsForm: View {
    /// 设置页一级平铺时显示「启动后继续上次阅读」；阅读器内表单不显示
    var showResumeOnLaunch: Bool = false
    @EnvironmentObject private var store: LibraryStore
    @State private var photoItem: PhotosPickerItem? = nil
    @State private var photoError: String? = nil

    var body: some View {
        Form {
            if showResumeOnLaunch {
                Section("阅读") {
                    Toggle("启动后继续上次阅读", isOn: resumeOnLaunchBinding)
                }
            }
            Section("翻页方式") {
                Picker("翻页方式", selection: pageModeBinding) {
                    ForEach(ReaderPageMode.allCases, id: \.self) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            Section {
                Picker("翻页动画", selection: pageAnimationBinding) {
                    ForEach(ReaderPageAnimation.allCases, id: \.self) { animation in
                        Text(animation.displayName).tag(animation)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .disabled(store.settings.pageMode != .page)
            } header: {
                Text("翻页动画")
            } footer: {
                Text("仅翻页方式为「翻页」时生效：左右平移可跟手拖动，仿真翻页是卷页效果。")
            }
            Section {
                Toggle("阅读时屏幕常亮", isOn: keepScreenOnBinding)
            } footer: {
                Text("开启后，停留在阅读页时屏幕不会自动熄灭；离开阅读页自动恢复。")
            }
            Section {
                HStack(spacing: 10) {
                    ForEach(ReaderFontFamily.allCases, id: \.self) { family in
                        fontBlock(family)
                    }
                }
                .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
                .onAppear {
                    // 宋体/仿宋是 iOS 可下载字体，提前请求下载，
                    // 完成后预览与正文自动换成真字体。
                    ReaderFontFamily.allCases.forEach { $0.ensureDownloaded() }
                }
                .onReceive(NotificationCenter.default.publisher(for: .readerFontDidDownload)) { _ in
                    store.objectWillChange.send()
                }
            } header: {
                Text("字体")
            } footer: {
                Text("宋体、仿宋为系统可下载字体，首次选择需联网下载，完成后自动生效并重新分页，阅读位置保持不变。")
            }
            Section("字号 \(Int(store.settings.fontSize))") {
                Slider(value: fontSizeBinding, in: 14...30, step: 1)
            }
            Section("行距 \(Int(store.settings.lineSpacing))") {
                Slider(value: lineSpacingBinding, in: 2...20, step: 1)
            }
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text("左右边距 \(Int(store.settings.sideMargin))")
                    Slider(value: sideMarginBinding, in: 8...48, step: 1)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("上边距 \(Int(store.settings.topMargin))")
                    Slider(value: topMarginBinding, in: 0...60, step: 1)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("下边距 \(Int(store.settings.bottomMargin))")
                    Slider(value: bottomMarginBinding, in: 0...60, step: 1)
                }
            } header: {
                Text("边距")
            } footer: {
                Text("边距是正文四周的留白，调小一页能多装几行。修改后立即重新分页，阅读位置保持不变。")
            }
            Section {
                Toggle("显示章节名（左上角）", isOn: showChapterHeaderBinding)
                Toggle("显示底部页脚", isOn: showFooterBinding)
                if store.settings.showFooter {
                    Picker("页脚内容", selection: footerContentBinding) {
                        ForEach(ReaderFooterContent.allCases, id: \.self) { content in
                            Text(content.displayName).tag(content)
                        }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("页脚字号 \(Int(store.settings.footerFontSize))")
                        Slider(value: footerFontSizeBinding, in: 9...16, step: 1)
                    }
                }
            } header: {
                Text("章节名与页脚")
            } footer: {
                Text("章节名显示在阅读页左上角，页脚是底部显示章节名与页码的小字，两者互不影响；隐藏页脚后正文可用高度增加。")
            }
            Section("背景") {
                Picker("背景", selection: themeBinding) {
                    ForEach(ReaderTheme.allCases, id: \.self) { theme in
                        Text(theme.displayName).tag(theme)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            Section {
                if store.backgroundImageData != nil {
                    Toggle("使用自定义背景图片", isOn: useCustomBackgroundBinding)
                }
                PhotosPicker(selection: $photoItem, matching: .images) {
                    Label(
                        store.backgroundImageData == nil ? "从相册选择背景图片" : "更换背景图片",
                        systemImage: "photo"
                    )
                }
                if store.settings.useCustomBackground && store.backgroundImageData != nil {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("图片不透明度 \(Int(store.settings.backgroundImageOpacity * 100))%")
                        Slider(value: backgroundOpacityBinding, in: 0.1...1.0, step: 0.05)
                        Text("调低更护眼、文字更清晰；调高图片更明显。")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
                if store.backgroundImageData != nil {
                    Button(role: .destructive) {
                        store.removeCustomBackground()
                    } label: {
                        Label("移除自定义背景", systemImage: "trash")
                    }
                }
            } header: {
                Text("自定义背景")
            } footer: {
                Text("图片会拷贝存到应用内，叠在上面选的底色之上显示。")
            }
        }
        .onChange(of: photoItem) { _, newItem in
            guard let newItem else { return }
            Task { @MainActor in
                await loadBackgroundPhoto(newItem)
            }
        }
        .alert("提示", isPresented: photoErrorBinding) {
            Button("好", role: .cancel) {}
        } message: {
            Text(photoError ?? "")
        }
    }

    /// 字体横向选项块：名称+示例字用该字体显示，选中描边+对勾。
    private func fontBlock(_ family: ReaderFontFamily) -> some View {
        let selected = store.settings.fontFamily == family
        return Button {
            family.ensureDownloaded()
            store.settings.fontFamily = family
        } label: {
            VStack(spacing: 4) {
                Text(family.displayName)
                    .font(family.swiftUIFont(size: 17, weight: .bold))
                    .foregroundColor(.primary)
                Text("永和九年")
                    .font(family.swiftUIFont(size: 14))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 56)
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(selected ? Color.accentColor : Color.clear, lineWidth: 1.5)
            )
            .overlay(alignment: .topTrailing) {
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.footnote.weight(.semibold))
                        .foregroundColor(.accentColor)
                        .padding(4)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("字体：\(family.displayName)")
    }

    private var photoErrorBinding: Binding<Bool> {
        Binding(
            get: { photoError != nil },
            set: { if !$0 { photoError = nil } }
        )
    }

    private func loadBackgroundPhoto(_ item: PhotosPickerItem) async {
        photoError = await loadCustomBackgroundPhoto(item, store: store)
        photoItem = nil
    }

    private var themeBinding: Binding<ReaderTheme> {
        Binding(
            get: { store.settings.theme },
            set: { store.settings.theme = $0 }
        )
    }

    private var useCustomBackgroundBinding: Binding<Bool> {
        Binding(
            get: { store.settings.useCustomBackground },
            set: { store.settings.useCustomBackground = $0 }
        )
    }

    private var backgroundOpacityBinding: Binding<Double> {
        Binding(
            get: { store.settings.backgroundImageOpacity },
            set: { store.settings.backgroundImageOpacity = $0 }
        )
    }

    private var pageModeBinding: Binding<ReaderPageMode> {
        Binding(
            get: { store.settings.pageMode },
            set: { store.settings.pageMode = $0 }
        )
    }

    private var pageAnimationBinding: Binding<ReaderPageAnimation> {
        Binding(
            get: { store.settings.pageAnimation },
            set: { store.settings.pageAnimation = $0 }
        )
    }

    private var showChapterHeaderBinding: Binding<Bool> {
        Binding(
            get: { store.settings.showChapterHeader },
            set: { store.settings.showChapterHeader = $0 }
        )
    }

    private var showFooterBinding: Binding<Bool> {
        Binding(
            get: { store.settings.showFooter },
            set: { store.settings.showFooter = $0 }
        )
    }

    private var footerContentBinding: Binding<ReaderFooterContent> {
        Binding(
            get: { store.settings.footerContent },
            set: { store.settings.footerContent = $0 }
        )
    }

    private var footerFontSizeBinding: Binding<Double> {
        Binding(
            get: { store.settings.footerFontSize },
            set: { store.settings.footerFontSize = $0 }
        )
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

    private var fontSizeBinding: Binding<Double> {
        Binding(
            get: { store.settings.fontSize },
            set: { store.settings.fontSize = $0 }
        )
    }

    private var lineSpacingBinding: Binding<Double> {
        Binding(
            get: { store.settings.lineSpacing },
            set: { store.settings.lineSpacing = $0 }
        )
    }

    private var sideMarginBinding: Binding<Double> {
        Binding(
            get: { store.settings.sideMargin },
            set: { store.settings.sideMargin = $0 }
        )
    }

    private var topMarginBinding: Binding<Double> {
        Binding(
            get: { store.settings.topMargin },
            set: { store.settings.topMargin = $0 }
        )
    }

    private var bottomMarginBinding: Binding<Double> {
        Binding(
            get: { store.settings.bottomMargin },
            set: { store.settings.bottomMargin = $0 }
        )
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

// MARK: - 自定义背景相册加载（设置表单与阅读面板共用）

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
/// 深色半透明，改动即时生效（与设置页表单共用同一份 store.settings）。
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

/// 点底栏「字体」弹出的面板：系统 / 宋体 / 仿宋横向三块，
/// 每块用该字体预览名称与示例字，选中高亮，改动即时生效并重新分页。
/// 宋体/仿宋是 iOS 可下载字体，打开面板即请求下载，
/// 下载完成靠通知刷新预览（正文由阅读页监听同一通知重分页）。
struct ReaderFontPanel: View {
    @EnvironmentObject private var store: LibraryStore

    var body: some View {
        HStack(spacing: 8) {
            ForEach(ReaderFontFamily.allCases, id: \.self) { family in
                fontBlock(family)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(readerPanelBackground)
        .foregroundColor(.white)
        .environment(\.colorScheme, .dark)
        .onAppear {
            ReaderFontFamily.allCases.forEach { $0.ensureDownloaded() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .readerFontDidDownload)) { _ in
            store.objectWillChange.send()
        }
    }

    private func fontBlock(_ family: ReaderFontFamily) -> some View {
        let selected = store.settings.fontFamily == family
        return Button {
            family.ensureDownloaded()
            store.settings.fontFamily = family
        } label: {
            VStack(spacing: 4) {
                Text(family.displayName)
                    .font(family.swiftUIFont(size: 17, weight: .bold))
                Text("永和九年")
                    .font(family.swiftUIFont(size: 14))
                    .foregroundColor(.white.opacity(0.85))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 56)
            .background(selected ? Color(white: 0.34) : readerPanelBoxBackground)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(selected ? Color.accentColor : Color.clear, lineWidth: 1.5)
            )
            .overlay(alignment: .topTrailing) {
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.footnote.weight(.semibold))
                        .foregroundColor(.accentColor)
                        .padding(4)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("字体：\(family.displayName)")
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
