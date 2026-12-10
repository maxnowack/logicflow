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
    func exportCapture(sessionData: Data, exportConfigData: Data, destinationPath: String, reply: @escaping (Data?, NSError?) -> Void)
    func loadDemoCapture(reply: @escaping (Data?, NSError?) -> Void)
    func getBridgeStatus(reply: @escaping (Data?, NSError?) -> Void)
}

enum AcquisitionXPC {
    nonisolated static let serviceName = "de.unsou.LogicFlow.AcquisitionHelper"
}
