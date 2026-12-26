import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: LibraryStore
    @State private var showingClearCacheConfirm = false
    @State private var alertMessage: String? = nil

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
                    LabeledContent(
                        "书源",
                        value: "\(store.enabledSourceCount)/\(store.sources.count) 可搜索"
                    )
                    LabeledContent("书签", value: "\(store.bookmarks.count) 个")
                    Button(role: .destructive) {
                        showingClearCacheConfirm = true
                    } label: {
                        Label("清除正文缓存", systemImage: "trash")
                    }
                }

                Section("说明") {
                    Text("书源支持 Legado/阅读格式 JSON（CSS 选择器与 class./id./tag. 规则）。香色 .xbs 加密书源需先转换成 JSON；XPath 与含 JS 的书源暂不支持。")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                    Text("数据保存在本机 Documents 目录，可通过「文件」App 查看与备份。")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }

                Section("关于") {
                    LabeledContent("应用", value: "香色阅读")
                    LabeledContent("版本", value: "1.0")
                    LabeledContent("Bundle ID", value: "com.ink.novelreader")
                }
            }
            .navigationTitle("设置")
            .confirmationDialog(
                "清除全部在线正文缓存？",
                isPresented: $showingClearCacheConfirm,
                titleVisibility: .visible
            ) {
                Button("清除", role: .destructive) {
                    store.clearAllContentCache()
                    alertMessage = "正文缓存已清除，阅读时将重新抓取"
                }
                Button("取消", role: .cancel) {}
            }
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
}
