import UIKit

/// 阅读器：上下章 / 目录 / 书签 / 设置 / 左右滑翻章，进度自动保存。
final class ReaderViewController: UIViewController {
    private let store: LegacyLibraryStore
    private let bookID: UUID
    private var chapterIndex: Int
    private var content: String = ""
    /// 长按打开书签列表后，抑制松手时误触发的点按切换
    private var suppressNextBookmarkTap = false

    private let headerView = UIView()
    private let closeButton = LegacyUI.makeButton(title: "关闭", fontSize: 16)
    private let bookTitleLabel = LegacyUI.makeLabel(
        font: UIFont.systemFont(ofSize: 15, weight: .semibold)
    )
    private let chapterTitleLabel = LegacyUI.makeLabel(font: UIFont.systemFont(ofSize: 12))
    private let countLabel = LegacyUI.makeLabel(font: UIFont.systemFont(ofSize: 12))
    private let textView = UITextView()
    private let bottomView = UIView()
    private let previousButton = LegacyUI.makeButton(title: "上一章", fontSize: 15)
    private let tocButton = LegacyUI.makeButton(title: "目录", fontSize: 15)
    private let bookmarkButton = LegacyUI.makeButton(title: "书签", fontSize: 15)
    private let settingsButton = LegacyUI.makeButton(title: "设置", fontSize: 15)
    private let nextButton = LegacyUI.makeButton(title: "下一章", fontSize: 15)
    private let bottomSeparator = UIView()

    private var book: LegacyBook? { store.book(id: bookID) }
    private var chapters: [LegacyChapter] { store.chapters(for: bookID) }
    private var currentChapter: LegacyChapter? {
        chapters.indices.contains(chapterIndex) ? chapters[chapterIndex] : nil
    }
    private var palette: LegacyReaderPalette { store.settings.theme.palette }

