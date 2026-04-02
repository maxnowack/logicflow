import Foundation

final class HelperDelegate: NSObject, NSXPCListenerDelegate {
    private let service = HelperService()

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection newConnection: NSXPCConnection) -> Bool {
        _ = listener
        newConnection.exportedInterface = NSXPCInterface(with: AcquisitionXPCProtocol.self)
        newConnection.exportedObject = service
        newConnection.resume()
        return true
    }
}
