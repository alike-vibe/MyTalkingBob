import UIKit

final class SettingsViewController: UIViewController {
    private let scrollView = UIScrollView()
    private let stackView = UIStackView()

    private let urlField = UITextField()
    private let tokenField = UITextField()
    private let localeSegment = UISegmentedControl(items: ["ru-RU", "en-US"])
    private let vadSlider = UISlider()
    private let vadLabel = UILabel()
    private let keepAliveSwitch = UISwitch()
    private let autoEndCallSwitch = UISwitch()
    private let healthLabel = UILabel()

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Настройки хаба"
        view.backgroundColor = UIColor(red: 0.12, green: 0.14, blue: 0.18, alpha: 1.0)

        navigationItem.leftBarButtonItem = UIBarButtonItem(title: "Закрыть", style: .plain, target: self, action: #selector(onClose))
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "Сохранить", style: .done, target: self, action: #selector(onSave))

        setupUI()
        loadValues()
    }

    private func setupUI() {
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        stackView.axis = .vertical
        stackView.spacing = 14
        stackView.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(scrollView)
        scrollView.addSubview(stackView)

        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: safe.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: safe.bottomAnchor),

            stackView.topAnchor.constraint(equalTo: scrollView.topAnchor, constant: 18),
            stackView.leadingAnchor.constraint(equalTo: scrollView.leadingAnchor, constant: 18),
            stackView.trailingAnchor.constraint(equalTo: scrollView.trailingAnchor, constant: -18),
            stackView.bottomAnchor.constraint(equalTo: scrollView.bottomAnchor, constant: -24),
            stackView.widthAnchor.constraint(equalTo: scrollView.widthAnchor, constant: -36)
        ])

        addField(title: "URL Linux-сервера (внутри WireGuard/VPN)", field: urlField, placeholder: "http://10.8.0.1:8765")
        urlField.keyboardType = .URL
        urlField.autocapitalizationType = .none
        urlField.autocorrectionType = .no

        addField(title: "Bearer Token (BOB_AUTH_TOKEN)", field: tokenField, placeholder: "опционально")
        tokenField.autocapitalizationType = .none
        tokenField.autocorrectionType = .no

        let locTitle = makeLabel("Язык превью SFSpeechRecognizer")
        localeSegment.tintColor = UIColor(red: 0.36, green: 0.84, blue: 0.52, alpha: 1.0)
        stackView.addArrangedSubview(locTitle)
        stackView.addArrangedSubview(localeSegment)

        vadLabel.textColor = .white
        vadLabel.font = UIFont.systemFont(ofSize: 13, weight: .medium)
        vadSlider.minimumValue = 0.8
        vadSlider.maximumValue = 4.5
        vadSlider.addTarget(self, action: #selector(onVadChanged), for: .valueChanged)
        stackView.addArrangedSubview(vadLabel)
        stackView.addArrangedSubview(vadSlider)

        stackView.addArrangedSubview(makeSwitchRow(title: "Фоновый Keep-Alive для iOS 12", toggle: keepAliveSwitch))
        stackView.addArrangedSubview(makeSwitchRow(title: "Завершать звонок после речи Боба", toggle: autoEndCallSwitch))

        let checkBtn = UIButton(type: .system)
        checkBtn.setTitle("Проверить связь (/health)", for: .normal)
        checkBtn.backgroundColor = UIColor(red: 0.22, green: 0.52, blue: 0.88, alpha: 1.0)
        checkBtn.setTitleColor(.white, for: .normal)
        checkBtn.layer.cornerRadius = 10
        checkBtn.heightAnchor.constraint(equalToConstant: 42).isActive = true
        checkBtn.addTarget(self, action: #selector(onTestHealth), for: .touchUpInside)
        stackView.addArrangedSubview(checkBtn)

        healthLabel.textColor = UIColor(white: 0.80, alpha: 1.0)
        healthLabel.font = UIFont.systemFont(ofSize: 13)
        healthLabel.textAlignment = .center
        stackView.addArrangedSubview(healthLabel)
    }

    private func addField(title: String, field: UITextField, placeholder: String) {
        stackView.addArrangedSubview(makeLabel(title))
        field.backgroundColor = UIColor(white: 0.20, alpha: 1.0)
        field.textColor = .white
        field.attributedPlaceholder = NSAttributedString(string: placeholder, attributes: [.foregroundColor: UIColor(white: 0.55, alpha: 1.0)])
        field.layer.cornerRadius = 8
        field.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 10, height: 38))
        field.leftViewMode = .always
        field.heightAnchor.constraint(equalToConstant: 40).isActive = true
        stackView.addArrangedSubview(field)
    }

    private func makeLabel(_ text: String) -> UILabel {
        let lbl = UILabel()
        lbl.text = text
        lbl.textColor = UIColor(white: 0.85, alpha: 1.0)
        lbl.font = UIFont.systemFont(ofSize: 13, weight: .semibold)
        return lbl
    }

    private func makeSwitchRow(title: String, toggle: UISwitch) -> UIView {
        let row = UIStackView()
        row.axis = .horizontal
        row.alignment = .center
        row.distribution = .equalSpacing
        let lbl = makeLabel(title)
        row.addArrangedSubview(lbl)
        row.addArrangedSubview(toggle)
        return row
    }

    private func loadValues() {
        let s = AppSettings.shared
        urlField.text = s.serverBaseURL
        tokenField.text = s.authToken
        localeSegment.selectedSegmentIndex = (s.speechLocale == "en-US") ? 1 : 0
        vadSlider.value = Float(s.vadSilenceSeconds)
        onVadChanged()
        keepAliveSwitch.isOn = s.backgroundKeepAliveEnabled
        autoEndCallSwitch.isOn = s.autoEndCallAfterTTS
    }

    private func applyToSettings() {
        let s = AppSettings.shared
        if let url = urlField.text, !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            s.serverBaseURL = url
        }
        s.authToken = tokenField.text ?? ""
        s.speechLocale = (localeSegment.selectedSegmentIndex == 1) ? "en-US" : "ru-RU"
        s.vadSilenceSeconds = TimeInterval(vadSlider.value)
        s.backgroundKeepAliveEnabled = keepAliveSwitch.isOn
        s.autoEndCallAfterTTS = autoEndCallSwitch.isOn
    }

    @objc private func onVadChanged() {
        vadLabel.text = String(format: "Авто-стоп при тишине: %.1f сек", vadSlider.value)
    }

    @objc private func onTestHealth() {
        applyToSettings()
        healthLabel.text = "Проверка..."
        ServerClient.shared.checkHealth { [weak self] ok in
            self?.healthLabel.text = ok ? "OK: Сервер доступен!" : "Ошибка: сервер не отвечает"
            self?.healthLabel.textColor = ok
                ? UIColor(red: 0.32, green: 0.90, blue: 0.52, alpha: 1.0)
                : UIColor(red: 0.96, green: 0.42, blue: 0.38, alpha: 1.0)
        }
    }

    @objc private func onClose() {
        dismiss(animated: true, completion: nil)
    }

    @objc private func onSave() {
        applyToSettings()
        if AppSettings.shared.backgroundKeepAliveEnabled {
            BackgroundKeepAlive.shared.startIfEnabled()
        } else {
            BackgroundKeepAlive.shared.stop()
        }
        ServerClient.shared.reconnect()
        dismiss(animated: true, completion: nil)
    }
}
