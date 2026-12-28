import SwiftUI
import UIKit
import VisionKit

/// 送る写真を小さくする
enum ClaudePhoto {
    /// 答案の字が読める大きさ(長いほうの辺)。1枚 0.5MB くらいになる
    nonisolated static let maxSide: CGFloat = 2200

    nonisolated static func jpeg(from image: UIImage) -> Data? {
        let side = max(image.size.width, image.size.height) * image.scale
        guard side > 0 else { return nil }
        let ratio = min(1, maxSide / side)
        let size = CGSize(width: (image.size.width * image.scale * ratio).rounded(), height: (image.size.height * image.scale * ratio).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        // 描き直すと、写真の向きが正しくなり、撮った場所などの情報も消える
        return UIGraphicsImageRenderer(size: size, format: format)
            .jpegData(withCompressionQuality: 0.7) { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
    }
}

/// 書類カメラ(紙のふちを見つけて、まっすぐに切り抜く。何枚でも続けて撮れる)
struct ClaudeDocumentCamera: UIViewControllerRepresentable {
    /// 撮り終わったら呼ばれる(やめたとき・失敗したときは空)
    let onFinish: ([Data]) -> Void

    static var isSupported: Bool { VNDocumentCameraViewController.isSupported }

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let camera = VNDocumentCameraViewController()
        camera.delegate = context.coordinator
        return camera
    }

    func updateUIViewController(_ controller: VNDocumentCameraViewController, context: Context) {}

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let onFinish: ([Data]) -> Void
        init(onFinish: @escaping ([Data]) -> Void) { self.onFinish = onFinish }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            // 1枚ずつ小さくする(元の大きさのまま何枚も持つと、メモリが足りなくなる)
            let pages = (0..<min(scan.pageCount, ClaudeInboxRules.maxPhotos)).compactMap { index in
                autoreleasepool { ClaudePhoto.jpeg(from: scan.imageOfPage(at: index)) }
            }
            onFinish(pages)
        }

        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) { onFinish([]) }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) { onFinish([]) }
    }
}
