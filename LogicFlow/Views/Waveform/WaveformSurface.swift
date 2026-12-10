import AppKit
import SwiftUI

struct WaveformSurface: NSViewRepresentable {
    static let laneHeight: CGFloat = 44
    static let rulerHeight: CGFloat = 30

    @ObservedObject var model: AppModel
    let session: CaptureSession
    @Environment(\.undoManager) private var undoManager

    func makeNSView(context: Context) -> WaveformNSView {
        let view = WaveformNSView()
        view.viewportChanged = { start, visible in
            Task { @MainActor in
                model.updateViewport(startSample: start, visibleSampleCount: visible)
            }
        }
        view.cursorDragBegan = {
            Task { @MainActor in
                model.beginCursorDrag()
            }
        }
        view.cursorMoved = { index, sample in
            Task { @MainActor in
                model.updateCursor(at: index, sample: sample)
            }
        }
        view.cursorAddRequested = { sample in
            Task { @MainActor in
                model.addCursor(at: sample)
            }
        }
        view.cursorRemoveRequested = { index in
            Task { @MainActor in
                model.removeCursor(at: index)
            }
        }
        view.selectionChanged = { range in
            Task { @MainActor in
                model.updateSelection(range: range)
            }
        }
        view.zoomToSelectionRequested = {
            Task { @MainActor in
                model.zoomToSelection()
            }
        }
        view.channelSelected = { index in
            Task { @MainActor in
                model.setSelectedChannel(index)
            }
        }
        view.renameChannelRequested = { index in
            Task { @MainActor in
                model.beginRenamingChannel(index)
            }
        }
        view.zoomToFitRequested = {
            Task { @MainActor in
                model.zoomToFit()
            }
        }
        view.verticalScrollChanged = { offset in
            Task { @MainActor in
                model.updateVerticalScrollOffset(offset)
            }
        }
        return view
    }

    func updateNSView(_ nsView: WaveformNSView, context: Context) {
        model.undoManager = undoManager
        nsView.updateSessionIfNeeded(session)
        nsView.setViewport(startSample: model.viewportStartSample, visibleSampleCount: model.visibleSampleCount, fromModel: true)
        nsView.setVerticalScrollOffset(model.verticalScrollOffset, fromModel: true)
        nsView.setSelectedChannelIndex(model.selectedChannelIndex)
        nsView.setSearchHighlights(model.searchHitRanges)
        nsView.revealDecoderLanes(request: model.decoderLaneRevealRequest)
        nsView.setComparison(model.comparison)
        if let request = model.waveformImageRequest {
            nsView.render(request) { request, error in
                model.waveformImageDelivered(request, error: error)
            }
        }
        let increaseContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        nsView.setTheme(increaseContrast ? .highContrast : model.waveformTheme)
    }
}

final class WaveformNSView: NSView {
    private enum ScrollGestureMode {
        case zoom
        case horizontalPan
        case verticalScroll
    }

    /// Per-pixel-column summary shared by all lanes during one draw.
    private struct Bucket {
        let x0: CGFloat
        let x1: CGFloat
        let first: UInt16
        let last: UInt16
        let changes: UInt16
    }

    /// Frequency and duty cycle are only computed exactly; above this many visible samples
    /// the view asks the user to zoom in instead of guessing.
    private static let maximumMeasuredSamples = 8_000_000
    private static let snapDistance: CGFloat = 6

    var session: CaptureSession?
    private(set) var viewportStartSample = 0
    private(set) var visibleSampleCount = 1_024
    var selectedChannelIndex = 0
    var theme: WaveformTheme = .standard

    var viewportChanged: ((Int, Int) -> Void)?
    var cursorDragBegan: (() -> Void)?
    var cursorMoved: ((Int, Int) -> Void)?
    var cursorAddRequested: ((Int) -> Void)?
    var cursorRemoveRequested: ((Int) -> Void)?
    var selectionChanged: ((ClosedRange<Int>?) -> Void)?
    var zoomToSelectionRequested: (() -> Void)?
    var channelSelected: ((Int) -> Void)?
    var renameChannelRequested: ((Int) -> Void)?
    var hoverChanged: ((Int?) -> Void)?
    var zoomToFitRequested: (() -> Void)?
    var verticalScrollChanged: ((CGFloat) -> Void)?

    private var draggingCursorIndex: Int?
    private var rangeSelectionAnchor: Int?
    private var pendingPanSamples: CGFloat = 0
    private var isApplyingModelViewport = false
    private var lastViewportPushTime: CFTimeInterval = 0
    private var currentScrollGestureMode: ScrollGestureMode?
    private var verticalScrollOffset: CGFloat = 0
    private var viewportStartSampleFloat: CGFloat = 0
    private var hoveredSample: Int?
    private var sessionRenderToken: SessionRenderToken?
    private let activityIndex = SampleActivityIndex()
    private var annotationIndex = AnnotationIndex(annotations: [])
    private var annotationIndexSignature: Int?
    private var activityIndexSessionID: UUID?
    private var measurementCache: (key: MeasurementKey, statistics: ChannelEdgeStatistics)?
    private var contextMenuPoint: NSPoint?
    /// Sample spans of the decoded-data search hits, sorted by start.
    private var searchHighlights: [ClosedRange<Int>] = []
    private var decoderLaneRevealRequest = 0
    /// The capture compared with this one: drawn under it, its differences tinted.
    private var comparison: CaptureComparison?
    private let referenceActivityIndex = SampleActivityIndex()
    private var lastImageRequestID: UUID?
    private static let imageLabelWidth: CGFloat = 104

    override var acceptsFirstResponder: Bool { true }
    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        postsFrameChangedNotifications = true
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Waveform")
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func updateSessionIfNeeded(_ session: CaptureSession) {
        let token = SessionRenderToken(session: session)
        guard token != sessionRenderToken else { return }
        self.session = session
        sessionRenderToken = token
        if activityIndexSessionID != session.id {
            activityIndexSessionID = session.id
            activityIndex.update(samples: [])
            measurementCache = nil
        }
        activityIndex.update(samples: session.samples)
        if annotationIndexSignature != token.annotationSignature {
            annotationIndexSignature = token.annotationSignature
            annotationIndex = AnnotationIndex(annotations: session.annotations)
        }
        needsDisplay = true
    }

    /// Scrolls the decoder lanes into view, keeping as many channels above them as fit.
    /// Runs after the current layout pass, so a panel that just opened is accounted for.
    func revealDecoderLanes(request: Int) {
        guard request != decoderLaneRevealRequest else { return }
        decoderLaneRevealRequest = request
        DispatchQueue.main.async { [weak self] in
            guard let self, let session = self.session, !self.annotationIndex.laneTitles.isEmpty else { return }
            let contentHeight = CGFloat(self.laneCount) * WaveformSurface.laneHeight
            let visibleHeight = max(self.bounds.height - WaveformSurface.rulerHeight, 1)
            let firstDecoderLane = CGFloat(session.channelCount) * WaveformSurface.laneHeight
            let lanesFit = max(contentHeight - visibleHeight, 0)
            self.applyVerticalScrollOffset(max(self.verticalScrollOffset, min(lanesFit, firstDecoderLane)))
        }
    }

    func setComparison(_ comparison: CaptureComparison?) {
        guard comparison != self.comparison else { return }
        if comparison?.referenceID != self.comparison?.referenceID {
            referenceActivityIndex.update(samples: [])
            referenceActivityIndex.update(samples: comparison?.reference ?? [])
        }
        self.comparison = comparison
        needsDisplay = true
    }

