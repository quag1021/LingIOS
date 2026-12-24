import AVFoundation
import Combine
import Speech
import SwiftUI
import UIKit

@MainActor
private final class RecordingSession {
    let id = UUID()
    let audioCapture = AudioCapture()
    var memoID: UUID?
    var analyzer: SpeechAnalyzer?
    var rawAudioContinuation: AsyncStream<AVAudioPCMBuffer>.Continuation?
    var analyzerInputContinuation: AsyncStream<AnalyzerInput>.Continuation?
    var inputPumpTask: Task<Void, Never>?
    var resultsTask: Task<Void, Never>?
    var pipelineFailure: String?
    var teardownStarted = false
}

@MainActor
final class TranscriptionCoordinator: ObservableObject {
    enum Phase: Equatable {
        case idle
        case preparing
        case recording
        case paused
        case processing
        case saved(UUID)

        var canStop: Bool { self == .recording || self == .paused }

        var isBusy: Bool {
            self == .preparing || canStop || self == .processing
        }
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var finalizedTranscript = ""
    @Published private(set) var provisionalTranscript = ""
    @Published private(set) var statusText = "Checking on-device language support…"
    @Published private(set) var supportedLanguages: [LanguageChoice] = []
    @Published var presentedError: String?
    @Published private(set) var offersSettingsLink = false

    /// True when this build actually declares the `audio` background mode.
    /// Source settings alone cannot prove the built app carries it, so the
    /// running app reads its own Info.plist and the UI says so when it does
    /// not. Without this entry iOS suspends Ling at screen lock and speech
    /// from the locked interval is lost.
    let recordsThroughScreenLock: Bool = {
        let modes = Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String]
        return modes?.contains("audio") ?? false
    }()

    private let store: MemoStore
    private var activeSession: RecordingSession?
    private var observerTokens: [NSObjectProtocol] = []
    private var appIsActive = true
    private var microphonePromptOwnerID: UUID?
    private var foregroundWaiters: [UUID: CheckedContinuation<Bool, Never>] = [:]

    init(store: MemoStore) {
        self.store = store
        installAudioObservers()
    }

    deinit {
        observerTokens.forEach(NotificationCenter.default.removeObserver)
    }

    func refreshLanguageSupport() async {
        guard !phase.isBusy else { return }
        var available: [LanguageChoice] = []
        for candidate in LanguageChoice.candidates {
            let requested = Locale(identifier: candidate.id)
            if SpeechTranscriber.isAvailable,
               await SpeechTranscriber.supportedLocale(equivalentTo: requested) != nil {
                available.append(candidate)
            } else if await DictationTranscriber.supportedLocale(equivalentTo: requested) != nil {
                available.append(candidate)
            }
        }
        guard !phase.isBusy else { return }
        supportedLanguages = available
        if available.isEmpty {
            statusText = "English and Mandarin on-device transcription are unavailable on this device."
        } else if SpeechTranscriber.isAvailable {
            statusText = "Ready"
        } else {
            statusText = "Ready with Apple’s compatibility transcription engine"
        }
    }

