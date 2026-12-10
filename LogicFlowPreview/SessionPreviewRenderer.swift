import AppKit

/// Draws a `SessionPreview` in the waveform's colors into the current graphics context.
nonisolated enum SessionPreviewRenderer {
    static var background: NSColor { NSColor(calibratedRed: 0.112, green: 0.118, blue: 0.132, alpha: 1) }
    static var waveform: NSColor { NSColor(calibratedRed: 0.494, green: 0.863, blue: 0.784, alpha: 0.92) }
    static var separator: NSColor { NSColor(calibratedWhite: 1, alpha: 0.08) }
    static let labelWidth: CGFloat = 84
    static let headerHeight: CGFloat = 56
    static let laneHeight: CGFloat = 34

    /// The size of a full preview for `channels` lanes, `width` points wide.
    static func previewSize(channels: Int, width: CGFloat = 900) -> CGSize {
        CGSize(width: width, height: headerHeight + CGFloat(max(channels, 1)) * laneHeight + 12)
    }

    /// Columns a preview of `width` points draws.
    static func previewColumns(width: CGFloat = 900) -> Int {
        Int(width - labelWidth - 16)
    }

    /// Title, summary and the named lanes.
    static func drawPreview(_ preview: SessionPreview, in rect: CGRect) {
        background.setFill()
        rect.fill()
        let title = NSAttributedString(string: preview.title, attributes: [
            .font: NSFont.systemFont(ofSize: 15, weight: .semibold),
            .foregroundColor: NSColor.white
        ])
        title.draw(at: CGPoint(x: rect.minX + 16, y: rect.maxY - 28))
        let summary = NSAttributedString(string: preview.summary, attributes: [
            .font: NSFont.systemFont(ofSize: 12),
            .foregroundColor: NSColor(calibratedWhite: 0.92, alpha: 0.6)
        ])
        summary.draw(at: CGPoint(x: rect.minX + 16, y: rect.maxY - 48))

        let labelAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor(calibratedWhite: 0.92, alpha: 0.96)
        ]
        let lanesTop = rect.maxY - headerHeight
        for (channel, name) in preview.channelNames.enumerated() {
            let lane = CGRect(x: rect.minX, y: lanesTop - CGFloat(channel + 1) * laneHeight, width: rect.width, height: laneHeight)
            separator.setStroke()
            NSBezierPath.strokeLine(from: CGPoint(x: lane.minX, y: lane.minY + 0.5), to: CGPoint(x: lane.maxX, y: lane.minY + 0.5))
            let text = NSAttributedString(string: name, attributes: labelAttributes)
            text.draw(at: CGPoint(x: lane.minX + 16, y: lane.midY - text.size().height / 2))
            drawLane(channel: channel, columns: preview.columns,
                     in: CGRect(x: lane.minX + labelWidth, y: lane.minY + 8, width: CGFloat(preview.columns.count), height: lane.height - 16),
                     lineWidth: 1.5)
        }
    }

    /// The lanes alone, filling `rect`; for thumbnails.
    static func drawThumbnail(_ preview: SessionPreview, in rect: CGRect) {
        background.setFill()
        rect.fill()
        let channels = max(preview.channelNames.count, 1)
        let inset = rect.insetBy(dx: rect.width * 0.06, dy: rect.height * 0.08)
        let laneHeight = inset.height / CGFloat(channels)
        for channel in 0..<preview.channelNames.count {
            let top = inset.maxY - CGFloat(channel) * laneHeight
            let lane = CGRect(x: inset.minX, y: top - laneHeight + laneHeight * 0.2, width: inset.width, height: laneHeight * 0.6)
            drawLane(channel: channel, columns: preview.columns, in: lane, lineWidth: max(1, rect.width / 256))
        }
    }

    /// A column with a transition gets a full-height stroke, as in the app's zoomed-out waveform.
    private static func drawLane(channel: Int, columns: [SessionPreview.Column], in rect: CGRect, lineWidth: CGFloat) {
        guard !columns.isEmpty else { return }
        let bit = UInt16(1) << UInt16(channel)
        let step = rect.width / CGFloat(columns.count)
        func y(_ value: UInt16) -> CGFloat { value & bit != 0 ? rect.maxY : rect.minY }
        let path = NSBezierPath()
        var previous: UInt16?
        for (index, column) in columns.enumerated() {
            let x0 = rect.minX + CGFloat(index) * step
            let x1 = x0 + step
            if let previous {
                if (previous ^ column.first) & bit != 0 {
                    path.line(to: CGPoint(x: x0, y: y(previous)))
                    path.line(to: CGPoint(x: x0, y: y(column.first)))
                }
            } else {
                path.move(to: CGPoint(x: x0, y: y(column.first)))
            }
            if column.changes & bit != 0 {
                let mid = (x0 + x1) / 2
                path.line(to: CGPoint(x: mid, y: y(column.first)))
                path.line(to: CGPoint(x: mid, y: y(~column.first)))
                path.line(to: CGPoint(x: mid, y: y(column.last)))
            }
            path.line(to: CGPoint(x: x1, y: y(column.last)))
            previous = column.last
        }
        waveform.setStroke()
        path.lineWidth = lineWidth
        path.stroke()
    }
}
