import AVFoundation
import CallKit
import Foundation
import UserNotifications

protocol CallManagerDelegate: AnyObject {
    func callManager(_ manager: CallManager, didChangeState bobState: BobState, activeEvent: CallEventPayload?)
}

/// Handles native CallKit incoming calls ("CallEvent") and plays Bob's TTS summary inside the call.
final class CallManager: NSObject, CXProviderDelegate, AVAudioPlayerDelegate, AVSpeechSynthesizerDelegate {
    static let shared = CallManager()

    weak var delegate: CallManagerDelegate?

    private let provider: CXProvider
    private let callController = CXCallController()
    private let speechSynthesizer = AVSpeechSynthesizer()
    private var audioPlayer: AVAudioPlayer?

    private var activeCallUUID: UUID?
    private var activeEvent: CallEventPayload?
    private var pendingEndWorkItem: DispatchWorkItem?

    private override init() {
        let config = CXProviderConfiguration(localizedName: "MyTalkingBob")
        config.supportsVideo = false
        config.maximumCallsPerCallGroup = 1
        config.supportedHandleTypes = [.generic]
        config.includesCallsInRecents = false
        self.provider = CXProvider(configuration: config)
        super.init()
        self.provider.setDelegate(self, queue: DispatchQueue.main)
        self.speechSynthesizer.delegate = self
    }

    func presentIncomingCall(for event: CallEventPayload) {
        // End previous unfinished call if any
        if let existing = activeCallUUID {
            let endAction = CXEndCallAction(call: existing)
            callController.request(CXTransaction(action: endAction)) { _ in }
        }

        let uuid = UUID()
        activeCallUUID = uuid
        activeEvent = event

        let update = CXCallUpdate()
        update.remoteHandle = CXHandle(type: .generic, value: event.callerName)
        update.localizedCallerName = event.callerName
        update.hasVideo = false
        update.supportsHolding = false
        update.supportsGrouping = false
        update.supportsUngrouping = false
        update.supportsDTMF = false

        delegate?.callManager(self, didChangeState: .calling, activeEvent: event)

        provider.reportNewIncomingCall(with: uuid, update: update) { [weak self] error in
            guard let self = self else { return }
            if let error = error {
                NSLog("[CallManager] reportNewIncomingCall error: %@", error.localizedDescription)
                self.postFallbackNotification(event: event)
                self.playEventAudioLocally(event: event)
            }
        }
    }

    func replayEvent(_ event: CallEventPayload) {
        activeEvent = event
        playEventAudioLocally(event: event)
    }

    private func postFallbackNotification(event: CallEventPayload) {
        let content = UNMutableNotificationContent()
        content.title = event.callerName
        content.body = event.summarySpeech
        content.sound = .default
        let req = UNNotificationRequest(identifier: "bob-\(event.taskId)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req, withCompletionHandler: nil)
    }

    private func playEventAudioLocally(event: CallEventPayload) {
        BackgroundKeepAlive.shared.pauseForAudioInteraction()
        configureCallAudioSession()

        delegate?.callManager(self, didChangeState: .speaking, activeEvent: event)

        if let audioURL = event.audioURL, !audioURL.isEmpty {
            ServerClient.shared.downloadAudio(relativePath: audioURL) { [weak self] localURL in
                guard let self = self else { return }
                if let localURL = localURL {
                    do {
                        let player = try AVAudioPlayer(contentsOf: localURL)
                        player.delegate = self
                        player.volume = 1.0
                        player.prepareToPlay()
                        self.audioPlayer = player
                        if player.play() {
                            return
                        }
                    } catch {
                        NSLog("[CallManager] AVAudioPlayer failed: %@", error.localizedDescription)
                    }
                }
                self.speakWithSystemTTS(text: event.summarySpeech)
            }
        } else {
            speakWithSystemTTS(text: event.summarySpeech)
        }
    }

    private func speakWithSystemTTS(text: String) {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: AppSettings.shared.speechLocale)
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 0.96
        utterance.pitchMultiplier = 0.85
        speechSynthesizer.speak(utterance)
    }

    private func configureCallAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker, .allowBluetoothHFP])
            try session.setActive(true)
            try session.overrideOutputAudioPort(.speaker)
        } catch {
            NSLog("[CallManager] AudioSession config error: %@", error.localizedDescription)
        }
    }

    private func finishPlaybackAndOptionallyEndCall() {
        delegate?.callManager(self, didChangeState: .idle, activeEvent: activeEvent)
        BackgroundKeepAlive.shared.resumeIfNeeded()

        guard AppSettings.shared.autoEndCallAfterTTS, let uuid = activeCallUUID else {
            return
        }
        pendingEndWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self = self, self.activeCallUUID == uuid else { return }
            let endAction = CXEndCallAction(call: uuid)
            self.callController.request(CXTransaction(action: endAction)) { _ in }
        }
        pendingEndWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: item)
    }

    // MARK: - CXProviderDelegate

    func providerDidReset(_ provider: CXProvider) {
        audioPlayer?.stop()
        speechSynthesizer.stopSpeaking(at: .immediate)
        activeCallUUID = nil
        delegate?.callManager(self, didChangeState: .idle, activeEvent: activeEvent)
    }

    func provider(_ provider: CXProvider, perform action: CXAnswerCallAction) {
        configureCallAudioSession()
        action.fulfill()
        if let event = activeEvent {
            playEventAudioLocally(event: event)
        }
    }

    func provider(_ provider: CXProvider, perform action: CXEndCallAction) {
        pendingEndWorkItem?.cancel()
        audioPlayer?.stop()
        audioPlayer = nil
        speechSynthesizer.stopSpeaking(at: .immediate)
        if activeCallUUID == action.callUUID {
            activeCallUUID = nil
        }
        delegate?.callManager(self, didChangeState: .idle, activeEvent: activeEvent)
        BackgroundKeepAlive.shared.resumeIfNeeded()
        action.fulfill()
    }

    func provider(_ provider: CXProvider, didActivate audioSession: AVAudioSession) {
        try? audioSession.overrideOutputAudioPort(.speaker)
    }

    // MARK: - AVAudioPlayerDelegate & AVSpeechSynthesizerDelegate

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        finishPlaybackAndOptionallyEndCall()
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        finishPlaybackAndOptionallyEndCall()
    }
}
