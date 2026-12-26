import SwiftUI
import UniformTypeIdentifiers
import UIKit

/// 文件选择器（UIDocumentPickerViewController，asCopy 模式）。
///
/// 不用 SwiftUI 的 fileImporter：实测在新系统上选好文件点「打开」后
/// 回调可能不达 / 呈现冲突，用户感知为没反应。document picker 是
/// 系统原生控件，asCopy 会把文件拷贝进 App 沙盒再回调，
/// 后续读取不依赖安全作用域时序，最稳。
struct DocumentPickerView: UIViewControllerRepresentable {
    var contentTypes: [UTType]
    var allowsMultipleSelection: Bool = true
    /// 选好文件（已拷贝进沙盒的 URL 列表）；取消时回调空数组
    var onPick: ([URL]) -> Void

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: contentTypes,
            asCopy: true
        )
        picker.allowsMultipleSelection = allowsMultipleSelection
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(
        _ uiViewController: UIDocumentPickerViewController,
        context: Context
    ) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick)
    }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let onPick: ([URL]) -> Void

        init(onPick: @escaping ([URL]) -> Void) {
            self.onPick = onPick
        }

        func documentPicker(
            _ controller: UIDocumentPickerViewController,
            didPickDocumentsAt urls: [URL]
        ) {
            onPick(urls)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            onPick([])
        }
    }
}
