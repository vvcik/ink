import Combine
import CoreText
import SwiftUI
import UIKit
import UniformTypeIdentifiers

extension Notification.Name {
    /// 可下载字体（宋体/仿宋）下载完成，阅读页收到后重新分页刷新。
    static let readerFontDidDownload = Notification.Name("readerFontDidDownload")
}

/// 阅读字体的实际解析：
/// - 系统：UIFont.systemFont
/// - 华康苹方：PingFang SC（预装，Regular/Medium/Semibold 按字重映射）
/// - 宋体：Songti SC（STSongti-SC-Regular / Bold）
/// - 仿宋：STFangsong（只有 Regular，粗体请求也用它）
/// - 自定义：用户导入的字体，按 PostScript 名取用，缺失回退系统
///
/// 注意：宋体、仿宋在 iOS 上是「可下载字体」，不是预装字体。
/// 未下载时 UIFont(name:) 直接返回 nil（之前就是因此切换没反应，
/// 全部回退了系统字体）。必须先用
/// CTFontDescriptorMatchFontDescriptorsWithProgressHandler 向系统
/// 请求下载，完成后字体才可按名取用。ensureDownloaded() 负责这件事，
/// 下载完成发 .readerFontDidDownload 通知，阅读页据此重新分页。
extension ReaderFontFamily {

    /// 该字体的 PostScript 名（宋体含粗体字面）。
    var faceNames: [String] {
        switch self {
        case .system: return []
        case .pingfang:
            return ["PingFangSC-Regular", "PingFangSC-Medium", "PingFangSC-Semibold"]
        case .songti: return ["STSongti-SC-Regular", "STSongti-SC-Bold"]
        case .fangsong: return ["STFangsong"]
        case .custom(let name): return [name]
        }
    }

    /// 字体是否已可直接取用（已下载/预装）。
    var isAvailable: Bool {
        faceNames.allSatisfy { UIFont(name: $0, size: 12) != nil }
    }

    /// 对应字号/字重的 UIFont。weight 为 .bold/.semibold 时
    /// 宋体用 Bold 字面，仿宋无粗体字面则用 Regular（标题靠字号区分）。
    /// 字体尚未下载完成时回退系统字体，下载完成后由通知触发刷新。
    func uiFont(size: CGFloat, weight: UIFont.Weight = .regular) -> UIFont {
        let wantsBold = weight == .bold || weight == .semibold || weight == .heavy
        switch self {
        case .system:
            return UIFont.systemFont(ofSize: size, weight: weight)
        case .pingfang:
            let name: String
            switch weight {
            case .medium:
                name = "PingFangSC-Medium"
            case .semibold, .bold, .heavy, .black:
                name = "PingFangSC-Semibold"
            default:
                name = "PingFangSC-Regular"
            }
            return UIFont(name: name, size: size)
                ?? UIFont.systemFont(ofSize: size, weight: weight)
        case .songti:
            return UIFont(
                name: wantsBold ? "STSongti-SC-Bold" : "STSongti-SC-Regular",
                size: size
            ) ?? UIFont.systemFont(ofSize: size, weight: weight)
        case .fangsong:
            return UIFont(name: "STFangsong", size: size)
                ?? UIFont.systemFont(ofSize: size, weight: weight)
        case .custom(let name):
            // 未注册时先尝试注册全部已导入字体再取（启动/分页首帧兜底），
            // 文件已删或注册失败则回退系统字体，不崩溃。
            if UIFont(name: name, size: size) == nil {
                ImportedFontStore.shared.registerAll()
            }
            guard let base = UIFont(name: name, size: size) else {
                return UIFont.systemFont(ofSize: size, weight: weight)
            }
            if wantsBold,
               let boldDescriptor = base.fontDescriptor.withSymbolicTraits(.traitBold) {
                return UIFont(descriptor: boldDescriptor, size: size)
            }
            return base
        }
    }

    /// SwiftUI Font（滚动模式、面板/设置预览用），与 uiFont 同一解析。
    func swiftUIFont(size: CGFloat, weight: UIFont.Weight = .regular) -> Font {
        Font(uiFont(size: size, weight: weight))
    }

