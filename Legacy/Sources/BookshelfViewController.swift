import UIKit

/// 书架：导入入口 + 继续阅读 + 网格/列表两式书架。
final class BookshelfViewController: UIViewController {
    private let store: LegacyLibraryStore
    private var isGridLayout: Bool {
        get { UserDefaults.standard.string(forKey: "legacyBookshelfLayout") != "list" }
        set {
            UserDefaults.standard.set(newValue ? "grid" : "list", forKey: "legacyBookshelfLayout")
        }
    }

    private let importButton = UIButton(type: .system)
    private let continueCard = ContinueReadingCard()
    private var collectionView: UICollectionView!
    private let emptyLabel = LegacyUI.makeLabel(
        font: UIFont.systemFont(ofSize: 16),
        color: .legacySecondaryLabel,
        lines: 0
    )
    private let emptyImportButton = LegacyUI.makeButton(title: "导入小说", fontSize: 17)

    init(store: LegacyLibraryStore) {
        self.store = store
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "书架"
        view.backgroundColor = .legacyBackground
        if #available(iOS 11.0, *) {
            navigationController?.navigationBar.prefersLargeTitles = true
        }

        navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: isGridLayout ? "列表" : "网格",
            style: .plain,
            target: self,
            action: #selector(toggleLayout)
        )
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: "导入小说",
            style: .plain,
            target: self,
            action: #selector(importTapped)
        )

        // 顶部整宽导入按钮
        importButton.setTitle("导入小说（TXT）", for: .normal)
        importButton.titleLabel?.font = UIFont.systemFont(ofSize: 17, weight: .semibold)
        importButton.setTitleColor(.white, for: .normal)
        importButton.backgroundColor = .legacyAccent
        importButton.layer.cornerRadius = 10
        importButton.layer.masksToBounds = true
        importButton.addTarget(self, action: #selector(importTapped), for: .touchUpInside)
        importButton.translatesAutoresizingMaskIntoConstraints = false

        continueCard.addTarget(self, action: #selector(continueTapped), for: .touchUpInside)
        continueCard.translatesAutoresizingMaskIntoConstraints = false

        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = .vertical
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.backgroundColor = .legacyBackground
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(
            GridBookCell.self,
            forCellWithReuseIdentifier: GridBookCell.reuseIdentifier
        )
        collectionView.register(
            ListBookCell.self,
            forCellWithReuseIdentifier: ListBookCell.reuseIdentifier
        )
        collectionView.translatesAutoresizingMaskIntoConstraints = false

        let longPress = UILongPressGestureRecognizer(
            target: self,
            action: #selector(handleLongPress(_:))
        )
        collectionView.addGestureRecognizer(longPress)

        emptyLabel.text = "书架是空的\n导入本地 TXT 小说即可开始阅读，支持 UTF-8 / GBK 编码与多选导入，章节会自动切分。"
        emptyLabel.textAlignment = .center
        emptyImportButton.addTarget(self, action: #selector(importTapped), for: .touchUpInside)

        let stack = UIStackView(arrangedSubviews: [importButton, continueCard, collectionView])
        stack.axis = .vertical
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        view.addSubview(emptyLabel)
        view.addSubview(emptyImportButton)

        let guide = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: guide.topAnchor, constant: 16),
            stack.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -16),
            stack.bottomAnchor.constraint(equalTo: guide.bottomAnchor),

            importButton.heightAnchor.constraint(equalToConstant: 48),
            continueCard.heightAnchor.constraint(equalToConstant: 104),

            emptyLabel.centerXAnchor.constraint(equalTo: guide.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: guide.centerYAnchor, constant: -40),
            emptyLabel.leadingAnchor.constraint(
                greaterThanOrEqualTo: guide.leadingAnchor,
                constant: 32
            ),
            emptyLabel.trailingAnchor.constraint(
                lessThanOrEqualTo: guide.trailingAnchor,
                constant: -32
            ),

            emptyImportButton.centerXAnchor.constraint(equalTo: guide.centerXAnchor),
            emptyImportButton.topAnchor.constraint(
                equalTo: emptyLabel.bottomAnchor,
                constant: 20
            ),
            emptyImportButton.heightAnchor.constraint(equalToConstant: 44)
        ])
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        reload()
    }

    override func viewWillTransition(
        to size: CGSize,
        with coordinator: UIViewControllerTransitionCoordinator
    ) {
        super.viewWillTransition(to: size, with: coordinator)
        collectionView?.collectionViewLayout.invalidateLayout()
    }

    private func reload() {
        let isEmpty = store.books.isEmpty
        importButton.isHidden = isEmpty
        emptyLabel.isHidden = !isEmpty
        emptyImportButton.isHidden = !isEmpty
        collectionView.isHidden = isEmpty

        if let book = store.continueReadingBook, !isEmpty {
            continueCard.isHidden = false
            continueCard.configure(book: book)
        } else {
            continueCard.isHidden = true
        }
        collectionView.reloadData()
    }

    // MARK: - 操作

    @objc private func toggleLayout() {
        isGridLayout.toggle()
        navigationItem.leftBarButtonItem?.title = isGridLayout ? "列表" : "网格"
        collectionView.reloadData()
        collectionView.collectionViewLayout.invalidateLayout()
    }

    @objc private func continueTapped() {
        guard let book = store.continueReadingBook else { return }
        presentReader(bookID: book.id, chapterIndex: book.lastReadChapterIndex)
    }

    private func presentReader(bookID: UUID, chapterIndex: Int) {
        let reader = ReaderViewController(
            store: store,
            bookID: bookID,
            startChapterIndex: chapterIndex
        )
        reader.modalPresentationStyle = .fullScreen
        present(reader, animated: true, completion: nil)
    }

    @objc private func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began else { return }
        let point = gesture.location(in: collectionView)
        guard let indexPath = collectionView.indexPathForItem(at: point),
              store.books.indices.contains(indexPath.item) else { return }
        let book = store.books[indexPath.item]
        guard let cell = collectionView.cellForItem(at: indexPath) else { return }
        legacyShowActionSheet(
            title: "《\(book.title)》",
            message: nil,
            sourceView: cell,
            sourceRect: cell.bounds,
            actions: [
                UIAlertAction(title: "删除", style: .destructive) { [weak self] _ in
                    self?.store.deleteBook(book)
                    self?.reload()
                },
                UIAlertAction(title: "取消", style: .cancel, handler: nil)
            ]
        )
    }

    // MARK: - 导入

    @objc private func importTapped() {
        // iOS 12 无 UTType，用旧 UTI 字符串
        let picker = UIDocumentPickerViewController(
            documentTypes: ["public.plain-text", "public.text"],
            in: .import
        )
        picker.delegate = self
        picker.allowsMultipleSelection = true
        present(picker, animated: true, completion: nil)
    }

    private func handleImport(urls: [URL]) {
        guard !urls.isEmpty else { return }
        var importedTitles: [String] = []
        var failures: [String] = []
        for url in urls {
            do {
                let copiedURL = try copyIntoSandbox(url: url)
                let imported = try LegacyTextImporter.importTXT(url: copiedURL)
                guard !imported.chapters.isEmpty else {
                    failures.append("《\(imported.title)》内容为空")
                    continue
                }
                store.addBook(title: imported.title, chapters: imported.chapters)
                importedTitles.append("《\(imported.title)》\(imported.chapters.count) 章")
            } catch {
                failures.append("\(url.lastPathComponent)：\(error.localizedDescription)")
            }
        }
        reload()
        var message = ""
        if !importedTitles.isEmpty {
            message += "已导入 " + importedTitles.joined(separator: "、")
        }
        if !failures.isEmpty {
            if !message.isEmpty { message += "\n" }
            message += "未导入：" + failures.joined(separator: "；")
        }
        if !message.isEmpty {
            legacyShowAlert(message: message)
        }
    }

    /// 把选中的文件拷贝进应用沙盒再解析，避免安全作用域失效
    private func copyIntoSandbox(url: URL) throws -> URL {
        let accessing = url.startAccessingSecurityScopedResource()
        defer {
            if accessing { url.stopAccessingSecurityScopedResource() }
        }
        let directory = LegacyLibraryStore.importsDirectoryURL
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: nil
        )
        let destination = directory.appendingPathComponent(
            "\(UUID().uuidString)-\(url.lastPathComponent)"
        )
        try FileManager.default.copyItem(at: url, to: destination)
        return destination
    }
}

