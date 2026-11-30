import Foundation

final class AppSettings {
    static let shared = AppSettings()

    private let defaults = UserDefaults.standard

    private enum Keys {
        static let serverURL = "bob_server_url"
        static let authToken = "bob_auth_token"
        static let speechLocale = "bob_speech_locale"
        static let vadSilenceSeconds = "bob_vad_silence_sec"
        static let vadThresholdDb = "bob_vad_threshold_db"
        static let backgroundKeepAlive = "bob_bg_keep_alive"
        static let autoEndCallAfterTTS = "bob_auto_end_call"
    }

    var serverBaseURL: String {
        get {
            let saved = defaults.string(forKey: Keys.serverURL)?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let saved = saved, !saved.isEmpty {
                return saved
            }
            return "http://10.8.0.1:8765"
        }
        set {
            defaults.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Keys.serverURL)
        }
    }

    var authToken: String {
        get { defaults.string(forKey: Keys.authToken) ?? "" }
        set { defaults.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Keys.authToken) }
    }

    var speechLocale: String {
        get { defaults.string(forKey: Keys.speechLocale) ?? "ru-RU" }
        set { defaults.set(newValue, forKey: Keys.speechLocale) }
    }

    var vadSilenceSeconds: TimeInterval {
        get {
            let val = defaults.double(forKey: Keys.vadSilenceSeconds)
            return val > 0.3 ? val : 2.0
        }
        set { defaults.set(newValue, forKey: Keys.vadSilenceSeconds) }
    }

    var vadThresholdDb: Float {
        get {
            if defaults.object(forKey: Keys.vadThresholdDb) == nil {
                return -38.0
            }
            return defaults.float(forKey: Keys.vadThresholdDb)
        }
        set { defaults.set(newValue, forKey: Keys.vadThresholdDb) }
    }

    var backgroundKeepAliveEnabled: Bool {
        get {
            if defaults.object(forKey: Keys.backgroundKeepAlive) == nil {
                return true
            }
            return defaults.bool(forKey: Keys.backgroundKeepAlive)
        }
        set { defaults.set(newValue, forKey: Keys.backgroundKeepAlive) }
    }

    var autoEndCallAfterTTS: Bool {
        get {
            if defaults.object(forKey: Keys.autoEndCallAfterTTS) == nil {
                return true
            }
            return defaults.bool(forKey: Keys.autoEndCallAfterTTS)
        }
        set { defaults.set(newValue, forKey: Keys.autoEndCallAfterTTS) }
    }
}