    /// 请求系统下载该字体（已可用或已在请求中则跳过）。
    /// 下载完成在主线程发 .readerFontDidDownload 通知。
    func ensureDownloaded() {
        // 自定义字体不走下载：确保已导入字体都注册过即可。
        if case .custom = self {
            ImportedFontStore.shared.registerAll()
            return
        }
        let missing = faceNames.filter { UIFont(name: $0, size: 12) == nil }
        guard !missing.isEmpty else { return }
        let fresh = missing.filter { !Self.requestedFaces.contains($0) }
        guard !fresh.isEmpty else { return }
        Self.requestedFaces.formUnion(fresh)

        let descriptors = fresh.map { name in
            CTFontDescriptorCreateWithAttributes(
                [kCTFontNameAttribute: name] as CFDictionary
            )
        }
        CTFontDescriptorMatchFontDescriptorsWithProgressHandler(
            descriptors as CFArray, nil
        ) { state, _ in
            if state == .didFinish || state == .didFailWithError {
                // 失败也清掉请求标记，允许下次重试；成功则通知刷新。
                DispatchQueue.main.async {
                    Self.requestedFaces.subtract(fresh)
                    if state == .didFinish {
                        NotificationCenter.default.post(
                            name: .readerFontDidDownload, object: nil
                        )
                    }
                }
            }
            return true
        }
    }

    /// 正在请求下载的字面名，避免重复发起。
    private static var requestedFaces: Set<String> = []
}

// MARK: - 用户导入字体

/// 一款已导入字体的元数据：文件存在 Documents/Fonts/ 下，
/// 元数据清单存同目录 fonts.json。
struct ImportedFont: Identifiable, Codable, Equatable {
    /// PostScript 名（选中/解析都靠它）
    var postScriptName: String
    /// 显示名（字体文件自带，如「霞鹜文楷」）
    var displayName: String
    /// Documents/Fonts/ 下的文件名
    var fileName: String

    var id: String { postScriptName }
}

/// 已导入字体的管理：复制文件、注册/注销、元数据持久化。
/// 注册用 CTFontManagerRegisterFontsForURL（.process 作用域，
/// 只对本 App 生效，进程重启后需重新注册——registerAll 负责）。
final class ImportedFontStore: ObservableObject {
    static let shared = ImportedFontStore()

    @Published private(set) var fonts: [ImportedFont] = []
    private var didRegisterAll = false

    private var fontsDirectory: URL {
        let documents = FileManager.default.urls(
            for: .documentDirectory, in: .userDomainMask
        )[0]
        return documents.appendingPathComponent("Fonts", isDirectory: true)
    }

    private var metadataURL: URL {
        fontsDirectory.appendingPathComponent("fonts.json")
    }

    private init() {
        loadMetadata()
    }

    func displayName(forPostScriptName name: String) -> String {
        fonts.first { $0.postScriptName == name }?.displayName ?? name
    }