    func start(languageID: String) async {
        guard phase == .idle || isSavedPhase else { return }
        guard store.canWrite else {
            presentedError = store.storageError ?? "Ling cannot safely write its transcript library."
            statusText = "Transcript library unavailable"
            return
        }

        let session = RecordingSession()
        activeSession = session
        phase = .preparing
        presentedError = nil
        offersSettingsLink = false
        finalizedTranscript = ""
        provisionalTranscript = ""
        statusText = "Checking microphone access…"

        let authorized = await requestMicrophoneAccess(for: session)
        guard owns(session, during: .preparing), !Task.isCancelled else {
            await abandonPreparation(session)
            return
        }
        guard authorized else {
            activeSession = nil
            phase = .idle
            offersSettingsLink = AVCaptureDevice.authorizationStatus(for: .audio) == .denied
            presentedError = "Ling needs microphone access to record. You can allow it in Settings > Privacy & Security > Microphone."
            statusText = "Microphone access is off"
            return
        }

        guard await confirmForegroundAfterPermission(for: session) else { return }

        guard let choice = LanguageChoice.candidates.first(where: { $0.id == languageID }) else {
            await failPreparation(session, message: "The selected language is not available.")
            return
        }
        let resolved = await resolve(choice)
        guard owns(session, during: .preparing), !Task.isCancelled else {
            await abandonPreparation(session)
            return
        }
        guard let resolved else {
            await failPreparation(session, message: "The selected language is not available for on-device transcription on this iPhone.")
            return
        }

        statusText = "Preparing \(choice.title) speech assets…"
        do {
            try await configurePipeline(for: resolved, session: session)
            try requireOwnership(of: session, during: .preparing)

            // The index entry is committed before microphone capture begins.
            let memo = try store.beginMemo(
                localeIdentifier: resolved.locale.identifier(.bcp47),
                languageName: choice.title,
                transcriberName: resolved.kind.rawValue
            )
            session.memoID = memo.id
            try requireOwnership(of: session, during: .preparing)

            try configureAudioCapture(for: memo, session: session)
            // No suspension occurs between the ownership check and capture
            // start, so another main-actor lifecycle event cannot interleave.
            phase = .recording
            statusText = "Recording"
        } catch is CancellationError {
            if activeSession === session {
                activeSession = nil
                phase = .idle
                statusText = "Interrupted"
            }
            await abortDetached(session)
        } catch {
            guard activeSession === session else {
                await abortDetached(session)
                return
            }
            let message = friendly(error)
            if session.memoID != nil {
                phase = .processing
                await finish(session: session, status: .interrupted, note: message, finalPhase: .idle)
            } else {
                activeSession = nil
                await abortDetached(session)
                phase = .idle
            }
            presentedError = message
            statusText = "Could not start recording"
        }
    }

    func pause() {
        guard phase == .recording, let session = activeSession else { return }
        session.audioCapture.pause()
        phase = .paused
        statusText = "Paused"
    }

    func resume() {
        guard phase == .paused, appIsActive, let session = activeSession else { return }
        do {
            try session.audioCapture.resume()
            phase = .recording
            statusText = "Recording"
        } catch {
            presentedError = "Couldn’t resume recording. Try again or tap Stop to save this note. \(friendly(error))"
        }
    }

    func stop() async {
        guard phase.canStop, let session = activeSession else { return }
        phase = .processing
        statusText = "Processing remaining speech…"
        await finish(session: session, status: .completed, note: nil, finalPhase: nil)
    }

    func interrupt(reason: String) async {
        guard let session = activeSession else { return }
        switch phase {
        case .preparing:
            // Invalidate ownership first. A suspended old preparation can then
            // only tear down its own context and cannot touch a future session.
            activeSession = nil
            phase = .processing
            statusText = "Cancelling preparation…"
            await abortDetached(session)
            phase = .idle
            statusText = "Interrupted"
            presentedError = reason
        case .recording, .paused:
            phase = .processing
            statusText = "Preserving interrupted recording…"
            await finish(session: session, status: .interrupted, note: reason, finalPhase: .idle)
            presentedError = reason + " Saved text and recovery audio were kept."
        default:
            break
        }
    }

    func handleScenePhase(_ newPhase: ScenePhase) {
        switch newPhase {
        case .active:
            appIsActive = true
            if let session = activeSession {
                resumeForegroundWaiter(for: session.id, with: true)
            }
        case .inactive:
            appIsActive = false
            // The first microphone permission sheet makes the app inactive.
            // Ignore that sheet only; a real background transition below still
            // invalidates preparation.
            let currentSessionOwnsPermissionPrompt = activeSession?.id == microphonePromptOwnerID
            guard !(currentSessionOwnsPermissionPrompt && phase == .preparing) else { return }
            cancelPreparationOnForegroundExit()
        case .background:
            appIsActive = false
            cancelPreparationOnForegroundExit()
        @unknown default:
            appIsActive = false
            cancelPreparationOnForegroundExit()
        }
    }

    func copy(_ memo: Memo) {
        UIPasteboard.general.string = memo.transcript
        statusText = "Copied"
    }

    func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    private var isSavedPhase: Bool {
        if case .saved = phase { return true }
        return false
    }

