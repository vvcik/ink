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

/// 阅读页与设置预览共用的背景：先铺预设底色，
/// 开了自定义背景时再把相册图片按设定不透明度叠上去，保证文字可读。
struct ReaderBackgroundView: View {
    @EnvironmentObject private var store: LibraryStore

    var body: some View {
        ZStack {
            store.settings.theme.palette.background
            if store.settings.useCustomBackground,
               let data = store.backgroundImageData,
               let image = UIImage(data: data) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .opacity(store.settings.backgroundImageOpacity)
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
    @EnvironmentObject private var store: LibraryStore
    @State private var photoItem: PhotosPickerItem? = nil
    @State private var photoError: String? = nil

    var body: some View {
        Form {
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
            Section("翻页方式") {
                Picker("翻页方式", selection: pageModeBinding) {
                    ForEach(ReaderPageMode.allCases, id: \.self) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            Section("字号 \(Int(store.settings.fontSize))") {
                Slider(value: fontSizeBinding, in: 14...30, step: 1)
            }
            Section("行距 \(Int(store.settings.lineSpacing))") {
                Slider(value: lineSpacingBinding, in: 2...20, step: 1)
            }
            Section {
                Toggle("阅读时屏幕常亮", isOn: keepScreenOnBinding)
            } footer: {
                Text("开启后，停留在阅读页时屏幕不会自动熄灭；离开阅读页自动恢复。")
            }
            Section("预览") {
                ZStack(alignment: .topLeading) {
                    ReaderBackgroundView()
                    Text("山不在高，有仙则名。水不在深，有龙则灵。斯是陋室，惟吾德馨。")
                        .font(.system(size: store.settings.fontSize))
                        .lineSpacing(store.settings.lineSpacing)
                        .foregroundColor(store.settings.theme.palette.foreground)
                        .padding(12)
                }
                .frame(maxWidth: .infinity, minHeight: 110, alignment: .topLeading)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .listRowInsets(EdgeInsets())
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

    private var photoErrorBinding: Binding<Bool> {
        Binding(
            get: { photoError != nil },
            set: { if !$0 { photoError = nil } }
        )
    }

    /// 从相册读图：缩放后转 JPEG 存沙盒，避免原图过大占空间。
    private func loadBackgroundPhoto(_ item: PhotosPickerItem) async {
        do {
            guard let data = try await item.loadTransferable(type: Data.self),
                  let image = UIImage(data: data) else {
                photoError = "这张图片读不出来，换一张试试。"
                return
            }
            let processed = Self.resizedJPEGData(from: image, maxDimension: 1600) ?? data
            store.setCustomBackground(data: processed)
        } catch {
            photoError = "选择图片失败：\(error.localizedDescription)"
        }
        photoItem = nil
    }

    private static func resizedJPEGData(from image: UIImage, maxDimension: CGFloat) -> Data? {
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
}

// MARK: - 阅读器跳转目标

struct ReaderTarget: Identifiable {
    var bookID: UUID
    var chapterIndex: Int
    var id: String { "\(bookID.uuidString)-\(chapterIndex)" }
}
