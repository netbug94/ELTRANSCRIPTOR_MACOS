import AppKit
import AVFAudio
import CoreAudio
import Foundation

/// Captures app or system audio with a Core Audio process tap. Needs only the
/// "System Audio Recording" permission.
///
/// The private aggregate device contains **only the tap**. Putting the output device in it too
/// adds that device's own input
/// streams, so with a headset the first buffer can be the headset's microphone (silent without
/// microphone permission) instead of the tap.
public final class ProcessTapSource: AudioSource, @unchecked Sendable {
    public enum Target: Sendable {
        /// Everything the Mac plays, except this app.
        case systemWide
        /// One app, including its helper processes.
        case app(bundleID: String)
    }

    private let target: Target
    private let queue = DispatchQueue(label: "ElTranscriptor.tap", qos: .userInteractive)
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var ioProcID: AudioDeviceIOProcID?
    private var tapDescription: CATapDescription?
    private var processListener: AudioObjectPropertyListenerBlock?

    public init(target: Target) {
        self.target = target
        AudioObject.useHALNotificationThread
    }

    deinit { stop() }

    public func start(_ onBuffer: @escaping @Sendable (SourceAudio) -> Void) throws {
        do {
            let format = try createTap()
            try createAggregateDevice()
            try startIO(format, onBuffer)
            if case .app = target { installProcessListener() }
        } catch {
            stop()
            throw error
        }
    }

    public func stop() {
        removeProcessListener()
        if aggregateID != kAudioObjectUnknown {
            if let proc = ioProcID {
                AudioDeviceStop(aggregateID, proc)
                AudioDeviceDestroyIOProcID(aggregateID, proc)
                ioProcID = nil
            }
            AudioHardwareDestroyAggregateDevice(aggregateID)
            aggregateID = AudioObjectID(kAudioObjectUnknown)
        }
        if tapID != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = AudioObjectID(kAudioObjectUnknown)
        }
    }

    private func targetObjects() -> [AudioObjectID] {
        switch target {
        case .systemWide:
            // Exclude ourselves.
            if let me = try? AudioObject.processObject(forPID: getpid()), me != kAudioObjectUnknown { return [me] }
            return []
        case let .app(bundleID):
            let pids = Set(NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).map(\.processIdentifier))
            return ((try? AudioProcessCatalog.allProcesses()) ?? []).filter {
                pids.contains($0.pid) || AudioProcessCatalog.belongs($0.bundleID, to: bundleID)
            }.map(\.objectID)
        }
    }

    private func createTap() throws -> AVAudioFormat {
        let description: CATapDescription
        switch target {
        case .systemWide: description = CATapDescription(monoGlobalTapButExcludeProcesses: targetObjects())
        case .app: description = CATapDescription(monoMixdownOfProcesses: targetObjects())
        }
        description.name = "ElTranscriptor tap"
        description.uuid = UUID()
        description.isPrivate = true
        description.muteBehavior = .unmuted
        tapDescription = description

        var id = AudioObjectID(kAudioObjectUnknown)
        try check(AudioHardwareCreateProcessTap(description, &id), "AudioHardwareCreateProcessTap")
        tapID = id

        var asbd = try AudioObject.get(tapID, kAudioTapPropertyFormat, initial: AudioStreamBasicDescription())
        guard let format = AVAudioFormat(streamDescription: &asbd) else {
            throw CoreAudioError(status: -1, operation: "tap audio format")
        }
        return format
    }

    private func createAggregateDevice() throws {
        let description: [String: Any] = [
            kAudioAggregateDeviceNameKey: "ElTranscriptor Capture",
            kAudioAggregateDeviceUIDKey: "ElTranscriptor-\(UUID().uuidString)",
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapDriftCompensationKey: true,
                kAudioSubTapUIDKey: tapDescription!.uuid.uuidString,
            ]],
        ]
        var id = AudioObjectID(kAudioObjectUnknown)
        try check(AudioHardwareCreateAggregateDevice(description as CFDictionary, &id), "AudioHardwareCreateAggregateDevice")
        aggregateID = id
    }

    private func startIO(_ format: AVAudioFormat, _ onBuffer: @escaping @Sendable (SourceAudio) -> Void) throws {
        let block: AudioDeviceIOBlock = { _, input, inputTime, _, _ in
            let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
            guard let source = buffers.first, let data = source.mData, source.mDataByteSize > 0 else { return }
            let frames = AVAudioFrameCount(source.mDataByteSize / format.streamDescription.pointee.mBytesPerFrame)
            guard let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return }
            pcm.frameLength = frames
            if let destination = pcm.mutableAudioBufferList.pointee.mBuffers.mData {
                memcpy(destination, data, Int(source.mDataByteSize))
            }
            let time = inputTime.pointee
            onBuffer(SourceAudio(pcm: pcm, time: time.mFlags.contains(.hostTimeValid)
                ? AVAudioTime.seconds(forHostTime: time.mHostTime) : SourceAudio.now))
        }
        var proc: AudioDeviceIOProcID?
        try check(AudioDeviceCreateIOProcIDWithBlock(&proc, aggregateID, queue, block), "AudioDeviceCreateIOProcIDWithBlock")
        ioProcID = proc
        // A freshly created aggregate device can take a moment to become startable.
        var status = AudioDeviceStart(aggregateID, proc)
        var attempts = 0
        while status != noErr, attempts < 100 {
            usleep(100_000)
            attempts += 1
            status = AudioDeviceStart(aggregateID, proc)
        }
        try check(status, "AudioDeviceStart")
    }

    // Apps replace their audio helper processes; re-point the tap when the process list changes.
    private func installProcessListener() {
        var address = AudioObject.address(kAudioHardwarePropertyProcessObjectList)
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.refreshTappedProcesses() }
        processListener = listener
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, queue, listener)
    }

    private func removeProcessListener() {
        guard let listener = processListener else { return }
        var address = AudioObject.address(kAudioHardwarePropertyProcessObjectList)
        AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, queue, listener)
        processListener = nil
    }

    private func refreshTappedProcesses() {
        guard tapID != kAudioObjectUnknown, let description = tapDescription else { return }
        let objects = targetObjects()
        guard Set(objects) != Set(description.processes) else { return }
        description.processes = objects
        var address = AudioObject.address(kAudioTapPropertyDescription)
        // The property value is the object pointer itself.
        var reference = Unmanaged.passUnretained(description).toOpaque()
        AudioObjectSetPropertyData(tapID, &address, 0, nil, UInt32(MemoryLayout<UnsafeMutableRawPointer>.size), &reference)
    }
}