    /// Renders the lanes with their names as a PNG, once per request, after this update pass.
    func render(_ request: WaveformImageRequest, delivered: @escaping (WaveformImageRequest, Error?) -> Void) {
        guard request.id != lastImageRequestID else { return }
        lastImageRequestID = request.id
        DispatchQueue.main.async { [weak self] in
            guard let self, let png = self.imagePNG(range: request.range) else {
                delivered(request, CocoaError(.fileWriteUnknown))
                return
            }
            do {
                switch request.destination {
                case .pasteboard:
                    let pasteboard = NSPasteboard.general
                    pasteboard.clearContents()
                    pasteboard.setData(png, forType: .png)
                    if let tiff = NSImage(data: png)?.tiffRepresentation {
                        pasteboard.setData(tiff, forType: .tiff)
                    }
                case .file(let url):
                    try png.write(to: url, options: .atomic)
                }
                delivered(request, nil)
            } catch {
                delivered(request, error)
            }
        }
    }

    /// The lanes in view, at the window's scale, with a column of lane names on the left.
    /// With `range`, the image shows those samples instead of the visible ones.
    private func imagePNG(range: Range<Int>?) -> Data? {
        guard let session, bounds.width > 0, bounds.height > 0 else { return nil }
        let saved = (viewportStartSample, visibleSampleCount, viewportStartSampleFloat, hoveredSample)
        if let range, range.count > 1 {
            viewportStartSample = range.lowerBound
            viewportStartSampleFloat = CGFloat(range.lowerBound)
            visibleSampleCount = range.count
        }
        hoveredSample = nil
        defer {
            (viewportStartSample, visibleSampleCount, viewportStartSampleFloat, hoveredSample) = saved
            needsDisplay = true
        }
        guard let waveform = bitmapImageRepForCachingDisplay(in: bounds) else { return nil }
        cacheDisplay(in: bounds, to: waveform)

        let scale = CGFloat(waveform.pixelsWide) / bounds.width
        let size = NSSize(width: Self.imageLabelWidth + bounds.width, height: bounds.height)
        guard let output = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int((size.width * scale).rounded()), pixelsHigh: Int((size.height * scale).rounded()),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ), let bitmapContext = NSGraphicsContext(bitmapImageRep: output) else { return nil }
        output.size = size

        let cgContext = bitmapContext.cgContext
        cgContext.translateBy(x: 0, y: size.height * scale)
        cgContext.scaleBy(x: scale, y: -scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: cgContext, flipped: true)
        defer { NSGraphicsContext.restoreGraphicsState() }