    /// 注册全部已导入字体（幂等，重复调用直接返回）。
    /// App 启动/进入阅读页/打开字体面板时调用；
    /// 单个文件缺失或注册失败只跳过该字体，不影响其他。
    func registerAll() {
        guard !didRegisterAll else { return }
        didRegisterAll = true
        for font in fonts {
            let url = fontsDirectory.appendingPathComponent(font.fileName)
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            var error: Unmanaged<CFError>?
            // 已注册会返回 AlreadyRegistered 错误，忽略即可。
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error)
        }
    }

    /// 导入字体文件（.ttf/.otf，可多选）。
    /// 返回成功导入的字体与逐个失败原因（格式不对/重复/复制失败）。
    func importFonts(from urls: [URL]) -> (added: [ImportedFont], errors: [String]) {
        var added: [ImportedFont] = []
        var errors: [String] = []
        let fm = FileManager.default
        try? fm.createDirectory(at: fontsDirectory, withIntermediateDirectories: true)

        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }

            // 先解析字体信息，确认是有效字体文件再复制。
            guard let info = Self.parseFontInfo(at: url) else {
                errors.append("「\(url.lastPathComponent)」不是有效的字体文件")
                continue
            }
            if fonts.contains(where: { $0.postScriptName == info.postScriptName }) {
                errors.append("「\(info.displayName)」已导入过")
                continue
            }

            // 复制到 Documents/Fonts/，重名文件加序号避让。
            var fileName = url.lastPathComponent
            var destination = fontsDirectory.appendingPathComponent(fileName)
            var suffix = 1
            while fm.fileExists(atPath: destination.path) {
                let base = url.deletingPathExtension().lastPathComponent
                fileName = "\(base)-\(suffix).\(url.pathExtension)"
                destination = fontsDirectory.appendingPathComponent(fileName)
                suffix += 1
            }
            do {
                try fm.copyItem(at: url, to: destination)
            } catch {
                errors.append("「\(url.lastPathComponent)」复制失败：\(error.localizedDescription)")
                continue
            }

            // 注册并验证可按名取用，失败则删掉刚复制的文件。
            var registerError: Unmanaged<CFError>?
            CTFontManagerRegisterFontsForURL(destination as CFURL, .process, &registerError)
            guard UIFont(name: info.postScriptName, size: 12) != nil else {
                try? fm.removeItem(at: destination)
                errors.append("「\(info.displayName)」注册失败，字体可能已损坏")
                continue
            }

            let font = ImportedFont(
                postScriptName: info.postScriptName,
                displayName: info.displayName,
                fileName: fileName
            )
            fonts.append(font)
            added.append(font)
        }

        if !added.isEmpty {
            saveMetadata()
        }
        return (added, errors)
    }

    /// 删除已导入字体：注销 + 删文件 + 更新元数据。
    /// 若正在使用该字体，调用方负责把设置回退系统字体。
    func delete(_ font: ImportedFont) {
        let url = fontsDirectory.appendingPathComponent(font.fileName)
        var error: Unmanaged<CFError>?
        CTFontManagerUnregisterFontsForURL(url as CFURL, .process, &error)
        try? FileManager.default.removeItem(at: url)
        fonts.removeAll { $0.postScriptName == font.postScriptName }
        saveMetadata()
    }

    /// 解析字体文件的 PostScript 名与显示名（多字面取第一个）。
    private static func parseFontInfo(
        at url: URL
    ) -> (postScriptName: String, displayName: String)? {
        guard let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL)
            as? [CTFontDescriptor],
            let first = descriptors.first,
            let attributes = CTFontDescriptorCopyAttributes(first) as? [String: Any],
            let postScriptName = attributes[kCTFontNameAttribute as String] as? String,
            !postScriptName.isEmpty
        else { return nil }
        let displayName = (attributes[kCTFontDisplayNameAttribute as String] as? String)
            ?? (attributes[kCTFontFamilyNameAttribute as String] as? String)
            ?? postScriptName
        return (postScriptName, displayName)
    }

    private func loadMetadata() {
        guard let data = try? Data(contentsOf: metadataURL),
              let decoded = try? JSONDecoder().decode([ImportedFont].self, from: data)
        else { return }
        // 文件已被外部删掉的条目直接丢弃，避免列表里留幽灵字体。
        fonts = decoded.filter {
            FileManager.default.fileExists(
                atPath: fontsDirectory.appendingPathComponent($0.fileName).path
            )
        }
    }

    private func saveMetadata() {
        try? FileManager.default.createDirectory(
            at: fontsDirectory, withIntermediateDirectories: true
        )
        if let data = try? JSONEncoder().encode(fonts) {
            try? data.write(to: metadataURL, options: .atomic)
        }
    }
}

// MARK: - 字体面板

/// 点底栏「字体」弹出的面板：系统 / 华康苹方 / 宋体 / 仿宋 +
/// 已导入的自定义字体 + 「导入字体」入口，横向滚动排布。
/// 每块用该字体预览名称与示例字，选中高亮，改动即时生效并重新分页。
/// 自定义字体长按可删除。
struct InkFontPanel: View {
    /// panel：阅读页底栏深色面板；settings：设置页表单内嵌（自适应深浅色）。
    enum Style { case panel, settings }
    var style: Style = .panel

