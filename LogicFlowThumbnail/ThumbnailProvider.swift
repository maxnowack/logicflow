import AppKit
import QuickLookThumbnailing

/// Finder icon of a `.logicflowsession`: the channels' overview. Files too large to read
/// quickly keep the generic document icon.
final class ThumbnailProvider: QLThumbnailProvider {
    override func provideThumbnail(for request: QLFileThumbnailRequest, _ handler: @escaping (QLThumbnailReply?, Error?) -> Void) {
        let url = request.fileURL
        do {
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= SessionPreview.maximumFileSize else {
                handler(nil, CocoaError(.fileReadTooLarge))
                return
            }
            let maximum = request.maximumSize
            let side = min(maximum.width, maximum.height)
            let contextSize = CGSize(width: side, height: side * 0.75)
            let preview = try SessionPreview(data: Data(contentsOf: url), columnCount: max(Int(contextSize.width * request.scale), 1))
            handler(QLThumbnailReply(contextSize: contextSize, currentContextDrawing: {
                SessionPreviewRenderer.drawThumbnail(preview, in: CGRect(origin: .zero, size: contextSize))
                return true
            }), nil)
        } catch {
            handler(nil, error)
        }
    }
}
