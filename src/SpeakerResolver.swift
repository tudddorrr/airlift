import Foundation
import Darwin

final class SpeakerResolver: NSObject, NetServiceDelegate {
    private var service: NetService?
    private var completion: ((String?) -> Void)?

    func resolve(name: String, completion: @escaping (String?) -> Void) {
        self.completion = completion

        if SpeakerResolver.isIPv4(name) {
            deliver(name)
            return
        }

        let service = NetService(domain: "local.", type: "_airplay._tcp.", name: name)
        self.service = service
        service.delegate = self
        service.resolve(withTimeout: 5.0)
    }

    func cancel() {
        service?.stop()
        service?.delegate = nil
        service = nil
        completion = nil
    }

    func netServiceDidResolveAddress(_ sender: NetService) {
        deliver(SpeakerResolver.ipv4Address(from: sender.addresses))
    }

    func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
        deliver(nil)
    }

    private func deliver(_ address: String?) {
        guard let completion else { return }
        service?.delegate = nil
        service = nil
        self.completion = nil
        if Thread.isMainThread {
            completion(address)
        } else {
            DispatchQueue.main.async {
                completion(address)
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