        let palette: any WaveformPalette = theme == .highContrast ? HighContrastPalette() : StandardPalette()
        palette.background.setFill()
        NSRect(origin: .zero, size: size).fill()
        palette.rulerBackground.setFill()
        NSRect(x: 0, y: 0, width: Self.imageLabelWidth, height: WaveformSurface.rulerHeight).fill()

        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11, weight: .medium),
            .foregroundColor: palette.rulerText
        ]
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: NSRect(x: 0, y: WaveformSurface.rulerHeight, width: Self.imageLabelWidth, height: max(size.height - WaveformSurface.rulerHeight, 0))).addClip()
        for lane in 0..<laneCount {
            let rect = laneRect(lane)
            guard rect.maxY > WaveformSurface.rulerHeight, rect.minY < size.height else { continue }
            let isChannel = lane < session.channelCount
            let name = isChannel
                ? (lane < session.channelLabels.count ? session.channelLabels[lane] : "D\(lane)")
                : annotationIndex.laneTitles[lane - session.channelCount]
            if !isChannel {
                palette.decoderLaneBackground.setFill()
                NSRect(x: 0, y: rect.minY, width: Self.imageLabelWidth, height: rect.height).fill()
            }
            let text = NSAttributedString(string: name, attributes: attributes)
            let textSize = text.size()
            text.draw(with: NSRect(x: 10, y: rect.midY - textSize.height / 2, width: Self.imageLabelWidth - 16, height: textSize.height),
                      options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            palette.laneSeparator.setStroke()
            NSBezierPath.strokeLine(from: NSPoint(x: 0, y: rect.maxY - 0.5), to: NSPoint(x: Self.imageLabelWidth, y: rect.maxY - 0.5))
        }
        NSGraphicsContext.restoreGraphicsState()

        let image = NSImage(size: bounds.size)
        image.addRepresentation(waveform)
        image.draw(in: NSRect(x: Self.imageLabelWidth, y: 0, width: bounds.width, height: bounds.height),
                   from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        bitmapContext.flushGraphics()
        return output.representation(using: .png, properties: [:])
    }

    func setSearchHighlights(_ ranges: [ClosedRange<Int>]) {
        guard ranges != searchHighlights else { return }
        searchHighlights = ranges
        needsDisplay = true
    }

    func setSelectedChannelIndex(_ index: Int) {
        guard selectedChannelIndex != index else { return }
        selectedChannelIndex = index
        needsDisplay = true
    }

    func setTheme(_ theme: WaveformTheme) {
        guard self.theme != theme else { return }
        self.theme = theme
        needsDisplay = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        let area = NSTrackingArea(
            rect: bounds,
            options: [.activeAlways, .mouseMoved, .inVisibleRect, .mouseEnteredAndExited],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.acceptsMouseMovedEvents = true
    }

    // MARK: Layout

    private var laneCount: Int {
        guard let session else { return 0 }
        return session.channelCount + annotationIndex.laneTitles.count
    }

    /// Lane rectangle in view coordinates, after vertical scrolling.
    private func laneRect(_ lane: Int) -> NSRect {
        NSRect(
            x: 0,
            y: WaveformSurface.rulerHeight + CGFloat(lane) * WaveformSurface.laneHeight - verticalScrollOffset,
            width: bounds.width,
            height: WaveformSurface.laneHeight
        )
    }

    private func lane(at y: CGFloat) -> Int? {
        guard y > WaveformSurface.rulerHeight else { return nil }
        let lane = Int((y - WaveformSurface.rulerHeight + verticalScrollOffset) / WaveformSurface.laneHeight)
        return (0..<laneCount).contains(lane) ? lane : nil
    }

    private func channel(at y: CGFloat) -> Int? {
        guard let session, let lane = lane(at: y), lane < session.channelCount else { return nil }
        return lane
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let session else {
            NSColor.windowBackgroundColor.setFill()
            dirtyRect.fill()
            return
        }

        let palette: any WaveformPalette = theme == .highContrast ? HighContrastPalette() : StandardPalette()
        palette.background.setFill()
        bounds.fill()

        let visibleRange = viewportRange(totalSamples: session.totalSamples)
        let detailThreshold = max(Int(bounds.width.rounded(.up)) * 4, 256)
        let buckets = visibleRange.count > detailThreshold && !session.samples.isEmpty
            ? makeBuckets(visibleRange: visibleRange, session: session)
            : nil

        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: NSRect(x: 0, y: WaveformSurface.rulerHeight, width: bounds.width, height: max(bounds.height - WaveformSurface.rulerHeight, 0))).addClip()

        for channel in 0..<session.channelCount where !session.samples.isEmpty {
            drawLane(channel: channel, rect: laneRect(channel), palette: palette, session: session, visibleRange: visibleRange, buckets: buckets)
        }

        for offset in annotationIndex.laneTitles.indices {
            drawDecoderLane(lane: offset, rect: laneRect(session.channelCount + offset), palette: palette, session: session)
        }
        drawSearchHighlights(session: session, visibleRange: visibleRange)

        if let selection = session.selectedRange {
            let startX = xPosition(for: selection.lowerBound, totalWidth: bounds.width)
            let endX = xPosition(for: selection.upperBound, totalWidth: bounds.width)
            palette.selection.setFill()
            NSBezierPath(rect: NSRect(x: min(startX, endX), y: WaveformSurface.rulerHeight, width: max(abs(endX - startX), 1), height: bounds.height - WaveformSurface.rulerHeight)).fill()
        }

        NSGraphicsContext.restoreGraphicsState()

        palette.frameStroke.setStroke()
        NSBezierPath(rect: bounds.insetBy(dx: 0.5, dy: 0.5)).stroke()

        drawRuler(in: bounds, palette: palette, session: session)

        if let selection = session.selectedRange, selection.count > 1 {
            drawSelectionBadge(selection, palette: palette, session: session)
        }

        if let trigger = session.displayedTriggerSampleIndex {
            drawMarker(sample: trigger, color: palette.trigger, label: "TRG", detail: nil)
        }

        if let hoveredSample {
            drawMarker(
                sample: hoveredSample,
                color: palette.rulerText.withAlphaComponent(0.55),
                label: "t \(humanizedTimeLabel(forSamples: hoveredSample, session: session))",
                detail: nil
            )
        }

        let cursorMeasurementDetails = cursorMeasurementDetails(session: session)

        for (index, cursor) in session.cursorSamples.enumerated() {
            let detail = cursorMeasurementDetails[index]
            drawMarker(sample: cursor, color: index.isMultiple(of: 2) ? palette.cursorA : palette.cursorB, label: "C\(index + 1)", detail: detail)
        }

        if session.channelCount > 0, selectedChannelIndex < session.channelCount, !session.samples.isEmpty {
            drawChannelMeasurement(channel: selectedChannelIndex, rect: laneRect(selectedChannelIndex), visibleRange: visibleRange, palette: palette, session: session)
        }
    }

    private func makeBuckets(visibleRange: Range<Int>, session: CaptureSession) -> [Bucket] {
        makeBuckets(visibleRange: visibleRange, samples: session.samples, index: activityIndex, shift: 0)
    }

    /// Buckets of `samples`, whose sample `i - shift` lines up with displayed sample `i`.
    /// Columns outside `samples` are left out.
    private func makeBuckets(visibleRange: Range<Int>, samples: [UInt16], index: SampleActivityIndex, shift: Int) -> [Bucket] {
        let bucketCount = max(Int(bounds.width.rounded(.up)), 1)
        var buckets: [Bucket] = []
        buckets.reserveCapacity(bucketCount)

        for bucket in 0..<bucketCount {
            let displayedStart = visibleRange.lowerBound + (bucket * visibleRange.count) / bucketCount
            guard displayedStart < visibleRange.upperBound else { break }
            let displayedEnd = min(max(visibleRange.lowerBound + ((bucket + 1) * visibleRange.count) / bucketCount, displayedStart + 1), visibleRange.upperBound)
            let start = max(displayedStart - shift, 0)
            let end = min(displayedEnd - shift, samples.count)
            guard start < end else { continue }
            buckets.append(Bucket(
                x0: CGFloat(bucket),
                x1: min(CGFloat(bucket + 1), bounds.width),
                first: samples[start],
                last: samples[end - 1],
                changes: index.changes(in: start..<end, samples: samples)
            ))
        }
        return buckets
    }

    private func drawLane(channel: Int, rect: NSRect, palette: WaveformPalette, session: CaptureSession, visibleRange: Range<Int>, buckets: [Bucket]?) {
        guard rect.maxY >= WaveformSurface.rulerHeight, rect.minY <= bounds.height else { return }

        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: rect).addClip()

        defer {
            NSGraphicsContext.restoreGraphicsState()
        }

        if channel == selectedChannelIndex {
            palette.selectedLane.setFill()
            NSBezierPath(rect: rect).fill()
        }

        palette.laneSeparator.setStroke()
        NSBezierPath.strokeLine(
            from: NSPoint(x: rect.minX, y: rect.maxY - 0.5),
            to: NSPoint(x: rect.maxX, y: rect.maxY - 0.5)
        )

        let highY = rect.minY + 10
        let lowY = rect.maxY - 10

        if let comparison, comparison.channelMask & (1 << UInt16(channel)) != 0 {
            drawDifferences(channel: channel, rect: rect, comparison: comparison, visibleRange: visibleRange, palette: palette)
            if buckets != nil {
                let reference = makeBuckets(visibleRange: visibleRange, samples: comparison.reference, index: referenceActivityIndex, shift: comparison.shift)
                drawCompressedLane(channel: channel, highY: highY, lowY: lowY, buckets: reference, color: palette.reference, lineWidth: 1.5)
            } else {
                drawDetailedLane(channel: channel, highY: highY, lowY: lowY, visibleRange: visibleRange, samples: comparison.reference,
                                 shift: comparison.shift, color: palette.reference, lineWidth: 1.5)
            }
        }

        if let buckets {
            drawCompressedLane(channel: channel, highY: highY, lowY: lowY, buckets: buckets, color: palette.waveform, lineWidth: 2)
        } else {
            drawDetailedLane(channel: channel, highY: highY, lowY: lowY, visibleRange: visibleRange, samples: session.samples,
                             shift: 0, color: palette.waveform, lineWidth: 2)
        }
    }

    /// Tints the runs where this channel differs from the compared capture; a run narrower
    /// than a point stays visible.
    private func drawDifferences(channel: Int, rect: NSRect, comparison: CaptureComparison, visibleRange: Range<Int>, palette: WaveformPalette) {
        let bit = UInt16(1) << UInt16(channel)
        let runs = comparison.differences
        var low = 0, high = runs.count
        while low < high {
            let mid = (low + high) / 2
            if runs[mid].range.upperBound <= visibleRange.lowerBound { low = mid + 1 } else { high = mid }
        }
        palette.difference.setFill()
        var lastMaxX = -CGFloat.infinity
        var index = low
        while index < runs.count, runs[index].range.lowerBound < visibleRange.upperBound {
            let run = runs[index]
            index += 1
            guard run.channels & bit != 0 else { continue }
            let startX = xPosition(for: run.range.lowerBound, totalWidth: bounds.width)
            let endX = max(xPosition(for: run.range.upperBound, totalWidth: bounds.width), startX + 2)
            guard endX > lastMaxX + 0.5 else { continue }
            let x = max(startX, lastMaxX)
            NSBezierPath(rect: NSRect(x: x, y: rect.minY + 2, width: endX - x, height: rect.height - 4)).fill()
            lastMaxX = endX
        }
    }

    /// Draws `samples`, whose sample `i - shift` lines up with displayed sample `i`, sample by sample.
    private func drawDetailedLane(channel: Int, highY: CGFloat, lowY: CGFloat, visibleRange: Range<Int>, samples: [UInt16], shift: Int, color: NSColor, lineWidth: CGFloat) {
        let lower = max(visibleRange.lowerBound - shift, 0)
        let upper = min(visibleRange.upperBound - shift, samples.count)
        guard lower < upper else { return }
        let path = NSBezierPath()
        var iterator = lower
        let initialValue = ((samples[iterator] >> channel) & 1) == 1
        path.move(to: NSPoint(x: xPosition(for: iterator + shift, totalWidth: bounds.width), y: initialValue ? highY : lowY))

        var currentValue = initialValue
        while iterator < upper - 1 {
            let nextIndex = iterator + 1
            let nextValue = ((samples[nextIndex] >> channel) & 1) == 1

            if nextValue != currentValue {
                let transitionX = xPosition(for: nextIndex + shift, totalWidth: bounds.width)
                path.line(to: NSPoint(x: transitionX, y: currentValue ? highY : lowY))
                path.line(to: NSPoint(x: transitionX, y: nextValue ? highY : lowY))
                currentValue = nextValue
            }

            iterator = nextIndex
        }

        let endX = xPosition(for: upper + shift, totalWidth: bounds.width)
        path.line(to: NSPoint(x: endX, y: currentValue ? highY : lowY))

        color.setStroke()
        path.lineWidth = lineWidth
        path.stroke()
    }

    /// Zoomed-out drawing. A column whose bucket contains any transition on this channel
    /// gets a full-height stroke, so fast signals show as a solid band rather than as a
    /// slower signal that is not there.
    private func drawCompressedLane(channel: Int, highY: CGFloat, lowY: CGFloat, buckets: [Bucket], color: NSColor, lineWidth: CGFloat) {
        let bit = UInt16(1) << UInt16(channel)
        let path = NSBezierPath()
        var previousLast: Bool?

        func y(_ value: Bool) -> CGFloat { value ? highY : lowY }

        for bucket in buckets {
            let first = bucket.first & bit != 0
            let last = bucket.last & bit != 0

            if let previousLast {
                if previousLast != first {
                    path.line(to: NSPoint(x: bucket.x0, y: y(previousLast)))
                    path.line(to: NSPoint(x: bucket.x0, y: y(first)))
                }
            } else {
                path.move(to: NSPoint(x: bucket.x0, y: y(first)))
            }

            if bucket.changes & bit != 0 {
                let transitionX = (bucket.x0 + bucket.x1) * 0.5
                path.line(to: NSPoint(x: transitionX, y: y(first)))
                path.line(to: NSPoint(x: transitionX, y: y(!first)))
                path.line(to: NSPoint(x: transitionX, y: y(last)))
            }

            path.line(to: NSPoint(x: bucket.x1, y: y(last)))
            previousLast = last
        }

        color.setStroke()
        path.lineWidth = lineWidth
        path.stroke()
    }

    /// Marks search hits across the decoder lanes; a hit narrower than a point stays visible.
    private func drawSearchHighlights(session: CaptureSession, visibleRange: Range<Int>) {
        guard !searchHighlights.isEmpty, !annotationIndex.laneTitles.isEmpty else { return }
        let top = laneRect(session.channelCount).minY
        let bottom = laneRect(session.channelCount + annotationIndex.laneTitles.count - 1).maxY
        guard bottom > WaveformSurface.rulerHeight else { return }
        // Hits are sorted by start; skip the ones that end before the view.
        var low = 0, high = searchHighlights.count
        while low < high {
            let mid = (low + high) / 2
            if searchHighlights[mid].lowerBound < visibleRange.lowerBound { low = mid + 1 } else { high = mid }
        }
        var index = max(low - 1, 0)
        while index > 0, searchHighlights[index - 1].upperBound >= visibleRange.lowerBound { index -= 1 }
        NSColor.systemYellow.withAlphaComponent(0.28).setFill()
        NSColor.systemYellow.withAlphaComponent(0.9).setStroke()
        while index < searchHighlights.count, searchHighlights[index].lowerBound < visibleRange.upperBound {
            let hit = searchHighlights[index]
            index += 1
            guard hit.upperBound >= visibleRange.lowerBound else { continue }
            let startX = xPosition(for: hit.lowerBound, totalWidth: bounds.width)
            let endX = xPosition(for: hit.upperBound, totalWidth: bounds.width)
            let rect = NSRect(x: startX, y: top, width: max(endX - startX, 2), height: bottom - top)
            NSBezierPath(rect: rect).fill()
            let outline = NSBezierPath(rect: rect.insetBy(dx: 0.5, dy: 0.5))
            outline.lineWidth = 1
            outline.stroke()
        }
    }

    private func drawDecoderLane(lane: Int, rect: NSRect, palette: WaveformPalette, session: CaptureSession) {
        guard rect.maxY >= WaveformSurface.rulerHeight, rect.minY <= bounds.height else { return }

        palette.decoderLaneBackground.setFill()
        NSBezierPath(rect: rect).fill()
        palette.laneSeparator.setStroke()
        NSBezierPath.strokeLine(from: NSPoint(x: rect.minX, y: rect.maxY - 0.5), to: NSPoint(x: rect.maxX, y: rect.maxY - 0.5))

        let visibleRange = viewportRange(totalSamples: session.totalSamples)
        let annotations = annotationIndex.annotations(inLane: lane, overlapping: visibleRange)

        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .semibold),
            .foregroundColor: palette.annotationText
        ]

        // Events closer than a few points merge into one bar: zoomed out, a decode can put
        // thousands of events on one pixel column, and drawing each would only cost time.
        var run: (box: NSRect, count: Int, annotation: DecoderAnnotation)?
        func flush() {
            guard let current = run else { return }
            palette.annotationFill.setFill()
            NSBezierPath(roundedRect: current.box, xRadius: 4, yRadius: 4).fill()
            palette.annotationStroke.setStroke()
            let outline = NSBezierPath(roundedRect: current.box.insetBy(dx: 0.5, dy: 0.5), xRadius: 4, yRadius: 4)
            outline.lineWidth = 1
            outline.stroke()
            if current.count == 1 {
                drawAnnotationText(current.annotation, in: current.box, attributes: attributes)
            }
            run = nil
        }

        for annotation in annotations {
            let startX = xPosition(for: annotation.startSample, totalWidth: bounds.width)
            let endX = xPosition(for: max(annotation.endSample, annotation.startSample + 1), totalWidth: bounds.width)
            let box = NSRect(x: startX, y: rect.minY + 8, width: max(endX - startX, 3), height: rect.height - 16)
            if let current = run, box.minX <= current.box.maxX + 2, box.width < 6 || current.box.width < 6 {
                run = (current.box.union(box), current.count + 1, current.annotation)
            } else {
                flush()
                run = (box, 1, annotation)
            }
        }
        flush()
    }

    /// Draws the longest of the decoder's texts that fits the box.
    private func drawAnnotationText(_ annotation: DecoderAnnotation, in box: NSRect, attributes: [NSAttributedString.Key: Any]) {
        for text in [annotation.title] + (annotation.alternateTitles ?? []) {
            let size = text.size(withAttributes: attributes)
            if box.width >= size.width + 8 {
                text.draw(at: NSPoint(x: box.midX - size.width / 2, y: box.midY - size.height / 2), withAttributes: attributes)
                return
            }
        }
    }

    private func drawRuler(in rect: NSRect, palette: WaveformPalette, session: CaptureSession) {
        palette.rulerBackground.setFill()
        NSBezierPath(rect: NSRect(x: 0, y: 0, width: rect.width, height: WaveformSurface.rulerHeight)).fill()
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center

        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 10, weight: .regular),
            .foregroundColor: palette.rulerText,
            .paragraphStyle: paragraph
        ]

        let visibleDuration = Double(max(visibleSampleCount, 1)) / Double(max(session.sampleRateHz, 1))
        let startTime = Double(viewportStartSampleFloat) / Double(max(session.sampleRateHz, 1))
        let tickSpacing = niceTickStep(for: visibleDuration, targetTickCount: max(Int(rect.width / 90), 4))
        let firstTick = floor(startTime / tickSpacing) * tickSpacing
        var tickTime = firstTick

        while tickTime <= startTime + visibleDuration + tickSpacing {
            let x = CGFloat((tickTime - startTime) / visibleDuration) * rect.width
            if x < -1 || x > rect.width + 1 {
                tickTime += tickSpacing
                continue
            }

            palette.grid.setStroke()
            NSBezierPath.strokeLine(from: NSPoint(x: x, y: 0), to: NSPoint(x: x, y: rect.height))
            let label = humanizedTimeLabel(for: tickTime)
            let labelX = min(max(x - 40, 4), rect.width - 84)
            label.draw(in: NSRect(x: labelX, y: 8, width: 80, height: 12), withAttributes: attributes)
            tickTime += tickSpacing
        }
    }

    /// Frequency and duty cycle of the selected channel over the visible range,
    /// shown at the right end of its lane.
    private func drawChannelMeasurement(channel: Int, rect: NSRect, visibleRange: Range<Int>, palette: WaveformPalette, session: CaptureSession) {
        guard rect.minY >= WaveformSurface.rulerHeight - 1, rect.maxY <= bounds.height + 1 else { return }

        let text: String
        if visibleRange.count > Self.maximumMeasuredSamples {
            text = "Zoom in to measure"
        } else {
            let statistics = measurement(channel: channel, range: visibleRange, session: session)
            if let frequency = statistics.frequency(sampleRateHz: session.sampleRateHz) {
                text = "\(AppModel.frequencyText(hertz: frequency)) · \(Int((statistics.dutyCycle * 100).rounded())) % high"
            } else if statistics.risingEdges + statistics.fallingEdges == 0 {
                text = statistics.highSamples > 0 ? "Steady high" : "Steady low"
            } else {
                text = "\(statistics.risingEdges + statistics.fallingEdges) edge\(statistics.risingEdges + statistics.fallingEdges == 1 ? "" : "s")"
            }
        }

        let attributes = hoverTextAttributes(color: palette.rulerText)
        let size = text.size(withAttributes: attributes)
        let origin = NSPoint(x: bounds.width - size.width - 14, y: rect.minY + 3)
        palette.background.withAlphaComponent(0.85).setFill()
        NSBezierPath(roundedRect: NSRect(x: origin.x - 4, y: origin.y - 1, width: size.width + 8, height: 15), xRadius: 4, yRadius: 4).fill()
        text.draw(at: origin, withAttributes: attributes)
    }

    private func measurement(channel: Int, range: Range<Int>, session: CaptureSession) -> ChannelEdgeStatistics {
        let key = MeasurementKey(sessionID: session.id, totalSamples: session.totalSamples, channel: channel, range: range)
        if let cache = measurementCache, cache.key == key {
            return cache.statistics
        }
        let statistics = ChannelEdgeStatistics.measure(samples: session.samples, channel: channel, range: range)
        measurementCache = (key, statistics)
        return statistics
    }

    private func drawSelectionBadge(_ selection: ClosedRange<Int>, palette: WaveformPalette, session: CaptureSession) {
        let startX = xPosition(for: selection.lowerBound, totalWidth: bounds.width)
        let endX = xPosition(for: selection.upperBound, totalWidth: bounds.width)
        let seconds = Double(selection.upperBound - selection.lowerBound) / Double(max(session.sampleRateHz, 1))
        let text = "Δ \(humanizedTimeLabel(for: seconds)) · \(AppModel.frequencyText(hertz: 1 / max(seconds, 1e-12)))"
        let attributes = hoverTextAttributes(color: palette.rulerText)
        let size = text.size(withAttributes: attributes)
        let x = min(max((startX + endX) / 2 - size.width / 2, 4), bounds.width - size.width - 8)
        drawMarkerBadge(text, at: NSPoint(x: x, y: WaveformSurface.rulerHeight + 4), color: palette.rulerText, attributes: attributes)
    }

    private func drawMarker(sample: Int, color: NSColor, label: String, detail: (left: String?, right: String?)?) {
        let x = xPosition(for: sample, totalWidth: bounds.width)
        color.setStroke()
        let path = NSBezierPath()
        path.move(to: NSPoint(x: x, y: 0))
        path.line(to: NSPoint(x: x, y: bounds.height))
        path.lineWidth = 1.5
        path.stroke()

        color.withAlphaComponent(0.14).setFill()
        NSBezierPath(roundedRect: NSRect(x: x - 1.5, y: 0, width: 3, height: bounds.height), xRadius: 1.5, yRadius: 1.5).fill()

        let attributes = markerTextAttributes(color: color)
        drawMarkerBadge(label, at: NSPoint(x: x + 6, y: 6), color: color, attributes: attributes)

        let detailAttributes = hoverTextAttributes(color: color)

        if let left = detail?.left {
            let leftSize = left.size(withAttributes: detailAttributes)
            drawMarkerBadge(
                left,
                at: NSPoint(x: x - leftSize.width - 16, y: 21),
                color: color,
                attributes: detailAttributes
            )
        }

        if let right = detail?.right {
            drawMarkerBadge(right, at: NSPoint(x: x + 6, y: 21), color: color, attributes: detailAttributes)
        }
    }

    // MARK: Mouse and keyboard

    override func scrollWheel(with event: NSEvent) {
        guard let session else { return }
        let point = convert(event.locationInWindow, from: nil)
        updateScrollGestureMode(for: event)

        switch currentScrollGestureMode ?? scrollGestureMode(for: event) {
        case .zoom:
            let delta = event.scrollingDeltaY
            let factor: CGFloat = delta > 0 ? 0.92 : 1.087
            zoom(by: factor, anchoredAtX: point.x, session: session)
        case .horizontalPan:
            let panDelta = adjustedPanDelta(from: event.scrollingDeltaX, event: event)
            let samplesPerPoint = CGFloat(max(visibleSampleCount, 1)) / max(bounds.width, 1)
            let delta = panDelta * samplesPerPoint
            applyViewport(startSampleFloat: viewportStartSampleFloat + delta, visibleSampleCount: visibleSampleCount, pushToModel: true)
        case .verticalScroll:
            let dominantDelta = abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX) ? event.scrollingDeltaY : event.scrollingDeltaX
            let adjustedDelta = adjustedPanDelta(from: dominantDelta, event: event)
            applyVerticalScrollOffset(verticalScrollOffset + adjustedDelta)
        }

        resetScrollGestureModeIfNeeded(for: event)
    }

    override func magnify(with event: NSEvent) {
        guard let session else { return }
        let point = convert(event.locationInWindow, from: nil)
        let factor = max(0.5, min(1.5, 1 - event.magnification))
        zoom(by: factor, anchoredAtX: point.x, session: session)
    }

    override func mouseMoved(with event: NSEvent) {
        guard let session else { return }
        let point = convert(event.locationInWindow, from: nil)
        hoveredSample = sampleIndex(for: point.x, session: session)
        hoverChanged?(hoveredSample)
        updateCursorShape(at: point, session: session)
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        guard let session else { return }
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)

        if event.clickCount == 2 {
            if nearestCursorIndex(to: point.x, session: session) == nil {
                zoomToFitRequested?()
            }
            return
        }

        if let cursorIndex = nearestCursorIndex(to: point.x, session: session) {
            draggingCursorIndex = cursorIndex
            cursorDragBegan?()
            return
        }

        if event.modifierFlags.contains(.shift) {
            rangeSelectionAnchor = sampleIndex(for: point.x, session: session)
            selectionChanged?(nil)
            return
        }

        if let channel = channel(at: point.y) {
            channelSelected?(channel)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let session else { return }
        let point = convert(event.locationInWindow, from: nil)
        let sample = sampleIndex(for: point.x, session: session)

        if let cursorIndex = draggingCursorIndex {
            let snapped = event.modifierFlags.contains(.option) ? sample : snappedSample(sample, session: session)
            cursorMoved?(cursorIndex, snapped)
            return
        }

        if let anchor = rangeSelectionAnchor {
            selectionChanged?(min(anchor, sample)...max(anchor, sample))
        }
    }

    override func mouseUp(with event: NSEvent) {
        _ = event
        draggingCursorIndex = nil
        rangeSelectionAnchor = nil
    }

    override func mouseExited(with event: NSEvent) {
        _ = event
        hoveredSample = nil
        hoverChanged?(nil)
        NSCursor.arrow.set()
        needsDisplay = true
    }

    override func keyDown(with event: NSEvent) {
        switch event.charactersIgnoringModifiers {
        case "+", "=":
            if let session {
                zoom(by: 0.5, anchoredAtX: bounds.midX, session: session)
            }
        case "-":
            if let session {
                zoom(by: 2.0, anchoredAtX: bounds.midX, session: session)
            }
        case "f", "0":
            zoomToFitRequested?()
        default:
            super.keyDown(with: event)
        }
    }

    /// Snaps a dragged cursor to the nearest edge of the selected channel. Hold Option to place freely.
    private func snappedSample(_ sample: Int, session: CaptureSession) -> Int {
        let samplesPerPoint = CGFloat(max(visibleSampleCount, 1)) / max(bounds.width, 1)
        let radius = Int((Self.snapDistance * samplesPerPoint).rounded(.up))
        guard radius > 0, radius <= 200_000, selectedChannelIndex < session.channelCount else { return sample }
        return ChannelEdgeStatistics.nearestEdge(samples: session.samples, channel: selectedChannelIndex, around: sample, radius: radius) ?? sample
    }

    private func updateCursorShape(at point: NSPoint, session: CaptureSession) {
        if draggingCursorIndex != nil || nearestCursorIndex(to: point.x, session: session) != nil {
            NSCursor.resizeLeftRight.set()
        } else {
            NSCursor.arrow.set()
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let session else { return nil }
        let point = convert(event.locationInWindow, from: nil)
        contextMenuPoint = point
        let menu = NSMenu(title: "Waveform")

        if let cursorIndex = nearestCursorIndex(to: point.x, session: session) {
            menu.addItem(item("Remove Cursor C\(cursorIndex + 1)", #selector(contextRemoveCursor(_:)), tag: cursorIndex))
        } else {
            menu.addItem(item("Add Cursor Here", #selector(contextAddCursor(_:))))
        }

        if session.selectedRange != nil {
            menu.addItem(item("Zoom to Selection", #selector(contextZoomToSelection(_:))))
            menu.addItem(item("Clear Selection", #selector(contextClearSelection(_:))))
        }
        menu.addItem(item("Zoom to Fit", #selector(contextZoomToFit(_:))))

        if let channel = channel(at: point.y) {
            menu.addItem(.separator())
            menu.addItem(item("Rename \(session.channelLabels[safe: channel] ?? "D\(channel)")…", #selector(contextRenameChannel(_:)), tag: channel))
        }

        return menu
    }

    private func item(_ title: String, _ action: Selector, tag: Int = 0) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.tag = tag
        return item
    }

    @objc private func contextAddCursor(_ sender: NSMenuItem) {
        guard let session, let point = contextMenuPoint else { return }
        cursorAddRequested?(snappedSample(sampleIndex(for: point.x, session: session), session: session))
    }

    @objc private func contextRemoveCursor(_ sender: NSMenuItem) {
        cursorRemoveRequested?(sender.tag)
    }

    @objc private func contextZoomToSelection(_ sender: NSMenuItem) {
        zoomToSelectionRequested?()
    }

    @objc private func contextClearSelection(_ sender: NSMenuItem) {
        selectionChanged?(nil)
    }

    @objc private func contextZoomToFit(_ sender: NSMenuItem) {
        zoomToFitRequested?()
    }

    @objc private func contextRenameChannel(_ sender: NSMenuItem) {
        renameChannelRequested?(sender.tag)
    }

    // MARK: Accessibility

    override func accessibilityChildren() -> [Any]? {
        guard let session, !session.samples.isEmpty else { return [] }
        let visibleRange = viewportRange(totalSamples: session.totalSamples)
        var elements: [NSAccessibilityElement] = []

        for channel in 0..<session.channelCount {
            let rect = laneRect(channel)
            guard rect.maxY > WaveformSurface.rulerHeight, rect.minY < bounds.height else { continue }
            let name = session.channelLabels[safe: channel] ?? "D\(channel)"
            var description = name
            if visibleRange.count <= Self.maximumMeasuredSamples {
                let statistics = ChannelEdgeStatistics.measure(samples: session.samples, channel: channel, range: visibleRange)
                let edges = statistics.risingEdges + statistics.fallingEdges
                if let frequency = statistics.frequency(sampleRateHz: session.sampleRateHz) {
                    description += ", \(AppModel.frequencyText(hertz: frequency)), \(Int((statistics.dutyCycle * 100).rounded())) percent high"
                } else if edges == 0 {
                    description += statistics.highSamples > 0 ? ", steady high" : ", steady low"
                } else {
                    description += ", \(edges) edges in view"
                }
            }
            if channel == selectedChannelIndex {
                description += ", selected"
            }
            elements.append(accessibilityElement(label: description, rect: rect))
        }

        for (index, cursor) in session.cursorSamples.enumerated() {
            let x = xPosition(for: cursor, totalWidth: bounds.width)
            guard x >= 0, x <= bounds.width else { continue }
            let time = humanizedTimeLabel(forSamples: cursor, session: session)
            elements.append(accessibilityElement(label: "Cursor C\(index + 1) at \(time)", rect: NSRect(x: x - 4, y: 0, width: 8, height: bounds.height)))
        }

        // VoiceOver gets the decoded events of the visible range, capped like the sidebar list.
        var announced = 0
        for lane in annotationIndex.laneTitles.indices where announced < 500 {
            let rect = laneRect(session.channelCount + lane)
            for annotation in annotationIndex.annotations(inLane: lane, overlapping: visibleRange).prefix(500 - announced) {
                let x = xPosition(for: annotation.startSample, totalWidth: bounds.width)
                let detail = annotation.detail == annotation.title ? "" : ", \(annotation.detail)"
                elements.append(accessibilityElement(label: "\(annotation.laneTitle) \(annotation.title)\(detail)", rect: NSRect(x: x, y: rect.minY, width: 8, height: rect.height)))
                announced += 1
            }
        }

        return elements
    }

    private func accessibilityElement(label: String, rect: NSRect) -> NSAccessibilityElement {
        let element = NSAccessibilityElement()
        element.setAccessibilityRole(.staticText)
        element.setAccessibilityLabel(label)
        element.setAccessibilityParent(self)
        if let window {
            let windowRect = convert(rect, to: nil)
            element.setAccessibilityFrame(window.convertToScreen(windowRect))
        }
        return element
    }

    // MARK: Viewport

    private func cursorMeasurementDetails(session: CaptureSession) -> [Int: (left: String?, right: String?)] {
        guard !session.cursorSamples.isEmpty else { return [:] }

        var details: [Int: (left: String?, right: String?)] = [:]

        for (index, cursorSample) in session.cursorSamples.enumerated() {
            var leftDistance: Int?
            var rightDistance: Int?
            var rightIsCursor = false

            for (otherIndex, otherCursorSample) in session.cursorSamples.enumerated() where otherIndex != index {
                if otherCursorSample < cursorSample {
                    let candidate = cursorSample - otherCursorSample
                    leftDistance = min(leftDistance ?? candidate, candidate)
                } else if otherCursorSample > cursorSample {
                    let candidate = otherCursorSample - cursorSample
                    if candidate < (rightDistance ?? .max) {
                        rightDistance = candidate
                        rightIsCursor = true
                    }
                }
            }

            if let hoveredSample, leftDistance == nil, rightDistance == nil {
                if hoveredSample < cursorSample {
                    leftDistance = cursorSample - hoveredSample
                } else if hoveredSample > cursorSample {
                    rightDistance = hoveredSample - cursorSample
                }
            }

            let leftLabel = leftDistance.map { "← \(humanizedTimeLabel(forSamples: $0, session: session))" }
            let rightLabel = rightDistance.map { distance -> String in
                let time = humanizedTimeLabel(forSamples: distance, session: session)
                guard rightIsCursor, distance > 0 else { return "\(time) →" }
                let hertz = Double(session.sampleRateHz) / Double(distance)
                return "\(time) · \(AppModel.frequencyText(hertz: hertz)) →"
            }
            details[index] = (left: leftLabel, right: rightLabel)
        }

        return details
    }

    private func humanizedTimeLabel(forSamples sampleDistance: Int, session: CaptureSession) -> String {
        let seconds = Double(abs(sampleDistance)) / Double(max(session.sampleRateHz, 1))
        return humanizedTimeLabel(for: seconds)
    }

    private func sampleIndex(for x: CGFloat, session: CaptureSession) -> Int {
        Int(samplePosition(for: x, session: session).rounded(.toNearestOrAwayFromZero))
    }

    private func nearestCursorIndex(to x: CGFloat, session: CaptureSession) -> Int? {
        let threshold: CGFloat = 8
        var best: (index: Int, distance: CGFloat)?
        for (index, cursor) in session.cursorSamples.enumerated() {
            let distance = abs(xPosition(for: cursor, totalWidth: bounds.width) - x)
            if distance <= threshold, distance < (best?.distance ?? .greatestFiniteMagnitude) {
                best = (index, distance)
            }
        }
        return best?.index
    }

    private func viewportRange(totalSamples: Int) -> Range<Int> {
        let lower = min(max(Int(floor(viewportStartSampleFloat)), 0), max(totalSamples - 1, 0))
        let upper = min(lower + visibleSampleCount, totalSamples)
        return lower..<max(upper, lower + 1)
    }

    private func zoom(by factor: CGFloat, anchoredAtX x: CGFloat, session: CaptureSession) {
        let oldVisible = max(visibleSampleCount, 1)
        let minVisible = min(32, max(session.totalSamples, 1))
        let maxVisible = max(session.totalSamples, minVisible)
        let newVisible = max(minVisible, min(Int(CGFloat(oldVisible) * factor), maxVisible))
        guard newVisible != oldVisible else { return }

        let anchorSample = samplePosition(for: x, session: session)
        let fraction = min(max(x / max(bounds.width, 1), 0), 1)
        let newStart = anchorSample - CGFloat(newVisible) * fraction
        applyViewport(startSampleFloat: newStart, visibleSampleCount: newVisible, pushToModel: true)
    }

    func setViewport(startSample: Int, visibleSampleCount: Int, fromModel: Bool) {
        if fromModel,
           startSample == viewportStartSample,
           visibleSampleCount == self.visibleSampleCount {
            return
        }

        isApplyingModelViewport = fromModel
        applyViewport(startSampleFloat: CGFloat(startSample), visibleSampleCount: visibleSampleCount, pushToModel: false)
        isApplyingModelViewport = false
    }

    private func applyViewport(startSampleFloat: CGFloat, visibleSampleCount: Int, pushToModel: Bool) {
        guard let session else { return }

        let minVisible = min(16, max(session.totalSamples, 1))
        let clampedVisible = max(minVisible, min(visibleSampleCount, max(session.totalSamples, minVisible)))
        let maxStart = CGFloat(max(session.totalSamples - clampedVisible, 0))
        let clampedStartFloat = min(max(startSampleFloat, 0), maxStart)
        let clampedStart = Int(clampedStartFloat.rounded(.down))

        let changed = clampedStartFloat != viewportStartSampleFloat || clampedVisible != self.visibleSampleCount
        viewportStartSampleFloat = clampedStartFloat
        viewportStartSample = clampedStart
        self.visibleSampleCount = clampedVisible

        if changed {
            needsDisplay = true
        }

        guard pushToModel, changed, !isApplyingModelViewport else { return }

        let now = CACurrentMediaTime()
        let syncInterval = currentScrollGestureMode == nil ? (1.0 / 45.0) : (1.0 / 12.0)
        if now - lastViewportPushTime > syncInterval {
            lastViewportPushTime = now
            viewportChanged?(clampedStart, clampedVisible)
        }
    }

    private func niceTickStep(for duration: Double, targetTickCount: Int) -> Double {
        let rawStep = duration / Double(max(targetTickCount, 1))
        let magnitude = pow(10.0, floor(log10(max(rawStep, 0.000_000_1))))
        let normalized = rawStep / magnitude

        let step: Double
        if normalized <= 1 {
            step = 1
        } else if normalized <= 2 {
            step = 2
        } else if normalized <= 5 {
            step = 5
        } else {
            step = 10
        }

        return step * magnitude
    }

    private func scrollGestureMode(for event: NSEvent) -> ScrollGestureMode {
        if event.modifierFlags.contains(.command) {
            return .verticalScroll
        }
        if abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) {
            return .horizontalPan
        }
        return .zoom
    }

    private func updateScrollGestureMode(for event: NSEvent) {
        if currentScrollGestureMode == nil {
            currentScrollGestureMode = scrollGestureMode(for: event)
            pendingPanSamples = 0
            return
        }

        if event.phase == .began || event.phase == .mayBegin {
            currentScrollGestureMode = scrollGestureMode(for: event)
            pendingPanSamples = 0
        }
    }

    private func resetScrollGestureModeIfNeeded(for event: NSEvent) {
        let gestureEnded = event.phase == .ended || event.phase == .cancelled
        let momentumEnded = event.momentumPhase == .ended || event.momentumPhase == .cancelled

        if momentumEnded || (gestureEnded && event.momentumPhase == []) {
            viewportChanged?(viewportStartSample, visibleSampleCount)
            currentScrollGestureMode = nil
            pendingPanSamples = 0
        }
    }

    private func adjustedPanDelta(from delta: CGFloat, event: NSEvent) -> CGFloat {
        event.isDirectionInvertedFromDevice ? -delta : delta
    }

    func setVerticalScrollOffset(_ offset: CGFloat, fromModel: Bool) {
        _ = fromModel
        let clampedOffset = max(offset, 0)
        guard verticalScrollOffset != clampedOffset else { return }
        verticalScrollOffset = clampedOffset
        needsDisplay = true
    }

    private func applyVerticalScrollOffset(_ offset: CGFloat) {
        guard session != nil else { return }
        let contentHeight = CGFloat(laneCount) * WaveformSurface.laneHeight
        let visibleHeight = max(bounds.height - WaveformSurface.rulerHeight, 1)
        let maxOffset = max(contentHeight - visibleHeight, 0)
        let clampedOffset = min(max(offset, 0), maxOffset)

        guard clampedOffset != verticalScrollOffset else { return }
        verticalScrollOffset = clampedOffset
        needsDisplay = true
        verticalScrollChanged?(clampedOffset)
    }

    private func xPosition(for sample: Int, totalWidth: CGFloat) -> CGFloat {
        let relative = (CGFloat(sample) - viewportStartSampleFloat) / CGFloat(max(visibleSampleCount - 1, 1))
        return relative * totalWidth
    }

    private func samplePosition(for x: CGFloat, session: CaptureSession) -> CGFloat {
        let fraction = min(max(x / max(bounds.width, 1), 0), 1)
        let sample = viewportStartSampleFloat + fraction * CGFloat(max(visibleSampleCount - 1, 1))
        return min(max(sample, 0), CGFloat(max(session.totalSamples - 1, 0)))
    }

    private func humanizedTimeLabel(for seconds: Double) -> String {
        let absolute = abs(seconds)

        if absolute < 0.000_001 {
            return String(format: "%.0f ns", seconds * 1_000_000_000)
        }

        if absolute < 0.001 {
            return String(format: "%.1f μs", seconds * 1_000_000)
        }

        if absolute < 1 {
            return String(format: "%.1f ms", seconds * 1_000)
        }

        if absolute < 10 {
            return String(format: "%.3f s", seconds)
        }

        return String(format: "%.2f s", seconds)
    }

    private func markerTextAttributes(color: NSColor) -> [NSAttributedString.Key: Any] {
        [
            .font: NSFont.monospacedSystemFont(ofSize: 10, weight: .semibold),
            .foregroundColor: color
        ]
    }

    private func hoverTextAttributes(color: NSColor) -> [NSAttributedString.Key: Any] {
        [
            .font: NSFont.monospacedSystemFont(ofSize: 10, weight: .medium),
            .foregroundColor: color
        ]
    }

    private func drawMarkerBadge(_ text: String, at origin: NSPoint, color: NSColor, attributes: [NSAttributedString.Key: Any]) {
        let size = text.size(withAttributes: attributes)
        let rect = NSRect(x: origin.x - 3, y: origin.y - 1, width: size.width + 8, height: 16)
        color.withAlphaComponent(0.12).setFill()
        NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4).fill()
        text.draw(at: NSPoint(x: rect.minX + 4, y: rect.minY + 2), withAttributes: attributes)
    }
}

private struct MeasurementKey: Equatable {
    let sessionID: UUID
    let totalSamples: Int
    let channel: Int
    let range: Range<Int>
}

private struct SessionRenderToken: Equatable {
    let sessionID: UUID
    let sampleRateHz: Int
    let channelCount: Int
    let totalSamples: Int
    let triggerSampleIndex: Int?
    let selectedRangeLowerBound: Int?
    let selectedRangeUpperBound: Int?
    let cursorSamples: [Int]
    let channelLabels: [String]
    let annotationSignature: Int

    init(session: CaptureSession) {
        sessionID = session.id
        sampleRateHz = session.sampleRateHz
        channelCount = session.channelCount
        totalSamples = session.totalSamples
        triggerSampleIndex = session.displayedTriggerSampleIndex
        selectedRangeLowerBound = session.selectedRangeLowerBound
        selectedRangeUpperBound = session.selectedRangeUpperBound
        cursorSamples = session.cursorSamples
        channelLabels = session.channelLabels

        // Annotations are only ever replaced wholesale, by a decode or an undo, and every
        // decode creates new IDs; count plus sampled IDs tells the versions apart without
        // hashing hundreds of thousands of annotations on every update.
        var hasher = Hasher()
        let annotations = session.annotations
        hasher.combine(annotations.count)
        if !annotations.isEmpty {
            let step = max(annotations.count / 16, 1)
            for index in stride(from: 0, to: annotations.count, by: step) {
                hasher.combine(annotations[index].id)
            }
            hasher.combine(annotations[annotations.count - 1].id)
        }
        annotationSignature = hasher.finalize()
    }
}

extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

private protocol WaveformPalette {
    var background: NSColor { get }
    var rulerBackground: NSColor { get }
    var rulerText: NSColor { get }
    var grid: NSColor { get }
    var laneSeparator: NSColor { get }
    var frameStroke: NSColor { get }
    var waveform: NSColor { get }
    var trigger: NSColor { get }
    var cursorA: NSColor { get }
    var cursorB: NSColor { get }
    var selection: NSColor { get }
    var selectedLane: NSColor { get }
    var decoderLaneBackground: NSColor { get }
    var annotationFill: NSColor { get }
    var annotationStroke: NSColor { get }
    var annotationText: NSColor { get }
}

extension WaveformPalette {
    /// The compared capture, drawn thinner beneath the current one.
    var reference: NSColor { NSColor.systemOrange.withAlphaComponent(0.75) }
    /// Spans where the two captures differ.
    var difference: NSColor { NSColor.systemRed.withAlphaComponent(0.28) }
}

private struct StandardPalette: WaveformPalette {
    let background = NSColor(calibratedRed: 0.112, green: 0.118, blue: 0.132, alpha: 1)
    let rulerBackground = NSColor(calibratedRed: 0.145, green: 0.151, blue: 0.168, alpha: 1)
    let rulerText = NSColor(calibratedWhite: 0.92, alpha: 0.96)
    let grid = NSColor(calibratedWhite: 1, alpha: 0.08)
    let laneSeparator = NSColor(calibratedWhite: 1, alpha: 0.06)
    let frameStroke = NSColor(calibratedWhite: 1, alpha: 0.08)
    let waveform = NSColor(calibratedRed: 0.494, green: 0.863, blue: 0.784, alpha: 0.92)
    let trigger = NSColor.systemOrange.blended(withFraction: 0.2, of: .white) ?? .systemOrange
    let cursorA = NSColor.systemPink.blended(withFraction: 0.18, of: .white) ?? .systemPink
    let cursorB = NSColor.systemTeal.blended(withFraction: 0.12, of: .white) ?? .systemTeal
    let selection = NSColor.selectedControlColor.withAlphaComponent(0.12)
    let selectedLane = NSColor.selectedControlColor.withAlphaComponent(0.16)
    let decoderLaneBackground = NSColor(calibratedRed: 0.135, green: 0.128, blue: 0.170, alpha: 1)
    let annotationFill = NSColor(calibratedRed: 0.42, green: 0.36, blue: 0.78, alpha: 0.55)
    let annotationStroke = NSColor(calibratedRed: 0.70, green: 0.64, blue: 1.0, alpha: 0.9)
    let annotationText = NSColor.white
}

private struct HighContrastPalette: WaveformPalette {
    let background = NSColor.black
    let rulerBackground = NSColor(calibratedWhite: 0.08, alpha: 1)
    let rulerText = NSColor.white
    let grid = NSColor(calibratedWhite: 0.3, alpha: 1)
    let laneSeparator = NSColor(calibratedWhite: 1, alpha: 0.18)
    let frameStroke = NSColor(calibratedWhite: 1, alpha: 0.18)
    let waveform = NSColor.white
    let trigger = NSColor.systemRed
    let cursorA = NSColor.systemYellow
    let cursorB = NSColor.systemCyan
    let selection = NSColor.white.withAlphaComponent(0.18)
    let selectedLane = NSColor.white.withAlphaComponent(0.08)
    let decoderLaneBackground = NSColor(calibratedWhite: 0.06, alpha: 1)
    let annotationFill = NSColor.systemPurple
    let annotationStroke = NSColor.white
    let annotationText = NSColor.white
}
