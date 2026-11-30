import UIKit

final class MainViewController: UIViewController, SpeechCaptureDelegate, ServerClientDelegate, CallManagerDelegate {
    private let speechService = SpeechCaptureService()

    private let statusDot = UIView()
    private let statusLabel = UILabel()
    private let settingsButton = UIButton(type: .system)
    private let testCallButton = UIButton(type: .system)

    private let bobView = BobCharacterView()
    private let stateBadge = UILabel()
    private let previewLabel = UILabel()
    private let levelBar = UIProgressView(progressViewStyle: .default)

    private let talkButton = UIButton(type: .system)
    private let cancelButton = UIButton(type: .system)
    private let typeButton = UIButton(type: .system)
    private let replayButton = UIButton(type: .system)

    private let ttyTextView = UITextView()

    private var activeTaskId: String?
    private var lastCallEvent: CallEventPayload?
    private var ttyLogBuffer = ""

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 0.11, green: 0.13, blue: 0.17, alpha: 1.0)

        speechService.delegate = self
        ServerClient.shared.delegate = self
        CallManager.shared.delegate = self

        setupLayout()
        appendTTY("[Bob] Готов к работе. Нажмите кнопку или зажмите Home (talkingbob://listen).")
        ServerClient.shared.startRealtimeLoop()
        BackgroundKeepAlive.shared.startIfEnabled()
    }

    func triggerHomeListen() {
        if speechService.isRecording {
            return
        }
        startListeningFlow()
    }

    func triggerTestCall() {
        appendTTY("[Bob] Отправка тестового CallEvent на сервер...")
        ServerClient.shared.triggerDebugCall { [weak self] ok in
            if !ok {
                let fallback = CallEventPayload(
                    taskId: "local-test",
                    dictionary: [
                        "caller_name": "Bob (Local Test)",
                        "status": "completed",
                        "verdict": "hohoho",
                        "summary_speech": "Хо-хо-хо! Локальный тест CallKit-звонка работает отлично!",
                        "tty_tail": "[local-test] CallKit OK"
                    ]
                )!
                self?.appendTTY("[Bob] Сервер недоступен — запускаю локальный тест CallKit.")
                CallManager.shared.presentIncomingCall(for: fallback)
            }
        }
    }

    private func setupLayout() {
        // Top bar
        statusDot.layer.cornerRadius = 5
        statusDot.backgroundColor = UIColor(red: 0.95, green: 0.65, blue: 0.20, alpha: 1.0)
        statusDot.translatesAutoresizingMaskIntoConstraints = false

        statusLabel.text = "Подключение..."
        statusLabel.textColor = UIColor(white: 0.90, alpha: 1.0)
        statusLabel.font = UIFont.systemFont(ofSize: 13, weight: .semibold)
        statusLabel.translatesAutoresizingMaskIntoConstraints = false

        testCallButton.setTitle("Call тест", for: .normal)
        testCallButton.setTitleColor(UIColor(red: 0.45, green: 0.85, blue: 1.0, alpha: 1.0), for: .normal)
        testCallButton.titleLabel?.font = UIFont.systemFont(ofSize: 13, weight: .semibold)
        testCallButton.addTarget(self, action: #selector(onTestCallTap), for: .touchUpInside)
        testCallButton.translatesAutoresizingMaskIntoConstraints = false

        settingsButton.setTitle("Настройки", for: .normal)
        settingsButton.setTitleColor(UIColor(red: 0.98, green: 0.82, blue: 0.42, alpha: 1.0), for: .normal)
        settingsButton.titleLabel?.font = UIFont.systemFont(ofSize: 13, weight: .semibold)
        settingsButton.addTarget(self, action: #selector(onSettingsTap), for: .touchUpInside)
        settingsButton.translatesAutoresizingMaskIntoConstraints = false

        bobView.translatesAutoresizingMaskIntoConstraints = false

        stateBadge.text = "Боб ждёт команду"
        stateBadge.textAlignment = .center
        stateBadge.textColor = UIColor(red: 0.98, green: 0.88, blue: 0.60, alpha: 1.0)
        stateBadge.font = UIFont.systemFont(ofSize: 16, weight: .bold)
        stateBadge.translatesAutoresizingMaskIntoConstraints = false

        previewLabel.text = "Нажмите «Спросить Боба» или зажмите Home"
        previewLabel.textAlignment = .center
        previewLabel.numberOfLines = 2
        previewLabel.textColor = UIColor(white: 0.82, alpha: 1.0)
        previewLabel.font = UIFont.systemFont(ofSize: 14, weight: .regular)
        previewLabel.translatesAutoresizingMaskIntoConstraints = false

        levelBar.progress = 0
        levelBar.progressTintColor = UIColor(red: 0.25, green: 0.84, blue: 0.48, alpha: 1.0)
        levelBar.trackTintColor = UIColor(white: 0.24, alpha: 1.0)
        levelBar.translatesAutoresizingMaskIntoConstraints = false

        talkButton.setTitle("Спросить Боба", for: .normal)
        talkButton.backgroundColor = UIColor(red: 0.18, green: 0.68, blue: 0.38, alpha: 1.0)
        talkButton.setTitleColor(.white, for: .normal)
        talkButton.titleLabel?.font = UIFont.systemFont(ofSize: 17, weight: .bold)
        talkButton.layer.cornerRadius = 24
        talkButton.addTarget(self, action: #selector(onTalkTap), for: .touchUpInside)
        talkButton.translatesAutoresizingMaskIntoConstraints = false

        cancelButton.setTitle("Отмена", for: .normal)
        cancelButton.backgroundColor = UIColor(red: 0.62, green: 0.22, blue: 0.22, alpha: 1.0)
        cancelButton.setTitleColor(.white, for: .normal)
        cancelButton.titleLabel?.font = UIFont.systemFont(ofSize: 14, weight: .semibold)
        cancelButton.layer.cornerRadius = 18
        cancelButton.isHidden = true
        cancelButton.addTarget(self, action: #selector(onCancelTap), for: .touchUpInside)
        cancelButton.translatesAutoresizingMaskIntoConstraints = false

        typeButton.setTitle("Текст", for: .normal)
        typeButton.backgroundColor = UIColor(white: 0.22, alpha: 1.0)
        typeButton.setTitleColor(.white, for: .normal)
        typeButton.titleLabel?.font = UIFont.systemFont(ofSize: 13, weight: .semibold)
        typeButton.layer.cornerRadius = 16
        typeButton.addTarget(self, action: #selector(onTypePromptTap), for: .touchUpInside)
        typeButton.translatesAutoresizingMaskIntoConstraints = false

        replayButton.setTitle("Повтор TTS", for: .normal)
        replayButton.backgroundColor = UIColor(white: 0.22, alpha: 1.0)
        replayButton.setTitleColor(UIColor(red: 0.45, green: 0.85, blue: 1.0, alpha: 1.0), for: .normal)
        replayButton.titleLabel?.font = UIFont.systemFont(ofSize: 13, weight: .semibold)
        replayButton.layer.cornerRadius = 16
        replayButton.isEnabled = false
        replayButton.addTarget(self, action: #selector(onReplayTap), for: .touchUpInside)
        replayButton.translatesAutoresizingMaskIntoConstraints = false

        ttyTextView.backgroundColor = UIColor(red: 0.04, green: 0.06, blue: 0.05, alpha: 1.0)
        ttyTextView.textColor = UIColor(red: 0.36, green: 0.94, blue: 0.52, alpha: 1.0)
        ttyTextView.font = UIFont(name: "Menlo-Regular", size: 11.5) ?? UIFont.systemFont(ofSize: 11.5)
        ttyTextView.isEditable = false
        ttyTextView.layer.cornerRadius = 10
        ttyTextView.layer.borderColor = UIColor(white: 0.22, alpha: 1.0).cgColor
        ttyTextView.layer.borderWidth = 1.0
        ttyTextView.translatesAutoresizingMaskIntoConstraints = false

        for sub in [
            statusDot, statusLabel, testCallButton, settingsButton,
            bobView, stateBadge, previewLabel, levelBar,
            talkButton, cancelButton, typeButton, replayButton, ttyTextView
        ] {
            view.addSubview(sub)
        }

        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            statusDot.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 16),
            statusDot.topAnchor.constraint(equalTo: safe.topAnchor, constant: 12),
            statusDot.widthAnchor.constraint(equalToConstant: 10),
            statusDot.heightAnchor.constraint(equalToConstant: 10),

            statusLabel.leadingAnchor.constraint(equalTo: statusDot.trailingAnchor, constant: 8),
            statusLabel.centerYAnchor.constraint(equalTo: statusDot.centerYAnchor),

            settingsButton.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -16),
            settingsButton.centerYAnchor.constraint(equalTo: statusDot.centerYAnchor),

            testCallButton.trailingAnchor.constraint(equalTo: settingsButton.leadingAnchor, constant: -14),
            testCallButton.centerYAnchor.constraint(equalTo: statusDot.centerYAnchor),

            bobView.topAnchor.constraint(equalTo: statusLabel.bottomAnchor, constant: 8),
            bobView.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            bobView.widthAnchor.constraint(equalToConstant: 170),
            bobView.heightAnchor.constraint(equalToConstant: 155),

            stateBadge.topAnchor.constraint(equalTo: bobView.bottomAnchor, constant: 4),
            stateBadge.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 16),
            stateBadge.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -16),

            previewLabel.topAnchor.constraint(equalTo: stateBadge.bottomAnchor, constant: 6),
            previewLabel.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 20),
            previewLabel.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -20),

            levelBar.topAnchor.constraint(equalTo: previewLabel.bottomAnchor, constant: 8),
            levelBar.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 36),
            levelBar.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -36),

            talkButton.topAnchor.constraint(equalTo: levelBar.bottomAnchor, constant: 12),
            talkButton.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            talkButton.widthAnchor.constraint(equalToConstant: 210),
            talkButton.heightAnchor.constraint(equalToConstant: 48),

            cancelButton.topAnchor.constraint(equalTo: talkButton.bottomAnchor, constant: 8),
            cancelButton.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            cancelButton.widthAnchor.constraint(equalToConstant: 120),
            cancelButton.heightAnchor.constraint(equalToConstant: 34),

            typeButton.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 16),
            typeButton.centerYAnchor.constraint(equalTo: talkButton.centerYAnchor),
            typeButton.widthAnchor.constraint(equalToConstant: 64),
            typeButton.heightAnchor.constraint(equalToConstant: 32),

            replayButton.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -16),
            replayButton.centerYAnchor.constraint(equalTo: talkButton.centerYAnchor),
            replayButton.widthAnchor.constraint(equalToConstant: 86),
            replayButton.heightAnchor.constraint(equalToConstant: 32),

            ttyTextView.topAnchor.constraint(equalTo: cancelButton.bottomAnchor, constant: 10),
            ttyTextView.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 14),
            ttyTextView.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -14),
            ttyTextView.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -12)
        ])
    }

    private func startListeningFlow() {
        bobView.setState(.listening)
        stateBadge.text = "Боб слушает... (авто-стоп по тишине)"
        previewLabel.text = "Говорите команду для проекта..."
        talkButton.setTitle("Отправить сейчас", for: .normal)
        talkButton.backgroundColor = UIColor(red: 0.92, green: 0.54, blue: 0.14, alpha: 1.0)
        cancelButton.isHidden = false
        speechService.startListening()
    }

    private func resetIdleControls() {
        talkButton.setTitle("Спросить Боба", for: .normal)
        talkButton.backgroundColor = UIColor(red: 0.18, green: 0.68, blue: 0.38, alpha: 1.0)
        cancelButton.isHidden = true
        levelBar.progress = 0
    }

    private func appendTTY(_ line: String) {
        if ttyLogBuffer.count > 16000 {
            ttyLogBuffer = String(ttyLogBuffer.suffix(8000))
        }
        ttyLogBuffer += line + "\n"
        ttyTextView.text = ttyLogBuffer
        let range = NSRange(location: max(0, ttyTextView.text.count - 1), length: 1)
        ttyTextView.scrollRangeToVisible(range)
    }

    // MARK: - Actions

    @objc private func onTalkTap() {
        if speechService.isRecording {
            speechService.stopAndSend()
        } else {
            startListeningFlow()
        }
    }

    @objc private func onCancelTap() {
        speechService.cancel()
        bobView.setState(.idle)
        stateBadge.text = "Отменено"
        resetIdleControls()
    }

    @objc private func onTestCallTap() {
        triggerTestCall()
    }

    @objc private func onSettingsTap() {
        let vc = SettingsViewController()
        let nav = UINavigationController(rootViewController: vc)
        present(nav, animated: true, completion: nil)
    }

    @objc private func onReplayTap() {
        if let ev = lastCallEvent {
            CallManager.shared.replayEvent(ev)
        }
    }

    @objc private func onTypePromptTap() {
        let alert = UIAlertController(title: "Текстовая команда", message: "Отправить задачу в IDE на сервере", preferredStyle: .alert)
        alert.addTextField { tf in
            tf.placeholder = "Например: запусти pytest и поправь баг"
        }
        alert.addAction(UIAlertAction(title: "Отмена", style: .cancel, handler: nil))
        alert.addAction(UIAlertAction(title: "Отправить", style: .default) { [weak self] _ in
            guard let self = self,
                  let text = alert.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty else { return }
            self.bobView.setState(.thinking)
            self.stateBadge.text = "Боб выполняет задачу..."
            self.previewLabel.text = text
            self.appendTTY("> \(text)")
            ServerClient.shared.sendTextTask(prompt: text) { res in
                switch res {
                case .success(let dto):
                    self.activeTaskId = dto.id
                    self.appendTTY("[task \(dto.id)] принято сервером")
                case .failure(let err):
                    self.bobView.setState(.idle)
                    self.stateBadge.text = "Ошибка отправки"
                    self.appendTTY("[error] \(err.localizedDescription)")
                }
            }
        })
        present(alert, animated: true, completion: nil)
    }

    // MARK: - SpeechCaptureDelegate

    func speechCaptureDidStart(_ service: SpeechCaptureService) {
        appendTTY("[mic] Запись началась...")
    }

    func speechCapture(_ service: SpeechCaptureService, didUpdatePreview text: String, levelDb: Float) {
        if !text.isEmpty {
            previewLabel.text = text
        }
        let norm = max(0.0, min(1.0, (levelDb + 55.0) / 45.0))
        levelBar.progress = norm
        bobView.updateAudioLevel(db: levelDb)
    }

    func speechCapture(_ service: SpeechCaptureService, didFinishWithAudioURL url: URL?, previewText: String) {
        resetIdleControls()
        bobView.setState(.thinking)
        stateBadge.text = "Отправка на сервер..."
        previewLabel.text = previewText.isEmpty ? "Расшифровка через Whisper..." : previewText
        appendTTY("[mic] Отправлено (превью: \(previewText.isEmpty ? "<аудио>" : previewText))")

        ServerClient.shared.uploadVoiceTask(audioFileURL: url, previewText: previewText) { [weak self] res in
            if let url = url {
                try? FileManager.default.removeItem(at: url)
            }
            guard let self = self else { return }
            switch res {
            case .success(let dto):
                self.activeTaskId = dto.id
                self.stateBadge.text = "Боб работает в проекте..."
                self.appendTTY("[task \(dto.id)] в обработке...")
            case .failure(let err):
                self.bobView.setState(.idle)
                self.stateBadge.text = "Ошибка соединения"
                self.appendTTY("[error] \(err.localizedDescription)")
            }
        }
    }

    func speechCapture(_ service: SpeechCaptureService, didFailWithError error: Error) {
        resetIdleControls()
        bobView.setState(.idle)
        stateBadge.text = "Ошибка микрофона"
        previewLabel.text = error.localizedDescription
        appendTTY("[mic error] \(error.localizedDescription)")
    }

    // MARK: - ServerClientDelegate

    func serverClient(_ client: ServerClient, didChangeConnection connected: Bool) {
        statusDot.backgroundColor = connected
            ? UIColor(red: 0.24, green: 0.86, blue: 0.48, alpha: 1.0)
            : UIColor(red: 0.95, green: 0.45, blue: 0.25, alpha: 1.0)
        statusLabel.text = connected ? "Сервер на связи" : "Переподключение..."
    }

    func serverClient(_ client: ServerClient, didReceiveTaskUpdate taskId: String, status: String, transcript: String?) {
        if let transcript = transcript, !transcript.isEmpty {
            previewLabel.text = transcript
            appendTTY("[Whisper] \(transcript)")
        }
        if status == "running" {
            bobView.setState(.thinking)
            stateBadge.text = "Агент выполняет команду..."
        }
    }

    func serverClient(_ client: ServerClient, didReceiveProgress taskId: String, chunk: String) {
        let trimmed = chunk.trimmingCharacters(in: .newlines)
        if !trimmed.isEmpty {
            appendTTY(trimmed)
        }
    }

    func serverClient(_ client: ServerClient, didReceiveCallEvent event: CallEventPayload) {
        lastCallEvent = event
        replayButton.isEnabled = true
        stateBadge.text = "Входящий звонок от Боба!"
        previewLabel.text = event.summarySpeech
        if !event.ttyTail.isEmpty {
            appendTTY("--- TTY ИТОГ (\(event.taskId)) ---")
            appendTTY(event.ttyTail)
        }
        CallManager.shared.presentIncomingCall(for: event)
    }

    // MARK: - CallManagerDelegate

    func callManager(_ manager: CallManager, didChangeState bobState: BobState, activeEvent: CallEventPayload?) {
        bobView.setState(bobState)
        switch bobState {
        case .calling: stateBadge.text = "Звонок CallKit..."
        case .speaking: stateBadge.text = "Боб докладывает..."
        case .idle: stateBadge.text = "Боб ждёт команду"
        default: break
        }
    }
}
