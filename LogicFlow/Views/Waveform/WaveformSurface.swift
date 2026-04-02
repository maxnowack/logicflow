import AppKit
import SwiftUI

struct WaveformSurface: NSViewRepresentable {
    static let laneHeight: CGFloat = 44
    static let rulerHeight: CGFloat = 30

    @ObservedObject var model: AppModel
    let session: CaptureSession

    func makeNSView(context: Context) -> WaveformNSView {
        let view = WaveformNSView()
        view.viewportChanged = { start, visible in
            Task { @MainActor in
                model.updateViewport(startSample: start, visibleSampleCount: visible)
            }
        }
        view.cursorMoved = { index, sample in
            Task { @MainActor in
                model.updateCursor(at: index, sample: sample)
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
        view.channelSelected = { index in
            Task { @MainActor in
                model.setSelectedChannel(index)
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
        nsView.session = session
        nsView.setViewport(startSample: model.viewportStartSample, visibleSampleCount: model.visibleSampleCount, fromModel: true)
        nsView.setVerticalScrollOffset(model.verticalScrollOffset, fromModel: true)
        nsView.selectedChannelIndex = model.selectedChannelIndex
        nsView.theme = model.waveformTheme
        nsView.needsDisplay = true
    }
}

final class WaveformNSView: NSView {
    private enum ScrollGestureMode {
        case zoom
        case horizontalPan
        case verticalScroll
    }

    var session: CaptureSession? {
        didSet { needsDisplay = true }
    }
    private(set) var viewportStartSample = 0
    private(set) var visibleSampleCount = 1_024
    var selectedChannelIndex = 0
    var theme: WaveformTheme = .standard

    var viewportChanged: ((Int, Int) -> Void)?
    var cursorMoved: ((Int, Int) -> Void)?
    var cursorRemoveRequested: ((Int) -> Void)?
    var selectionChanged: ((ClosedRange<Int>?) -> Void)?
    var channelSelected: ((Int) -> Void)?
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

    override var acceptsFirstResponder: Bool { true }
    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        postsFrameChangedNotifications = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        let area = NSTrackingArea(
            rect: bounds,
            options: [.activeAlways, .mouseMoved, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.acceptsMouseMovedEvents = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let session else {
            NSColor.windowBackgroundColor.setFill()
            dirtyRect.fill()
            return
        }

        let palette: any WaveformPalette = theme == .highContrast ? HighContrastPalette() : StandardPalette()
        palette.background.setFill()
        bounds.fill()

        palette.frameStroke.setStroke()
        NSBezierPath(rect: bounds.insetBy(dx: 0.5, dy: 0.5)).stroke()

        drawRuler(in: bounds, palette: palette, session: session)

        for channel in 0..<session.channelCount {
            let top = WaveformSurface.rulerHeight + CGFloat(channel) * WaveformSurface.laneHeight
            drawLane(channel: channel, rect: NSRect(x: 0, y: top, width: bounds.width, height: WaveformSurface.laneHeight), palette: palette, session: session)
        }

        if let trigger = session.triggerSampleIndex {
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
            drawMarker(sample: cursor, color: index == 0 ? palette.cursorA : palette.cursorB, label: "C\(index + 1)", detail: detail)
        }

        if let selection = session.selectedRange {
            let startX = xPosition(for: selection.lowerBound, totalWidth: bounds.width)
            let endX = xPosition(for: selection.upperBound, totalWidth: bounds.width)
            palette.selection.setFill()
            NSBezierPath(rect: NSRect(x: min(startX, endX), y: WaveformSurface.rulerHeight, width: abs(endX - startX), height: bounds.height - WaveformSurface.rulerHeight)).fill()
        }

        drawDecoderAnnotations(session.annotations, palette: palette)
    }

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
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        guard let session else { return }
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)

        if event.clickCount == 2 {
            if let cursorIndex = nearestCursorIndex(to: point.x, session: session) {
                cursorRemoveRequested?(cursorIndex)
                return
            }
            zoomToFitRequested?()
            return
        }

        if let cursorIndex = nearestCursorIndex(to: point.x, session: session) {
            draggingCursorIndex = cursorIndex
            return
        }

        if event.modifierFlags.contains(.shift) {
            rangeSelectionAnchor = sampleIndex(for: point.x, session: session)
            selectionChanged?(nil)
            return
        }

        if point.y > WaveformSurface.rulerHeight {
            let channel = Int((point.y - WaveformSurface.rulerHeight) / WaveformSurface.laneHeight)
            if (0..<session.channelCount).contains(channel) {
                channelSelected?(channel)
            }
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        guard let session else { return }
        let point = convert(event.locationInWindow, from: nil)
        if let cursorIndex = nearestCursorIndex(to: point.x, session: session) {
            cursorRemoveRequested?(cursorIndex)
            return
        }
        super.rightMouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let session else { return }
        let point = convert(event.locationInWindow, from: nil)
        let sample = sampleIndex(for: point.x, session: session)

        if let cursorIndex = draggingCursorIndex {
            cursorMoved?(cursorIndex, sample)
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
        needsDisplay = true
    }

    override func keyDown(with event: NSEvent) {
        switch event.charactersIgnoringModifiers {
        case "+":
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

    private func drawLane(channel: Int, rect: NSRect, palette: WaveformPalette, session: CaptureSession) {
        let visibleTop = WaveformSurface.rulerHeight + verticalScrollOffset
        let visibleBottom = visibleTop + bounds.height - WaveformSurface.rulerHeight
        guard rect.maxY >= visibleTop, rect.minY <= visibleBottom else { return }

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

        palette.grid.setStroke()
        NSBezierPath.strokeLine(from: NSPoint(x: rect.minX, y: rect.minY), to: NSPoint(x: rect.maxX, y: rect.minY))
        let highY = rect.minY + 10
        let lowY = rect.maxY - 10
        let visibleRange = viewportRange(totalSamples: session.totalSamples)
        let path = NSBezierPath()
        var iterator = visibleRange.lowerBound
        let initialValue = ((session.samples[iterator] >> channel) & 1) == 1
        path.move(to: NSPoint(x: xPosition(for: iterator, totalWidth: bounds.width), y: initialValue ? highY : lowY))

        var currentValue = initialValue
        while iterator < visibleRange.upperBound - 1 {
            let nextIndex = iterator + 1
            let nextValue = ((session.samples[nextIndex] >> channel) & 1) == 1

            if nextValue != currentValue {
                let transitionX = xPosition(for: nextIndex, totalWidth: bounds.width)
                path.line(to: NSPoint(x: transitionX, y: currentValue ? highY : lowY))
                path.line(to: NSPoint(x: transitionX, y: nextValue ? highY : lowY))
                currentValue = nextValue
            }

            iterator = nextIndex
        }

        let endX = xPosition(for: visibleRange.upperBound, totalWidth: bounds.width)
        path.line(to: NSPoint(x: endX, y: currentValue ? highY : lowY))

        palette.waveform.setStroke()
        path.lineWidth = 2
        path.stroke()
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

    private func drawDecoderAnnotations(_ annotations: [DecoderAnnotation], palette: WaveformPalette) {
        let visibleRange = viewportRange(totalSamples: session?.totalSamples ?? 0)
        let visibleAnnotations = annotations.filter {
            $0.endSample >= visibleRange.lowerBound && $0.startSample < visibleRange.upperBound
        }

        for (index, annotation) in visibleAnnotations.enumerated() {
            let startX = xPosition(for: annotation.startSample, totalWidth: bounds.width)
            let endX = xPosition(for: annotation.endSample, totalWidth: bounds.width)
            let y = WaveformSurface.rulerHeight + 6 + CGFloat(index % 3) * 20
            let rect = NSRect(x: startX, y: y, width: max(endX - startX, 48), height: 16)

            palette.selection.setFill()
            NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4).fill()

            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedSystemFont(ofSize: 10, weight: .medium),
                .foregroundColor: palette.rulerText
            ]
            annotation.title.draw(in: rect.insetBy(dx: 4, dy: 2), withAttributes: attributes)
        }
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
        verticalScrollOffset = max(offset, 0)
        needsDisplay = true
    }

    private func applyVerticalScrollOffset(_ offset: CGFloat) {
        guard let session else { return }
        let contentHeight = CGFloat(session.channelCount) * WaveformSurface.laneHeight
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

    private func sampleIndex(for x: CGFloat, session: CaptureSession) -> Int {
        Int(samplePosition(for: x, session: session).rounded(.toNearestOrAwayFromZero))
    }

    private func nearestCursorIndex(to x: CGFloat, session: CaptureSession) -> Int? {
        let threshold: CGFloat = 8
        for (index, cursor) in session.cursorSamples.enumerated() {
            if abs(xPosition(for: cursor, totalWidth: bounds.width) - x) <= threshold {
                return index
            }
        }
        return nil
    }

    private func cursorMeasurementDetails(session: CaptureSession) -> [Int: (left: String?, right: String?)] {
        guard !session.cursorSamples.isEmpty else { return [:] }

        var details: [Int: (left: String?, right: String?)] = [:]

        for (index, cursorSample) in session.cursorSamples.enumerated() {
            var leftDistance: Int?
            var rightDistance: Int?

            if let hoveredSample {
                if hoveredSample < cursorSample {
                    leftDistance = cursorSample - hoveredSample
                } else if hoveredSample > cursorSample {
                    rightDistance = hoveredSample - cursorSample
                }
            }

            for (otherIndex, otherCursorSample) in session.cursorSamples.enumerated() where otherIndex != index {
                if otherCursorSample < cursorSample {
                    let candidate = cursorSample - otherCursorSample
                    leftDistance = min(leftDistance ?? candidate, candidate)
                } else if otherCursorSample > cursorSample {
                    let candidate = otherCursorSample - cursorSample
                    rightDistance = min(rightDistance ?? candidate, candidate)
                }
            }

            let leftLabel = leftDistance.map { "← \(humanizedTimeLabel(forSamples: $0, session: session))" }
            let rightLabel = rightDistance.map { "\(humanizedTimeLabel(forSamples: $0, session: session)) →" }
            details[index] = (left: leftLabel, right: rightLabel)
        }

        return details
    }

    private func humanizedTimeLabel(forSamples sampleDistance: Int, session: CaptureSession) -> String {
        let seconds = Double(abs(sampleDistance)) / Double(max(session.sampleRateHz, 1))
        return humanizedTimeLabel(for: seconds)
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
}
