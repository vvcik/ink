import SwiftUI

struct ReaderView: View {
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss
    var bookID: UUID

    @State private var chapterIndex: Int
    @State private var content: String = ""
    @State private var isLoading = false
    @State private var errorMessage: String? = nil
    @State private var reloadToken = 0
    @State private var showingTOC = false
    @State private var showingSettings = false
    @State private var showingBookmarks = false

    init(bookID: UUID, startChapterIndex: Int) {
        self.bookID = bookID
        _chapterIndex = State(initialValue: startChapterIndex)
    }

    private var book: Book? { store.book(id: bookID) }
    private var chapters: [Chapter] { store.chaptersByBook[bookID] ?? [] }
    private var currentChapter: Chapter? {
        chapters.indices.contains(chapterIndex) ? chapters[chapterIndex] : nil
    }
    private var palette: ReaderPalette { store.settings.theme.palette }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            contentArea
            bottomBar
        }
        .background(palette.background.ignoresSafeArea())
        .onAppear {
            _ = store.chapters(for: bookID)
            if !chapters.isEmpty {
                chapterIndex = min(max(chapterIndex, 0), chapters.count - 1)
            }
        }
        .task(id: "\(chapterIndex)-\(reloadToken)") {
            await loadChapter()
        }
        .sheet(isPresented: $showingTOC) { tocSheet }
        .sheet(isPresented: $showingBookmarks) { bookmarksSheet }
        .sheet(isPresented: $showingSettings) {
            NavigationStack {
                ReaderSettingsForm()
                    .navigationTitle("阅读设置")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") { showingSettings = false }
                        }
                    }
            }
        }
    }

    // MARK: - 顶栏 / 底栏

    private var headerBar: some View {
        HStack(spacing: 12) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.down")
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(book?.title ?? "")
                    .font(.subheadline.bold())
                    .lineLimit(1)
                Text(currentChapter?.title ?? "")
                    .font(.caption)
                    .foregroundColor(palette.secondary)
                    .lineLimit(1)
            }
            Spacer()
            if !chapters.isEmpty {
                Text("\(chapterIndex + 1)/\(chapters.count)")
                    .font(.caption)
                    .foregroundColor(palette.secondary)
            }
        }
        .foregroundColor(palette.foreground)
        .padding(.horizontal)
        .padding(.vertical, 10)
    }

    private var bottomBar: some View {
        HStack {
            barButton(title: "上一章", icon: "chevron.left", disabled: chapterIndex <= 0) {
                chapterIndex -= 1
            }
            Spacer()
            barButton(title: "目录", icon: "list.bullet", disabled: chapters.isEmpty) {
                showingTOC = true
            }
            Spacer()
            barButton(
                title: "书签",
                icon: isCurrentBookmarked ? "bookmark.fill" : "bookmark",
                disabled: currentChapter == nil
            ) {
                toggleBookmark()
            }
            Spacer()
            barButton(title: "设置", icon: "textformat.size", disabled: false) {
                showingSettings = true
            }
            Spacer()
            barButton(
                title: "下一章",
                icon: "chevron.right",
                disabled: chapterIndex >= chapters.count - 1
            ) {
                chapterIndex += 1
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(palette.background)
        .overlay(alignment: .top) {
            Divider().opacity(0.4)
        }
    }

    private func barButton(
        title: String,
        icon: String,
        disabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon)
                Text(title).font(.caption2)
            }
        }
        .foregroundColor(palette.foreground)
        .disabled(disabled)
        .opacity(disabled ? 0.35 : 1)
    }

    // MARK: - 正文区

    @ViewBuilder
    private var contentArea: some View {
        if isLoading {
            VStack(spacing: 12) {
                ProgressView()
                Text("正在加载正文…")
                    .font(.subheadline)
                    .foregroundColor(palette.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let errorMessage {
            VStack(spacing: 14) {
                Image(systemName: "wifi.exclamationmark")
                    .font(.largeTitle)
                    .foregroundColor(palette.secondary)
                Text(errorMessage)
                    .font(.subheadline)
                    .foregroundColor(palette.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
                Button("重试") { reloadToken += 1 }
                    .buttonStyle(.bordered)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(currentChapter?.title ?? "")
                        .font(.title3.bold())
                        .foregroundColor(palette.foreground)
                    Text(displayText)
                        .font(store.settings.fontFamily.font(size: store.settings.fontSize))
                        .lineSpacing(store.settings.lineSpacing)
                        .foregroundColor(palette.foreground)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
            }
            .id(chapterIndex)
            .simultaneousGesture(
                DragGesture(minimumDistance: 70)
                    .onEnded { value in
                        let horizontal = value.translation.width
                        let vertical = value.translation.height
                        guard abs(horizontal) > abs(vertical) * 1.5 else { return }
                        if horizontal < 0, chapterIndex < chapters.count - 1 {
                            chapterIndex += 1
                        } else if horizontal > 0, chapterIndex > 0 {
                            chapterIndex -= 1
                        }
                    }
            )
        }
    }

    /// 段首加两个全角空格缩进
    private var displayText: String {
        content
            .components(separatedBy: "\n")
            .map { line in
                let trimmed = line.trimmed
                return trimmed.isEmpty ? "" : "　　" + trimmed
            }
            .joined(separator: "\n")
    }

    // MARK: - 目录 / 书签弹层

    private var tocSheet: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List(chapters) { chapter in
                    Button {
                        chapterIndex = chapter.index
                        showingTOC = false
                    } label: {
                        HStack {
                            Text(chapter.title)
                                .foregroundColor(
                                    chapter.index == chapterIndex ? .accentColor : .primary
                                )
                                .lineLimit(1)
                            Spacer()
                            Text("\(chapter.index + 1)")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                    .id(chapter.index)
                }
                .onAppear {
                    proxy.scrollTo(chapterIndex, anchor: .center)
                }
            }
            .navigationTitle("目录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { showingTOC = false }
                }
            }
        }
    }

    private var bookmarksSheet: some View {
        NavigationStack {
            Group {
                let bookmarks = store.bookmarks(for: bookID)
                if bookmarks.isEmpty {
                    ContentUnavailableView(
                        "暂无书签",
                        systemImage: "bookmark",
                        description: Text("阅读时点底部「书签」即可添加。")
                    )
                } else {
                    List {
                        ForEach(bookmarks) { bookmark in
                            Button {
                                chapterIndex = bookmark.chapterIndex
                                showingBookmarks = false
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(bookmark.chapterTitle)
                                        .foregroundColor(.primary)
                                        .lineLimit(1)
                                    if !bookmark.excerpt.isEmpty {
                                        Text(bookmark.excerpt)
                                            .font(.caption)
                                            .foregroundColor(.secondary)
                                            .lineLimit(2)
                                    }
                                }
                            }
                            .swipeActions {
                                Button(role: .destructive) {
                                    store.deleteBookmark(id: bookmark.id)
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("书签")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { showingBookmarks = false }
                }
            }
        }
    }

    // MARK: - 逻辑

    private var isCurrentBookmarked: Bool {
        store.isBookmarked(bookID: bookID, chapterIndex: chapterIndex)
    }

    private func toggleBookmark() {
        guard let book, let chapter = currentChapter else { return }
        store.toggleBookmark(book: book, chapter: chapter, excerpt: content)
    }

    private func loadChapter() async {
        guard let book else {
            errorMessage = "书籍不存在"
            return
        }
        let loadedChapters = store.chapters(for: bookID)
        guard loadedChapters.indices.contains(chapterIndex) else {
            errorMessage = "章节不存在，请刷新目录后重试"
            return
        }
        let targetIndex = chapterIndex
        let chapter = loadedChapters[targetIndex]
        isLoading = true
        errorMessage = nil
        do {
            let text = try await store.chapterContent(book: book, chapter: chapter)
            guard targetIndex == chapterIndex else { return }
            content = text
            store.updateProgress(bookID: bookID, chapterIndex: targetIndex)
        } catch is CancellationError {
            return
        } catch {
            guard targetIndex == chapterIndex else { return }
            errorMessage = error.localizedDescription
        }
        if targetIndex == chapterIndex {
            isLoading = false
        }
    }
}
