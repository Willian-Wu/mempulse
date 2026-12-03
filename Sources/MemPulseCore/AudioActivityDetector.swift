import CoreAudio
import Foundation

public struct AudioActivityState: Sendable, Equatable {
    public let activeInputDevices: [String]
    public let activeOutputDevices: [String]

    public init(activeInputDevices: [String] = [], activeOutputDevices: [String] = []) {
        self.activeInputDevices = activeInputDevices
        self.activeOutputDevices = activeOutputDevices
    }

    public static let idle = AudioActivityState()

    public var isMicrophoneActive: Bool {
        !activeInputDevices.isEmpty
    }

    public var isAudioOutputActive: Bool {
        !activeOutputDevices.isEmpty
    }

    public var hasActiveAudio: Bool {
        isMicrophoneActive || isAudioOutputActive
    }

    public var summaryDescription: String {
        switch (isMicrophoneActive, isAudioOutputActive) {
        case (true, true):
            let all = Array(Set(activeInputDevices + activeOutputDevices)).sorted()
            return "麦克风与音频输出（\(all.joined(separator: "、"))）"
        case (true, false):
            return "麦克风（\(activeInputDevices.joined(separator: "、"))）"
        case (false, true):
            return "音频输出（\(activeOutputDevices.joined(separator: "、"))）"
        case (false, false):
            return "无活跃音频设备"
        }
    }
}

public protocol AudioActivityDetecting: Sendable {
    func currentActivity() -> AudioActivityState
}

/// Reads public CoreAudio HAL running status without requesting microphone TCC permission.
public struct SystemAudioActivityDetector: AudioActivityDetecting {
    public init() {}

    public func currentActivity() -> AudioActivityState {
        var devicesAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject),
            &devicesAddress,
            0,
            nil,
            &dataSize
        ) == noErr, dataSize > 0 else {
            return .idle
        }

        let count = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
        var devices = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &devicesAddress,
            0,
            nil,
            &dataSize,
            &devices
        ) == noErr else {
            return .idle
        }

        var activeInputs: [String] = []
        var activeOutputs: [String] = []

        for device in devices {
            guard isDeviceRunningSomewhere(device) else { continue }
            let name = deviceName(device)
            let hasInput = hasStreams(device, scope: kAudioDevicePropertyScopeInput)
            let hasOutput = hasStreams(device, scope: kAudioDevicePropertyScopeOutput)

            if hasInput {
                activeInputs.append(name)
            }
            if hasOutput {
                activeOutputs.append(name)
            }
        }

        return AudioActivityState(
            activeInputDevices: activeInputs,
            activeOutputDevices: activeOutputs
        )
    }

    private func isDeviceRunningSomewhere(_ device: AudioDeviceID) -> Bool {
        var running: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(device, &address, 0, nil, &size, &running)
        return status == noErr && running != 0
    }

    private func hasStreams(_ device: AudioDeviceID, scope: AudioObjectPropertyScope) -> Bool {
        var size: UInt32 = 0
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size)
        return status == noErr && size > 0
    }

    private func deviceName(_ device: AudioDeviceID) -> String {
        var nameRef: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceNameCFString,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(device, &address, 0, nil, &size, &nameRef)
        if status == noErr, let cfName = nameRef?.takeRetainedValue() {
            return cfName as String
        }
        return "音频设备 #\(device)"
    }
}