    @EnvironmentObject private var store: LibraryStore
    @ObservedObject private var fontStore = ImportedFontStore.shared
    @State private var showingImporter = false
    @State private var alertMessage: String?
    @State private var fontPendingDeletion: ImportedFont?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Self.builtInFamilies, id: \.self) { family in
                    fontBlock(family, title: family.displayName)
                }
                ForEach(fontStore.fonts) { font in
                    fontBlock(.custom(font.postScriptName), title: font.displayName)
                        .contextMenu {
                            Button(role: .destructive) {
                                fontPendingDeletion = font
                            } label: {
                                Label("删除字体", systemImage: "trash")
                            }
                        }
                }
                importBlock
            }
            .padding(.horizontal, style == .panel ? 16 : 0)
        }
        .padding(.vertical, style == .panel ? 12 : 2)
        .background(style == .panel ? Color(white: 0.12).opacity(0.97) : Color.clear)
        .foregroundColor(style == .panel ? .white : .primary)
        .onAppear {
            fontStore.registerAll()
            Self.builtInFamilies.forEach { $0.ensureDownloaded() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .readerFontDidDownload)) { _ in
            store.objectWillChange.send()
        }
        .fileImporter(
            isPresented: $showingImporter,
            allowedContentTypes: Self.fontContentTypes,
            allowsMultipleSelection: true
        ) { result in
            handleImport(result)
        }
        .alert(
            "字体",
            isPresented: Binding(
                get: { alertMessage != nil },
                set: { if !$0 { alertMessage = nil } }
            )
        ) {
            Button("好", role: .cancel) { alertMessage = nil }
        } message: {
            Text(alertMessage ?? "")
        }
        .confirmationDialog(
            "删除字体「\(fontPendingDeletion?.displayName ?? "")」？",
            isPresented: Binding(
                get: { fontPendingDeletion != nil },
                set: { if !$0 { fontPendingDeletion = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) {
                if let font = fontPendingDeletion {
                    deleteFont(font)
                }
                fontPendingDeletion = nil
            }
            Button("取消", role: .cancel) { fontPendingDeletion = nil }
        }
    }

    /// 面板内置字体顺序：系统 / 华康苹方 / 宋体 / 仿宋。
    private static var builtInFamilies: [ReaderFontFamily] {
        [.system, .pingfang, .songti, .fangsong]
    }

    /// .ttf/.otf 的 UTType（.font 兜底覆盖系统认得的字体类型）。
    private static var fontContentTypes: [UTType] {
        var types: [UTType] = [.font]
        for ext in ["ttf", "otf", "ttc"] {
            if let type = UTType(filenameExtension: ext) {
                types.append(type)
            }
        }
        return types
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard !urls.isEmpty else { return }
            let outcome = fontStore.importFonts(from: urls)
            // 只导入成功一个时直接选中，省一步点按。
            if outcome.added.count == 1, let font = outcome.added.first {
                store.settings.fontFamily = .custom(font.postScriptName)
            }
            if !outcome.errors.isEmpty {
                alertMessage = outcome.errors.joined(separator: "\n")
            } else if outcome.added.count > 1 {
                alertMessage = "已导入 \(outcome.added.count) 款字体，点选即可使用"
            }
        case .failure(let error):
            alertMessage = "导入失败：\(error.localizedDescription)"
        }
    }

    private func deleteFont(_ font: ImportedFont) {
        if store.settings.fontFamily == .custom(font.postScriptName) {
            store.settings.fontFamily = .system
        }
        fontStore.delete(font)
    }

    private func fontBlock(_ family: ReaderFontFamily, title: String) -> some View {
        let selected = store.settings.fontFamily == family
        return Button {
            family.ensureDownloaded()
            store.settings.fontFamily = family
        } label: {
            VStack(spacing: 4) {
                Text(title)
                    .font(family.swiftUIFont(size: 17, weight: .bold))
                    .lineLimit(1)
                Text("永和九年")
                    .font(family.swiftUIFont(size: 14))
                    .foregroundColor(style == .panel ? .white.opacity(0.85) : .secondary)
                    .lineLimit(1)
            }
            .frame(width: 92, height: 56)
            .background(blockBackground(selected: selected))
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
        .accessibilityLabel("字体：\(title)")
    }

    private func blockBackground(selected: Bool) -> Color {
        if style == .panel {
            return selected ? Color(white: 0.34) : Color(white: 0.26)
        }
        return Color.primary.opacity(selected ? 0.16 : 0.07)
    }

    private var importBlock: some View {
        Button {
            showingImporter = true
        } label: {
            VStack(spacing: 4) {
                Image(systemName: "plus")
                    .font(.system(size: 17, weight: .semibold))
                Text("导入字体")
                    .font(.system(size: 14))
                    .foregroundColor(style == .panel ? .white.opacity(0.85) : .secondary)
                    .lineLimit(1)
            }
            .frame(width: 92, height: 56)
            .background(blockBackground(selected: false))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(style == .panel ? Color.white.opacity(0.25) : Color.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("导入字体")
    }
}
