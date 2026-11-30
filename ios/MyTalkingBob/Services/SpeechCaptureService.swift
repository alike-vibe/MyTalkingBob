import AVFoundation
import Foundation
import Speech

protocol SpeechCaptureDelegate: AnyObject {
    func speechCaptureDidStart(_ service: SpeechCaptureService)
    func speechCapture(_ service: SpeechCaptureService, didUpdatePreview text: String, levelDb: Float)
    func speechCapture(_ service: SpeechCaptureService, didFinishWithAudioURL url: URL?, previewText: String)
    func speechCapture(_ service: SpeechCaptureService, didFailWithError error: Error)
}

/// Captures microphone audio into a WAV file via AVAudioEngine while streaming live SFSpeechRecognizer previews and running silence VAD.
final class SpeechCaptureService: NSObject {
    weak var delegate: SpeechCaptureDelegate?

    private let audioEngine = AVAudioEngine()
    private var speechRecognizer: SFSpeechRecognizer?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var outputFile: AVAudioFile?
    private var outputURL: URL?

    private var vadTimer: Timer?
    private var lastSpeechDate = Date()
    private var hasDetectedSpeech = false
    private var latestPreviewText = ""
    private var latestDb: Float = -60.0
    private var startedAt = Date()

    private(set) var isRecording = false

    func requestPermissions(completion: @escaping (Bool) -> Void) {
        AVAudioSession.sharedInstance().requestRecordPermission { micGranted in
            SFSpeechRecognizer.requestAuthorization { authStatus in
                DispatchQueue.main.async {
                    completion(micGranted && (authStatus == .authorized || authStatus == .notDetermined))
                }
            }
        }
    }

    func startListening() {
        if isRecording { return }
        requestPermissions { [weak self] granted in
            guard let self = self else { return }
            if !granted {
                let err = NSError(
                    domain: "SpeechCapture",
                    code: 1,
                    userInfo: [NSLocalizedDescriptionKey: "Нет доступа к микрофону или распознаванию речи."]
                )
                self.delegate?.speechCapture(self, didFailWithError: err)
                return
            }
            self.beginEngineCapture()
        }
    }

    func stopAndSend() {
        guard isRecording else { return }
        finishCapture(shouldSend: true)
    }

    func cancel() {
        guard isRecording else { return }
        finishCapture(shouldSend: false)
    }

    private func beginEngineCapture() {
        BackgroundKeepAlive.shared.pauseForAudioInteraction()

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker, .allowBluetoothHFP])
            try session.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            delegate?.speechCapture(self, didFailWithError: error)
            return
        }

        latestPreviewText = ""
        latestDb = -60.0
        hasDetectedSpeech = false
        startedAt = Date()
        lastSpeechDate = Date()

        let locale = Locale(identifier: AppSettings.shared.speechLocale)
        speechRecognizer = SFSpeechRecognizer(locale: locale)

        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        self.recognitionRequest = req

        if let recognizer = speechRecognizer, recognizer.isAvailable {
            recognitionTask = recognizer.recognitionTask(with: req) { [weak self] result, _ in
                guard let self = self, let result = result else { return }
                let text = result.bestTranscription.formattedString
                DispatchQueue.main.async {
                    self.latestPreviewText = text
                    if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        self.hasDetectedSpeech = true
                        self.lastSpeechDate = Date()
                    }
                    self.delegate?.speechCapture(self, didUpdatePreview: text, levelDb: self.latestDb)
                }
            }
        }

        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)

        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("bob-cmd-\(UUID().uuidString).wav")
        do {
            outputFile = try AVAudioFile(forWriting: fileURL, settings: format.settings)
            outputURL = fileURL
        } catch {
            outputFile = nil
            outputURL = nil
        }

        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            guard let self = self else { return }
            self.recognitionRequest?.append(buffer)
            if let file = self.outputFile {
                try? file.write(from: buffer)
            }
            let db = self.computeDb(buffer: buffer)
            DispatchQueue.main.async {
                self.latestDb = db
                if db > AppSettings.shared.vadThresholdDb {
                    self.hasDetectedSpeech = true
                    self.lastSpeechDate = Date()
                }
                self.delegate?.speechCapture(self, didUpdatePreview: self.latestPreviewText, levelDb: db)
            }
        }

        audioEngine.prepare()
        do {
            try audioEngine.start()
            isRecording = true
            startVadTimer()
            delegate?.speechCaptureDidStart(self)
        } catch {
            cleanupEngine()
            delegate?.speechCapture(self, didFailWithError: error)
        }
    }

    private func startVadTimer() {
        vadTimer?.invalidate()
        vadTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            guard let self = self, self.isRecording else { return }
            let now = Date()
            let elapsed = now.timeIntervalSince(self.startedAt)
            let silenceDuration = now.timeIntervalSince(self.lastSpeechDate)

            // Auto-stop after silence once speech began, or at 55s safety cap
            if (self.hasDetectedSpeech && silenceDuration >= AppSettings.shared.vadSilenceSeconds) || elapsed >= 55.0 {
                self.finishCapture(shouldSend: true)
            }
        }
    }

    private func finishCapture(shouldSend: Bool) {
        isRecording = false
        vadTimer?.invalidate()
        vadTimer = nil

        let capturedURL = outputURL
        let capturedPreview = latestPreviewText.trimmingCharacters(in: .whitespacesAndNewlines)

        cleanupEngine()
        BackgroundKeepAlive.shared.resumeIfNeeded()

        if shouldSend {
            delegate?.speechCapture(self, didFinishWithAudioURL: capturedURL, previewText: capturedPreview)
        } else if let url = capturedURL {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private func cleanupEngine() {
        audioEngine.stop()
        audioEngine.inputNode.removeTap(onBus: 0)
        recognitionRequest?.endAudio()
        recognitionRequest = nil
        recognitionTask?.cancel()
        recognitionTask = nil
        outputFile = nil
    }

    private func computeDb(buffer: AVAudioPCMBuffer) -> Float {
        guard let channelData = buffer.floatChannelData else { return -60.0 }
        let frameLength = Int(buffer.frameLength)
        guard frameLength > 0 else { return -60.0 }
        let samples = channelData[0]
        var sumSquares: Float = 0.0
        for i in 0..<frameLength {
            let s = samples[i]
            sumSquares += s * s
        }
        let rms = sqrt(sumSquares / Float(frameLength))
        let db = 20.0 * log10(max(rms, 0.00001))
        return max(-60.0, min(0.0, db))
    }
}
