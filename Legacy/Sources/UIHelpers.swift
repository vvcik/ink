import UIKit

// MARK: - iOS 12 可用的动态颜色
//
// systemBackground / label 等语义色是 iOS 13+，这里统一封装：
// iOS 13+ 用语义色（自动适配暗黑模式），iOS 12 用固定浅色。

extension UIColor {
    static var legacyBackground: UIColor {
        if #available(iOS 13.0, *) { return .systemBackground }
        return .white
    }

    static var legacySecondaryBackground: UIColor {
        if #available(iOS 13.0, *) { return .secondarySystemBackground }
        return UIColor(red: 0.95, green: 0.95, blue: 0.97, alpha: 1)
    }

    static var legacyLabel: UIColor {
        if #available(iOS 13.0, *) { return .label }
        return .black
    }

    static var legacySecondaryLabel: UIColor {
        if #available(iOS 13.0, *) { return .secondaryLabel }
        return .gray
    }

    static var legacySeparator: UIColor {
        if #available(iOS 13.0, *) { return .separator }
        return UIColor(red: 0.78, green: 0.78, blue: 0.80, alpha: 1)
    }

    /// 与资产目录 AccentColor 一致的强调色
    static var legacyAccent: UIColor {
        UIColor(red: 0.165, green: 0.616, blue: 0.561, alpha: 1)
    }
}

// MARK: - 阅读主题配色（与 SwiftUI 版一致）

struct LegacyReaderPalette {
    var background: UIColor
    var foreground: UIColor
    var secondary: UIColor
}

extension LegacyReaderTheme {
    var palette: LegacyReaderPalette {
        switch self {
        case .xuanzhi:
            return LegacyReaderPalette(
                background: UIColor(red: 0.957, green: 0.925, blue: 0.847, alpha: 1),
                foreground: UIColor(red: 0.20, green: 0.16, blue: 0.12, alpha: 1),
                secondary: UIColor(red: 0.45, green: 0.38, blue: 0.30, alpha: 1)
            )
        case .white:
            return LegacyReaderPalette(
                background: .white,
                foreground: UIColor(red: 0.12, green: 0.12, blue: 0.12, alpha: 1),
                secondary: .gray
            )
        case .eyeCare:
            return LegacyReaderPalette(
                background: UIColor(red: 0.780, green: 0.898, blue: 0.788, alpha: 1),
                foreground: UIColor(red: 0.16, green: 0.24, blue: 0.18, alpha: 1),
                secondary: UIColor(red: 0.35, green: 0.45, blue: 0.38, alpha: 1)
            )
        case .night:
            return LegacyReaderPalette(
                background: UIColor(red: 0.07, green: 0.07, blue: 0.08, alpha: 1),
                foreground: UIColor(red: 0.78, green: 0.78, blue: 0.80, alpha: 1),
                secondary: UIColor(red: 0.50, green: 0.50, blue: 0.52, alpha: 1)
            )
        }
    }
}

extension LegacyReaderFontFamily {
    func uiFont(size: CGFloat) -> UIFont {
        switch self {
        case .system:
            return UIFont.systemFont(ofSize: size)
        case .songti:
            return UIFont(name: "STSongti-SC-Regular", size: size)
                ?? UIFont.systemFont(ofSize: size)
        case .heiti:
            return UIFont(name: "PingFangSC-Regular", size: size)
                ?? UIFont.systemFont(ofSize: size)
        }
    }
}

// MARK: - 封面

/// 用书名排版的占位封面，配色由导入时确定的下标决定（与 SwiftUI 版同一套配色）
final class LegacyCoverView: UIView {
    private let titleLabel = UILabel()

    private static let palette: [UIColor] = [
        UIColor(red: 0.15, green: 0.27, blue: 0.33, alpha: 1),
        UIColor(red: 0.16, green: 0.62, blue: 0.56, alpha: 1),
        UIColor(red: 0.55, green: 0.25, blue: 0.22, alpha: 1),
        UIColor(red: 0.35, green: 0.30, blue: 0.55, alpha: 1),
        UIColor(red: 0.45, green: 0.35, blue: 0.18, alpha: 1),
        UIColor(red: 0.22, green: 0.40, blue: 0.28, alpha: 1)
    ]

    static var paletteCount: Int { palette.count }

    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.cornerRadius = 6
        layer.masksToBounds = true
        layer.borderWidth = 0.5
        layer.borderColor = UIColor.black.withAlphaComponent(0.12).cgColor

        titleLabel.textColor = .white
        titleLabel.textAlignment = .center
        titleLabel.numberOfLines = 4
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)
        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            titleLabel.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 6),
            titleLabel.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -6)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(title: String, colorIndex: Int) {
        let count = Self.palette.count
        backgroundColor = Self.palette[((colorIndex % count) + count) % count]
        titleLabel.text = title
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        titleLabel.font = UIFont.systemFont(
            ofSize: max(11, bounds.width * 0.17),
            weight: .semibold
        )
    }
}

// MARK: - 小工具

enum LegacyUI {
    static func makeLabel(
        font: UIFont,
        color: UIColor = .legacyLabel,
        lines: Int = 1
    ) -> UILabel {
        let label = UILabel()
        label.font = font
        label.textColor = color
        label.numberOfLines = lines
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }

    static func makeButton(title: String, fontSize: CGFloat = 16) -> UIButton {
        let button = UIButton(type: .system)
        button.setTitle(title, for: .normal)
        button.titleLabel?.font = UIFont.systemFont(ofSize: fontSize)
        button.tintColor = .legacyAccent
        button.translatesAutoresizingMaskIntoConstraints = false
        return button
    }

    static var dateFormatter: DateFormatter {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter
    }
}

// MARK: - 表格 Cell（detailTextLabel 需要 subtitle / value1 样式才存在）

/// 副标题样式：标题 + 下方小字（书签摘录等）
final class LegacySubtitleTableCell: UITableViewCell {
    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: .subtitle, reuseIdentifier: reuseIdentifier)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

/// 右值样式：标题 + 右侧小字（设置值、章节序号等）
final class LegacyValueTableCell: UITableViewCell {
    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: .value1, reuseIdentifier: reuseIdentifier)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

extension UIViewController {
    func legacyShowAlert(title: String = "提示", message: String) {
        let alert = UIAlertController(
            title: title,
            message: message,
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "好", style: .cancel, handler: nil))
        present(alert, animated: true, completion: nil)
    }

    /// 操作表：iPad 上需要锚点，否则会崩溃
    func legacyShowActionSheet(
        title: String?,
        message: String?,
        sourceView: UIView,
        sourceRect: CGRect,
        actions: [UIAlertAction]
    ) {
        let sheet = UIAlertController(
            title: title,
            message: message,
            preferredStyle: .actionSheet
        )
        for action in actions {
            sheet.addAction(action)
        }
        if let popover = sheet.popoverPresentationController {
            popover.sourceView = sourceView
            popover.sourceRect = sourceRect
        }
        present(sheet, animated: true, completion: nil)
    }
}
