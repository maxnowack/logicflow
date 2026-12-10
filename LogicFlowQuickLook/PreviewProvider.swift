import AppKit
import QuickLookUI

/// Space-bar preview of a `.logicflowsession`: title, summary and every channel's overview.
final class PreviewProvider: QLPreviewProvider, QLPreviewingController {
    func providePreview(for request: QLFilePreviewRequest) async throws -> QLPreviewReply {
        let url = request.fileURL
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size <= SessionPreview.maximumFileSize else {
            return QLPreviewReply(dataOfContentType: .plainText, contentSize: CGSize(width: 600, height: 120)) { _ in
                let megabytes = Double(size) / 1_048_576
                return Data("\(url.deletingPathExtension().lastPathComponent)\n\nA LogicFlow capture of \(String(format: "%.0f", megabytes)) MB. Open it in LogicFlow to see the waveform.".utf8)
            }
        }
        let preview = try SessionPreview(data: Data(contentsOf: url), columnCount: SessionPreviewRenderer.previewColumns())
        let contextSize = SessionPreviewRenderer.previewSize(channels: preview.channelNames.count)
        return QLPreviewReply(contextSize: contextSize, isBitmap: true) { context, _ in
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            SessionPreviewRenderer.drawPreview(preview, in: CGRect(origin: .zero, size: contextSize))
            NSGraphicsContext.restoreGraphicsState()
        }
    }
}