    /// Preparation needs the foreground: it may still be waiting on the
    /// microphone permission sheet, on speech-asset installation, or on the
    /// first audio-engine start. Leaving the foreground during preparation
    /// still cancels it.
    ///
    /// An already-capturing recording deliberately does NOT stop here. Ling
    /// declares the `audio` background mode and keeps its `playAndRecord`
    /// session active, so locking the screen or switching apps mid-dictation
    /// keeps the microphone, the transcriber, and the recovery-audio writer
    /// running. Real interruptions (calls, route loss, media-services reset)
    /// still arrive through the AVAudioSession observers and are handled there.
    private func cancelPreparationOnForegroundExit() {
        guard phase == .preparing else { return }
        Task {
            await interrupt(reason: "Ling stopped preparing this recording because it left the foreground before the microphone started.")
        }
    }

    private func confirmForegroundAfterPermission(for session: RecordingSession) async -> Bool {
        guard owns(session, during: .preparing), !Task.isCancelled else {
            await abandonPreparation(session)
            return false
        }
        if appIsActive { return true }

        // The permission callback may arrive just before SwiftUI reports that
        // its system sheet has dismissed. Wait for that lifecycle event. A
        // real background transition invalidates the session and resumes this
        // continuation with false, so capture can never start while inactive.
        let sessionID = session.id
        let becameActive = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard owns(session, during: .preparing), !Task.isCancelled else {
                    continuation.resume(returning: false)
                    return
                }
                if appIsActive {
                    continuation.resume(returning: true)
                } else {
                    foregroundWaiters[sessionID] = continuation
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.resumeForegroundWaiter(for: sessionID, with: false)
            }
        }
        guard becameActive, owns(session, during: .preparing), !Task.isCancelled else {
            await abandonPreparation(session)
            return false
        }
        return true
    }

    private func resolve(_ choice: LanguageChoice) async -> ResolvedLanguage? {
        let requested = Locale(identifier: choice.id)
        if SpeechTranscriber.isAvailable,
           let locale = await SpeechTranscriber.supportedLocale(equivalentTo: requested) {
            return ResolvedLanguage(choice: choice, locale: locale, kind: .speech)
        }
        if let locale = await DictationTranscriber.supportedLocale(equivalentTo: requested) {
            return ResolvedLanguage(choice: choice, locale: locale, kind: .dictation)
        }
        return nil
    }

    private func configurePipeline(for language: ResolvedLanguage, session: RecordingSession) async throws {
        try requireOwnership(of: session, during: .preparing)
        switch language.kind {
        case .speech:
            let transcriber = SpeechTranscriber(locale: language.locale, preset: .progressiveTranscription)
            let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber])
            try requireOwnership(of: session, during: .preparing)
            if let request {
                try await request.downloadAndInstall()
                try requireOwnership(of: session, during: .preparing)
            }
            guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
                throw PipelineError.noCompatibleAudioFormat
            }
            try requireOwnership(of: session, during: .preparing)

            let analyzer = SpeechAnalyzer(modules: [transcriber])
            session.analyzer = analyzer
            let inputSequence = makeInputPipeline(format: format, session: session)
            session.resultsTask = Task { [weak self, weak session] in
                guard let session else { return }
                do {
                    for try await result in transcriber.results {
                        guard !Task.isCancelled else { return }
                        self?.consume(text: String(result.text.characters), isFinal: result.isFinal, sessionID: session.id)
                    }
                } catch is CancellationError {
                } catch {
                    self?.reportPipelineFailure(error, sessionID: session.id)
                }
            }
            try await analyzer.start(inputSequence: inputSequence)
            try requireOwnership(of: session, during: .preparing)

        case .dictation:
            let transcriber = DictationTranscriber(locale: language.locale, preset: .progressiveLongDictation)
            let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber])
            try requireOwnership(of: session, during: .preparing)
            if let request {
                try await request.downloadAndInstall()
                try requireOwnership(of: session, during: .preparing)
            }
            guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
                throw PipelineError.noCompatibleAudioFormat
            }
            try requireOwnership(of: session, during: .preparing)

            let analyzer = SpeechAnalyzer(modules: [transcriber])
            session.analyzer = analyzer
            let inputSequence = makeInputPipeline(format: format, session: session)
            session.resultsTask = Task { [weak self, weak session] in
                guard let session else { return }
                do {
                    for try await result in transcriber.results {
                        guard !Task.isCancelled else { return }
                        self?.consume(text: String(result.text.characters), isFinal: result.isFinal, sessionID: session.id)
                    }
                } catch is CancellationError {
                } catch {
                    self?.reportPipelineFailure(error, sessionID: session.id)
                }
            }
            try await analyzer.start(inputSequence: inputSequence)
            try requireOwnership(of: session, during: .preparing)
        }
    }

    private func makeInputPipeline(format: AVAudioFormat, session: RecordingSession) -> AsyncStream<AnalyzerInput> {
        let converter = BufferConverter()
        let (analyzerSequence, analyzerBuilder) = AsyncStream<AnalyzerInput>.makeStream()
        session.analyzerInputContinuation = analyzerBuilder

        // Unbounded buffering matches Apple's live sample and avoids silently
        // discarding captured buffers if conversion briefly falls behind.
        let (rawSequence, rawBuilder) = AsyncStream<AVAudioPCMBuffer>.makeStream(bufferingPolicy: .unbounded)
        session.rawAudioContinuation = rawBuilder
        session.inputPumpTask = Task { [weak self, weak session] in
            guard let session else {
                analyzerBuilder.finish()
                return
            }
            do {
                for await buffer in rawSequence {
                    guard !Task.isCancelled else { break }
                    let converted = try converter.convert(buffer, to: format)
                    analyzerBuilder.yield(AnalyzerInput(buffer: converted))
                }
            } catch {
                self?.reportPipelineFailure(error, sessionID: session.id)
            }
            analyzerBuilder.finish()
        }
        return analyzerSequence
    }

    private func configureAudioCapture(for memo: Memo, session: RecordingSession) throws {
        try requireOwnership(of: session, during: .preparing)
        guard let rawAudioContinuation = session.rawAudioContinuation else {
            throw PipelineError.noInputStream
        }
        try session.audioCapture.start(
            writingTo: store.audioURL(for: memo),
            continuation: rawAudioContinuation
        ) { [weak self, weak session] error in
            guard let session else { return }
            Task { @MainActor [weak self] in
                self?.reportPipelineFailure(error, sessionID: session.id)
            }
        }
    }

    private func consume(text: String, isFinal: Bool, sessionID: UUID) {
        guard let session = activeSession, session.id == sessionID else { return }
        if isFinal {
            finalizedTranscript.append(text)
            provisionalTranscript = ""
            if let memoID = session.memoID {
                do {
                    try store.updateTranscript(id: memoID, transcript: finalizedTranscript)
                } catch {
                    reportPipelineFailure(error, sessionID: sessionID)
                }
            }
        } else {
            provisionalTranscript = text
        }
    }

    private func reportPipelineFailure(_ error: Error, sessionID: UUID) {
        guard let session = activeSession,
              session.id == sessionID,
              session.pipelineFailure == nil else { return }
        session.pipelineFailure = friendly(error)
        if phase.canStop || phase == .preparing {
            Task { await interrupt(reason: "Transcription stopped: \(friendly(error))") }
        }
    }

    private func finish(session: RecordingSession, status requestedStatus: MemoStatus, note requestedNote: String?, finalPhase: Phase?) async {
        guard activeSession === session else {
            await abortDetached(session)
            return
        }
        guard !session.teardownStarted else { return }
        session.teardownStarted = true

        session.audioCapture.stop()
        session.rawAudioContinuation?.finish()
        await session.inputPumpTask?.value

        var status = requestedStatus
        var note = requestedNote
        if let analyzer = session.analyzer {
            do {
                try await analyzer.finalizeAndFinishThroughEndOfInput()
                // A successful finish terminates the result sequence. Consume
                // every already-published final result before reading the final
                // transcript, persisting it, or reporting Saved.
                await session.resultsTask?.value
            } catch {
                status = .interrupted
                note = note ?? "Final processing failed: \(friendly(error))"
                // Error/abort teardown cancels instead of waiting indefinitely
                // for a result stream whose analyzer failed.
                session.resultsTask?.cancel()
            }
        } else {
            session.resultsTask?.cancel()
        }

        if let failure = session.pipelineFailure {
            status = .interrupted
            note = note ?? "Transcription stopped: \(failure)"
        }

        if let memoID = session.memoID {
            do {
                try store.finishMemo(id: memoID, transcript: finalizedTranscript, status: status, note: note)
            } catch {
                status = .interrupted
                presentedError = "Ling could not commit the memo status: \(friendly(error)). The existing index was not replaced; recovery audio may still be present."
            }
        }

        clearResources(of: session)
        guard activeSession === session else { return }
        activeSession = nil
        if status == .completed, let memoID = session.memoID, finalPhase == nil {
            phase = .saved(memoID)
            statusText = "Saved"
        } else {
            phase = finalPhase ?? .idle
            statusText = status == .interrupted ? "Interrupted" : "Ready"
        }
    }

    private func failPreparation(_ session: RecordingSession, message: String) async {
        guard activeSession === session else {
            await abortDetached(session)
            return
        }
        activeSession = nil
        await abortDetached(session)
        phase = .idle
        presentedError = message
        statusText = "Language unavailable"
    }

    private func abandonPreparation(_ session: RecordingSession) async {
        if activeSession === session {
            activeSession = nil
            phase = .idle
            statusText = "Interrupted"
        }
        await abortDetached(session)
    }

    private func abortDetached(_ session: RecordingSession) async {
        resumeForegroundWaiter(for: session.id, with: false)
        guard !session.teardownStarted else { return }
        session.teardownStarted = true
        session.audioCapture.stop()
        session.rawAudioContinuation?.finish()
        session.inputPumpTask?.cancel()
        session.resultsTask?.cancel()
        if let analyzer = session.analyzer {
            await analyzer.cancelAndFinishNow()
        }
        clearResources(of: session)
    }

    private func clearResources(of session: RecordingSession) {
        session.inputPumpTask = nil
        session.resultsTask = nil
        session.rawAudioContinuation = nil
        session.analyzerInputContinuation = nil
        session.analyzer = nil
    }

    private func resumeForegroundWaiter(for sessionID: UUID, with result: Bool) {
        guard let continuation = foregroundWaiters.removeValue(forKey: sessionID) else { return }
        continuation.resume(returning: result)
    }

    private func owns(_ session: RecordingSession, during requiredPhase: Phase) -> Bool {
        activeSession === session && phase == requiredPhase
    }

    private func requireOwnership(of session: RecordingSession, during requiredPhase: Phase) throws {
        guard owns(session, during: requiredPhase), appIsActive, !Task.isCancelled else {
            throw CancellationError()
        }
    }

    private func requestMicrophoneAccess(for session: RecordingSession) async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return true
        case .notDetermined:
            microphonePromptOwnerID = session.id
            defer {
                if microphonePromptOwnerID == session.id {
                    microphonePromptOwnerID = nil
                }
            }
            return await AVCaptureDevice.requestAccess(for: .audio)
        default:
            return false
        }
    }

    private func installAudioObservers() {
        let center = NotificationCenter.default
        observerTokens.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            guard let value = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: value) == .began else { return }
            Task { @MainActor [weak self] in
                await self?.interrupt(reason: "Recording stopped because another app or a call took the microphone. It did not resume automatically.")
            }
        })
        observerTokens.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            guard let value = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  AVAudioSession.RouteChangeReason(rawValue: value) == .oldDeviceUnavailable else { return }
            Task { @MainActor [weak self] in
                await self?.interrupt(reason: "Recording stopped because the audio input changed or was disconnected.")
            }
        })
        observerTokens.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.interrupt(reason: "Recording stopped because iOS reset its audio service.")
            }
        })
    }

    private func friendly(_ error: Error) -> String {
        if let localized = error as? LocalizedError, let description = localized.errorDescription {
            return description
        }
        return error.localizedDescription
    }

    private enum PipelineError: LocalizedError {
        case noCompatibleAudioFormat
        case noInputStream

        var errorDescription: String? {
            switch self {
            case .noCompatibleAudioFormat: "The selected speech model did not provide a compatible audio format."
            case .noInputStream: "Ling could not create the speech input stream."
            }
        }
    }
}
