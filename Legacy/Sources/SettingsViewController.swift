import UIKit

/// 设置页：阅读设置入口与当前值、数据统计、说明、关于。
final class SettingsViewController: UITableViewController {
    private let store: LegacyLibraryStore

    private enum Section: Int, CaseIterable {
        case reading
        case data
        case help
        case about
    }

    init(store: LegacyLibraryStore) {
        self.store = store
        super.init(style: .grouped)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "设置"
        if #available(iOS 11.0, *) {
            navigationController?.navigationBar.prefersLargeTitles = true
        }
        tableView.register(LegacyValueTableCell.self, forCellReuseIdentifier: "SettingsCell")
        tableView.estimatedRowHeight = 48
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        tableView.reloadData()
    }

    override func numberOfSections(in tableView: UITableView) -> Int {
        Section.allCases.count
    }

    override func tableView(
        _ tableView: UITableView,
        titleForHeaderInSection section: Int
    ) -> String? {
        switch Section(rawValue: section) {
        case .reading: return "阅读"
        case .data: return "数据"
        case .help: return "说明"
        case .about: return "关于"
        case .none: return nil
        }
    }

    override func tableView(
        _ tableView: UITableView,
        numberOfRowsInSection section: Int
    ) -> Int {
        switch Section(rawValue: section) {
        case .reading: return 4
        case .data: return 2
        case .help: return 2
        case .about: return 3
        case .none: return 0
        }
    }

    override func tableView(
        _ tableView: UITableView,
        cellForRowAt indexPath: IndexPath
    ) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(
            withIdentifier: "SettingsCell",
            for: indexPath
        )
        cell.textLabel?.numberOfLines = 0
        cell.detailTextLabel?.numberOfLines = 0
        cell.accessoryType = .none
        cell.selectionStyle = .none

        switch Section(rawValue: indexPath.section) {
        case .reading:
            switch indexPath.row {
            case 0:
                cell.textLabel?.text = "阅读设置"
                cell.textLabel?.font = UIFont.systemFont(ofSize: 16)
                cell.textLabel?.textColor = .legacyLabel
                cell.detailTextLabel?.text = nil
                cell.accessoryType = .disclosureIndicator
                cell.selectionStyle = .default
            case 1:
                configureValueCell(
                    cell,
                    title: "当前背景",
                    value: store.settings.theme.displayName
                )
            case 2:
                configureValueCell(
                    cell,
                    title: "当前字体",
                    value: store.settings.fontFamily.displayName
                )
            default:
                configureValueCell(
                    cell,
                    title: "字号",
                    value: "\(Int(store.settings.fontSize))"
                )
            }
        case .data:
            if indexPath.row == 0 {
                configureValueCell(
                    cell,
                    title: "书架书籍",
                    value: "\(store.books.count) 本"
                )
            } else {
                configureValueCell(
                    cell,
                    title: "书签",
                    value: "\(store.bookmarks.count) 个"
                )
            }
        case .help:
            cell.detailTextLabel?.text = nil
            cell.textLabel?.font = UIFont.systemFont(ofSize: 13)
            cell.textLabel?.textColor = .legacySecondaryLabel
            cell.textLabel?.text = indexPath.row == 0
                ? "在「书架」点「导入小说」选择本地 TXT 文件即可阅读，支持多选导入，UTF-8 / GBK 编码自动识别，章节自动切分。"
                : "数据保存在本机 Documents 目录，可通过「文件」App 查看与备份。"
        case .about:
            switch indexPath.row {
            case 0:
                configureValueCell(cell, title: "应用", value: "ink")
            case 1:
                configureValueCell(cell, title: "版本", value: "1.0")
            default:
                configureValueCell(cell, title: "Bundle ID", value: "com.ink.novelreader")
            }
        case .none:
            break
        }
        return cell
    }

    private func configureValueCell(
        _ cell: UITableViewCell,
        title: String,
        value: String
    ) {
        cell.textLabel?.text = title
        cell.textLabel?.font = UIFont.systemFont(ofSize: 16)
        cell.textLabel?.textColor = .legacyLabel
        cell.detailTextLabel?.text = value
        cell.detailTextLabel?.textColor = .legacySecondaryLabel
    }

    override func tableView(
        _ tableView: UITableView,
        didSelectRowAt indexPath: IndexPath
    ) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard Section(rawValue: indexPath.section) == .reading, indexPath.row == 0 else {
            return
        }
        let settings = ReaderSettingsViewController(store: store, onChange: nil)
        navigationController?.pushViewController(settings, animated: true)
    }
}

