import Foundation

enum BobState {
    case idle
    case listening
    case thinking
    case calling
    case speaking
}

struct TaskRecordDTO: Codable {
    let id: String
    let status: String
    let preview_text: String?
    let transcript: String?
    let tty_output: String?
    let summary_speech: String?
    let verdict: String?
    let audio_url: String?
    let exit_code: Int?
    let error: String?
}

struct CallEventPayload {
    let taskId: String
    let callerName: String
    let status: String
    let transcript: String
    let verdict: String
    let summarySpeech: String
    let audioURL: String?
    let ttyTail: String

    init?(taskId: String, dictionary: [String: Any]) {
        guard let summary = dictionary["summary_speech"] as? String else {
            return nil
        }
        self.taskId = taskId
        self.callerName = (dictionary["caller_name"] as? String) ?? "Bob (Antigravity)"
        self.status = (dictionary["status"] as? String) ?? "completed"
        self.transcript = (dictionary["transcript"] as? String) ?? ""
        self.verdict = (dictionary["verdict"] as? String) ?? "hohoho"
        self.summarySpeech = summary
        self.audioURL = dictionary["audio_url"] as? String
        self.ttyTail = (dictionary["tty_tail"] as? String) ?? ""
    }
}
