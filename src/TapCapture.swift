import Foundation
import CoreAudio

final class TapCapture: AudioCapture {
    var onBuffer: ((Data) -> Void)?

    private var tapID: AudioObjectID = 0
    private var aggregateID: AudioObjectID = 0
    private var ioProcID: AudioDeviceIOProcID?
    private var streamFormat: AudioStreamBasicDescription?
    private let queue = DispatchQueue(label: "site.tscu.airlift.tap")
    private let controlQueue = DispatchQueue(label: "site.tscu.airlift.tap-control")
    private var startToken = 0
    private var ioProcStartToken: Int?

    func prepare(source: SourceItem) throws -> AudioStreamBasicDescription {
        stop()

        let clockUID: String
        var tapDeviceUID: String?
        switch source.kind {
        case .input:
            throw CaptureError.sourceUnavailable("\(source.name) is not a tap source")
        case .systemTap:
            guard let output = AudioSourceCatalog.defaultOutputDevice(),
                  let uid = AudioSourceCatalog.stringProperty(output, kAudioDevicePropertyDeviceUID) else {
                throw CaptureError.sourceUnavailable("No audio output device found")
            }
            clockUID = uid
        case .deviceTap:
            clockUID = source.id
            tapDeviceUID = source.id
        }

        let description: CATapDescription
        if let tapDeviceUID {
            description = CATapDescription(__excludingProcesses: [], andDeviceUID: tapDeviceUID, withStream: 0)
        } else {
            description = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        }
        description.name = "Airlift \(source.name)"
        description.uuid = UUID()
        description.isPrivate = true
        description.muteBehavior = .muted

        var newTapID = AudioObjectID(kAudioObjectUnknown)
        var status = AudioHardwareCreateProcessTap(description, &newTapID)
        guard status == noErr else {
            throw TapCapture.captureError(status, name: source.name)
        }

        var formatAddress = AudioObjectPropertyAddress(
            mSelector: kAudioTapPropertyFormat,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var tapFormat = AudioStreamBasicDescription()
        var formatSize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        status = AudioObjectGetPropertyData(newTapID, &formatAddress, 0, nil, &formatSize, &tapFormat)
        guard status == noErr,
              tapFormat.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              tapFormat.mBitsPerChannel == 32,
              tapFormat.mChannelsPerFrame > 0 else {
            AudioHardwareDestroyProcessTap(newTapID)
            throw CaptureError.unsupportedFormat
        }

        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Airlift \(source.name)",
            kAudioAggregateDeviceUIDKey: "\(AudioSourceCatalog.tapAggregateUIDPrefix)\(UUID().uuidString)",
            kAudioAggregateDeviceMainSubDeviceKey: clockUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: clockUID]],
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapDriftCompensationKey: true,
                kAudioSubTapUIDKey: description.uuid.uuidString,
            ]],
        ]

        var newAggregateID = AudioObjectID(kAudioObjectUnknown)
        status = AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &newAggregateID)
        guard status == noErr else {
            AudioHardwareDestroyProcessTap(newTapID)
            throw TapCapture.captureError(status, name: source.name)
        }

        let format = TapCapture.captureFormat(
            tapFormat: tapFormat,
            nominalRate: TapCapture.nominalRate(of: newAggregateID)
        )
        tapID = newTapID
        aggregateID = newAggregateID
        streamFormat = format

        var proc: AudioDeviceIOProcID?
        status = AudioDeviceCreateIOProcIDWithBlock(&proc, newAggregateID, queue) { [weak self] _, inputData, _, _, _ in
            guard let self, let data = DeviceCapture.canonical(inputData, format: format) else { return }
            self.onBuffer?(data)
        }
        guard status == noErr, let proc else {
            stop()
            throw CaptureError.osStatus("Could not open \(source.name) (\(fourCC(status)))")
        }
        ioProcID = proc
        return format
    }

    func start(completion: @escaping (CaptureError?) -> Void) {
        guard let proc = ioProcID, aggregateID != 0 else {
            completion(.osStatus("The tap is not prepared"))
            return
        }
        guard ioProcStartToken == nil else {
            completion(.osStatus("Capture is already starting"))
            return
        }
        let aggregate = aggregateID
        startToken += 1
        let token = startToken
        ioProcStartToken = token
        controlQueue.async { [weak self] in
            let status = AudioDeviceStart(aggregate, proc)
            DispatchQueue.main.async {
                self?.finishStart(
                    token: token,
                    aggregate: aggregate,
                    proc: proc,
                    status: status,
                    completion: completion
                )
            }
        }
    }

    private func finishStart(
        token: Int,
        aggregate: AudioObjectID,
        proc: AudioDeviceIOProcID,
        status: OSStatus,
        completion: (CaptureError?) -> Void
    ) {
        if ioProcStartToken == token {
            ioProcStartToken = nil
        }
        guard startToken == token else { return }
        guard status == noErr else {
            stop()
            if status == kAudioHardwareIllegalOperationError {
                completion(.audioPermissionDenied)
            } else {
                completion(.osStatus("Could not start capture (\(fourCC(status)))"))
            }
            return
        }
        completion(nil)
    }

    func stop() {
        startToken += 1
        let aggregate = aggregateID
        let tap = tapID
        let proc = ioProcID
        aggregateID = 0
        tapID = 0
        ioProcID = nil
        streamFormat = nil
        ioProcStartToken = nil
        guard aggregate != 0 || tap != 0 else { return }
        controlQueue.sync {
            if let proc {
                AudioDeviceStop(aggregate, proc)
                AudioDeviceDestroyIOProcID(aggregate, proc)
            }
            if aggregate != 0 {
                AudioHardwareDestroyAggregateDevice(aggregate)
            }
            if tap != 0 {
                AudioHardwareDestroyProcessTap(tap)
            }
        }
    }

    func currentFormat(for source: SourceItem) -> AudioStreamBasicDescription? {
        streamFormat
    }

    static func captureFormat(tapFormat: AudioStreamBasicDescription, nominalRate: Double) -> AudioStreamBasicDescription {
        var format = tapFormat
        if nominalRate > 0 {
            format.mSampleRate = nominalRate
        }
        return format
    }

    private static func nominalRate(of deviceID: AudioObjectID) -> Double {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var rate: Double = 0
        var size = UInt32(MemoryLayout<Double>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &rate)
        return status == noErr ? rate : 0
    }

    private static func captureError(_ status: OSStatus, name: String) -> CaptureError {
        if status == kAudioHardwareIllegalOperationError {
            return .audioPermissionDenied
        }
        return .osStatus("Could not open \(name) (\(fourCC(status)))")
    }

}
