import UIKit

/// 书籍详情：头部信息 / 开始或继续阅读 / 书签 / 目录 / 删除。
final class BookDetailViewController: UITableViewController {
    private let store: LegacyLibraryStore
    private let bookID: UUID

    private enum Section {
        case header
        case action
        case bookmarks
        case chapters
        case delete
    }

    private var sections: [Section] {
        var result: [Section] = [.header, .action]
        if !bookmarks.isEmpty { result.append(.bookmarks) }
        result.append(.chapters)
        result.append(.delete)
        return result
    }

    private var book: LegacyBook? { store.book(id: bookID) }
    private var chapters: [LegacyChapter] { store.chapters(for: bookID) }
    private var bookmarks: [LegacyBookmark] { store.bookmarks(for: bookID) }

    init(store: LegacyLibraryStore, bookID: UUID) {
        self.store = store
        self.bookID = bookID
        super.init(style: .grouped)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = book?.title ?? "书籍详情"
        if #available(iOS 11.0, *) {
            navigationItem.largeTitleDisplayMode = .never
        }
        tableView.register(
            BookHeaderCell.self,
            forCellReuseIdentifier: BookHeaderCell.reuseIdentifier
        )
        tableView.register(
            UITableViewCell.self,
            forCellReuseIdentifier: "DetailCell"
        )
        tableView.register(
            LegacySubtitleTableCell.self,
            forCellReuseIdentifier: "DetailSubtitleCell"
        )
        tableView.register(
            LegacyValueTableCell.self,
            forCellReuseIdentifier: "DetailValueCell"
        )
        tableView.estimatedRowHeight = 60
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if book == nil {
            // 书已被删除（例如在书架长按删除后返回）
            navigationController?.popViewController(animated: false)
            return
        }
        title = book?.title
        tableView.reloadData()
    }

    // MARK: - 数据源

    override func numberOfSections(in tableView: UITableView) -> Int {
        book == nil ? 0 : sections.count
    }

    override func tableView(
        _ tableView: UITableView,
        numberOfRowsInSection section: Int
    ) -> Int {
        switch sections[section] {
        case .header, .action, .delete:
            return 1
        case .bookmarks:
            return bookmarks.count
        case .chapters:
            return max(chapters.count, 1)
        }
    }

    override func tableView(
        _ tableView: UITableView,
        titleForHeaderInSection section: Int
    ) -> String? {
        switch sections[section] {
        case .bookmarks:
            return "书签"
        case .chapters:
            return "目录（\(chapters.count) 章）"
        case .header, .action, .delete:
            return nil
        }
    }

    override func tableView(
        _ tableView: UITableView,
        cellForRowAt indexPath: IndexPath
    ) -> UITableViewCell {
        guard let book = book else {
            return tableView.dequeueReusableCell(
                withIdentifier: "DetailCell",
                for: indexPath
            )
        }
        switch sections[indexPath.section] {
        case .header:
            let cell = tableView.dequeueReusableCell(
                withIdentifier: BookHeaderCell.reuseIdentifier,
                for: indexPath
            ) as! BookHeaderCell
            cell.configure(book: book, chapterCount: chapters.count)
            cell.selectionStyle = .none
            return cell

        case .action:
            let cell = tableView.dequeueReusableCell(
                withIdentifier: "DetailCell",
                for: indexPath
            )
            cell.textLabel?.text = book.lastReadAt == nil
                ? "开始阅读"
                : "继续阅读（第 \(book.lastReadChapterIndex + 1) 章）"
            cell.textLabel?.textColor = .legacyAccent
            cell.detailTextLabel?.text = nil
            cell.accessoryType = .none
            return cell

        case .bookmarks:
            let bookmark = bookmarks[indexPath.row]
            let cell = tableView.dequeueReusableCell(
                withIdentifier: "DetailSubtitleCell",
                for: indexPath
            )
            cell.textLabel?.text = bookmark.chapterTitle
            cell.textLabel?.textColor = .legacyLabel
            cell.detailTextLabel?.text = bookmark.excerpt.isEmpty ? nil : bookmark.excerpt
            cell.detailTextLabel?.numberOfLines = 2
            cell.accessoryType = .none
            return cell

        case .chapters:
            let cell = tableView.dequeueReusableCell(
                withIdentifier: "DetailValueCell",
                for: indexPath
            )
            if chapters.isEmpty {
                cell.textLabel?.text = "目录为空。"
                cell.textLabel?.textColor = .legacySecondaryLabel
                cell.detailTextLabel?.text = nil
                cell.accessoryType = .none
                cell.selectionStyle = .none
                return cell
            }
            let chapter = chapters[indexPath.row]
            let isCurrent = chapter.index == book.lastReadChapterIndex
                && book.lastReadAt != nil
            let bookmarked = store.isBookmarked(
                bookID: book.id,
                chapterIndex: chapter.index
            )
            cell.textLabel?.text = (bookmarked ? "🔖 " : "") + chapter.title
            cell.textLabel?.textColor = isCurrent ? .legacyAccent : .legacyLabel
            cell.detailTextLabel?.text = "\(chapter.index + 1)"
            cell.accessoryType = .none
            cell.selectionStyle = .default
            return cell

        case .delete:
            let cell = tableView.dequeueReusableCell(
                withIdentifier: "DetailCell",
                for: indexPath
            )
            cell.textLabel?.text = "从书架删除"
            cell.textLabel?.textColor = .red
            cell.detailTextLabel?.text = nil
            cell.accessoryType = .none
            return cell
        }
    }

    override func tableView(
        _ tableView: UITableView,
        heightForRowAt indexPath: IndexPath
    ) -> CGFloat {
        switch sections[indexPath.section] {
        case .header:
            return 141
        case .bookmarks:
            return UITableView.automaticDimension
        case .action, .chapters, .delete:
            return 48
        }
    }

    // MARK: - 交互

    override func tableView(
        _ tableView: UITableView,
        didSelectRowAt indexPath: IndexPath
    ) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard let book = book else { return }
        switch sections[indexPath.section] {
        case .header:
            break
        case .action:
            presentReader(chapterIndex: book.lastReadChapterIndex)
        case .bookmarks:
            presentReader(chapterIndex: bookmarks[indexPath.row].chapterIndex)
        case .chapters:
            guard chapters.indices.contains(indexPath.row) else { return }
            presentReader(chapterIndex: chapters[indexPath.row].index)
        case .delete:
            confirmDelete(book: book, indexPath: indexPath)
        }
    }

    override func tableView(
        _ tableView: UITableView,
        canEditRowAt indexPath: IndexPath
    ) -> Bool {
        sections[indexPath.section] == .bookmarks
    }

    override func tableView(
        _ tableView: UITableView,
        commit editingStyle: UITableViewCell.EditingStyle,
        forRowAt indexPath: IndexPath
    ) {
        guard editingStyle == .delete,
              sections[indexPath.section] == .bookmarks,
              bookmarks.indices.contains(indexPath.row) else { return }
        store.deleteBookmark(id: bookmarks[indexPath.row].id)
        tableView.reloadData()
    }

    private func presentReader(chapterIndex: Int) {
        let reader = ReaderViewController(
            store: store,
            bookID: bookID,
            startChapterIndex: chapterIndex
        )
        reader.modalPresentationStyle = .fullScreen
        present(reader, animated: true, completion: nil)
    }

    private func confirmDelete(book: LegacyBook, indexPath: IndexPath) {
        let sourceRect: CGRect
        if let cell = tableView.cellForRow(at: indexPath) {
            sourceRect = cell.bounds
            legacyShowActionSheet(
                title: "确定删除这本书？",
                message: "目录、正文与书签会一并删除。",
                sourceView: cell,
                sourceRect: sourceRect,
                actions: deleteActions(book: book)
            )
        } else {
            legacyShowActionSheet(
                title: "确定删除这本书？",
                message: "目录、正文与书签会一并删除。",
                sourceView: view,
                sourceRect: CGRect(
                    x: view.bounds.midX,
                    y: view.bounds.midY,
                    width: 1,
                    height: 1
                ),
                actions: deleteActions(book: book)
            )
        }
    }

    private func deleteActions(book: LegacyBook) -> [UIAlertAction] {
        [
            UIAlertAction(title: "删除", style: .destructive) { [weak self] _ in
                self?.store.deleteBook(book)
                self?.navigationController?.popViewController(animated: true)
            },
            UIAlertAction(title: "取消", style: .cancel, handler: nil)
        ]
    }
}

