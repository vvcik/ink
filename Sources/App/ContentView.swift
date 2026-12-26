import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var store: LibraryStore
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
            // 开关关闭、没有阅读记录或书已删除时进书架，不报错
            guard store.settings.resumeOnLaunch,
                  let book = store.lastReadBook else { return }
            resumeTarget = ReaderTarget(
                bookID: book.id,
                chapterIndex: book.lastReadChapterIndex,
                pageIndex: book.lastReadPageIndex
            )
        }
    }
}