    init(store: LegacyLibraryStore, bookID: UUID, startChapterIndex: Int) {
        self.store = store
        self.bookID = bookID
        self.chapterIndex = startChapterIndex
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var preferredStatusBarStyle: UIStatusBarStyle {
        store.settings.theme == .night ? .lightContent : .default
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        previousButton.addTarget(self, action: #selector(previousTapped), for: .touchUpInside)
        tocButton.addTarget(self, action: #selector(tocTapped), for: .touchUpInside)
        bookmarkButton.addTarget(self, action: #selector(bookmarkTapped), for: .touchUpInside)
        let bookmarkLongPress = UILongPressGestureRecognizer(
            target: self,
            action: #selector(bookmarkLongPressed(_:))
        )
        bookmarkButton.addGestureRecognizer(bookmarkLongPress)
        settingsButton.addTarget(self, action: #selector(settingsTapped), for: .touchUpInside)
        nextButton.addTarget(self, action: #selector(nextTapped), for: .touchUpInside)

        headerView.translatesAutoresizingMaskIntoConstraints = false
        bottomView.translatesAutoresizingMaskIntoConstraints = false
        bottomSeparator.translatesAutoresizingMaskIntoConstraints = false

        let titleStack = UIStackView(arrangedSubviews: [bookTitleLabel, chapterTitleLabel])
        titleStack.axis = .vertical
        titleStack.spacing = 2
        titleStack.translatesAutoresizingMaskIntoConstraints = false

        headerView.addSubview(closeButton)
        headerView.addSubview(titleStack)
        headerView.addSubview(countLabel)

        textView.isEditable = false
        textView.isSelectable = true
        textView.alwaysBounceVertical = true
        textView.textContainer.lineFragmentPadding = 0
        textView.translatesAutoresizingMaskIntoConstraints = false

        let buttonStack = UIStackView(arrangedSubviews: [
            previousButton, tocButton, bookmarkButton, settingsButton, nextButton
        ])
        buttonStack.axis = .horizontal
        buttonStack.distribution = .fillEqually
        buttonStack.translatesAutoresizingMaskIntoConstraints = false
        bottomView.addSubview(bottomSeparator)
        bottomView.addSubview(buttonStack)

        view.addSubview(headerView)
        view.addSubview(textView)
        view.addSubview(bottomView)

        let guide = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            headerView.topAnchor.constraint(equalTo: guide.topAnchor),
            headerView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            headerView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            headerView.heightAnchor.constraint(equalToConstant: 52),

            closeButton.leadingAnchor.constraint(
                equalTo: guide.leadingAnchor,
                constant: 16
            ),
            closeButton.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),

            titleStack.leadingAnchor.constraint(
                equalTo: closeButton.trailingAnchor,
                constant: 12
            ),
            titleStack.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            titleStack.trailingAnchor.constraint(
                lessThanOrEqualTo: countLabel.leadingAnchor,
                constant: -12
            ),

            countLabel.trailingAnchor.constraint(
                equalTo: guide.trailingAnchor,
                constant: -16
            ),
            countLabel.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),

            textView.topAnchor.constraint(equalTo: headerView.bottomAnchor),
            textView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            textView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            textView.bottomAnchor.constraint(equalTo: bottomView.topAnchor),

            bottomView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bottomView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bottomView.bottomAnchor.constraint(equalTo: guide.bottomAnchor),
            bottomView.heightAnchor.constraint(equalToConstant: 52),

            bottomSeparator.topAnchor.constraint(equalTo: bottomView.topAnchor),
            bottomSeparator.leadingAnchor.constraint(equalTo: bottomView.leadingAnchor),
            bottomSeparator.trailingAnchor.constraint(equalTo: bottomView.trailingAnchor),
            bottomSeparator.heightAnchor.constraint(equalToConstant: 0.5),

            buttonStack.topAnchor.constraint(equalTo: bottomView.topAnchor),
            buttonStack.bottomAnchor.constraint(equalTo: bottomView.bottomAnchor),
            buttonStack.leadingAnchor.constraint(
                equalTo: guide.leadingAnchor,
                constant: 8
            ),
            buttonStack.trailingAnchor.constraint(
                equalTo: guide.trailingAnchor,
                constant: -8
            )
        ])

        let swipeLeft = UISwipeGestureRecognizer(
            target: self,
            action: #selector(handleSwipe(_:))
        )
        swipeLeft.direction = .left
        textView.addGestureRecognizer(swipeLeft)

        let swipeRight = UISwipeGestureRecognizer(
            target: self,
            action: #selector(handleSwipe(_:))
        )
        swipeRight.direction = .right
        textView.addGestureRecognizer(swipeRight)

        if !chapters.isEmpty {
            chapterIndex = min(max(chapterIndex, 0), chapters.count - 1)
        }
        loadChapter()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // iPad 上限制正文行宽，避免一行太长
        let width = view.bounds.width
        let horizontalInset = max(20, min(140, (width - 760) / 2))
        let inset = UIEdgeInsets(
            top: 16,
            left: horizontalInset,
            bottom: 24,
            right: horizontalInset
        )
        if textView.textContainerInset != inset {
            textView.textContainerInset = inset
        }
    }

    // MARK: - 章节加载与渲染

    private func loadChapter() {
        guard book != nil else {
            content = ""
            render(message: "书籍不存在")
            return
        }
        guard let chapter = currentChapter else {
            content = ""
            render(message: "章节不存在")
            return
        }
        content = chapter.content
        store.updateProgress(bookID: bookID, chapterIndex: chapterIndex)
        render(message: nil)
        textView.setContentOffset(.zero, animated: false)
        textView.selectedRange = NSRange(location: 0, length: 0)
    }

    private func render(message: String?) {
        let palette = self.palette
        view.backgroundColor = palette.background
        headerView.backgroundColor = palette.background
        bottomView.backgroundColor = palette.background
        textView.backgroundColor = palette.background
        bottomSeparator.backgroundColor = palette.secondary.withAlphaComponent(0.4)

        bookTitleLabel.text = book?.title ?? ""
        bookTitleLabel.textColor = palette.foreground
        chapterTitleLabel.text = currentChapter?.title ?? ""
        chapterTitleLabel.textColor = palette.secondary
        countLabel.text = chapters.isEmpty
            ? ""
            : "\(chapterIndex + 1)/\(chapters.count)"
        countLabel.textColor = palette.secondary

        let buttons = [
            closeButton, previousButton, tocButton,
            bookmarkButton, settingsButton, nextButton
        ]
        for button in buttons {
            button.setTitleColor(palette.foreground, for: .normal)
            button.setTitleColor(
                palette.foreground.withAlphaComponent(0.35),
                for: .disabled
            )
        }
        previousButton.isEnabled = chapterIndex > 0
        nextButton.isEnabled = chapterIndex < chapters.count - 1
        tocButton.isEnabled = !chapters.isEmpty
        bookmarkButton.isEnabled = currentChapter != nil
        let bookmarked = store.isBookmarked(bookID: bookID, chapterIndex: chapterIndex)
        bookmarkButton.setTitle(bookmarked ? "已书签" : "书签", for: .normal)
        if bookmarked {
            bookmarkButton.setTitleColor(.orange, for: .normal)
        }

        if let message = message {
            textView.attributedText = NSAttributedString(
                string: message,
                attributes: [
                    .font: UIFont.systemFont(ofSize: 16),
                    .foregroundColor: palette.secondary
                ]
            )
            return
        }

        let settings = store.settings
        let result = NSMutableAttributedString()

        let titleStyle = NSMutableParagraphStyle()
        titleStyle.lineSpacing = 6
        titleStyle.paragraphSpacing = 18
        result.append(NSAttributedString(
            string: (currentChapter?.title ?? "") + "\n",
            attributes: [
                .font: UIFont.systemFont(ofSize: 20, weight: .bold),
                .foregroundColor: palette.foreground,
                .paragraphStyle: titleStyle
            ]
        ))

        let bodyStyle = NSMutableParagraphStyle()
        bodyStyle.lineSpacing = CGFloat(settings.lineSpacing)
        bodyStyle.paragraphSpacing = CGFloat(settings.lineSpacing)
        bodyStyle.alignment = .justified
        result.append(NSAttributedString(
            string: displayText,
            attributes: [
                .font: settings.fontFamily.uiFont(size: CGFloat(settings.fontSize)),
                .foregroundColor: palette.foreground,
                .paragraphStyle: bodyStyle
            ]
        ))
        textView.attributedText = result
        setNeedsStatusBarAppearanceUpdate()
    }

    /// 段首加两个全角空格缩进（与 SwiftUI 版一致）
    private var displayText: String {
        content
            .components(separatedBy: "\n")
            .map { line in
                let trimmed = line.legacyTrimmed
                return trimmed.isEmpty ? "" : "　　" + trimmed
            }
            .joined(separator: "\n")
    }

    private func goToChapter(_ index: Int) {
        guard chapters.indices.contains(index) else { return }
        chapterIndex = index
        loadChapter()
    }

    // MARK: - 操作

    @objc private func closeTapped() {
        dismiss(animated: true, completion: nil)
    }

    @objc private func previousTapped() {
        goToChapter(chapterIndex - 1)
    }

    @objc private func nextTapped() {
        goToChapter(chapterIndex + 1)
    }

    @objc private func handleSwipe(_ gesture: UISwipeGestureRecognizer) {
        if gesture.direction == .left {
            goToChapter(chapterIndex + 1)
        } else if gesture.direction == .right {
            goToChapter(chapterIndex - 1)
        }
    }

    @objc private func bookmarkTapped() {
        if suppressNextBookmarkTap { return }
        guard let book = book, let chapter = currentChapter else { return }
        store.toggleBookmark(book: book, chapter: chapter, excerpt: content)
        render(message: nil)
    }

    @objc private func bookmarkLongPressed(_ gesture: UILongPressGestureRecognizer) {
        switch gesture.state {
        case .began:
            suppressNextBookmarkTap = true
            showBookmarks()
        case .ended, .cancelled, .failed:
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                self?.suppressNextBookmarkTap = false
            }
        default:
            break
        }
    }

    @objc private func tocTapped() {
        let list = ChapterListViewController(
            title: "目录",
            chapters: chapters,
            currentIndex: chapterIndex,
            bookmarkedIndexes: Set(store.bookmarks(for: bookID).map { $0.chapterIndex })
        ) { [weak self] index in
            self?.goToChapter(index)
        }
        let nav = UINavigationController(rootViewController: list)
        present(nav, animated: true, completion: nil)
    }

    @objc private func settingsTapped() {
        let settings = ReaderSettingsViewController(store: store) { [weak self] in
            guard let self = self else { return }
            let offset = self.textView.contentOffset
            self.render(message: nil)
            self.textView.setContentOffset(offset, animated: false)
        }
        let nav = UINavigationController(rootViewController: settings)
        present(nav, animated: true, completion: nil)
    }

    /// 书签列表：长按阅读器底部「书签」打开，可跳转或左滑删除
    func showBookmarks() {
        let bookmarks = store.bookmarks(for: bookID)
        let list = BookmarkListViewController(
            bookmarks: bookmarks,
            onSelect: { [weak self] index in
                self?.goToChapter(index)
            },
            onDelete: { [weak self] bookmark in
                self?.store.deleteBookmark(id: bookmark.id)
                self?.render(message: nil)
            }
        )
        let nav = UINavigationController(rootViewController: list)
        present(nav, animated: true, completion: nil)
    }
}

// MARK: - 目录列表

final class ChapterListViewController: UITableViewController {
    private let chapters: [LegacyChapter]
    private let currentIndex: Int
    private let bookmarkedIndexes: Set<Int>
    private let onSelect: (Int) -> Void

