import SwiftUI
import UIKit
import CoreText

/// 一页正文：带样式的文本片段 + 它在整章文本中的起始字符偏移，
/// 偏移用于改字号/行距/旋转后重新分页时尽量保持阅读位置。
struct ReaderPage: Identifiable {
    var id: Int { startOffset }
    var text: NSAttributedString
    var startOffset: Int
}

/// 章节分页器：用 CoreText 按实际排版尺寸切页，
/// 渲染用 UITextView（同一套 TextKit 排版），分页与显示基本一致；
/// 分页高度再预留一行，避免最后一行被裁掉。
enum ReaderPaginator {

    /// 把一章切成页。标题以大字加粗排在第一页开头。
    static func paginate(
        chapterTitle: String,
        content: String,
        fontFamily: ReaderFontFamily = .system,
        fontSize: Double,
        lineSpacing: Double,
        foreground: UIColor,
        size: CGSize
    ) -> [ReaderPage] {
        guard size.width > 40, size.height > 40 else { return [] }
        let fullText = attributedChapterText(
            title: chapterTitle,
            content: content,
            fontFamily: fontFamily,
            fontSize: fontSize,
            lineSpacing: lineSpacing,
            foreground: foreground
        )
        let totalLength = fullText.length
        guard totalLength > 0 else {
            return [ReaderPage(text: NSAttributedString(string: ""), startOffset: 0)]
        }

        // 预留一行高度，吸收 CoreText 与 UITextView 的细微排版差异
        let pageHeight = max(40, size.height - CGFloat(fontSize) - CGFloat(lineSpacing))
        let pageSize = CGSize(width: size.width, height: pageHeight)
        let framesetter = CTFramesetterCreateWithAttributedString(fullText)

        var pages: [ReaderPage] = []
        var start = 0
        while start < totalLength {
            let path = CGPath(
                rect: CGRect(origin: .zero, size: pageSize),
                transform: nil
            )
            let frame = CTFramesetterCreateFrame(
                framesetter,
                CFRange(location: start, length: 0),
                path,
                nil
            )
            var visibleLength = CTFrameGetVisibleStringRange(frame).length
            if visibleLength <= 0 {
                // 极端情况（一行都放不下）时强制推进，避免死循环
                visibleLength = 1
            }
            let range = NSRange(location: start, length: min(visibleLength, totalLength - start))
            pages.append(ReaderPage(
                text: fullText.attributedSubstring(from: range),
                startOffset: start
            ))
            start += range.length
        }
        return pages.isEmpty
            ? [ReaderPage(text: NSAttributedString(string: ""), startOffset: 0)]
            : pages
    }

    /// 整章带样式文本：标题 + 段首缩进的正文。
    static func attributedChapterText(
        title: String,
        content: String,
        fontFamily: ReaderFontFamily = .system,
        fontSize: Double,
        lineSpacing: Double,
        foreground: UIColor
    ) -> NSAttributedString {
        let result = NSMutableAttributedString()

        let titleStyle = NSMutableParagraphStyle()
        titleStyle.lineSpacing = CGFloat(lineSpacing)
        titleStyle.paragraphSpacing = CGFloat(fontSize)
        result.append(NSAttributedString(
            string: title + "\n",
            attributes: [
                .font: fontFamily.uiFont(size: CGFloat(fontSize) + 4, weight: .bold),
                .foregroundColor: foreground,
                .paragraphStyle: titleStyle
            ]
        ))

        let bodyStyle = NSMutableParagraphStyle()
        bodyStyle.lineSpacing = CGFloat(lineSpacing)
        bodyStyle.paragraphSpacing = CGFloat(lineSpacing)
        bodyStyle.alignment = .justified
        result.append(NSAttributedString(
            string: indentedText(content),
            attributes: [
                .font: fontFamily.uiFont(size: CGFloat(fontSize)),
                .foregroundColor: foreground,
                .paragraphStyle: bodyStyle
            ]
        ))
        return result
    }

    /// 段首加两个全角空格缩进（与滚动模式一致）
    static func indentedText(_ content: String) -> String {
        content
            .components(separatedBy: "\n")
            .map { line in
                let trimmed = line.trimmed
                return trimmed.isEmpty ? "" : "　　" + trimmed
            }
            .joined(separator: "\n")
    }
}

/// 单页正文渲染：不可滚动的 UITextView，排版与分页器一致。
struct ReaderPageTextView: UIViewRepresentable {
    var text: NSAttributedString

    func makeUIView(context: Context) -> UITextView {
        let textView = PageTextView()
        textView.isEditable = false
        textView.isSelectable = false
        textView.isScrollEnabled = false
        textView.backgroundColor = .clear
        textView.textContainerInset = .zero
        textView.textContainer.lineFragmentPadding = 0
        textView.textContainer.widthTracksTextView = true
        textView.showsVerticalScrollIndicator = false
        textView.showsHorizontalScrollIndicator = false
        textView.clipsToBounds = true
        // 尺寸完全由 SwiftUI 的 frame 决定，不让文本的固有尺寸撑大/缩小视图
        textView.setContentHuggingPriority(.required, for: .horizontal)
        textView.setContentHuggingPriority(.required, for: .vertical)
        textView.setContentCompressionResistancePriority(.required, for: .horizontal)
        textView.setContentCompressionResistancePriority(.required, for: .vertical)
        return textView
    }

    func updateUIView(_ textView: UITextView, context: Context) {
        textView.attributedText = text
        textView.setNeedsLayout()
    }

    /// 关键：默认实现返回 UITextView 的 intrinsicContentSize，
    /// 那是按未定宽的 textContainer 算出的「宽而矮」尺寸，
    /// 会盖过 SwiftUI frame，导致行宽溢出屏幕、一页只有几行。
    /// 这里明确采用 SwiftUI 提议的尺寸（即分页用的 contentSize）。
    func sizeThatFits(
        _ proposal: ProposedViewSize,
        uiView: UITextView,
        context: Context
    ) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: CGSize(width: 320, height: 480))
    }
}

/// 保证 textContainer 宽度始终等于视图宽度，换行位置与分页一致。
private final class PageTextView: UITextView {
    override func layoutSubviews() {
        super.layoutSubviews()
        let target = CGSize(width: bounds.width, height: .greatestFiniteMagnitude)
        if abs(textContainer.size.width - target.width) > 0.5 {
            textContainer.size = target
        }
    }
}
