import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: LibraryStore

    var body: some View {
        NavigationStack {
            List {
                Section("阅读") {
                    NavigationLink {
                        ReaderSettingsForm()
                            .navigationTitle("阅读设置")
                            .navigationBarTitleDisplayMode(.inline)
                    } label: {
                        Label("阅读设置", systemImage: "textformat.size")
                    }
                    LabeledContent("当前背景", value: store.settings.useCustomBackground ? "自定义图片" : store.settings.theme.displayName)
                    LabeledContent("翻页方式", value: store.settings.pageMode.displayName)
                    LabeledContent("字号", value: "\(Int(store.settings.fontSize))")
                    LabeledContent("阅读常亮", value: store.settings.keepScreenOn ? "开" : "关")
                }

                Section("数据") {
                    LabeledContent("书架书籍", value: "\(store.books.count) 本")
                    LabeledContent("书签", value: "\(store.bookmarks.count) 个")
                }

                Section("说明") {
                    Text("在「书架」点「导入小说」选择本地 TXT 文件即可阅读，支持多选导入，UTF-8 / GBK 编码自动识别，章节自动切分；也可以在「文件」App 里用 ink 打开 TXT。阅读时点屏幕中央调出工具栏，翻页模式点左右两侧或滑动翻页。")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                    Text("数据保存在本机 Documents 目录，可通过「文件」App 查看与备份。")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }

                Section("关于") {
                    LabeledContent("应用", value: "ink")
                    LabeledContent("版本", value: "1.0")
                    LabeledContent("Bundle ID", value: "com.ink.novelreader")
                }
            }
            .navigationTitle("设置")
        }
    }
}