    init(
        title: String,
        chapters: [LegacyChapter],
        currentIndex: Int,
        bookmarkedIndexes: Set<Int>,
        onSelect: @escaping (Int) -> Void
    ) {
        self.chapters = chapters
        self.currentIndex = currentIndex
        self.bookmarkedIndexes = bookmarkedIndexes
        self.onSelect = onSelect
        super.init(style: .plain)
        self.title = title
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .done,
            target: self,
            action: #selector(doneTapped)
        )
        tableView.register(LegacyValueTableCell.self, forCellReuseIdentifier: "ChapterCell")
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard chapters.indices.contains(currentIndex) else { return }
        tableView.scrollToRow(
            at: IndexPath(row: currentIndex, section: 0),
            at: .middle,
            animated: false
        )
    }

    @objc private func doneTapped() {
        dismiss(animated: true, completion: nil)
    }

    override func tableView(
        _ tableView: UITableView,
        numberOfRowsInSection section: Int
    ) -> Int {
        chapters.count
    }

    override func tableView(
        _ tableView: UITableView,
        cellForRowAt indexPath: IndexPath
    ) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(
            withIdentifier: "ChapterCell",
            for: indexPath
        )
        let chapter = chapters[indexPath.row]
        let bookmarked = bookmarkedIndexes.contains(chapter.index)
        cell.textLabel?.text = (bookmarked ? "🔖 " : "") + chapter.title
        cell.textLabel?.textColor = chapter.index == currentIndex
            ? .legacyAccent
            : .legacyLabel
        cell.detailTextLabel?.text = "\(chapter.index + 1)"
        cell.accessoryType = .none
        return cell
    }

    override func tableView(
        _ tableView: UITableView,
        didSelectRowAt indexPath: IndexPath
    ) {
        tableView.deselectRow(at: indexPath, animated: true)
        let index = chapters[indexPath.row].index
        dismiss(animated: true) { [weak self] in
            self?.onSelect(index)
        }
    }
}

