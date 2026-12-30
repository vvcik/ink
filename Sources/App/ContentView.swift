import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.scenePhase) private var scenePhase
    /// 冷启动自动打开的上次阅读目标
    @State private var resumeTarget: ReaderTarget? = nil
    /// 只在冷启动检查一次：从阅读页返回书架时不再自动跳回去
    @State private var didCheckResume = false

    var body: some View {
        TabView {
            BookshelfView()
                .tabItem {
                    Label("书架", systemImage: "books.vertical")
                }
            SettingsView()
                .tabItem {
                    Label("设置", systemImage: "gearshape")
                }
        }
        .fullScreenCover(item: $resumeTarget) { target in
            ReaderView(
                bookID: target.bookID,
                startChapterIndex: target.chapterIndex,
                startPageIndex: target.pageIndex
            )
        }
        .onAppear {
            guard !didCheckResume else { return }
            didCheckResume = true
            // 启动时自动同步一次（未配置/关了自动同步时内部直接跳过）
            WebDAVSyncManager.shared.autoSyncIfEnabled()
            // 开关关闭、没有阅读记录或书已删除时进书架，不报错
            guard store.settings.resumeOnLaunch,
                  let book = store.lastReadBook else { return }
            resumeTarget = ReaderTarget(
                bookID: book.id,
                chapterIndex: book.lastReadChapterIndex,
                pageIndex: book.lastReadPageIndex
            )
        }
        .onChange(of: scenePhase) { _, phase in
            // 退到后台时同步一次，把最新进度推上去
            if phase == .background {
                WebDAVSyncManager.shared.autoSyncIfEnabled()
            }
        }
    }
}
