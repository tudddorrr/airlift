import Foundation
import CoreAudio

final class OutputVolume {
    var onChange: ((Int) -> Void)?

    private var deviceID: AudioObjectID = 0
    private var elements: [UInt32] = []
    private var listeners: [(address: AudioObjectPropertyAddress, block: AudioObjectPropertyListenerBlock)] = []
    private let queue = DispatchQueue(label: "site.tscu.airlift.output-volume")

    func attach(deviceUID: String) -> Int? {
        queue.sync { () -> Int? in
            detachLocked()
            guard let resolved = AudioSourceCatalog.outputDeviceID(uid: deviceUID) else {
                return nil
            }
            let elements = OutputVolume.volumeElements(for: resolved)
            guard !elements.isEmpty else { return nil }
            deviceID = resolved
            self.elements = elements
            for element in elements {
                var address = OutputVolume.volumeAddress(element)
                let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                    self?.notifyChange()
                }
                if AudioObjectAddPropertyListenerBlock(deviceID, &address, queue, block) == noErr {
                    listeners.append((address, block))
                }
            }
            return readLocked()
        }
    }

    func detach() {
        queue.sync {
            detachLocked()
        }
    }

    func write(_ volume: Int) {
        queue.sync {
            guard deviceID != 0, !elements.isEmpty else { return }
            OutputVolume.write(volume, deviceID: deviceID, elements: elements)
        }
    }

    static func percent(from scalar: Float32) -> Int {
        min(100, max(0, Int((scalar * 100).rounded())))
    }

    private func detachLocked() {
        if deviceID != 0 {
            for listener in listeners {
                var address = listener.address
                AudioObjectRemovePropertyListenerBlock(deviceID, &address, queue, listener.block)
            }
        }
        listeners.removeAll()
        elements.removeAll()
        deviceID = 0
    }

    private func readLocked() -> Int? {
        guard deviceID != 0, !elements.isEmpty else { return nil }
        var sum: Float32 = 0
        var count = 0
        for element in elements {
            var address = OutputVolume.volumeAddress(element)
            var value: Float32 = 0
            var size = UInt32(MemoryLayout<Float32>.size)
            if AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &value) == noErr {
                sum += value
                count += 1
            }
        }
        guard count > 0 else { return nil }
        return OutputVolume.percent(from: sum / Float32(count))
    }

    private func notifyChange() {
        guard let value = readLocked() else { return }
        DispatchQueue.main.async { [weak self] in
            self?.onChange?(value)
        }
    }

    private static func write(_ volume: Int, deviceID: AudioObjectID, elements: [UInt32]) {
        var scalar = Float(min(100, max(0, volume))) / 100
        for element in elements {
            var address = volumeAddress(element)
            AudioObjectSetPropertyData(deviceID, &address, 0, nil, UInt32(MemoryLayout<Float32>.size), &scalar)
        }
    }

    private static func volumeAddress(_ element: UInt32) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: element
        )
    }

    private static func volumeElements(for deviceID: AudioObjectID) -> [UInt32] {
        if isSettable(deviceID, volumeAddress(kAudioObjectPropertyElementMain)) {
            return [kAudioObjectPropertyElementMain]
        }
        var found: [UInt32] = []
        for element in UInt32(1)...UInt32(8) {
            if isSettable(deviceID, volumeAddress(element)) {
                found.append(element)
            }
        }
        return found
    }

    private static func isSettable(_ deviceID: AudioObjectID, _ address: AudioObjectPropertyAddress) -> Bool {
        var address = address
        var settable: DarwinBoolean = false
        let status = AudioObjectIsPropertySettable(deviceID, &address, &settable)
        return status == noErr && settable.boolValue
    }
}
