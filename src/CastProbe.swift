import Foundation
import Darwin

final class CastProbe {
    var onUpdate: (([SpeakerDevice]) -> Void)?

    private let queue = DispatchQueue(label: "site.tscu.airlift.cast-probe")
    private let stateLock = NSLock()
    private var running = false
    private var generation = 0

    private struct Instance {
        var serviceName: String
        var txt: [String: String] = [:]
        var target: String?
        var lastSeen: Date
    }

    private var instances: [String: Instance] = [:]
    private var hostIPs: [String: String] = [:]
    private var lastEmitted: [SpeakerDevice] = []
    private static let serviceSuffix = "._googlecast._tcp.local"

    func start() {
        stateLock.lock()
        generation += 1
        let current = generation
        running = true
        stateLock.unlock()
        queue.async { [weak self] in
            self?.run(generation: current)
        }
    }

    func stop() {
        stateLock.lock()
        running = false
        generation += 1
        stateLock.unlock()
    }

    private func isRunning(_ generation: Int) -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return running && self.generation == generation
    }

    private func run(generation: Int) {
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else { return }
        defer { close(fd) }

        let flags = fcntl(fd, F_GETFL, 0)
        _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(5353).bigEndian
        _ = inet_pton(AF_INET, "224.0.0.251", &address.sin_addr)

        let query = MDNS.query(name: "_googlecast._tcp.local")
        var nextQuery = Date.distantPast
        var buffer = [UInt8](repeating: 0, count: 9000)

        instances.removeAll()
        hostIPs.removeAll()
        lastEmitted.removeAll()

        while isRunning(generation) {
            let now = Date()
            if now >= nextQuery {
                query.withUnsafeBytes { raw in
                    withUnsafePointer(to: &address) { pointer in
                        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                            _ = sendto(
                                fd,
                                raw.baseAddress,
                                raw.count,
                                0,
                                sockaddrPointer,
                                socklen_t(MemoryLayout<sockaddr_in>.size)
                            )
                        }
                    }
                }
                nextQuery = now.addingTimeInterval(2)
            }

            var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            if poll(&descriptor, 1, 200) > 0 {
                while true {
                    let count = recvfrom(fd, &buffer, buffer.count, 0, nil, nil)
                    if count <= 0 { break }
                    handle(Data(buffer[0..<count]), now: Date())
                }
            }

            expire(now: Date())
            emit()
        }
    }

    private static func instanceName(_ fullName: String) -> String {
        if fullName.lowercased().hasSuffix(serviceSuffix) {
            return String(fullName.dropLast(serviceSuffix.count))
        }
        return fullName
    }

    private func handle(_ data: Data, now: Date) {
        for record in MDNS.parse(data) {
            let nameKey = record.name.lowercased()
            switch record.type {
            case 12:
                guard let ptr = record.ptrName else { continue }
                let key = ptr.lowercased()
                let serviceName = CastProbe.instanceName(ptr)
                var instance = instances[key] ?? Instance(serviceName: serviceName, lastSeen: now)
                instance.serviceName = serviceName
                instance.lastSeen = now
                instances[key] = instance
            case 16:
                guard let txt = record.txt else { continue }
                var instance = instances[nameKey] ?? Instance(serviceName: CastProbe.instanceName(record.name), lastSeen: now)
                instance.txt.merge(txt) { _, new in new }
                instance.lastSeen = now
                instances[nameKey] = instance
            case 33:
                guard let target = record.srvTarget else { continue }
                var instance = instances[nameKey] ?? Instance(serviceName: CastProbe.instanceName(record.name), lastSeen: now)
                instance.target = target
                instance.lastSeen = now
                instances[nameKey] = instance
            case 1:
                if let ip = record.ipv4 {
                    hostIPs[nameKey] = ip
                }
            default:
                break
            }
        }
    }

    private func expire(now: Date) {
        instances = instances.filter { now.timeIntervalSince($0.value.lastSeen) <= 10 }
    }

    private func emit() {
        var byID: [String: SpeakerDevice] = [:]
        for instance in instances.values where !instance.txt.isEmpty {
            let ip = instance.target.flatMap { hostIPs[$0.lowercased()] }
            let device = castSpeaker(from: instance.txt, serviceName: instance.serviceName, resolvedIP: ip)
            if let existing = byID[device.id], existing.resolvedIP != nil, device.resolvedIP == nil {
                continue
            }
            byID[device.id] = device
        }
        let devices = byID.values.sorted(by: speakerOrder)
        guard devices != lastEmitted else { return }
        lastEmitted = devices
        DispatchQueue.main.async { [weak self] in
            self?.onUpdate?(devices)
        }
    }
}
