import SwiftUI
import UIKit

/// 全屏沉浸阅读器：
/// - 默认隐藏状态栏与工具栏，点屏幕中央切换显示/隐藏
/// - 翻页模式：左右滑动或点屏幕左右三分之一翻页，跨章自动衔接
/// - 滚动模式：上下滚动阅读
/// - 可选阅读时屏幕常亮
struct ReaderView: View {
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss
    var bookID: UUID

    @State private var chapterIndex: Int
    @State private var pageIndex: Int = 0
    @State private var pages: [ReaderPage] = []
    @State private var contentSize: CGSize = .zero
    @State private var showBars = false
    @State private var showingTOC = false
    @State private var showingSettings = false
    @State private var showingBookmarks = false
    /// 切章后落到第一页还是最后一页（上一页跨章时落到上一章最后一页）
    @State private var pendingPageTarget: PageTarget = .first

    private enum PageTarget {
        case first
        case last
    }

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
    private var isPageMode: Bool { store.settings.pageMode == .page }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                ReaderBackgroundView()
                    .ignoresSafeArea()

                if chapters.isEmpty {
                    emptyState
                } else if isPageMode {
                    pageContent(geo: geo)
                } else {
                    scrollContent(geo: geo)
                }

                if !showBars && !chapters.isEmpty && store.settings.showFooter {
                    footerBar(geo: geo)
                }

