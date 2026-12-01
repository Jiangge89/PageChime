import AVFoundation
import Foundation
import Speech

final class SpeechRecognizerService: SpeechRecognizing {
    private(set) var transcript: String = ""
    private(set) var state: ListeningState = .ready

    var onTranscriptUpdate: ((String) -> Void)?
    var onStateChange: ((ListeningState) -> Void)?
    var onNote: ((SpeechNote) -> Void)?
    var contextualStrings: [String] = []

    private var audioEngine = AVAudioEngine()
    private var recognitionTask: SFSpeechRecognitionTask?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var speechRecognizer: SFSpeechRecognizer?
    private var accumulatedTranscript: String = ""
    private var isListening = false
    private var currentLanguage: ReadingLanguage = .english
    private var sessionGeneration: UInt = 0

    private var lastResultTime = Date()
    private var taskStartTime = Date()
    private var healthCheckTimer: DispatchSourceTimer?
    private var consecutiveRestarts = 0
    private var isRestarting = false
    private var interruptionObserver: Any?

    /// When the microphone last picked up something as loud as speech
    /// (written on the audio thread). Words heard but no transcript means
    /// recognition is stuck rather than the reader being quiet.
    private let voiceLock = NSLock()
    private var lastVoiceTime = Date.distantPast
    private var voiceSince = Date.distantPast
    private var lastStallRestart = Date.distantPast

    /// Recognition on the phone itself, when its model supports the
    /// language: faster and steadier than Apple's servers, works offline,
    /// and has no one-minute limit (so no periodic restarts). Can be turned
    /// off in Settings ("onDeviceRecognition") to compare.
    private(set) var usesOnDeviceRecognition = false
    var recognitionMode: String { usesOnDeviceRecognition ? "on device" : "Apple servers" }

