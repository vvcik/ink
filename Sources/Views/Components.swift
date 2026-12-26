import SwiftUI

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

extension ReaderFontFamily {
    func font(size: Double) -> Font {
        switch self {
        case .system:
            return .system(size: size)
        case .songti:
            return .custom("STSongti-SC-Regular", size: size)
        case .heiti:
            return .custom("PingFangSC-Regular", size: size)
        }
    }
}

// MARK: - 封面

/// 有封面图显示封面图，否则用书名排版的占位封面
struct BookCoverView: View {
    var title: String
    var coverURLString: String?
    var width: CGFloat = 72
    var height: CGFloat = 100

    private var placeholderColor: Color {
        let palette: [Color] = [
            Color(red: 0.15, green: 0.27, blue: 0.33),
            Color(red: 0.16, green: 0.62, blue: 0.56),
            Color(red: 0.55, green: 0.25, blue: 0.22),
            Color(red: 0.35, green: 0.30, blue: 0.55),
            Color(red: 0.45, green: 0.35, blue: 0.18),
            Color(red: 0.22, green: 0.40, blue: 0.28)
        ]
        let sum = title.unicodeScalars.reduce(0) { $0 + Int($1.value) }
        return palette[sum % palette.count]
    }

    var body: some View {
        Group {
            if let coverURLString, let url = URL(string: coverURLString) {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .scaledToFill()
                    default:
                        placeholder
                    }
                }
            } else {
                placeholder
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .stroke(Color.black.opacity(0.12), lineWidth: 0.5)
        )
    }

    private var placeholder: some View {
        ZStack {
            placeholderColor
            VStack(spacing: 6) {
                Text(title)
                    .font(.system(size: max(11, width * 0.17), weight: .semibold))
                    .foregroundColor(.white)
                    .multilineTextAlignment(.center)
                    .lineLimit(4)
                    .padding(.horizontal, 6)
            }
        }
    }
}

// MARK: - 阅读设置表单（设置页与阅读器共用）

struct ReaderSettingsForm: View {
    @EnvironmentObject private var store: LibraryStore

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
            Section("字体") {
                Picker("字体", selection: fontFamilyBinding) {
                    ForEach(ReaderFontFamily.allCases, id: \.self) { family in
                        Text(family.displayName).tag(family)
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
            Section("预览") {
                Text("山不在高，有仙则名。水不在深，有龙则灵。斯是陋室，惟吾德馨。")
                    .font(store.settings.fontFamily.font(size: store.settings.fontSize))
                    .lineSpacing(store.settings.lineSpacing)
                    .foregroundColor(store.settings.theme.palette.foreground)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(store.settings.theme.palette.background)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    private var themeBinding: Binding<ReaderTheme> {
        Binding(
            get: { store.settings.theme },
            set: { store.settings.theme = $0 }
        )
    }

    private var fontFamilyBinding: Binding<ReaderFontFamily> {
        Binding(
            get: { store.settings.fontFamily },
            set: { store.settings.fontFamily = $0 }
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
