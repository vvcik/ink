import SwiftUI

struct SearchView: View {
    @EnvironmentObject private var store: LibraryStore
    @State private var keyword: String = ""
    @State private var results: [SearchResult] = []
    @State private var isSearching = false
    @State private var hasSearched = false
    @State private var alertMessage: String? = nil

    private let service = SourceService()

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                searchBar
                Divider()
                content
            }
            .navigationTitle("搜索")
            .alert("提示", isPresented: alertBinding) {
                Button("好", role: .cancel) {}
            } message: {
                Text(alertMessage ?? "")
            }
        }
    }

    private var alertBinding: Binding<Bool> {
        Binding(
            get: { alertMessage != nil },
            set: { if !$0 { alertMessage = nil } }
        )
    }

    private var searchBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundColor(.secondary)
                TextField("输入书名或作者", text: $keyword)
                    .submitLabel(.search)
                    .onSubmit { runSearch() }
                if !keyword.isEmpty {
                    Button {
                        keyword = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(.secondary)
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color(.secondarySystemBackground))
            .clipShape(RoundedRectangle(cornerRadius: 10))

            Button("搜索") { runSearch() }
                .disabled(keyword.trimmed.isEmpty || isSearching)
        }
        .padding()
    }

    @ViewBuilder
    private var content: some View {
        if store.enabledSourceCount == 0 {
            ContentUnavailableView {
                Label("暂无可用书源", systemImage: "globe")
            } description: {
                Text("先到「书源」页导入 Legado/阅读格式的书源 JSON，并确保至少一个已启用。")
            }
        } else if isSearching {
            VStack(spacing: 12) {
                ProgressView()
                Text("正在跨 \(store.enabledSourceCount) 个书源搜索…")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if results.isEmpty {
            ContentUnavailableView(
                hasSearched ? "没有找到结果" : "搜索小说",
                systemImage: "magnifyingglass",
                description: Text(
                    hasSearched
                        ? "换个关键词，或检查书源是否可用。"
                        : "将同时搜索全部 \(store.enabledSourceCount) 个已启用书源。"
                )
            )
        } else {
            List(results) { result in
                NavigationLink {
                    SearchResultDetailView(result: result)
                } label: {
                    HStack(spacing: 12) {
                        BookCoverView(
                            title: result.title,
                            coverURLString: result.coverURLString,
                            width: 48,
                            height: 67
                        )
                        VStack(alignment: .leading, spacing: 4) {
                            Text(result.title)
                                .lineLimit(1)
                            Text(resultMeta(result))
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                            if !result.lastChapter.isEmpty {
                                Text("最新：\(result.lastChapter)")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            .listStyle(.plain)
        }
    }

    private func resultMeta(_ result: SearchResult) -> String {
        var parts: [String] = []
        if !result.author.isEmpty { parts.append(result.author) }
        parts.append(result.sourceName)
        return parts.joined(separator: " · ")
    }

    private func runSearch() {
        let trimmedKeyword = keyword.trimmed
        guard !trimmedKeyword.isEmpty, !isSearching else { return }
        isSearching = true
        hasSearched = true
        results = []
        Task {
            let found = await service.searchAll(
                sources: store.sources,
                keyword: trimmedKeyword
            )
            results = found
            isSearching = false
            if found.isEmpty {
                alertMessage = "没有搜到结果，可能是书源失效或关键词不匹配"
            }
        }
    }
}

// MARK: - 搜索结果详情

struct SearchResultDetailView: View {
    @EnvironmentObject private var store: LibraryStore
    var result: SearchResult

    @State private var info: SourceService.BookInfoAndTOC? = nil
    @State private var isLoading = false
    @State private var errorMessage: String? = nil
    @State private var readerTarget: ReaderTarget? = nil
    @State private var alertMessage: String? = nil

    private let service = SourceService()

    private var shelfBook: Book? {
        store.books.first { $0.bookURLString == result.bookURLString }
    }

    var body: some View {
        List {
            Section {
                HStack(alignment: .top, spacing: 14) {
                    BookCoverView(
                        title: result.title,
                        coverURLString: info?.coverURLString ?? result.coverURLString,
                        width: 84,
                        height: 117
                    )
                    VStack(alignment: .leading, spacing: 6) {
                        Text(result.title)
                            .font(.title3.bold())
                        if !result.author.isEmpty {
                            Text(result.author)
                                .foregroundColor(.secondary)
                        }
                        Text("来源：\(result.sourceName)")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        let lastChapter = info?.lastChapter.isEmpty == false
                            ? info?.lastChapter ?? ""
                            : result.lastChapter
                        if !lastChapter.isEmpty {
                            Text("最新：\(lastChapter)")
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .lineLimit(2)
                        }
                    }
                }
                let intro = info?.intro.isEmpty == false ? info?.intro ?? "" : result.intro
                if !intro.isEmpty {
                    Text(intro)
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }
            }

            Section {
                if let shelfBook {
                    Button {
                        readerTarget = ReaderTarget(
                            bookID: shelfBook.id,
                            chapterIndex: shelfBook.lastReadChapterIndex
                        )
                    } label: {
                        Label("已在书架，继续阅读", systemImage: "book")
                    }
                } else {
                    Button {
                        addToShelf()
                    } label: {
                        Label("加入书架", systemImage: "plus.circle")
                    }
                    .disabled(info == nil)
                }
                if isLoading {
                    HStack {
                        ProgressView()
                        Text("正在抓取目录…")
                            .foregroundColor(.secondary)
                    }
                } else if let errorMessage {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("目录抓取失败：\(errorMessage)")
                            .font(.subheadline)
                            .foregroundColor(.red)
                        Button("重试") {
                            Task { await loadInfo() }
                        }
                    }
                }
            }

            if let info {
                Section("目录（\(info.chapters.count) 章）") {
                    ForEach(info.chapters.prefix(100)) { chapter in
                        Text(chapter.title)
                            .lineLimit(1)
                    }
                    if info.chapters.count > 100 {
                        Text("仅预览前 100 章，加入书架后查看全部")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
            }
        }
        .navigationTitle(result.title)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if info == nil {
                await loadInfo()
            }
        }
        .fullScreenCover(item: $readerTarget) { target in
            ReaderView(bookID: target.bookID, startChapterIndex: target.chapterIndex)
        }
        .alert("提示", isPresented: alertBinding) {
            Button("好", role: .cancel) {}
        } message: {
            Text(alertMessage ?? "")
        }
    }

    private var alertBinding: Binding<Bool> {
        Binding(
            get: { alertMessage != nil },
            set: { if !$0 { alertMessage = nil } }
        )
    }

    private func loadInfo() async {
        guard let source = store.sources.first(where: { $0.id == result.sourceID }) else {
            errorMessage = SourceServiceError.sourceMissing.localizedDescription
            return
        }
        isLoading = true
        errorMessage = nil
        do {
            info = try await service.fetchBookInfoAndTOC(
                source: source,
                bookURLString: result.bookURLString
            )
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    private func addToShelf() {
        guard let info else { return }
        let book = store.addOnlineBook(result: result, info: info)
        alertMessage = "已加入书架，共 \(info.chapters.count) 章，前几章正文正在后台缓存"
        readerTarget = nil
        _ = book
    }
}