// MARK: - 头部 Cell

final class BookHeaderCell: UITableViewCell {
    static let reuseIdentifier = "BookHeaderCell"

    private let coverView = LegacyCoverView()
    private let titleLabel = LegacyUI.makeLabel(
        font: UIFont.systemFont(ofSize: 20, weight: .bold),
        lines: 2
    )
    private let authorLabel = LegacyUI.makeLabel(
        font: UIFont.systemFont(ofSize: 15),
        color: .legacySecondaryLabel
    )
    private let metaLabel = LegacyUI.makeLabel(
        font: UIFont.systemFont(ofSize: 12),
        color: .legacySecondaryLabel,
        lines: 2
    )

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        coverView.translatesAutoresizingMaskIntoConstraints = false
        let textStack = UIStackView(arrangedSubviews: [titleLabel, authorLabel, metaLabel])
        textStack.axis = .vertical
        textStack.spacing = 6
        textStack.alignment = .leading
        textStack.translatesAutoresizingMaskIntoConstraints = false

        contentView.addSubview(coverView)
        contentView.addSubview(textStack)
        NSLayoutConstraint.activate([
            coverView.leadingAnchor.constraint(
                equalTo: contentView.leadingAnchor,
                constant: 16
            ),
            coverView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12),
            coverView.widthAnchor.constraint(equalToConstant: 84),
            coverView.heightAnchor.constraint(equalToConstant: 117),

            textStack.leadingAnchor.constraint(
                equalTo: coverView.trailingAnchor,
                constant: 14
            ),
            textStack.topAnchor.constraint(equalTo: coverView.topAnchor),
            textStack.trailingAnchor.constraint(
                lessThanOrEqualTo: contentView.trailingAnchor,
                constant: -16
            )
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(book: LegacyBook, chapterCount: Int) {
        coverView.configure(title: book.title, colorIndex: book.coverColorIndex)
        titleLabel.text = book.title
        authorLabel.text = book.author
        authorLabel.isHidden = book.author.isEmpty
        let dateText = LegacyUI.dateFormatter.string(from: book.addedAt)
        metaLabel.text = "本地导入 · \(dateText)\n共 \(chapterCount) 章 · 已读 \(book.progressPercentText)"
    }
}
