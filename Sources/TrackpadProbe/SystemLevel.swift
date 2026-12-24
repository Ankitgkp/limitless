import AppKit
import AudioToolbox
import CoreAudio

enum SystemLevel: String, Sendable {
    case volume = "Volume"
    case brightness = "Brightness"

    @concurrent func read() async -> Int? {
        let value = self == .volume ? Self.outputVolume() : Self.screenBrightness()
        guard let value, (0...1).contains(value) else { return nil }
        return Int((value * 100).rounded())
    }

    private static func outputVolume() -> Float? {
        var property = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                  mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
        var device: AudioDeviceID = 0
        var size: UInt32 = 4
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &property, 0, nil, &size, &device) == 0 else { return nil }
        property.mScope = kAudioDevicePropertyScopeOutput
        for selector in [kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyVolumeScalar] {
            property.mSelector = selector
            var volume: Float = 0
            size = 4
            if AudioObjectGetPropertyData(device, &property, 0, nil, &size, &volume) == 0 { return volume }
        }
        return nil
    }

    // Resolve once, and omit the percentage if the private API isn't available.
    private typealias GetBrightness = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private static let getBrightness: GetBrightness? = {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY),
              let symbol = dlsym(handle, "DisplayServicesGetBrightness") else { return nil }
        return unsafeBitCast(symbol, to: GetBrightness.self)
    }()

    private static func screenBrightness() -> Float? {
        guard let getBrightness else { return nil }
        var screens = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(UInt32(screens.count), &screens, &count) == .success else { return nil }
        let display: CGDirectDisplayID = screens.prefix(Int(count)).first { CGDisplayIsBuiltin($0) != 0 } ?? CGMainDisplayID()
        var value: Float = 0
        return getBrightness(display, &value) == 0 ? value : nil
    }
}
