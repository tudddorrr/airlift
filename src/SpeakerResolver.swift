import Foundation
import Darwin

enum SpeakerResolveError: Error {
    case unresolved
    case noAddress
}

final class SpeakerResolver: NSObject, NetServiceDelegate {
    private var service: NetService?
    private var completion: ((Result<String, SpeakerResolveError>) -> Void)?
    private var finished = false

    func resolve(name: String, completion: @escaping (Result<String, SpeakerResolveError>) -> Void) {
        self.completion = completion
        finished = false

        if SpeakerResolver.isIPv4(name) {
            deliver(.success(name))
            return
        }

        let service = NetService(domain: "local.", type: "_airplay._tcp.", name: name)
        self.service = service
        service.delegate = self
        service.resolve(withTimeout: 5.0)
    }

    func cancel() {
        finished = true
        service?.stop()
        service?.delegate = nil
        service = nil
        completion = nil
    }

    func netServiceDidResolveAddress(_ sender: NetService) {
        if let address = SpeakerResolver.ipv4Address(from: sender.addresses) {
            deliver(.success(address))
        } else {
            deliver(.failure(.noAddress))
        }
    }

    func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
        deliver(.failure(.unresolved))
    }

    private func deliver(_ result: Result<String, SpeakerResolveError>) {
        guard !finished else { return }
        finished = true
        service?.delegate = nil
        service = nil

        let completion = completion
        self.completion = nil
        if Thread.isMainThread {
            completion?(result)
        } else {
            DispatchQueue.main.async {
                completion?(result)
            }
        }
    }

    private static func isIPv4(_ text: String) -> Bool {
        var address = in_addr()
        return inet_pton(AF_INET, text, &address) == 1
    }

    private static func ipv4Address(from addresses: [Data]?) -> String? {
        for data in addresses ?? [] {
            guard data.count >= MemoryLayout<sockaddr_in>.size else { continue }
            let result: String? = data.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return nil }
                var address = sockaddr_in()
                memcpy(&address, base, MemoryLayout<sockaddr_in>.size)
                guard address.sin_family == sa_family_t(AF_INET) else { return nil }
                var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                guard inet_ntop(AF_INET, &address.sin_addr, &buffer, socklen_t(buffer.count)) != nil else {
                    return nil
                }
                return String(cString: buffer)
            }
            if let result {
                return result
            }
        }
        return nil
    }
}
