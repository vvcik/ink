import SwiftUI

/// 设置页：只保留阅读相关设置，全部平铺在一级页面，
/// 阅读器内「设置」是底部面板（ReaderSettingsPanel），设置项与这里一致。
/// 从书架左上角齿轮按钮全屏打开：无动画事务呈现 + 本页淡入，
/// 关闭时先淡出再无动画 dismiss，不从下往上滑（与打开图书一致）。
struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var contentOpacity: Double = 0
    @State private var isClosing = false

    var body: some View {
        NavigationStack {
            ReaderSettingsForm(showResumeOnLaunch: true)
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
