import CoreAudio
import Foundation

/// Calls back when the default output device changes, or when its sample rate does (a Bluetooth
/// headset does that when a call starts). Capture has to be restarted in both cases.
public final class AudioOutputMonitor: @unchecked Sendable {
    private let queue = DispatchQueue(label: "ElTranscriptor.output")
    private let onChange: @Sendable () -> Void
    private var deviceListener: AudioObjectPropertyListenerBlock?
    private var rateListener: AudioObjectPropertyListenerBlock?
    private var device = AudioObjectID(kAudioObjectUnknown)

    public init(onChange: @escaping @Sendable () -> Void) {
        self.onChange = onChange
        AudioObject.useHALNotificationThread
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.watchSampleRate()
            self?.onChange()
        }
        deviceListener = listener
        var address = AudioObject.address(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, queue, listener)
        queue.sync { watchSampleRate() }
    }

    private func watchSampleRate() {
        var address = AudioObject.address(kAudioDevicePropertyNominalSampleRate)
        if let rateListener { AudioObjectRemovePropertyListenerBlock(device, &address, queue, rateListener) }
        guard let current = try? AudioObject.defaultOutputDevice() else { return }
        device = current
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.onChange() }
        rateListener = listener
        AudioObjectAddPropertyListenerBlock(device, &address, queue, listener)
    }
}
