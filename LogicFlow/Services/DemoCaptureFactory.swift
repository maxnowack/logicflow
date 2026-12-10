import Foundation

enum DemoCaptureFactory: Sendable {
    nonisolated static func makeDemoSession(sampleCount: Int = 8_192, channelCount: Int = 8) -> CaptureSession {
        let samples = makeSampleBuffer(sampleCount: sampleCount, channelCount: channelCount)
        let id = UUID()
        let title = "Demo Capture"
        let source = SessionSource.demo
        let createdAt = Date()
        let sampleRateHz = 8_000_000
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

    nonisolated static func makeSampleBuffer(sampleCount: Int, channelCount: Int) -> [UInt16] {
        var values: [UInt16] = []
        values.reserveCapacity(sampleCount)

        for sampleIndex in 0..<sampleCount {
            var value: UInt16 = 0

            for channel in 0..<channelCount {
                let period = max(8, 1 << min(channel + 3, 12))
                let shifted = ((sampleIndex / period) + channel) % 2 == 0
                let pulse = channel == 0 && (sampleIndex % 257) < 16
                let burst = channel == 3 && (sampleIndex % 1024) > 740 && (sampleIndex % 1024) < 860
                let active = shifted != pulse || burst

                if active {
                    value |= UInt16(1 << channel)
                }
            }

            values.append(value)
        }

        return values
    }
}
