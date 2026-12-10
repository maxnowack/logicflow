import Foundation

enum DemoCaptureFactory: Sendable {
    nonisolated static func makeDemoSession(sampleCount: Int = 8_192, channelCount: Int = 8) -> CaptureSession {
        let sampleRateHz = 8_000_000
        let samples = DemoSignalGenerator.samples(count: sampleCount, channelCount: channelCount, sampleRateHz: sampleRateHz)
        let id = UUID()
        let title = "Demo Capture"
        let source = SessionSource.demo
        let createdAt = Date()
        let channelLabels = Array(DeviceProfile.weActLogicAnalyzerV1.preferredChannelLabels.prefix(channelCount))
        let trigger = TriggerConfiguration(kind: .rising, channel: 3)
        let triggerSampleIndex = trigger.firstMatch(in: samples, startingAt: sampleCount / 3) ?? sampleCount / 3
        let cursorSamples = [sampleCount / 4, sampleCount / 2]
        let selectedRangeLowerBound = sampleCount / 3
        let selectedRangeUpperBound = sampleCount / 3 + 600
        let annotations: [DecoderAnnotation] = []
        let activeDecoders: [DecoderConfiguration] = []

        return CaptureSession(
            id: id,
            title: title,
            source: source,
            createdAt: createdAt,
            sampleRateHz: sampleRateHz,
            channelCount: channelCount,
            channelLabels: channelLabels,
            triggerSampleIndex: triggerSampleIndex,
            trigger: trigger,
            samples: samples,
            cursorSamples: cursorSamples,
            selectedRangeLowerBound: selectedRangeLowerBound,
            selectedRangeUpperBound: selectedRangeUpperBound,
            annotations: annotations,
            activeDecoders: activeDecoders
        )
    }
}