    func requestPermissions() async -> Bool {
        let micGranted = await withCheckedContinuation { continuation in
            AVAudioApplication.requestRecordPermission { granted in
                continuation.resume(returning: granted)
            }
        }
        guard micGranted else {
            updateState(.permissionRequired)
            return false
        }

        let speechGranted = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status == .authorized)
            }
        }
        guard speechGranted else {
            updateState(.permissionRequired)
            return false
        }

        return true
    }

    /// On the main thread, like everything else that touches this service's
    /// state (the recognition and audio callbacks hop there).
    @MainActor
    func start(language: ReadingLanguage) async throws {
        currentLanguage = language
        sessionGeneration &+= 1
        speechRecognizer = findAvailableRecognizer(for: language)

        guard let speechRecognizer, speechRecognizer.isAvailable else {
            note("no recognizer for \(language.speechLocales.joined(separator: ", ")) is available")
            updateState(.error(String(localized: "Speech recognition isn't available for \(language.displayName) on this phone. Try adding it in Settings → General → Keyboard → Keyboards.")))
            throw SpeechError.recognizerUnavailable
        }

        let prefersOnDevice = UserDefaults.standard.object(forKey: "onDeviceRecognition") as? Bool ?? true
        usesOnDeviceRecognition = prefersOnDevice && speechRecognizer.supportsOnDeviceRecognition
        accumulatedTranscript = ""
        transcript = ""
        isListening = true
        consecutiveRestarts = 0
        isRestarting = false

        let generation = sessionGeneration
        do {
            try configureAudioSession()
            try startWithFreshEngine()
        } catch {
            // Right after the session is activated or microphone access is
            // granted, the input route can still be changing, and the engine
            // fails with a format error (-10868). Wait for it to settle.
            try await Task.sleep(nanoseconds: 400_000_000)
            guard sessionGeneration == generation, isListening else { return } // stopped meanwhile
            do {
                try configureAudioSession()
                try startWithFreshEngine()
            } catch {
                isListening = false
                stopRecognitionTask()
                stopAudioEngine()
                throw error
            }
        }
        updateState(.listening)
        startHealthCheck()
        observeInterruptions()
    }

    private func findAvailableRecognizer(for language: ReadingLanguage) -> SFSpeechRecognizer? {
        for localeID in language.preferredSpeechLocales() {
            let locale = Locale(identifier: localeID)
            if let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable {
                return recognizer
            }
        }
        // Any other locale of the language, where its code alone names it
        // (not Chinese: zh-HK is Cantonese, zh-CN Mandarin).
        guard let code = language.profile.speechFallbackCode else { return nil }
        let supported = SFSpeechRecognizer.supportedLocales()
        for locale in supported where locale.language.languageCode?.identifier == code {
            if let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable {
                return recognizer
            }
        }
        return nil
    }

    func stop() {
        isListening = false
        sessionGeneration &+= 1
        isRestarting = false
        stopHealthCheck()
        removeInterruptionObserver()
        stopRecognitionTask()
        stopAudioEngine()
        transcript = ""
        accumulatedTranscript = ""
        updateState(.ready)
    }

    // MARK: - Health Check

    private func startHealthCheck() {
        stopHealthCheck()
        healthCheckTimer = Self.repeatingOnMain(every: 5) { [weak self] in
            self?.performHealthCheck()
        }
    }

    private func stopHealthCheck() {
        healthCheckTimer?.cancel()
        healthCheckTimer = nil
    }

    /// A timer that fires on the main queue whichever thread starts it.
    /// `start(language:)` runs off the main thread (it's async and not on
    /// the main actor), and a `Timer` scheduled there never fires: that
    /// thread's run loop doesn't turn.
    static func repeatingOnMain(every interval: TimeInterval, _ tick: @escaping () -> Void) -> DispatchSourceTimer {
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + interval, repeating: interval, leeway: .milliseconds(100))
        timer.setEventHandler(handler: tick)
        timer.resume()
        return timer
    }

    private func performHealthCheck() {
        guard isListening, !isRestarting else { return }

        let now = Date()

        if !audioEngine.isRunning {
            note("microphone stopped, restarting", kind: .restarting)
            restartIfNeeded()
            return
        }

        // Periodic restart to avoid the server's ~60s recognition limit
        if !usesOnDeviceRecognition, now.timeIntervalSince(taskStartTime) > 50 {
            restartIfNeeded()
            return
        }

        // Someone has been talking for a while and nothing came back:
        // recognition is stuck, so don't wait the full ten seconds.
        let (lastVoice, voiceStart) = voiceLock.withLock { (lastVoiceTime, voiceSince) }
        let silentFor = now.timeIntervalSince(lastResultTime)
        if silentFor > 4, now.timeIntervalSince(lastVoice) < 1.5,
           lastVoice.timeIntervalSince(max(voiceStart, lastResultTime)) > 3,
           now.timeIntervalSince(lastStallRestart) > 8 {
            lastStallRestart = now
            note("hearing a voice but no words for \(Int(silentFor))s, restarting recognition", kind: .restarting)
            restartIfNeeded()
            return
        }

        // Restart if no results for 10 seconds (recognizer may have silently stopped)
        if silentFor > 10 {
            consecutiveRestarts += 1
            if consecutiveRestarts > 5 {
                note("no words for a long time, giving up")
                updateState(.error(String(localized: "Speech recognition stopped responding.")))
                return
            }
            restartIfNeeded()
        }
    }

    // MARK: - Interruption Handling

    private func observeInterruptions() {
        removeInterruptionObserver()
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            self?.handleInterruption(notification)
        }
    }

    private func removeInterruptionObserver() {
        if let observer = interruptionObserver {
            NotificationCenter.default.removeObserver(observer)
            interruptionObserver = nil
        }
    }

    private func handleInterruption(_ notification: Notification) {
        guard let userInfo = notification.userInfo,
              let typeValue = userInfo[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: typeValue) else { return }

        if type == .ended {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                guard let self, self.isListening else { return }
                self.restartIfNeeded()
            }
        }
    }

    // MARK: - Private

    private func configureAudioSession() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothHFP])
        try session.setActive(true, options: .notifyOthersOnDeactivation)
    }

    /// An engine reads the input format when its input node is first used,
    /// so a new one is built for every start: one made earlier may hold a
    /// format from before the session or route changed.
    private func startWithFreshEngine() throws {
        stopRecognitionTask()
        audioEngine.stop()
        audioEngine.inputNode.removeTap(onBus: 0)
        audioEngine = AVAudioEngine()
        try startRecognitionTask()
    }

    private func startRecognitionTask() throws {
        recognitionRequest = SFSpeechAudioBufferRecognitionRequest()
        guard let recognitionRequest else {
            throw SpeechError.requestCreationFailed
        }

        recognitionRequest.shouldReportPartialResults = true
        recognitionRequest.requiresOnDeviceRecognition = usesOnDeviceRecognition
        if !contextualStrings.isEmpty {
            recognitionRequest.contextualStrings = contextualStrings
        }

        let inputNode = audioEngine.inputNode
        inputNode.removeTap(onBus: 0)

        let nativeFormat = inputNode.outputFormat(forBus: 0)

        guard nativeFormat.sampleRate > 0, nativeFormat.channelCount > 0 else {
            throw SpeechError.noAudioInput
        }

        // The audio thread appends to this request, not to the property,
        // which the main thread clears when recognition restarts.
        inputNode.installTap(onBus: 0, bufferSize: 4096, format: nil) { [weak self, recognitionRequest] buffer, _ in
            recognitionRequest.append(buffer)
            self?.measureVoice(buffer)
        }

        audioEngine.prepare()
        try audioEngine.start()

        taskStartTime = Date()
        lastResultTime = Date()

        let gen = sessionGeneration
        recognitionTask = speechRecognizer?.recognitionTask(with: recognitionRequest) { [weak self] result, error in
            // Called on a background queue: read what's needed here, change
            // state on the main thread only.
            if let result {
                let taskTranscript = result.bestTranscription.formattedString
                let isFinal = result.isFinal
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.sessionGeneration == gen else { return }
                    self.lastResultTime = Date()
                    self.consecutiveRestarts = 0
                    let fullTranscript = self.accumulatedTranscript.isEmpty ? taskTranscript : self.accumulatedTranscript + " " + taskTranscript
                    self.transcript = fullTranscript
                    self.onTranscriptUpdate?(fullTranscript)
                    if isFinal {
                        self.accumulatedTranscript = fullTranscript
                        self.restartIfNeeded()
                    }
                }
            }

            if let error {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.sessionGeneration == gen, self.isListening, !self.isRestarting else { return }
                    let code = (error as NSError).code
                    // No speech during a pause (1110) and our own cancels (216, 301) are routine.
                    if ![1110, 216, 301].contains(code) { self.note("recognition ended (\(error.localizedDescription)), restarting", kind: .restarting) }
                    self.restartIfNeeded()
                }
            }
        }
    }

    private func restartIfNeeded() {
        guard isListening, !isRestarting else { return }
        isRestarting = true
        stopRecognitionTask()
        stopAudioEngine()
        attemptRestart(after: 0.3, attemptsLeft: 2)
    }

    /// Restarts with a fresh engine; a failed attempt (e.g. the route is
    /// still changing after an interruption) waits a little and tries again.
    private func attemptRestart(after delay: TimeInterval, attemptsLeft: Int) {
        let generation = sessionGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.isListening, self.sessionGeneration == generation else {
                self?.isRestarting = false
                return
            }
            do {
                try self.configureAudioSession()
                try self.startWithFreshEngine()
                self.isRestarting = false
                // An earlier restart failed and said so: it works again.
                if case .error = self.state { self.updateState(.listening) }
            } catch where attemptsLeft > 1 {
                self.attemptRestart(after: 0.6, attemptsLeft: attemptsLeft - 1)
            } catch {
                self.isRestarting = false
                self.note("couldn't restart: \(error.localizedDescription)")
                self.updateState(.error(String(localized: "Couldn't restart speech recognition.")))
            }
        }
    }

    private func stopRecognitionTask() {
        recognitionRequest?.endAudio()
        recognitionRequest = nil
        recognitionTask?.cancel()
        recognitionTask = nil
    }

    private func stopAudioEngine() {
        if audioEngine.isRunning {
            audioEngine.stop()
            audioEngine.inputNode.removeTap(onBus: 0)
        }
    }

    /// Whether this buffer is loud enough to be someone speaking near the
    /// phone. Rough: about -42 dBFS mean level.
    private func measureVoice(_ buffer: AVAudioPCMBuffer) {
        guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
        let count = Int(buffer.frameLength)
        var sum: Float = 0
        for index in stride(from: 0, to: count, by: 4) { sum += samples[index] * samples[index] }
        let rms = (sum / Float((count + 3) / 4)).squareRoot()
        let now = Date()
        voiceLock.withLock {
            if rms > 0.008 {
                if now.timeIntervalSince(lastVoiceTime) > 1.5 { voiceSince = now }
                lastVoiceTime = now
            }
        }
    }

    private func note(_ text: String, kind: SpeechNote.Kind = .info) {
        DispatchQueue.main.async { [weak self] in self?.onNote?(SpeechNote(kind: kind, text: text)) }
    }

    private func updateState(_ newState: ListeningState) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.state = newState
            self.onStateChange?(newState)
        }
    }
}

enum SpeechError: LocalizedError {
    case recognizerUnavailable
    case requestCreationFailed
    case permissionDenied
    case noAudioInput

    var errorDescription: String? {
        switch self {
        case .recognizerUnavailable: return "Speech recognizer is not available."
        case .requestCreationFailed: return "Could not create recognition request."
        case .permissionDenied: return "Microphone or speech recognition permission denied."
        case .noAudioInput: return "No audio input available. If you are using the Simulator, please test on a physical device."
        }
    }
}
