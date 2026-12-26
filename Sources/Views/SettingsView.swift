import SwiftUI

/// 设置页：只保留阅读相关设置，全部平铺在一级页面，
/// 阅读器内「设置」是底部面板（ReaderSettingsPanel），设置项与这里一致。
struct SettingsView: View {
    var body: some View {
        NavigationStack {
            ReaderSettingsForm(showResumeOnLaunch: true)
                .navigationTitle("设置")
        }
    }
}
