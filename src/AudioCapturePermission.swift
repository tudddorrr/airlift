import Foundation
import Darwin

enum AudioCapturePermissionStatus {
    case authorized
    case denied
    case unknown
}

enum AudioCapturePermission {
    private typealias PreflightFuncType = @convention(c) (CFString, CFDictionary?) -> Int
    private typealias RequestFuncType = @convention(c) (CFString, CFDictionary?, @escaping (Bool) -> Void) -> Void

    private static let apiHandle: UnsafeMutableRawPointer? = dlopen(
        "/System/Library/PrivateFrameworks/TCC.framework/Versions/A/TCC",
        RTLD_NOW
    )

    private static let preflight: PreflightFuncType? = {
        guard let apiHandle, let symbol = dlsym(apiHandle, "TCCAccessPreflight") else { return nil }
        return unsafeBitCast(symbol, to: PreflightFuncType.self)
    }()

    private static let request: RequestFuncType? = {
        guard let apiHandle, let symbol = dlsym(apiHandle, "TCCAccessRequest") else { return nil }
        return unsafeBitCast(symbol, to: RequestFuncType.self)
    }()

    static var status: AudioCapturePermissionStatus {
        guard let preflight else { return .authorized }
        let result = preflight("kTCCServiceAudioCapture" as CFString, nil)
        if result == 0 { return .authorized }
        if result == 1 { return .denied }
        return .unknown
    }

    static func requestAccess(_ completion: @escaping (Bool) -> Void) {
        guard let request else {
            completion(true)
            return
        }
        request("kTCCServiceAudioCapture" as CFString, nil) { granted in
            DispatchQueue.main.async {
                completion(granted)
            }
        }
    }
}