// MARK: - UIDocumentPickerDelegate

extension BookshelfViewController: UIDocumentPickerDelegate {
    func documentPicker(
        _ controller: UIDocumentPickerViewController,
        didPickDocumentsAt urls: [URL]
    ) {
        handleImport(urls: urls)
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {}
}

// MARK: - UICollectionViewDataSource / Delegate

extension BookshelfViewController: UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    func collectionView(
        _ collectionView: UICollectionView,
        numberOfItemsInSection section: Int
    ) -> Int {
        store.books.count
    }

    func collectionView(
        _ collectionView: UICollectionView,
        cellForItemAt indexPath: IndexPath
    ) -> UICollectionViewCell {
        let book = store.books[indexPath.item]
        if isGridLayout {
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: GridBookCell.reuseIdentifier,
                for: indexPath
            ) as! GridBookCell
            cell.configure(book: book)
            return cell
        }
        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: ListBookCell.reuseIdentifier,
            for: indexPath
        ) as! ListBookCell
        cell.configure(book: book)
        return cell
    }

    func collectionView(
        _ collectionView: UICollectionView,
        didSelectItemAt indexPath: IndexPath
    ) {
        guard store.books.indices.contains(indexPath.item) else { return }
        let book = store.books[indexPath.item]
        let detail = BookDetailViewController(store: store, bookID: book.id)
        navigationController?.pushViewController(detail, animated: true)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        sizeForItemAt indexPath: IndexPath
    ) -> CGSize {
        let availableWidth = max(collectionView.bounds.width, 280)
        if isGridLayout {
            // 按宽度算列数：iPhone 约 3 列，iPad 更多列
            let spacing: CGFloat = 16
            let columns = max(3, Int((availableWidth + spacing) / (96 + spacing)))
            let itemWidth = floor(
                (availableWidth - spacing * CGFloat(columns - 1)) / CGFloat(columns)
            )
            return CGSize(width: itemWidth, height: itemWidth * 1.4 + 62)
        }
        return CGSize(width: availableWidth, height: 92)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        minimumInteritemSpacingForSectionAt section: Int
    ) -> CGFloat {
        isGridLayout ? 16 : 0
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        minimumLineSpacingForSectionAt section: Int
    ) -> CGFloat {
        isGridLayout ? 20 : 0
    }
}

