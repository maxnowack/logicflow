import Foundation

/// A decode that runs alongside a capture: chunks go in as they arrive, a task feeds them
/// to the helper's open decoder session and watches for the stop condition.
final class LiveDecodeRun {
    let configuration: DecoderConfiguration
    let descriptor: DecoderDescriptor
    let continuation: AsyncStream<[UInt16]>.Continuation
    let task: Task<LiveDecodeOutcome, Never>

    init(configuration: DecoderConfiguration, descriptor: DecoderDescriptor,
         continuation: AsyncStream<[UInt16]>.Continuation, task: Task<LiveDecodeOutcome, Never>) {
        self.configuration = configuration
        self.descriptor = descriptor
        self.continuation = continuation
        self.task = task
    }
}

struct LiveDecodeOutcome {
    var annotations: [DecoderAnnotation] = []
    var truncated = false
    /// The samples of the transaction that met the stop condition.
    var match: Range<Int>?
    var error: Error?
}

extension AppModel {
    /// Decoders of the current capture a stop condition can watch.
    var stopConditionDecoders: [DecoderConfiguration] {
        (currentSession?.activeDecoders ?? []).filter { config in
            availableDecoders.contains { $0.id == config.decoderID }
        }
    }

    func decoderName(_ decoderID: String) -> String {
        availableDecoders.first { $0.id == decoderID }?.displayName ?? decoderID.uppercased()
    }

    /// What ends the next capture, for the capture strip.
    var captureEndSummary: String {
        var text = recordsUntilStopped ? "When stopped" : "After the duration"
        if let condition = captureStopCondition, condition.isComplete {
            text += " or on \(condition.summary(decoderName: decoderName(condition.decoder.decoderID)))"
        }
        return text
    }

    /// Opens the live decode for a capture that is starting; nil without a stop condition or
    /// when the helper cannot decode while capturing (the capture then runs as usual).
    func startLiveDecode(for session: CaptureSession) async -> LiveDecodeRun? {
        guard let condition = captureStopCondition, condition.isComplete,
              let descriptor = availableDecoders.first(where: { $0.id == condition.decoder.decoderID }) else { return nil }
        let request = DecodeRequest(session: session, configuration: condition.decoder, descriptor: descriptor, catalog: availableDecoders)
        let streamID: String
        do {
            streamID = try await service.openDecodeStream(request: request)
        } catch {
            showStatusMessage("Capturing without stopping on decoded data: \(error.localizedDescription)")
            log(category: "decode", message: "Live decode unavailable: \(error)")
            return nil
        }

        let service = self.service
        let unitSize = request.unitSize
        let sessionID = session.id
        var monitor = LiveDecodeMonitor(condition: condition, decoderNames: [descriptor.id: descriptor.displayName])
        let (stream, continuation) = AsyncStream.makeStream(of: [UInt16].self)
        let task = Task { [weak self] () -> LiveDecodeOutcome in
            var outcome = LiveDecodeOutcome()
            for await samples in stream where outcome.error == nil {
                do {
                    let result = try await service.feedDecodeStream(id: streamID, samples: samples, unitSize: unitSize)
                    outcome.annotations += result.annotations
                    outcome.truncated = result.truncated
                    self?.showLiveAnnotations(result.annotations, sessionID: sessionID)
                    if outcome.match == nil, let match = monitor.add(result.annotations) {
                        outcome.match = match
                        await self?.stopCapture()
                    }
                } catch {
                    outcome.error = error
                }
            }
            await service.closeDecodeStream(id: streamID)
            return outcome
        }
        return LiveDecodeRun(configuration: condition.decoder, descriptor: descriptor, continuation: continuation, task: task)
    }

    /// Waits for the live decode to take the last chunk and stores its result as the
    /// capture's decoded data, like a decode after the capture.
    func finishLiveDecode(_ run: LiveDecodeRun?) async {
        guard let run else { return }
        run.continuation.finish()
        let outcome = await run.task.value
        guard let session = currentSession else { return }

        let samples = session.samples, rate = session.sampleRateHz, labels = session.channelLabels
        let config = run.configuration, displayName = run.descriptor.displayName
        let timing = await Task.detached(priority: .userInitiated) {
            TimingCheck.annotations(for: config, displayName: displayName, samples: samples, sampleRateHz: rate, channelLabels: labels)
        }.value
        storeDecodedData(outcome.annotations + timing, for: config, sessionID: session.id)
        if !outcome.annotations.isEmpty { isDataPanelVisible = true }

        if let error = outcome.error {
            handle(error: error, fatal: false)
        } else if let match = outcome.match {
            matchedStopRange = match
        } else if outcome.truncated {
            showStatusMessage("\(displayName): stopped decoding after \(outcome.annotations.count.formatted()) events")
        }
    }

    /// Centers and selects the transaction that ended the capture; call once the capture is complete.
    func revealStopMatch() {
        guard let match = matchedStopRange else { return }
        matchedStopRange = nil
        show(range: match)
        updateSelection(range: match.lowerBound...max(match.upperBound - 1, match.lowerBound))
        revealDecoderLanes()
        showStatusMessage("Stopped on the match at \(TimingCheck.formatDuration(Double(match.lowerBound) / Double(max(currentSession?.sampleRateHz ?? 1, 1))))")
    }
}