// MARK: - 书签列表

final class BookmarkListViewController: UITableViewController {
    private var bookmarks: [LegacyBookmark]
    private let onSelect: (Int) -> Void
    private let onDelete: (LegacyBookmark) -> Void

    init(
        bookmarks: [LegacyBookmark],
        onSelect: @escaping (Int) -> Void,
        onDelete: @escaping (LegacyBookmark) -> Void
    ) {
        self.bookmarks = bookmarks
        self.onSelect = onSelect
        self.onDelete = onDelete
        super.init(style: .plain)
        title = "书签"
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .done,
            target: self,
            action: #selector(doneTapped)
        )
        tableView.register(LegacySubtitleTableCell.self, forCellReuseIdentifier: "BookmarkCell")
        tableView.estimatedRowHeight = 60
        if bookmarks.isEmpty {
            let label = LegacyUI.makeLabel(
                font: UIFont.systemFont(ofSize: 16),
                color: .legacySecondaryLabel,
                lines: 0
            )
            label.text = "暂无书签\n阅读时点底部「书签」即可添加。"
            label.textAlignment = .center
            tableView.backgroundView = label
            tableView.separatorStyle = .none
        }
    }

    @objc private func doneTapped() {
        dismiss(animated: true, completion: nil)
    }

    override func tableView(
        _ tableView: UITableView,
        numberOfRowsInSection section: Int
    ) -> Int {
        bookmarks.count
    }

    override func tableView(
        _ tableView: UITableView,
        cellForRowAt indexPath: IndexPath
    ) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(
            withIdentifier: "BookmarkCell",
            for: indexPath
        )
        let bookmark = bookmarks[indexPath.row]
        cell.textLabel?.text = bookmark.chapterTitle
        cell.textLabel?.textColor = .legacyLabel
        cell.detailTextLabel?.text = bookmark.excerpt.isEmpty ? nil : bookmark.excerpt
        cell.detailTextLabel?.numberOfLines = 2
        cell.accessoryType = .none
        return cell
    }

    override func tableView(
        _ tableView: UITableView,
        didSelectRowAt indexPath: IndexPath
    ) {
        tableView.deselectRow(at: indexPath, animated: true)
        let index = bookmarks[indexPath.row].chapterIndex
        dismiss(animated: true) { [weak self] in
            self?.onSelect(index)
        }
    }

    override func tableView(
        _ tableView: UITableView,
        commit editingStyle: UITableViewCell.EditingStyle,
        forRowAt indexPath: IndexPath
    ) {
        guard editingStyle == .delete, bookmarks.indices.contains(indexPath.row) else {
            return
        }
        let bookmark = bookmarks.remove(at: indexPath.row)
        onDelete(bookmark)
        tableView.deleteRows(at: [indexPath], with: .automatic)
    }
}
