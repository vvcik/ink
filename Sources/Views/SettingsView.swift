import SwiftUI

/// 设置界面：只保留「阅读（启动继续上次阅读）/ 屏幕常亮 / 同步」，
/// 同步一级只有自动同步开关与「同步设置」二级入口（导航推入）；
/// 其余阅读设置只在阅读界面底栏的颜色 / 字体 / 设置面板里调整。
/// 从书架左上角齿轮按钮全屏打开：无动画事务呈现 + 本页淡入，
/// 关闭时先淡出再无动画 dismiss，不从下往上滑（与打开图书一致）。
struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var contentOpacity: Double = 0
    @State private var isClosing = false

    var body: some View {
        NavigationStack {
            AppSettingsForm()
                .navigationTitle("设置")
                .toolbar {
                    ToolbarItem(placement: .navigationBarLeading) {
                        Button {
                            closeSettings()
                        } label: {
                            Label("返回", systemImage: "chevron.left")
                        }
                        .accessibilityLabel("返回书架")
                    }
                }
        }
        // 淡入淡出（纯 opacity），呈现背景透明，透出底下书架不闪黑
        .opacity(contentOpacity)
        .allowsHitTesting(contentOpacity == 1)
        .presentationBackground(.clear)
        .onAppear {
            withAnimation(.easeInOut(duration: 0.2)) {
                contentOpacity = 1
            }
        }
    }

    /// 关闭设置：先淡出，再无动画地 dismiss，不向下滑出。
    private func closeSettings() {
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
}
