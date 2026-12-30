import Foundation

enum StreamerEvent {
    case connected
    case playing
    case volumeChanged(Int)
    case receiverClosed
    case failed(String)
}

enum StreamerError: Error, LocalizedError {
    case engineMissing
    case setupFailed(String)

    var errorDescription: String? {
        switch self {
        case .engineMissing:
            return "The streaming engine is missing"
        case .setupFailed(let message):
            return message
        }
    }
}

protocol StreamOutput: AnyObject {
    var onEvent: ((StreamerEvent) -> Void)? { get set }

    func start(ip: String, txt: String, speakerName: String, volume: Int, native: Bool, adoptReceiverVolume: Bool) throws
    func writePCM(_ data: Data)
    func setVolume(_ volume: Int)
    func stop(_ completion: @escaping () -> Void)
    func kill()
}
