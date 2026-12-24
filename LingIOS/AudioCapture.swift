import AVFoundation
import Foundation

/// Owns realtime audio objects so the audio tap never reaches into main-actor UI state.
final class AudioCapture: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private var file: AVAudioFile?
    private var continuation: AsyncStream<AVAudioPCMBuffer>.Continuation?
    private var tapInstalled = false
    private let stateLock = NSLock()
    private var paused = false // Accessed by the tap under stateLock.

    func start(
        writingTo url: URL,
        continuation: AsyncStream<AVAudioPCMBuffer>.Continuation,
        onWriteError: @escaping (Error) -> Void
    ) throws {
        let session = AVAudioSession.sharedInstance()
        // `playAndRecord` plus the app's `audio` background mode is what lets
        // capture continue after the screen locks. The session stays active
        // until stop(), so iOS does not suspend Ling mid-dictation.
        try session.setCategory(.playAndRecord, mode: .spokenAudio)
        try session.setActive(true, options: .notifyOthersOnDeactivation)

        let inputNode = engine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw CaptureError.microphoneUnavailable
        }
        file = try AVAudioFile(forWriting: url, settings: format.settings)
        // Recovery audio must stay writable while the device is locked. This is
        // iOS's normal default class, restated explicitly rather than lowered.
        try? FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: url.path
        )
        self.continuation = continuation

        if tapInstalled {
            inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        inputNode.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, _ in
            guard let self else { return }
            do {
                self.stateLock.lock()
                defer { self.stateLock.unlock() }
                guard !self.paused else { return }
                try self.file?.write(from: buffer)
                self.continuation?.yield(buffer)
            } catch {
                onWriteError(error)
            }
        }
        tapInstalled = true
        engine.prepare()
        try engine.start()
    }

    func pause() {
        // Close both output paths before pausing the engine. Never call the
        // engine under the lock, since it may wait for a tap to return.
        stateLock.lock()
        paused = true
        stateLock.unlock()
        engine.pause()
    }

    func resume() throws {
        // Keep the existing tap, file position and analyzer stream.
        try engine.start()
        stateLock.lock()
        paused = false
        stateLock.unlock()
    }

    func stop() {
        engine.stop()
        if tapInstalled {
            engine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        stateLock.lock()
        continuation = nil
        file = nil
        stateLock.unlock()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    enum CaptureError: LocalizedError {
        case microphoneUnavailable

        var errorDescription: String? {
            "The microphone is not currently available."
        }
    }
}
