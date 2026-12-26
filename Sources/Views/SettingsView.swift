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
                    LabeledContent("当前背景", value: store.settings.theme.displayName)
                    LabeledContent("当前字体", value: store.settings.fontFamily.displayName)
                    LabeledContent("字号", value: "\(Int(store.settings.fontSize))")
                }

                Section("数据") {
                    LabeledContent("书架书籍", value: "\(store.books.count) 本")
                    LabeledContent("书签", value: "\(store.bookmarks.count) 个")
                }

                Section("说明") {
                    Text("在「书架」点「导入小说」选择本地 TXT 文件即可阅读，支持多选导入，UTF-8 / GBK 编码自动识别，章节自动切分。")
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
