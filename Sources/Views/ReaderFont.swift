import CoreText
import SwiftUI
import UIKit

extension Notification.Name {
    /// 可下载字体（宋体/仿宋）下载完成，阅读页收到后重新分页刷新。
    static let readerFontDidDownload = Notification.Name("readerFontDidDownload")
}

/// 阅读字体的实际解析：
/// - 系统：UIFont.systemFont
/// - 宋体：Songti SC（STSongti-SC-Regular / Bold）
/// - 仿宋：STFangsong（只有 Regular，粗体请求也用它）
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
        case .songti: return ["STSongti-SC-Regular", "STSongti-SC-Bold"]
        case .fangsong: return ["STFangsong"]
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
        case .songti:
            return UIFont(
                name: wantsBold ? "STSongti-SC-Bold" : "STSongti-SC-Regular",
                size: size
            ) ?? UIFont.systemFont(ofSize: size, weight: weight)
        case .fangsong:
            return UIFont(name: "STFangsong", size: size)
                ?? UIFont.systemFont(ofSize: size, weight: weight)
        }
    }

    /// SwiftUI Font（滚动模式、面板/设置预览用），与 uiFont 同一解析。
    func swiftUIFont(size: CGFloat, weight: UIFont.Weight = .regular) -> Font {
        Font(uiFont(size: size, weight: weight))
    }

    /// 请求系统下载该字体（已可用或已在请求中则跳过）。
    /// 下载完成在主线程发 .readerFontDidDownload 通知。
    func ensureDownloaded() {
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
