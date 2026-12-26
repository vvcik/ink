import SwiftUI
import UIKit

/// 阅读字体的实际解析：
/// - 系统：UIFont.systemFont
/// - 宋体：iOS 系统 Songti SC（STSongti-SC-Regular / Bold）
/// - 仿宋：iOS 系统 STFangsong（只有 Regular，粗体请求也用它）
///
/// 字体缺失时自动回退系统字体，不崩溃；所选字体缺的字形通过
/// 字体描述符的 cascade 列表回退到系统字体（再兜底宋体）渲染，
/// 不出缺字方框。
extension ReaderFontFamily {

    /// 对应字号/字重的 UIFont。weight 为 .bold/.semibold 时
    /// 宋体用 Bold 字面，仿宋无粗体字面则用 Regular（标题靠字号区分）。
    func uiFont(size: CGFloat, weight: UIFont.Weight = .regular) -> UIFont {
        let wantsBold = weight == .bold || weight == .semibold || weight == .heavy
        let base: UIFont
        switch self {
        case .system:
            return UIFont.systemFont(ofSize: size, weight: weight)
        case .songti:
            base = UIFont(
                name: wantsBold ? "STSongti-SC-Bold" : "STSongti-SC-Regular",
                size: size
            ) ?? UIFont.systemFont(ofSize: size, weight: weight)
        case .fangsong:
            base = UIFont(name: "STFangsong", size: size)
                ?? UIFont.systemFont(ofSize: size, weight: weight)
        }
        return Self.withFallbackCascade(base, size: size, weight: weight)
    }

    /// SwiftUI Font（滚动模式、面板/设置预览用），与 uiFont 同一解析。
    func swiftUIFont(size: CGFloat, weight: UIFont.Weight = .regular) -> Font {
        Font(uiFont(size: size, weight: weight))
    }

    /// 给字体描述符加 cascade 回退链：本字体缺的字形依次用
    /// 系统字体、宋体渲染，避免生僻字显示为方框。
    /// CoreText 分页与 UITextView / SwiftUI Text 都走同一描述符。
    private static func withFallbackCascade(
        _ font: UIFont,
        size: CGFloat,
        weight: UIFont.Weight
    ) -> UIFont {
        var cascade: [UIFontDescriptor] = [
            UIFont.systemFont(ofSize: size, weight: weight).fontDescriptor
        ]
        if let songti = UIFont(name: "STSongti-SC-Regular", size: size) {
            cascade.append(songti.fontDescriptor)
        }
        let descriptor = font.fontDescriptor.addingAttributes([
            .cascadeList: cascade
        ])
        return UIFont(descriptor: descriptor, size: size)
    }
}