/// 阅读设置：背景 / 字体 / 字号 / 行距 + 预览（设置页与阅读器共用）。
final class ReaderSettingsViewController: UIViewController {
    private let store: LegacyLibraryStore
    private let onChange: (() -> Void)?

    private let themeControl = UISegmentedControl(
        items: LegacyReaderTheme.allCases.map { $0.displayName }
    )
    private let fontControl = UISegmentedControl(
        items: LegacyReaderFontFamily.allCases.map { $0.displayName }
    )
    private let fontSizeSlider = UISlider()
    private let lineSpacingSlider = UISlider()
    private let fontSizeTitle = LegacyUI.makeLabel(
        font: UIFont.systemFont(ofSize: 13),
        color: .legacySecondaryLabel
    )
    private let lineSpacingTitle = LegacyUI.makeLabel(
        font: UIFont.systemFont(ofSize: 13),
        color: .legacySecondaryLabel
    )
    private let previewContainer = UIView()
    private let previewLabel = LegacyUI.makeLabel(
        font: UIFont.systemFont(ofSize: 19),
        lines: 0
    )

    init(store: LegacyLibraryStore, onChange: (() -> Void)?) {
        self.store = store
        self.onChange = onChange
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "阅读设置"
        view.backgroundColor = .legacySecondaryBackground
        if #available(iOS 11.0, *) {
            navigationItem.largeTitleDisplayMode = .never
        }
        if presentingViewController != nil, navigationController?.viewControllers.first == self {
            navigationItem.rightBarButtonItem = UIBarButtonItem(
                barButtonSystemItem: .done,
                target: self,
                action: #selector(doneTapped)
            )
        }