                if showBars {
                    VStack(spacing: 0) {
                        headerBar(geo: geo)
                        Spacer()
                        bottomBar(geo: geo)
                    }
                    .transition(.opacity)
                }
            }
            .onAppear {
                _ = store.chapters(for: bookID)
                if !chapters.isEmpty {
                    chapterIndex = min(max(chapterIndex, 0), chapters.count - 1)
                    store.updateProgress(bookID: bookID, chapterIndex: chapterIndex)
                }
                applyKeepScreenOn()
                updateContentSize(geo: geo)
            }
            .onChange(of: geo.size) { _, _ in
                updateContentSize(geo: geo)
            }
            // 页脚显隐/字号改变正文可用高度，需重算尺寸并重新分页
            .onChange(of: store.settings.showFooter) { _, _ in
                updateContentSize(geo: geo)
            }
            .onChange(of: store.settings.footerFontSize) { _, _ in
                updateContentSize(geo: geo)
            }
            // 边距改变正文可用宽高，需重算尺寸并重新分页（保持阅读位置）
            .onChange(of: store.settings.sideMargin) { _, _ in
                updateContentSize(geo: geo)
            }
            .onChange(of: store.settings.topMargin) { _, _ in
                updateContentSize(geo: geo)
            }
            .onChange(of: store.settings.bottomMargin) { _, _ in
                updateContentSize(geo: geo)
            }
        }
        .ignoresSafeArea()
        .statusBarHidden(!showBars)
        .animation(.easeInOut(duration: 0.2), value: showBars)
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .onChange(of: chapterIndex) { _, newIndex in
            store.updateProgress(bookID: bookID, chapterIndex: newIndex)
            repaginate(target: pendingPageTarget)
            pendingPageTarget = .first
        }
        .onChange(of: store.settings.fontSize) { _, _ in repaginatePreservingPosition() }
        .onChange(of: store.settings.lineSpacing) { _, _ in repaginatePreservingPosition() }
        .onChange(of: store.settings.theme) { _, _ in repaginatePreservingPosition() }
        .onChange(of: store.settings.pageMode) { _, _ in repaginatePreservingPosition() }
        .onChange(of: store.settings.keepScreenOn) { _, _ in applyKeepScreenOn() }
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

    // MARK: - 安全区
    // 全屏 + 状态栏隐藏时 geo.safeAreaInsets 可能为 0，
    // 导致顶栏压住状态栏时间。改取 key window 的真实安全区兜底。
    private var windowSafeAreaInsets: UIEdgeInsets {
        UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow }
            .first?.safeAreaInsets ?? .zero
    }

    private func effectiveTopInset(geo: GeometryProxy) -> CGFloat {
        max(geo.safeAreaInsets.top, windowSafeAreaInsets.top)
    }

    private func effectiveBottomInset(geo: GeometryProxy) -> CGFloat {
        max(geo.safeAreaInsets.bottom, windowSafeAreaInsets.bottom)
    }

    // MARK: - 边距（设置可调，分页与渲染共用同一组参数）

    /// 正文左右边距（每侧），夹在滑杆范围内防止异常存档值
    private var sideMargin: CGFloat {
        min(max(CGFloat(store.settings.sideMargin), 8), 48)
    }

    /// 正文上边距：顶部安全区之外再留的空白
    private var topMargin: CGFloat {
        min(max(CGFloat(store.settings.topMargin), 0), 60)
    }

    /// 正文下边距：正文底部到页脚/屏幕底的额外留白
    private var bottomMargin: CGFloat {
        min(max(CGFloat(store.settings.bottomMargin), 0), 60)
    }

    // MARK: - 全屏工具栏

    private func headerBar(geo: GeometryProxy) -> some View {
        HStack(spacing: 12) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.down")
                    .frame(width: 36, height: 36)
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
                Text("第 \(chapterIndex + 1)/\(chapters.count) 章")
                    .font(.caption)
                    .foregroundColor(palette.secondary)
            }
        }
        .foregroundColor(palette.foreground)
        .padding(.horizontal, 12)
        .padding(.top, max(effectiveTopInset(geo: geo), 12) + 6)
        .padding(.bottom, 10)
        .background(palette.background.opacity(0.96))
        .overlay(alignment: .bottom) {
            Divider().opacity(0.4)
        }
    }

    private func bottomBar(geo: GeometryProxy) -> some View {
        HStack {
            barButton(title: "上一章", icon: "chevron.left", disabled: chapterIndex <= 0) {
                jumpToChapter(chapterIndex - 1)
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
                jumpToChapter(chapterIndex + 1)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, max(effectiveBottomInset(geo: geo), 10) + 6)
        .background(palette.background.opacity(0.96))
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
            .frame(minWidth: 44, minHeight: 44)
        }
        .foregroundColor(palette.foreground)
        .disabled(disabled)
        .opacity(disabled ? 0.35 : 1)
    }

    /// 页脚距屏幕底部的距离：贴近底部安全区，
    /// 只留够避开 Home 指示条的距离，减小正文下方空白。
    private func footerBottomPadding(geo: GeometryProxy) -> CGFloat {
        max(effectiveBottomInset(geo: geo) - 16, 4)
    }

    /// 页脚文字高度（按设定字号估算），用于计算正文可用高度
    private var footerHeight: CGFloat {
        ceil(CGFloat(store.settings.footerFontSize) * 1.35)
    }

    /// 工具栏隐藏时底部的小字进度条，显示内容由设置决定
    private func footerBar(geo: GeometryProxy) -> some View {
        VStack {
            Spacer()
            HStack(spacing: 12) {
                switch store.settings.footerContent {
                case .chapterAndProgress:
                    Text(currentChapter?.title ?? "")
                        .lineLimit(1)
                    Spacer()
                    Text(footerProgressText)
                        .fixedSize()
                case .chapterOnly:
                    Text(currentChapter?.title ?? "")
                        .lineLimit(1)
                    Spacer()
                case .progressOnly:
                    Spacer()
                    Text(footerProgressText)
                        .fixedSize()
                case .percentOnly:
                    Spacer()
                    Text(footerPercentText)
                        .fixedSize()
                }
            }
            .font(.system(size: store.settings.footerFontSize))
            .foregroundColor(palette.secondary)
            .padding(.horizontal, sideMargin)
            .padding(.bottom, footerBottomPadding(geo: geo))
        }
        .allowsHitTesting(false)
    }

    private var footerProgressText: String {
        guard !chapters.isEmpty else { return "" }
        if isPageMode && !pages.isEmpty {
            return "\(pageIndex + 1)/\(pages.count) 页 · 第 \(chapterIndex + 1)/\(chapters.count) 章"
        }
        let percent = Int((Double(chapterIndex + 1) / Double(chapters.count) * 100).rounded())
        return "第 \(chapterIndex + 1)/\(chapters.count) 章 · \(percent)%"
    }

    private var footerPercentText: String {
        guard !chapters.isEmpty else { return "" }
        let percent = Int((Double(chapterIndex + 1) / Double(chapters.count) * 100).rounded())
        return "\(percent)%"
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "book.closed")
                .font(.largeTitle)
                .foregroundColor(palette.secondary)
            Text(book == nil ? "书籍不存在" : "这本书没有章节内容")
                .font(.subheadline)
                .foregroundColor(palette.secondary)
            Button("返回") { dismiss() }
                .buttonStyle(.bordered)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 翻页模式

    private func pageContent(geo: GeometryProxy) -> some View {
        ZStack {
            if pages.indices.contains(pageIndex) {
                ReaderPageTextView(text: pages[pageIndex].text)
                    .frame(width: contentSize.width, height: contentSize.height, alignment: .topLeading)
                    .id("\(chapterIndex)-\(pageIndex)")
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, sideMargin)
        .padding(.top, topTextInset(geo: geo))
        .contentShape(Rectangle())
        .gesture(
            SpatialTapGesture()
                .onEnded { value in
                    handleTap(x: value.location.x, width: geo.size.width)
                }
        )
        .simultaneousGesture(
            DragGesture(minimumDistance: 50)
                .onEnded { value in
                    let horizontal = value.translation.width
                    let vertical = value.translation.height
                    guard abs(horizontal) > abs(vertical) * 1.5 else { return }
                    if horizontal < 0 {
                        nextPage()
                    } else {
                        previousPage()
                    }
                }
        )
        .animation(.easeInOut(duration: 0.18), value: pageIndex)
        .animation(.easeInOut(duration: 0.18), value: chapterIndex)
    }

    private func handleTap(x: CGFloat, width: CGFloat) {
        if showBars {
            // 工具栏显示时，点正文区域先收起工具栏，避免误翻页
            showBars = false
            return
        }
        if x < width / 3 {
            previousPage()
        } else if x > width * 2 / 3 {
            nextPage()
        } else {
            showBars = true
        }
    }

    private func nextPage() {
        if pageIndex < pages.count - 1 {
            pageIndex += 1
        } else if chapterIndex < chapters.count - 1 {
            pendingPageTarget = .first
            chapterIndex += 1
        }
    }

    private func previousPage() {
        if pageIndex > 0 {
            pageIndex -= 1
        } else if chapterIndex > 0 {
            pendingPageTarget = .last
            chapterIndex -= 1
        }
    }

    // MARK: - 滚动模式

    private func scrollContent(geo: GeometryProxy) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(currentChapter?.title ?? "")
                    .font(.system(size: store.settings.fontSize + 4, weight: .bold))
                    .foregroundColor(palette.foreground)
                Text(ReaderPaginator.indentedText(currentChapter?.content ?? ""))
                    .font(.system(size: store.settings.fontSize))
                    .lineSpacing(store.settings.lineSpacing)
                    .foregroundColor(palette.foreground)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, sideMargin)
            .padding(.top, topTextInset(geo: geo) + 8)
            .padding(.bottom, bottomTextInset(geo: geo) + 8)
        }
        .id(chapterIndex)
        .simultaneousGesture(
            SpatialTapGesture()
                .onEnded { value in
                    // 滚动模式只用中间区域切换工具栏
                    let width = geo.size.width
                    if value.location.x >= width / 3 && value.location.x <= width * 2 / 3 {
                        showBars.toggle()
                    } else if showBars {
                        showBars = false
                    }
                }
        )
    }

    // MARK: - 分页与尺寸

    private func topTextInset(geo: GeometryProxy) -> CGFloat {
        max(effectiveTopInset(geo: geo), 16) + topMargin
    }

    /// 正文底部预留：显示页脚时 = 页脚位置 + 页脚高度 + 下边距，
    /// 不再额外留大块空白，一页能多装约一行；
    /// 隐藏页脚时只留避开 Home 指示条的距离再加下边距，
    /// 正文可用高度相应增加。下边距默认 4，与原固定间隔一致。
    private func bottomTextInset(geo: GeometryProxy) -> CGFloat {
        if store.settings.showFooter {
            return footerBottomPadding(geo: geo) + footerHeight + bottomMargin
        }
        return max(effectiveBottomInset(geo: geo) - 18, 6) + bottomMargin
    }

    private func updateContentSize(geo: GeometryProxy) {
        let width = geo.size.width - sideMargin * 2
        let height = geo.size.height - topTextInset(geo: geo) - bottomTextInset(geo: geo)
        let newSize = CGSize(width: max(width, 0), height: max(height, 0))
        guard abs(newSize.width - contentSize.width) > 0.5
            || abs(newSize.height - contentSize.height) > 0.5 else { return }
        contentSize = newSize
        repaginatePreservingPosition()
    }

    private func repaginatePreservingPosition() {
        let offset = pages.indices.contains(pageIndex) ? pages[pageIndex].startOffset : 0
        repaginate(preservingOffset: offset)
    }

    private func repaginate(target: PageTarget) {
        guard let chapter = currentChapter, contentSize.width > 40, contentSize.height > 40 else {
            pages = []
            pageIndex = 0
            return
        }
        pages = ReaderPaginator.paginate(
            chapterTitle: chapter.title,
            content: chapter.content,
            fontSize: store.settings.fontSize,
            lineSpacing: store.settings.lineSpacing,
            foreground: UIColor(palette.foreground),
            size: contentSize
        )
        pageIndex = target == .last ? max(0, pages.count - 1) : 0
    }

    private func repaginate(preservingOffset offset: Int) {
        guard let chapter = currentChapter, contentSize.width > 40, contentSize.height > 40 else {
            pages = []
            pageIndex = 0
            return
        }
        let newPages = ReaderPaginator.paginate(
            chapterTitle: chapter.title,
            content: chapter.content,
            fontSize: store.settings.fontSize,
            lineSpacing: store.settings.lineSpacing,
            foreground: UIColor(palette.foreground),
            size: contentSize
        )
        pages = newPages
        pageIndex = newPages.lastIndex(where: { $0.startOffset <= offset }) ?? 0
    }

    private func jumpToChapter(_ index: Int) {
        guard chapters.indices.contains(index) else { return }
        if index == chapterIndex {
            pageIndex = 0
            return
        }
        pendingPageTarget = .first
        chapterIndex = index
    }

    // MARK: - 屏幕常亮

    private func applyKeepScreenOn() {
        UIApplication.shared.isIdleTimerDisabled = store.settings.keepScreenOn
    }

    // MARK: - 目录 / 书签弹层

    private var tocSheet: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List(chapters) { chapter in
                    Button {
                        jumpToChapter(chapter.index)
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
                        description: Text("点屏幕中央调出工具栏，再点「书签」即可添加。")
                    )
                } else {
                    List {
                        ForEach(bookmarks) { bookmark in
                            Button {
                                jumpToChapter(bookmark.chapterIndex)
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

    // MARK: - 书签逻辑

    private var isCurrentBookmarked: Bool {
        store.isBookmarked(bookID: bookID, chapterIndex: chapterIndex)
    }

    private func toggleBookmark() {
        guard let book, let chapter = currentChapter else { return }
        let excerpt: String
        if isPageMode, pages.indices.contains(pageIndex) {
            excerpt = pages[pageIndex].text.string
        } else {
            excerpt = chapter.content
        }
        store.toggleBookmark(book: book, chapter: chapter, excerpt: excerpt)
    }
}