// MARK: - 继续阅读卡

final class ContinueReadingCard: UIControl {
    private let coverView = LegacyCoverView()
    private let captionLabel = LegacyUI.makeLabel(
        font: UIFont.systemFont(ofSize: 12),
        color: .legacySecondaryLabel
    )
    private let titleLabel = LegacyUI.makeLabel(
        font: UIFont.systemFont(ofSize: 17, weight: .semibold)
    )
    private let progressView = UIProgressView(progressViewStyle: .default)
    private let metaLabel = LegacyUI.makeLabel(
        font: UIFont.systemFont(ofSize: 12),
        color: .legacySecondaryLabel
    )
    private let playLabel = LegacyUI.makeLabel(
        font: UIFont.systemFont(ofSize: 28),
        color: .legacyAccent
    )

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .legacySecondaryBackground
        layer.cornerRadius = 12
        layer.masksToBounds = true

        captionLabel.text = "继续阅读"
        playLabel.text = "▶"
        progressView.progressTintColor = .legacyAccent
        progressView.translatesAutoresizingMaskIntoConstraints = false
        coverView.translatesAutoresizingMaskIntoConstraints = false

        let textStack = UIStackView(arrangedSubviews: [
            captionLabel, titleLabel, progressView, metaLabel
        ])
        textStack.axis = .vertical
        textStack.spacing = 6
        textStack.translatesAutoresizingMaskIntoConstraints = false

        coverView.isUserInteractionEnabled = false
        textStack.isUserInteractionEnabled = false
        playLabel.isUserInteractionEnabled = false
        addSubview(coverView)
        addSubview(textStack)
        addSubview(playLabel)

