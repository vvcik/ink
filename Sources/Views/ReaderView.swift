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
    /// 呈现时系统是否带默认滑入动画：书架点书已用无动画事务呈现，
    /// 传 false 立即淡入；冷启动继续阅读走默认呈现动画，
    /// 内容先保持透明、等滑入结束再淡入，避免看到从下往上滑。
    var presentationAnimated: Bool = true

    /// 打开/关闭阅读页的淡入淡出（不用系统从下往上滑入）
    @State private var contentOpacity: Double = 0
    @State private var didFadeIn = false
    /// 淡入动画是否已结束：结束前不做相邻章预分页等重活，避免掉帧
    @State private var fadeInCompleted = false
    /// 目录覆盖层是否已预热常驻：进入阅读页后空闲时构建一次，
    /// 之后打开只改透明度，不再现建两千多行列表。
    @State private var tocPrewarmed = false
    /// 预计算的目录行（标题+序号文本），避免列表构建时逐行格式化
    @State private var tocRows: [TOCChapterRow] = []
    @State private var tocRowsVersion = 0
    @State private var tocBookmarkRows: [TOCBookmarkRow] = []
    @State private var isClosing = false

    @State private var chapterIndex: Int
    @State private var pageIndex: Int = 0
    @State private var pages: [ReaderPage] = []
    @State private var contentSize: CGSize = .zero
    @State private var showBars = false
    @State private var showingTOC = false
    /// 目录弹层当前页签：false=目录，true=书签列表
    @State private var tocShowsBookmarks = false
    /// 底栏展开的面板：颜色（字号/背景/亮度）、字体或设置（翻页/排版/更多），互斥
    @State private var activePanel: BottomPanel = .none

    private enum BottomPanel {
        case none, color, font, settings
    }
    /// 底栏章节进度滑杆：拖动中的目标章节（松手才跳转）
    @State private var sliderChapter: Double = 0
    @State private var isDraggingChapterSlider = false
    /// 切章后落到第一页还是最后一页（上一页跨章时落到上一章最后一页）
    @State private var pendingPageTarget: PageTarget = .first
    /// 左右平移动画：当前页的横向偏移（跟手拖动 / 点按动画共用）
    @State private var slideOffset: CGFloat = 0
    @State private var slideAnimating = false
    @State private var viewportWidth: CGFloat = 0
    /// 平移跨章时相邻章的分页缓存（仅平移动画需要，避免拖动时现算）
    @State private var adjacentPrevPages: [ReaderPage] = []
    @State private var adjacentNextPages: [ReaderPage] = []
    @State private var adjacentCacheChapter: Int = -1
    /// 滚动模式已加载的章节范围（连续滚动，上下自动接章，数量有上限）
    @State private var scrollLowerIndex: Int
    @State private var scrollUpperIndex: Int
    /// 滚动位置锚定的章节 id（iOS 17 scrollPosition），
    /// 顶部接上一章 / 裁剪远处章节时靠它保持阅读位置不跳，
    /// 同时用它判断当前实际所在章节。
    @State private var scrollPositionID: Int?
    @State private var scrollJumpToken = 0
    /// 滚动模式最多同时保留的章节数，滚远的章节会被释放
    private let maxLoadedScrollChapters = 7

    private enum PageTarget {
        case first
        case last
        case page(Int)
    }

    init(
        bookID: UUID,
        startChapterIndex: Int,
        startPageIndex: Int = 0,
        presentationAnimated: Bool = true
    ) {
        self.bookID = bookID
        self.presentationAnimated = presentationAnimated
        _chapterIndex = State(initialValue: startChapterIndex)
        _pageIndex = State(initialValue: max(0, startPageIndex))
        // 首次分页落到上次的页（分页时自动夹回有效范围）
        _pendingPageTarget = State(initialValue: .page(max(0, startPageIndex)))
        _scrollLowerIndex = State(initialValue: max(0, startChapterIndex - 1))
        _scrollUpperIndex = State(initialValue: startChapterIndex + 1)
        _scrollPositionID = State(initialValue: startChapterIndex)
    }

    private var book: Book? { store.book(id: bookID) }
    private var chapters: [Chapter] { store.chaptersByBook[bookID] ?? [] }
    private var currentChapter: Chapter? {
        chapters.indices.contains(chapterIndex) ? chapters[chapterIndex] : nil
    }
    private var palette: ReaderPalette { store.settings.theme.palette }
    private var isPageMode: Bool { store.settings.pageMode == .page }

    var body: some View {
        ZStack {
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

                    // 左上角当前章节名：工具栏显示时顶栏已有书名，
                    // 章节名隐藏避免重叠；收起工具栏时常驻显示。
                    if !showBars && !chapters.isEmpty && store.settings.showChapterHeader {
                        chapterHeaderBar(geo: geo)
                    }

                    if !showBars && !chapters.isEmpty && store.settings.showFooter {
                        footerBar(geo: geo)
                    }

                    if showBars {
                        VStack(spacing: 0) {
                            headerBar(geo: geo)
                            Spacer()
                            if activePanel != .none {
                                Group {
                                    switch activePanel {
                                    case .color:
                                        ReaderColorPanel()
                                    case .font:
                                        InkFontPanel()
                                    default:
                                        ReaderSettingsPanel()
                                    }
                                }
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                            }
                            bottomBar(geo: geo)
                        }
                        .frame(width: geo.size.width, height: geo.size.height)
                        .transition(.opacity)
                    }

                    // 设置面板打开时把章节名叠在工具栏之上显示，
                    // 调「章节名左右/上下位置」滑杆时能实时看到
                    // 它相对灵动岛/刘海的位置；关面板恢复原逻辑。
                    if activePanel == .settings && !chapters.isEmpty && store.settings.showChapterHeader {
                        chapterHeaderBar(geo: geo)
                    }
                }
                // 锁死根容器为屏宽屏高，任何子视图尺寸异常都不能
                // 把工具栏挤出屏幕。
                .frame(width: geo.size.width, height: geo.size.height)
                .clipped()
                .onAppear {
                    _ = store.chapters(for: bookID)
                    if !chapters.isEmpty {
                        chapterIndex = min(max(chapterIndex, 0), chapters.count - 1)
                        store.updateProgress(bookID: bookID, chapterIndex: chapterIndex, pageIndex: pageIndex)
                    }
                    applyKeepScreenOn()
                    sliderChapter = Double(chapterIndex)
                    updateContentSize(geo: geo)
                    // 宋体/仿宋是 iOS 可下载字体，未下载时先请求，
                    // 下载完成靠通知重新分页（见下方 onReceive）。
                    // 用户导入的自定义字体先注册，分页首帧就能取到。
                    ImportedFontStore.shared.registerAll()
                    store.settings.fontFamily.ensureDownloaded()
                    fadeInIfNeeded()
                }
                .onChange(of: geo.size) { _, _ in
                    updateContentSize(geo: geo)
                }
                // 左上角章节名显隐可能改变正文顶部预留，需重算尺寸并重新分页
                .onChange(of: store.settings.showChapterHeader) { _, _ in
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

            // 目录 / 书签：预热后常驻层级的全屏覆盖层，打开/关闭
            // 只动画容器透明度，列表不重建、章节立刻可见。
            // 放在 ignoresSafeArea 之外，导航栏正常避开状态栏。
            if tocPrewarmed {
                TOCOverlayView(
                    rows: tocRows,
                    rowsVersion: tocRowsVersion,
                    currentIndex: chapterIndex,
                    bookmarks: tocBookmarkRows,
                    showsBookmarks: tocShowsBookmarks,
                    onShowsBookmarksChange: { tocShowsBookmarks = $0 },
                    isShowing: showingTOC,
                    onSelectChapter: { index in
                        jumpToChapter(index)
                        showingTOC = false
                    },
                    onDeleteBookmark: { id in
                        store.deleteBookmark(id: id)
                        refreshTOCBookmarks()
                    },
                    onClose: { showingTOC = false }
                )
                .equatable()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(.systemBackground).ignoresSafeArea())
                .opacity(showingTOC ? 1 : 0)
                .animation(.easeInOut(duration: 0.18), value: showingTOC)
                .allowsHitTesting(showingTOC)
                .accessibilityHidden(!showingTOC)
                .zIndex(10)
            }
        }
        // 打开淡入 / 关闭淡出（纯 opacity，不缩放：全屏文本层缩放
        // 重绘贵且顶/底栏位置会上下跳），呈现背景透明，
        // 淡入淡出时能看到底下的书架，不闪黑。
        .opacity(contentOpacity)
        // 淡入完成前不接收触摸，避免透明状态下误触翻页/工具栏
        .allowsHitTesting(contentOpacity == 1)
        .presentationBackground(.clear)
        .statusBarHidden(!showBars)
        .animation(.easeInOut(duration: 0.2), value: showBars)
        .animation(.easeInOut(duration: 0.25), value: activePanel)
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .onChange(of: chapterIndex) { _, newIndex in
            if !isDraggingChapterSlider {
                sliderChapter = Double(newIndex)
            }
            repaginate(target: pendingPageTarget)
            pendingPageTarget = .first
            store.updateProgress(bookID: bookID, chapterIndex: newIndex, pageIndex: pageIndex)
        }
        // 翻页即保存页码，冷启动继续阅读能恢复到上次的页
        .onChange(of: pageIndex) { _, newPage in
            guard !chapters.isEmpty else { return }
            store.updateProgress(bookID: bookID, chapterIndex: chapterIndex, pageIndex: newPage)
        }
        .onChange(of: store.settings.fontSize) { _, _ in repaginatePreservingPosition() }
        .onChange(of: store.settings.fontFamily) { _, newFamily in
            newFamily.ensureDownloaded()
            repaginatePreservingPosition()
        }
        // 可下载字体下载完成：刷新界面并按新字体重新分页
        .onReceive(NotificationCenter.default.publisher(for: .readerFontDidDownload)) { _ in
            store.objectWillChange.send()
            repaginatePreservingPosition()
        }
        .onChange(of: store.settings.lineSpacing) { _, _ in repaginatePreservingPosition() }
        .onChange(of: store.settings.theme) { _, _ in repaginatePreservingPosition() }
        .onChange(of: store.settings.pageMode) { _, _ in repaginatePreservingPosition() }
        .onChange(of: store.settings.pageAnimation) { _, _ in
            slideOffset = 0
            slideAnimating = false
            refreshAdjacentPages()
        }
        .onChange(of: store.settings.keepScreenOn) { _, _ in applyKeepScreenOn() }
        .onChange(of: showBars) { _, visible in
            if !visible { activePanel = .none }
        }

    }

    // MARK: - 打开 / 关闭动画（淡入淡出，不从下往上滑）

    /// 打开阅读页淡入。呈现带系统滑入动画时（冷启动继续阅读），
    /// 内容先保持透明，等滑入结束再淡入，用户只看到淡入。
    private func fadeInIfNeeded() {
        guard !didFadeIn else { return }
        didFadeIn = true
        let delay: TimeInterval = presentationAnimated ? 0.38 : 0
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            guard !isClosing else { return }
            withAnimation(.easeInOut(duration: 0.2)) {
                contentOpacity = 1
            }
            // 淡入结束后再补相邻章预分页，动画期间不做重活
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
                guard !isClosing else { return }
                fadeInCompleted = true
                refreshAdjacentPages()
                // 再等一小段空闲预热目录覆盖层（构建两千多行列表
                // 并定位当前章），点目录时直接淡入、章节立刻可见
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    guard !isClosing else { return }
                    prewarmTOC()
                }
            }
        }
    }

    /// 关闭阅读页：先淡出，再无动画地 dismiss，不向下滑出。
    private func closeReader() {
        guard !isClosing else { return }
        isClosing = true
        withAnimation(.easeInOut(duration: 0.2)) {
            contentOpacity = 0
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.21) {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                dismiss()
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

    /// 顶栏（香色风格深色）：返回 + 书名 + 书签（点按添加/取消当前章书签）
    private func headerBar(geo: GeometryProxy) -> some View {
        HStack(spacing: 8) {
            Button {
                closeReader()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.body.weight(.semibold))
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
            }
            Text(book?.title ?? "")
                .font(.subheadline)
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(1)
            Spacer(minLength: 8)
            Button {
                toggleBookmark()
            } label: {
                Image(systemName: isCurrentBookmarked ? "bookmark.fill" : "bookmark")
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
            }
            .disabled(currentChapter == nil)
            .opacity(currentChapter == nil ? 0.35 : 1)
            .accessibilityLabel(isCurrentBookmarked ? "取消书签" : "添加书签")
        }
        .frame(width: geo.size.width - 16)
        .foregroundColor(.white)
        .padding(.horizontal, 8)
        .padding(.top, max(effectiveTopInset(geo: geo), 12))
        .padding(.bottom, 6)
        .background(Color.black.opacity(0.85))
    }

    /// 底栏（香色风格深色两行）：
    /// 第一行 上一章 | 章节进度滑杆 | 下一章（拖动显示目标章节名，松手跳转）；
    /// 第二行 目录 / 颜色 / 字体 / 设置 四项等宽按钮：
    /// 「颜色」展开字号/背景/亮度面板，「字体」展开字体选择面板，
    /// 「设置」展开翻页/排版/更多面板，三面板互斥、再点一次收起；
    /// 面板展开时底栏保留、只隐藏滑杆行。
    /// 书签列表在目录弹层的「书签」页签里。
    private func bottomBar(geo: GeometryProxy) -> some View {
        VStack(spacing: 0) {
            if isDraggingChapterSlider, let target = sliderTargetChapter {
                Text(target.title)
                    .font(.caption)
                    .foregroundColor(.white)
                    .lineLimit(1)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(Color.black.opacity(0.75))
                    .clipShape(Capsule())
                    .padding(.bottom, 8)
            }
            if activePanel == .none {
            HStack(spacing: 12) {
                chapterStepButton(title: "上一章", disabled: chapterIndex <= 0) {
                    jumpToChapter(chapterIndex - 1)
                }
                Slider(
                    value: $sliderChapter,
                    in: 0...Double(max(chapters.count - 1, 1)),
                    step: 1
                ) { editing in
                    isDraggingChapterSlider = editing
                    if !editing {
                        jumpToChapter(Int(sliderChapter.rounded()))
                    }
                }
                .disabled(chapters.count <= 1)
                chapterStepButton(
                    title: "下一章",
                    disabled: chapterIndex >= chapters.count - 1
                ) {
                    jumpToChapter(chapterIndex + 1)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 4)
            Divider().background(Color.white.opacity(0.12))
            }
            HStack(spacing: 0) {
                barButton(title: "目录", icon: "list.bullet", disabled: chapters.isEmpty) {
                    openTOC()
                }
                barButton(title: "颜色", icon: "paintpalette", disabled: false) {
                    activePanel = activePanel == .color ? .none : .color
                }
                barButton(title: "字体", icon: "textformat", disabled: false) {
                    activePanel = activePanel == .font ? .none : .font
                }
                barButton(title: "设置", icon: "gearshape", disabled: false) {
                    activePanel = activePanel == .settings ? .none : .settings
                }
            }
            .padding(.top, 6)
            .padding(.bottom, max(effectiveBottomInset(geo: geo), 10))
        }
        .frame(width: geo.size.width)
        .foregroundColor(.white)
        .background(Color.black.opacity(0.85))
    }

    /// 滑杆拖动时指向的目标章节
    private var sliderTargetChapter: Chapter? {
        let index = Int(sliderChapter.rounded())
        return chapters.indices.contains(index) ? chapters[index] : nil
    }

    private func chapterStepButton(
        title: String,
        disabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline)
                .lineLimit(1)
                .fixedSize()
                .frame(minHeight: 40)
                .contentShape(Rectangle())
        }
        .disabled(disabled)
        .opacity(disabled ? 0.35 : 1)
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
                Text(title)
                    .font(.caption2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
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

    /// 左上角章节名字号，与页脚共用同一字号设置
    private var chapterHeaderFontSize: CGFloat {
        min(max(CGFloat(store.settings.footerFontSize), 9), 16)
    }

    /// 左上角章节名文字高度（按字号估算），用于顶部预留计算
    private var chapterHeaderHeight: CGFloat {
        ceil(chapterHeaderFontSize * 1.35)
    }

    /// 左上角章节名距屏幕顶部的默认距离（不含用户偏移）。
    /// 刘海/灵动岛机型顶部安全区较高（≥44），章节名整行下移到
    /// 摄像头模组下方，避免长标题伸到模组底下被挡；
    /// 正文顶部预留由 topTextInset 按此位置兜底，不压正文。
    /// 无刘海/横屏安全区小时贴近屏幕顶边。
    private func chapterHeaderTopPadding(geo: GeometryProxy) -> CGFloat {
        let inset = effectiveTopInset(geo: geo)
        if inset >= 44 {
            return inset - 2
        }
        return max(inset - chapterHeaderHeight - 10, 6)
    }

    /// 章节名用户位置偏移（设置面板「排版」滑杆，夹在滑杆范围内）。
    /// 纯覆盖层 .offset，不进 topTextInset，调节不触发重分页。
    private var chapterHeaderOffsetX: CGFloat {
        min(max(CGFloat(store.settings.chapterHeaderOffsetX), -20), 200)
    }

    private var chapterHeaderOffsetY: CGFloat {
        min(max(CGFloat(store.settings.chapterHeaderOffsetY), -40), 80)
    }

    /// 工具栏隐藏时左上角的当前章节名小字，单行截断。
    /// 翻页/滚动/仿真共用同一覆盖层；currentChapter 随
    /// chapterIndex 更新，滚动跨章时自动跟随。
    private func chapterHeaderBar(geo: GeometryProxy) -> some View {
        VStack {
            HStack(spacing: 12) {
                Text(currentChapter?.title ?? "")
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
            }
            .font(.system(size: chapterHeaderFontSize))
            .foregroundColor(palette.secondary.opacity(0.85))
            .padding(.horizontal, sideMargin)
            .padding(.top, chapterHeaderTopPadding(geo: geo))
            .offset(x: chapterHeaderOffsetX, y: chapterHeaderOffsetY)
            Spacer()
        }
        .allowsHitTesting(false)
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
            Button("返回") { closeReader() }
                .buttonStyle(.bordered)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 翻页模式

    private func pageContent(geo: GeometryProxy) -> some View {
        Group {
            switch store.settings.pageAnimation {
            case .curl:
                curlPageContent(geo: geo)
            case .slide:
                slidePageContent(geo: geo)
            case .none:
                plainPageContent(geo: geo)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// 无动画：直接切换（原有行为）
    private func plainPageContent(geo: GeometryProxy) -> some View {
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
        .gesture(tapGesture(geo: geo))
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

    /// 左右平移：当前页与相邻页并排，拖动跟手，松手按阈值完成或回弹；
    /// 点左右三分之一同样带平移动画。相邻页可跨章。
    private func slidePageContent(geo: GeometryProxy) -> some View {
        let width = geo.size.width
        return ZStack {
            if slideOffset != 0,
               let adjacent = adjacentPageText(direction: slideOffset < 0 ? 1 : -1) {
                ReaderPageTextView(text: adjacent)
                    .frame(width: contentSize.width, height: contentSize.height, alignment: .topLeading)
                    .offset(x: slideOffset + (slideOffset < 0 ? width : -width))
            }
            if pages.indices.contains(pageIndex) {
                ReaderPageTextView(text: pages[pageIndex].text)
                    .frame(width: contentSize.width, height: contentSize.height, alignment: .topLeading)
                    .offset(x: slideOffset)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, sideMargin)
        .padding(.top, topTextInset(geo: geo))
        .contentShape(Rectangle())
        .gesture(tapGesture(geo: geo))
        .simultaneousGesture(
            DragGesture(minimumDistance: 12)
                .onChanged { value in
                    guard !showBars, !slideAnimating else { return }
                    let horizontal = value.translation.width
                    guard abs(horizontal) > abs(value.translation.height) else { return }
                    let direction = horizontal < 0 ? 1 : -1
                    // 到全书首/末页时加阻力，拖不动的感觉
                    let hasAdjacent = adjacentPageText(direction: direction) != nil
                    slideOffset = min(max(horizontal, -width), width) * (hasAdjacent ? 1 : 0.35)
                }
                .onEnded { value in
                    guard !showBars, !slideAnimating, slideOffset != 0 else {
                        slideOffset = 0
                        return
                    }
                    let direction = slideOffset < 0 ? 1 : -1
                    let threshold = min(80, width * 0.18)
                    let predicted = value.predictedEndTranslation.width
                    let shouldTurn = adjacentPageText(direction: direction) != nil
                        && (abs(slideOffset) > threshold
                            || (direction > 0 && predicted < -width * 0.35)
                            || (direction < 0 && predicted > width * 0.35))
                    finishSlide(direction: direction, commit: shouldTurn)
                }
        )
    }

    /// 仿真翻页：UIPageViewController 的 pageCurl 卷页。
    /// 左右点按/拖动由它自己的手势处理；中央三分之一叠一层点按唤出工具栏，
    /// 工具栏显示时整屏点按先收起，避免误翻页。
    private func curlPageContent(geo: GeometryProxy) -> some View {
        ZStack {
            PageCurlView(
                bookID: bookID,
                chapters: chapters,
                chapterIndex: chapterIndex,
                pageIndex: pageIndex,
                contentSize: contentSize,
                sideMargin: sideMargin,
                topInset: topTextInset(geo: geo),
                fontFamily: store.settings.fontFamily,
                fontSize: store.settings.fontSize,
                lineSpacing: store.settings.lineSpacing,
                foreground: UIColor(palette.foreground),
                background: palette.background,
                backgroundImageData: store.settings.useCustomBackground
                    ? store.backgroundImageData : nil,
                backgroundImageOpacity: store.settings.backgroundImageOpacity,
                onPageChanged: { newChapter, newPage in
                    commitCurlPage(chapter: newChapter, page: newPage)
                }
            )
            if showBars {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if activePanel != .none {
                            activePanel = .none
                        } else {
                            showBars = false
                        }
                    }
            } else {
                HStack(spacing: 0) {
                    Color.clear.frame(width: geo.size.width / 3)
                        .allowsHitTesting(false)
                    Color.clear.frame(width: geo.size.width / 3)
                        .contentShape(Rectangle())
                        .onTapGesture { showBars = true }
                    Color.clear.frame(width: geo.size.width / 3)
                        .allowsHitTesting(false)
                }
            }
        }
    }

    private func tapGesture(geo: GeometryProxy) -> some Gesture {
        SpatialTapGesture()
            .onEnded { value in
                handleTap(x: value.location.x, width: geo.size.width)
            }
    }

    private func handleTap(x: CGFloat, width: CGFloat) {
        if activePanel != .none {
            // 面板展开时，点面板外先收起面板（工具栏保持显示）
            activePanel = .none
            return
        }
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
        turnPage(direction: 1)
    }

    private func previousPage() {
        turnPage(direction: -1)
    }

    private func turnPage(direction: Int) {
        guard adjacentPageText(direction: direction) != nil
                || canTurnPage(direction: direction) else { return }
        if store.settings.pageAnimation == .slide {
            guard !slideAnimating else { return }
            finishSlide(direction: direction, commit: true)
        } else {
            commitTurnPage(direction: direction)
        }
    }

    private func canTurnPage(direction: Int) -> Bool {
        if direction > 0 {
            return pageIndex < pages.count - 1 || chapterIndex < chapters.count - 1
        }
        return pageIndex > 0 || chapterIndex > 0
    }

    /// 平移动画收尾：滑出整屏后提交翻页并复位偏移，
    /// 新当前页与滑入的相邻页内容相同，复位不闪烁。
    private func finishSlide(direction: Int, commit: Bool) {
        let width = max(viewportWidth, contentSize.width)
        slideAnimating = true
        withAnimation(.easeInOut(duration: commit ? 0.25 : 0.2)) {
            slideOffset = commit ? -CGFloat(direction) * width : 0
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + (commit ? 0.26 : 0.21)) {
            if commit {
                commitTurnPage(direction: direction)
            }
            slideOffset = 0
            slideAnimating = false
        }
    }

    private func commitTurnPage(direction: Int) {
        if direction > 0 {
            if pageIndex < pages.count - 1 {
                pageIndex += 1
            } else if chapterIndex < chapters.count - 1 {
                pendingPageTarget = .first
                chapterIndex += 1
            }
        } else {
            if pageIndex > 0 {
                pageIndex -= 1
            } else if chapterIndex > 0 {
                pendingPageTarget = .last
                chapterIndex -= 1
            }
        }
    }

    /// 仿真翻页手势完成后同步状态（页码/章节指示、进度随之更新）
    private func commitCurlPage(chapter: Int, page: Int) {
        guard chapters.indices.contains(chapter) else { return }
        if chapter == chapterIndex {
            pageIndex = page
        } else {
            pendingPageTarget = .page(page)
            chapterIndex = chapter
        }
    }

    /// 相邻页文本（可跨章），平移动画拖动时显示；无相邻页返回 nil
    private func adjacentPageText(direction: Int) -> NSAttributedString? {
        if direction > 0 {
            if pages.indices.contains(pageIndex + 1) {
                return pages[pageIndex + 1].text
            }
            if adjacentCacheChapter == chapterIndex {
                return adjacentNextPages.first?.text
            }
            return nil
        }
        if pages.indices.contains(pageIndex - 1) {
            return pages[pageIndex - 1].text
        }
        if adjacentCacheChapter == chapterIndex {
            return adjacentPrevPages.last?.text
        }
        return nil
    }

    /// 预分页相邻章，供平移动画跨章拖动；仅平移动画时计算
    private func refreshAdjacentPages() {
        // 打开淡入期间跳过（两章 CoreText 分页是重活，会掉帧），
        // fadeInIfNeeded 在淡入结束后会补调一次
        guard fadeInCompleted else { return }
        guard store.settings.pageAnimation == .slide,
              isPageMode,
              contentSize.width > 40, contentSize.height > 40,
              chapters.indices.contains(chapterIndex) else {
            adjacentPrevPages = []
            adjacentNextPages = []
            adjacentCacheChapter = -1
            return
        }
        func paginateChapter(_ index: Int) -> [ReaderPage] {
            guard chapters.indices.contains(index) else { return [] }
            let chapter = chapters[index]
            return ReaderPaginator.paginate(
                chapterTitle: chapter.title,
                content: chapter.content,
                fontFamily: store.settings.fontFamily,
                fontSize: store.settings.fontSize,
                lineSpacing: store.settings.lineSpacing,
                foreground: UIColor(palette.foreground),
                size: contentSize
            )
        }
        adjacentPrevPages = paginateChapter(chapterIndex - 1)
        adjacentNextPages = paginateChapter(chapterIndex + 1)
        adjacentCacheChapter = chapterIndex
    }

    // MARK: - 滚动模式

    /// 连续滚动：已加载章节上下相接，滚到接近底部自动接下一章，
    /// 滚到顶部自动接上一章；同时保留的章节数有上限，滚远的释放。
    /// 当前章节由 scrollPosition 锚定的章节 id 决定，
    /// 页脚/顶栏/进度/书签随实际所在章节更新。
    private func scrollContent(geo: GeometryProxy) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if scrollLowerIndex > 0 {
                        Color.clear
                            .frame(height: 1)
                            .onAppear { extendScrollUp(from: scrollLowerIndex) }
                    }
                    ForEach(loadedScrollIndices, id: \.self) { index in
                        scrollChapterSection(index: index)
                            .id(index)
                    }
                    if scrollUpperIndex < chapters.count - 1 {
                        Color.clear
                            .frame(height: 1)
                            .onAppear { extendScrollDown(from: scrollUpperIndex) }
                    }
                }
                // 必须有：没有 scrollTargetLayout，scrollPosition(id:)
                // 的锚定不会随滚动更新，chapterIndex 停在进入时的章，
                // 左上角章节名/目录高亮/进度全都不跟随跨章。
                .scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
            .scrollPosition(id: $scrollPositionID, anchor: .top)
            .contentMargins(.top, topTextInset(geo: geo), for: .scrollContent)
            .contentMargins(.bottom, bottomTextInset(geo: geo) + 8, for: .scrollContent)
            .onAppear {
                resetScrollRange(around: chapterIndex)
                DispatchQueue.main.async {
                    proxy.scrollTo(chapterIndex, anchor: .top)
                }
            }
            .onChange(of: scrollJumpToken) { _, _ in
                DispatchQueue.main.async {
                    proxy.scrollTo(chapterIndex, anchor: .top)
                }
            }
            .onChange(of: scrollPositionID) { _, newID in
                // 滚动跨章：同步当前章节（进度保存走 chapterIndex 的 onChange）
                if let newID, chapters.indices.contains(newID), newID != chapterIndex {
                    chapterIndex = newID
                }
            }
            .simultaneousGesture(
                SpatialTapGesture()
                    .onEnded { value in
                        if activePanel != .none {
                            activePanel = .none
                            return
                        }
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
    }

    private var loadedScrollIndices: [Int] {
        guard !chapters.isEmpty else { return [] }
        let lower = min(max(scrollLowerIndex, 0), chapters.count - 1)
        let upper = min(max(scrollUpperIndex, lower), chapters.count - 1)
        return Array(lower...upper)
    }

    private func scrollChapterSection(index: Int) -> some View {
        let chapter = chapters[index]
        return VStack(alignment: .leading, spacing: 10) {
            Text(chapter.title)
                .font(store.settings.fontFamily.swiftUIFont(size: CGFloat(store.settings.fontSize) + 2, weight: .bold))
                .foregroundColor(palette.foreground)
            Text(ReaderPaginator.indentedText(chapter.content))
                .font(store.settings.fontFamily.swiftUIFont(size: CGFloat(store.settings.fontSize)))
                .lineSpacing(store.settings.lineSpacing)
                .foregroundColor(palette.foreground)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, sideMargin)
        .padding(.top, index > 0 ? 14 : 8)
        .padding(.bottom, 16)
    }

    /// 跳转/进入滚动模式时把加载范围重置到目标章附近
    private func resetScrollRange(around index: Int) {
        guard !chapters.isEmpty else { return }
        let target = min(max(index, 0), chapters.count - 1)
        scrollLowerIndex = max(0, target - 1)
        scrollUpperIndex = min(chapters.count - 1, target + 1)
        scrollPositionID = target
    }

    /// 滚到接近底部：接下一章；超过上限时释放最上面的远处章节
    /// （scrollPosition 锚定当前章，裁剪不跳位）。
    /// 若上方没有可释放的章节（锚定章就是最上面一章），
    /// 本次不扩展，避免哨兵反复触发导致加载/裁剪循环。
    private func extendScrollDown(from upper: Int) {
        guard upper == scrollUpperIndex, upper < chapters.count - 1 else { return }
        let anchor = scrollPositionID ?? chapterIndex
        var newLower = scrollLowerIndex
        let newUpper = upper + 1
        while newUpper - newLower + 1 > maxLoadedScrollChapters, newLower < anchor {
            newLower += 1
        }
        guard newUpper - newLower + 1 <= maxLoadedScrollChapters else { return }
        scrollLowerIndex = newLower
        scrollUpperIndex = newUpper
    }

    /// 滚到顶部：接上一章；超过上限时释放最下面的远处章节，
    /// 下方无可释放时本次不扩展，理由同上。
    private func extendScrollUp(from lower: Int) {
        guard lower == scrollLowerIndex, lower > 0 else { return }
        let anchor = scrollPositionID ?? chapterIndex
        let newLower = lower - 1
        var newUpper = scrollUpperIndex
        while newUpper - newLower + 1 > maxLoadedScrollChapters, newUpper > anchor {
            newUpper -= 1
        }
        guard newUpper - newLower + 1 <= maxLoadedScrollChapters else { return }
        scrollLowerIndex = newLower
        scrollUpperIndex = newUpper
    }

    // MARK: - 分页与尺寸

    private func topTextInset(geo: GeometryProxy) -> CGFloat {
        let base = max(effectiveTopInset(geo: geo), 16) + topMargin
        guard store.settings.showChapterHeader else { return base }
        // 章节名默认落在摄像头模组下方（见 chapterHeaderTopPadding），
        // 预留到其底边之下保证不压正文第一行；用户偏移是纯覆盖层
        // 移动，不参与预留计算，调节位置不触发重分页。
        let headerBottom = chapterHeaderTopPadding(geo: geo) + chapterHeaderHeight + 4
        return max(base, headerBottom)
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
        viewportWidth = geo.size.width
        let width = geo.size.width - sideMargin * 2
        let height = geo.size.height - topTextInset(geo: geo) - bottomTextInset(geo: geo)
        let newSize = CGSize(width: max(width, 0), height: max(height, 0))
        guard abs(newSize.width - contentSize.width) > 0.5
            || abs(newSize.height - contentSize.height) > 0.5 else { return }
        contentSize = newSize
        repaginatePreservingPosition()
    }

    private func repaginatePreservingPosition() {
        // 首次分页（还没页数据）：按待落页码分页，恢复上次阅读的页
        if pages.isEmpty, case .page = pendingPageTarget {
            // 尺寸还没就绪分页失败时保留待落页码，下次尺寸更新再落
            if repaginate(target: pendingPageTarget) {
                pendingPageTarget = .first
            }
            return
        }
        let offset = pages.indices.contains(pageIndex) ? pages[pageIndex].startOffset : 0
        repaginate(preservingOffset: offset)
    }

    @discardableResult
    private func repaginate(target: PageTarget) -> Bool {
        guard let chapter = currentChapter, contentSize.width > 40, contentSize.height > 40 else {
            pages = []
            return false
        }
        pages = ReaderPaginator.paginate(
            chapterTitle: chapter.title,
            content: chapter.content,
            fontFamily: store.settings.fontFamily,
            fontSize: store.settings.fontSize,
            lineSpacing: store.settings.lineSpacing,
            foreground: UIColor(palette.foreground),
            size: contentSize
        )
        switch target {
        case .first:
            pageIndex = 0
        case .last:
            pageIndex = max(0, pages.count - 1)
        case .page(let index):
            pageIndex = min(max(index, 0), max(0, pages.count - 1))
        }
        refreshAdjacentPages()
        return true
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
            fontFamily: store.settings.fontFamily,
            fontSize: store.settings.fontSize,
            lineSpacing: store.settings.lineSpacing,
            foreground: UIColor(palette.foreground),
            size: contentSize
        )
        pages = newPages
        pageIndex = newPages.lastIndex(where: { $0.startOffset <= offset }) ?? 0
        refreshAdjacentPages()
    }

    private func jumpToChapter(_ index: Int) {
        guard chapters.indices.contains(index) else { return }
        if !isPageMode {
            // 滚动模式：重置加载范围到目标章并滚到章首
            resetScrollRange(around: index)
            pendingPageTarget = .first
            chapterIndex = index
            scrollJumpToken += 1
            return
        }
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

    /// 打开目录：列表已预热常驻，这里只刷新数据并改透明度，
    /// 章节立刻可见，不再等动画结束才构建列表。
    private func openTOC() {
        if tocRows.count != chapters.count {
            rebuildTOCRows()
        }
        refreshTOCBookmarks()
        // 还没预热完就点开：同步补建后直接显示（一次性成本）
        tocPrewarmed = true
        activePanel = .none
        tocShowsBookmarks = false
        showingTOC = true
    }

    private func prewarmTOC() {
        guard !chapters.isEmpty else { return }
        if tocRows.count != chapters.count {
            rebuildTOCRows()
        }
        refreshTOCBookmarks()
        tocPrewarmed = true
    }

    private func rebuildTOCRows() {
        tocRows = chapters.map { chapter in
            TOCChapterRow(
                index: chapter.index,
                title: chapter.title,
                numberText: "\(chapter.index + 1)"
            )
        }
        tocRowsVersion += 1
    }

    private func refreshTOCBookmarks() {
        tocBookmarkRows = store.bookmarks(for: bookID).map { bookmark in
            TOCBookmarkRow(
                id: bookmark.id,
                chapterIndex: bookmark.chapterIndex,
                chapterTitle: bookmark.chapterTitle,
                excerpt: bookmark.excerpt
            )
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

// MARK: - 目录 / 书签覆盖层（预热常驻）

/// 预计算的目录行：只带标题与序号文本，不携带章节正文
private struct TOCChapterRow: Identifiable {
    let index: Int
    let title: String
    let numberText: String
    var id: Int { index }
}

private struct TOCBookmarkRow: Identifiable, Equatable {
    let id: UUID
    let chapterIndex: Int
    let chapterTitle: String
    let excerpt: String
}

/// 目录/书签覆盖层：进入阅读页后空闲预热并常驻层级（透明度 0），
/// 打开时只动画容器透明度，列表不重建、章节立刻可见。
/// Equatable 隔离：阅读页翻页/拖动等无关状态变化不重绘本层，
/// 行数据用版本号比较，避免逐行比对两千多行。
private struct TOCOverlayView: View, Equatable {
    let rows: [TOCChapterRow]
    let rowsVersion: Int
    let currentIndex: Int
    let bookmarks: [TOCBookmarkRow]
    // 页签状态传值而非 Binding：Equatable 比较 Binding 的
    // wrappedValue 两边读同一存储恒相等，会吞掉页签切换重绘
    let showsBookmarks: Bool
    let onShowsBookmarksChange: (Bool) -> Void
    let isShowing: Bool
    let onSelectChapter: (Int) -> Void
    let onDeleteBookmark: (UUID) -> Void
    let onClose: () -> Void

    static func == (lhs: TOCOverlayView, rhs: TOCOverlayView) -> Bool {
        lhs.rowsVersion == rhs.rowsVersion
            && lhs.currentIndex == rhs.currentIndex
            && lhs.bookmarks == rhs.bookmarks
            && lhs.showsBookmarks == rhs.showsBookmarks
            && lhs.isShowing == rhs.isShowing
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker(
                    "页签",
                    selection: Binding(
                        get: { showsBookmarks },
                        set: { onShowsBookmarksChange($0) }
                    )
                ) {
                    Text("目录").tag(false)
                    Text("书签").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                // 两页签都常驻，切换只改透明度不重建列表
                ZStack {
                    chapterList
                        .opacity(showsBookmarks ? 0 : 1)
                        .allowsHitTesting(!showsBookmarks)
                    bookmarksList
                        .opacity(showsBookmarks ? 1 : 0)
                        .allowsHitTesting(showsBookmarks)
                }
            }
            .navigationTitle(showsBookmarks ? "书签" : "目录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { onClose() }
                }
            }
        }
    }

    /// 章节列表：固定行高 + 极简行视图 + LazyVStack 只建可见行；
    /// 预热时已定位到当前章，打开时再无动画校准一次，
    /// 不出现先顶部后跳转。
    private var chapterList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(rows) { row in
                        Button {
                            onSelectChapter(row.index)
                        } label: {
                            HStack(spacing: 12) {
                                Text(row.title)
                                    .foregroundColor(
                                        row.index == currentIndex ? .accentColor : .primary
                                    )
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                                Text(row.numberText)
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            .padding(.horizontal, 16)
                            .frame(height: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .id(row.index)
                        .overlay(alignment: .bottom) {
                            Divider().padding(.leading, 16)
                        }
                    }
                }
                .scrollTargetLayout()
            }
            .onAppear { scrollToCurrent(proxy) }
            .onChange(of: isShowing) { _, showing in
                if showing { scrollToCurrent(proxy) }
            }
            .onChange(of: currentIndex) { _, _ in
                // 隐藏期间切章不滚动（避免阅读时无谓布局），
                // 打开时 onChange(isShowing) 统一校准
                if isShowing { scrollToCurrent(proxy) }
            }
        }
    }

    private func scrollToCurrent(_ proxy: ScrollViewProxy) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            proxy.scrollTo(currentIndex, anchor: .center)
        }
    }

    @ViewBuilder
    private var bookmarksList: some View {
        if bookmarks.isEmpty {
            ContentUnavailableView(
                "暂无书签",
                systemImage: "bookmark",
                description: Text("点屏幕中央调出工具栏，再点顶栏右侧的书签图标即可添加。")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List {
                ForEach(bookmarks) { bookmark in
                    Button {
                        onSelectChapter(bookmark.chapterIndex)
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
                            onDeleteBookmark(bookmark.id)
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                    }
                }
            }
        }
    }
}

// MARK: - 仿真翻页（UIPageViewController pageCurl）

/// 单页的 hosting controller，携带自己是哪一章第几页，
/// dataSource 据此给出前后页，delegate 据此回同步状态。
private final class CurlPageHostingController: UIHostingController<CurlPageView> {
    var chapterIndex: Int = 0
    var pageIndex: Int = 0
}

/// 卷页中的单页：不透明背景（卷起时不透出下层）+ 现有单页文本视图，
/// 边距与分页尺寸和其它翻页动画完全一致。
private struct CurlPageView: View {
    var text: NSAttributedString
    var contentSize: CGSize
    var sideMargin: CGFloat
    var topInset: CGFloat
    var background: Color
    var backgroundImageData: Data?
    var backgroundImageOpacity: Double

    var body: some View {
        ZStack(alignment: .topLeading) {
            background
            if let backgroundImageData,
               let image = UIImage(data: backgroundImageData) {
                // 同 ReaderBackgroundView：overlay 承载，避免 scaledToFill
                // 把页面容器撑大、连带工具栏溢出屏幕。
                Color.clear
                    .overlay {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .opacity(backgroundImageOpacity)
                    }
                    .clipped()
            }
            ReaderPageTextView(text: text)
                .frame(width: contentSize.width, height: contentSize.height, alignment: .topLeading)
                .padding(.horizontal, sideMargin)
                .padding(.top, topInset)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .ignoresSafeArea()
    }
}

/// UIPageViewController 包装：pageCurl 过渡，自带左右点按与拖动卷页手势。
/// 分页在 Coordinator 内按需计算并缓存（跨章前后页都可取），
/// 字号/行距/主题/尺寸变化时签名改变，缓存失效并重建当前页。
private struct PageCurlView: UIViewControllerRepresentable {
    var bookID: UUID
    var chapters: [Chapter]
    var chapterIndex: Int
    var pageIndex: Int
    var contentSize: CGSize
    var sideMargin: CGFloat
    var topInset: CGFloat
    var fontFamily: ReaderFontFamily
    var fontSize: Double
    var lineSpacing: Double
    var foreground: UIColor
    var background: Color
    var backgroundImageData: Data?
    var backgroundImageOpacity: Double
    var onPageChanged: (Int, Int) -> Void

    /// 排版参数签名：任一变化都需重新分页
    var layoutSignature: String {
        "\(bookID.uuidString)|\(chapters.count)|\(fontFamily.rawValue)|\(fontSize)|\(lineSpacing)"
            + "|\(Int(contentSize.width))x\(Int(contentSize.height))"
            + "|\(foreground.description)"
            + "|\(backgroundImageData?.count ?? 0)|\(backgroundImageOpacity)"
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIViewController(context: Context) -> UIPageViewController {
        let controller = UIPageViewController(
            transitionStyle: .pageCurl,
            navigationOrientation: .horizontal,
            options: nil
        )
        controller.isDoubleSided = false
        controller.dataSource = context.coordinator
        controller.delegate = context.coordinator
        controller.view.backgroundColor = .clear
        if let page = context.coordinator.makePage(chapter: chapterIndex, page: pageIndex) {
            controller.setViewControllers([page], direction: .forward, animated: false)
        }
        return controller
    }

    func updateUIViewController(_ controller: UIPageViewController, context: Context) {
        let coordinator = context.coordinator
        let signatureChanged = coordinator.layoutSignature != layoutSignature
        coordinator.parent = self
        if signatureChanged {
            coordinator.layoutSignature = layoutSignature
            coordinator.pageCache.removeAll()
        }
        // 卷页手势进行中不干预，等 delegate 回同步后再对齐
        guard !coordinator.isTransitioning else { return }
        let current = controller.viewControllers?.first as? CurlPageHostingController
        if signatureChanged
            || current?.chapterIndex != chapterIndex
            || current?.pageIndex != pageIndex {
            if let page = coordinator.makePage(chapter: chapterIndex, page: pageIndex) {
                controller.setViewControllers([page], direction: .forward, animated: false)
            }
        }
    }

    final class Coordinator: NSObject, UIPageViewControllerDataSource, UIPageViewControllerDelegate {
        var parent: PageCurlView
        var layoutSignature: String
        var pageCache: [Int: [ReaderPage]] = [:]
        var isTransitioning = false

        init(parent: PageCurlView) {
            self.parent = parent
            self.layoutSignature = parent.layoutSignature
        }

        private func pages(forChapter index: Int) -> [ReaderPage] {
            if let cached = pageCache[index] { return cached }
            guard parent.chapters.indices.contains(index),
                  parent.contentSize.width > 40, parent.contentSize.height > 40 else {
                return []
            }
            // 缓存上限：只保留最近用到的几章
            if pageCache.count >= 5 {
                pageCache.removeAll()
            }
            let chapter = parent.chapters[index]
            let pages = ReaderPaginator.paginate(
                chapterTitle: chapter.title,
                content: chapter.content,
                fontFamily: parent.fontFamily,
                fontSize: parent.fontSize,
                lineSpacing: parent.lineSpacing,
                foreground: parent.foreground,
                size: parent.contentSize
            )
            pageCache[index] = pages
            return pages
        }

        func makePage(chapter: Int, page: Int) -> CurlPageHostingController? {
            let chapterPages = pages(forChapter: chapter)
            guard chapterPages.indices.contains(page) else { return nil }
            let hosting = CurlPageHostingController(rootView: CurlPageView(
                text: chapterPages[page].text,
                contentSize: parent.contentSize,
                sideMargin: parent.sideMargin,
                topInset: parent.topInset,
                background: parent.background,
                backgroundImageData: parent.backgroundImageData,
                backgroundImageOpacity: parent.backgroundImageOpacity
            ))
            hosting.chapterIndex = chapter
            hosting.pageIndex = page
            hosting.view.backgroundColor = .clear
            return hosting
        }

        func pageViewController(
            _ pageViewController: UIPageViewController,
            viewControllerBefore viewController: UIViewController
        ) -> UIViewController? {
            guard let current = viewController as? CurlPageHostingController else { return nil }
            if current.pageIndex > 0 {
                return makePage(chapter: current.chapterIndex, page: current.pageIndex - 1)
            }
            let previousChapter = current.chapterIndex - 1
            let previousPages = pages(forChapter: previousChapter)
            guard !previousPages.isEmpty else { return nil }
            return makePage(chapter: previousChapter, page: previousPages.count - 1)
        }

        func pageViewController(
            _ pageViewController: UIPageViewController,
            viewControllerAfter viewController: UIViewController
        ) -> UIViewController? {
            guard let current = viewController as? CurlPageHostingController else { return nil }
            let currentPages = pages(forChapter: current.chapterIndex)
            if current.pageIndex < currentPages.count - 1 {
                return makePage(chapter: current.chapterIndex, page: current.pageIndex + 1)
            }
            let nextChapter = current.chapterIndex + 1
            guard !pages(forChapter: nextChapter).isEmpty else { return nil }
            return makePage(chapter: nextChapter, page: 0)
        }

        func pageViewController(
            _ pageViewController: UIPageViewController,
            willTransitionTo pendingViewControllers: [UIViewController]
        ) {
            isTransitioning = true
        }

        func pageViewController(
            _ pageViewController: UIPageViewController,
            didFinishAnimating finished: Bool,
            previousViewControllers: [UIViewController],
            transitionCompleted completed: Bool
        ) {
            isTransitioning = false
            guard completed,
                  let current = pageViewController.viewControllers?.first
                    as? CurlPageHostingController else { return }
            if current.chapterIndex != parent.chapterIndex
                || current.pageIndex != parent.pageIndex {
                parent.onPageChanged(current.chapterIndex, current.pageIndex)
            }
        }
    }
}