        themeControl.selectedSegmentIndex = LegacyReaderTheme.allCases.firstIndex(
            of: store.settings.theme
        ) ?? 0
        themeControl.addTarget(self, action: #selector(themeChanged), for: .valueChanged)
        themeControl.translatesAutoresizingMaskIntoConstraints = false

        fontControl.selectedSegmentIndex = LegacyReaderFontFamily.allCases.firstIndex(
            of: store.settings.fontFamily
        ) ?? 0
        fontControl.addTarget(self, action: #selector(fontChanged), for: .valueChanged)
        fontControl.translatesAutoresizingMaskIntoConstraints = false

        fontSizeSlider.minimumValue = 14
        fontSizeSlider.maximumValue = 30
        fontSizeSlider.value = Float(store.settings.fontSize)
        fontSizeSlider.addTarget(self, action: #selector(fontSizeChanged), for: .valueChanged)
        fontSizeSlider.translatesAutoresizingMaskIntoConstraints = false

        lineSpacingSlider.minimumValue = 2
        lineSpacingSlider.maximumValue = 20
        lineSpacingSlider.value = Float(store.settings.lineSpacing)
        lineSpacingSlider.addTarget(
            self,
            action: #selector(lineSpacingChanged),
            for: .valueChanged
        )
        lineSpacingSlider.translatesAutoresizingMaskIntoConstraints = false

        previewContainer.layer.cornerRadius = 8
        previewContainer.layer.masksToBounds = true
        previewContainer.translatesAutoresizingMaskIntoConstraints = false
        previewLabel.text = "山不在高，有仙则名。水不在深，有龙则灵。斯是陋室，惟吾德馨。"
        previewContainer.addSubview(previewLabel)
        NSLayoutConstraint.activate([
            previewLabel.topAnchor.constraint(
                equalTo: previewContainer.topAnchor,
                constant: 12
            ),
            previewLabel.bottomAnchor.constraint(
                equalTo: previewContainer.bottomAnchor,
                constant: -12
            ),
            previewLabel.leadingAnchor.constraint(
                equalTo: previewContainer.leadingAnchor,
                constant: 12
            ),
            previewLabel.trailingAnchor.constraint(
                equalTo: previewContainer.trailingAnchor,
                constant: -12
            )
        ])

        let scrollView = UIScrollView()
        scrollView.alwaysBounceVertical = true
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scrollView)

        let stack = UIStackView(arrangedSubviews: [
            sectionTitle("背景"),
            themeControl,
            sectionTitle("字体"),
            fontControl,
            fontSizeTitle,
            fontSizeSlider,
            lineSpacingTitle,
            lineSpacingSlider,
            sectionTitle("预览"),
            previewContainer
        ])
        stack.axis = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(stack)

        let guide = view.safeAreaLayoutGuide
        let stackWidth = stack.widthAnchor.constraint(
            equalTo: scrollView.widthAnchor,
            constant: -40
        )
        // iPad 上由下面的上限约束接管，避免表单拉得太宽
        stackWidth.priority = UILayoutPriority(999)
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: guide.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: guide.bottomAnchor),

            stack.topAnchor.constraint(equalTo: scrollView.topAnchor, constant: 20),
            stack.bottomAnchor.constraint(equalTo: scrollView.bottomAnchor, constant: -20),
            stack.centerXAnchor.constraint(equalTo: scrollView.centerXAnchor),
            stackWidth,
            stack.widthAnchor.constraint(lessThanOrEqualToConstant: 640),

            themeControl.heightAnchor.constraint(equalToConstant: 36),
            fontControl.heightAnchor.constraint(equalToConstant: 36)
        ])

        updateTitlesAndPreview()
    }

    private func sectionTitle(_ text: String) -> UILabel {
        let label = LegacyUI.makeLabel(
            font: UIFont.systemFont(ofSize: 13),
            color: .legacySecondaryLabel
        )
        label.text = text
        return label
    }

    private func updateTitlesAndPreview() {
        let settings = store.settings
        fontSizeTitle.text = "字号 \(Int(settings.fontSize))"
        lineSpacingTitle.text = "行距 \(Int(settings.lineSpacing))"

        let palette = settings.theme.palette
        previewContainer.backgroundColor = palette.background
        let style = NSMutableParagraphStyle()
        style.lineSpacing = CGFloat(settings.lineSpacing)
        previewLabel.attributedText = NSAttributedString(
            string: previewLabel.text ?? "",
            attributes: [
                .font: settings.fontFamily.uiFont(size: CGFloat(settings.fontSize)),
                .foregroundColor: palette.foreground,
                .paragraphStyle: style
            ]
        )
    }

    private func applyChange() {
        updateTitlesAndPreview()
        onChange?()
    }

    @objc private func doneTapped() {
        dismiss(animated: true, completion: nil)
    }

    @objc private func themeChanged() {
        let themes = LegacyReaderTheme.allCases
        guard themes.indices.contains(themeControl.selectedSegmentIndex) else { return }
        store.settings.theme = themes[themeControl.selectedSegmentIndex]
        applyChange()
    }

    @objc private func fontChanged() {
        let families = LegacyReaderFontFamily.allCases
        guard families.indices.contains(fontControl.selectedSegmentIndex) else { return }
        store.settings.fontFamily = families[fontControl.selectedSegmentIndex]
        applyChange()
    }

    @objc private func fontSizeChanged() {
        store.settings.fontSize = Double(fontSizeSlider.value.rounded())
        applyChange()
    }

    @objc private func lineSpacingChanged() {
        store.settings.lineSpacing = Double(lineSpacingSlider.value.rounded())
        applyChange()
    }
}
