import Foundation

@objc protocol AcquisitionXPCProtocol {
    func getAppDiagnostics(reply: @escaping (Data?, NSError?) -> Void)
    func scanDevices(reply: @escaping (Data?, NSError?) -> Void)
    func connect(deviceID: String, reply: @escaping (Data?, NSError?) -> Void)
    func prepareDevice(deviceID: String, reply: @escaping (Data?, NSError?) -> Void)
    func disconnect(deviceID: String, reply: @escaping (NSError?) -> Void)
    func startCapture(configData: Data, reply: @escaping (Data?, NSError?) -> Void)
    func pollCaptureEvents(sessionID: String, reply: @escaping (Data?, NSError?) -> Void)
    func stopCapture(sessionID: String, reply: @escaping (NSError?) -> Void)
    func cancelCapture(sessionID: String, reply: @escaping (NSError?) -> Void)
    func listAvailableDecoders(reply: @escaping (Data?, NSError?) -> Void)
    func runDecoder(sessionID: String, configData: Data, reply: @escaping (Data?, NSError?) -> Void)
    /// Decodes `samples` (packed per `DecodeRequest.unitSize`) with libsigrokdecode.
    /// Replies with an encoded `DecodeResult`. Replaces `runDecoder`, which a stale helper still offers.
    func decode(requestData: Data, samples: Data, reply: @escaping (Data?, NSError?) -> Void)
    /// Opens a decode fed in parts while a capture runs (since 1.1). `requestData` is a
    /// `DecodeRequest`; its `annotationLimit` covers the whole stream. Replies with the stream ID.
    func openDecodeStream(requestData: Data, reply: @escaping (String?, NSError?) -> Void)
    /// Decodes the next `samples` of a stream, numbered on from the previous part. Replies with
    /// a `DecodeResult` holding the annotations this part completed.
    func feedDecodeStream(streamID: String, samples: Data, reply: @escaping (Data?, NSError?) -> Void)
    /// Ends a stream and frees its decoder session. Unknown IDs are ignored.
    func closeDecodeStream(streamID: String, reply: @escaping (NSError?) -> Void)
    func exportCapture(sessionData: Data, exportConfigData: Data, destinationPath: String, reply: @escaping (Data?, NSError?) -> Void)
    func loadDemoCapture(reply: @escaping (Data?, NSError?) -> Void)
    func getBridgeStatus(reply: @escaping (Data?, NSError?) -> Void)
}

enum AcquisitionXPC {
    nonisolated static let serviceName = "de.unsou.LogicFlow.AcquisitionHelper"
}
