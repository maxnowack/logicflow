import Foundation

enum DemoCaptureFactory: Sendable {
    nonisolated static func makeDemoSession(sampleCount: Int = 8_192, channelCount: Int = 8) -> CaptureSession {
        let samples = makeSampleBuffer(sampleCount: sampleCount, channelCount: channelCount)
        return CaptureSession(
            id: UUID(),
            title: "Demo Capture",
            source: .demo,
            createdAt: Date(),
            sampleRateHz: 8_000_000,
            channelCount: channelCount,
            channelLabels: DeviceProfile.weActLogicAnalyzerV1.preferredChannelLabels,
            triggerSampleIndex: sampleCount / 3,
            samples: samples,
            cursorSamples: [sampleCount / 4, sampleCount / 2],
            selectedRangeLowerBound: sampleCount / 3,
            selectedRangeUpperBound: sampleCount / 3 + 600,
            annotations: []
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