        NSLayoutConstraint.activate([
            coverView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            coverView.centerYAnchor.constraint(equalTo: centerYAnchor),
            coverView.widthAnchor.constraint(equalToConstant: 56),
            coverView.heightAnchor.constraint(equalToConstant: 78),

            textStack.leadingAnchor.constraint(equalTo: coverView.trailingAnchor, constant: 14),
            textStack.centerYAnchor.constraint(equalTo: centerYAnchor),
            textStack.trailingAnchor.constraint(
                lessThanOrEqualTo: playLabel.leadingAnchor,
                constant: -12
            ),

            playLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            playLabel.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(book: LegacyBook) {
        coverView.configure(title: book.title, colorIndex: book.coverColorIndex)
        titleLabel.text = book.title
        progressView.progress = Float(book.progressFraction)
        metaLabel.text = "已读 \(book.progressPercentText) · 共 \(book.totalChapters) 章"
    }
}

// MARK: - 网格 / 列表 Cell

final class GridBookCell: UICollectionViewCell {
    static let reuseIdentifier = "GridBookCell"

    private let coverView = LegacyCoverView()
    private let titleLabel = LegacyUI.makeLabel(
        font: UIFont.systemFont(ofSize: 15),
        lines: 2
    )
    private let progressLabel = LegacyUI.makeLabel(
        font: UIFont.systemFont(ofSize: 12),
        color: .legacySecondaryLabel
    )

    override init(frame: CGRect) {
        super.init(frame: frame)
        coverView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(coverView)
        contentView.addSubview(titleLabel)
        contentView.addSubview(progressLabel)
        NSLayoutConstraint.activate([
            coverView.topAnchor.constraint(equalTo: contentView.topAnchor),
            coverView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            coverView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            coverView.heightAnchor.constraint(
                equalTo: coverView.widthAnchor,
                multiplier: 1.4
            ),

            titleLabel.topAnchor.constraint(equalTo: coverView.bottomAnchor, constant: 6),
            titleLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            titleLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),

            progressLabel.topAnchor.constraint(
                greaterThanOrEqualTo: titleLabel.bottomAnchor,
                constant: 2
            ),
            progressLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            progressLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            progressLabel.bottomAnchor.constraint(
                lessThanOrEqualTo: contentView.bottomAnchor
            )
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(book: LegacyBook) {
        coverView.configure(title: book.title, colorIndex: book.coverColorIndex)
        titleLabel.text = book.title
        progressLabel.text = book.progressPercentText
    }
}

final class ListBookCell: UICollectionViewCell {
    static let reuseIdentifier = "ListBookCell"

    private let coverView = LegacyCoverView()
    private let titleLabel = LegacyUI.makeLabel(font: UIFont.systemFont(ofSize: 16))
    private let metaLabel = LegacyUI.makeLabel(
        font: UIFont.systemFont(ofSize: 12),
        color: .legacySecondaryLabel
    )
    private let progressView = UIProgressView(progressViewStyle: .default)
    private let percentLabel = LegacyUI.makeLabel(
        font: UIFont.systemFont(ofSize: 12),
        color: .legacySecondaryLabel
    )
    private let separator = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        coverView.translatesAutoresizingMaskIntoConstraints = false
        progressView.progressTintColor = .legacyAccent
        progressView.translatesAutoresizingMaskIntoConstraints = false
        separator.backgroundColor = .legacySeparator
        separator.translatesAutoresizingMaskIntoConstraints = false

        let textStack = UIStackView(arrangedSubviews: [titleLabel, metaLabel, progressView])
        textStack.axis = .vertical
        textStack.spacing = 4
        textStack.translatesAutoresizingMaskIntoConstraints = false

        contentView.addSubview(coverView)
        contentView.addSubview(textStack)
        contentView.addSubview(percentLabel)
        contentView.addSubview(separator)

        NSLayoutConstraint.activate([
            coverView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            coverView.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            coverView.widthAnchor.constraint(equalToConstant: 48),
            coverView.heightAnchor.constraint(equalToConstant: 67),

            textStack.leadingAnchor.constraint(equalTo: coverView.trailingAnchor, constant: 12),
            textStack.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            textStack.trailingAnchor.constraint(
                lessThanOrEqualTo: percentLabel.leadingAnchor,
                constant: -12
            ),

            percentLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            percentLabel.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),

            separator.leadingAnchor.constraint(equalTo: textStack.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            separator.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            separator.heightAnchor.constraint(equalToConstant: 0.5)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(book: LegacyBook) {
        coverView.configure(title: book.title, colorIndex: book.coverColorIndex)
        titleLabel.text = book.title
        var parts: [String] = []
        if !book.author.isEmpty { parts.append(book.author) }
        parts.append("共 \(book.totalChapters) 章")
        metaLabel.text = parts.joined(separator: " · ")
        progressView.progress = Float(book.progressFraction)
        percentLabel.text = book.progressPercentText
    }
}
