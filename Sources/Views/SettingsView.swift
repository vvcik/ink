import SwiftUI

/// 设置页：只保留阅读相关设置，全部平铺在一级页面，
/// 与阅读器内「设置」共用同一表单组件（额外显示启动继续阅读开关）。
struct SettingsView: View {
    var body: some View {
        NavigationStack {
            ReaderSettingsForm(showResumeOnLaunch: true)
                .navigationTitle("设置")
        }
    }
}
