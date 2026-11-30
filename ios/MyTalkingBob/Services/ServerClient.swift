import Foundation

protocol ServerClientDelegate: AnyObject {
    func serverClient(_ client: ServerClient, didChangeConnection connected: Bool)
    func serverClient(_ client: ServerClient, didReceiveTaskUpdate taskId: String, status: String, transcript: String?)
    func serverClient(_ client: ServerClient, didReceiveProgress taskId: String, chunk: String)
    func serverClient(_ client: ServerClient, didReceiveCallEvent event: CallEventPayload)
}

final class ServerClient: WebSocketClientDelegate {
    static let shared = ServerClient()

    weak var delegate: ServerClientDelegate?

    private let session: URLSession
    private let wsClient = WebSocketClient()
    private var lastSeq: Int = 0
    private var isStarted = false
    private var isPolling = false
    private var reconnectWorkItem: DispatchWorkItem?

    private(set) var isConnected = false

    private init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 35
        cfg.timeoutIntervalForResource = 65
        self.session = URLSession(configuration: cfg)
        self.wsClient.delegate = self
    }

    func startRealtimeLoop() {
        isStarted = true
        connectWebSocket()
        startLongPollIfNeeded()
    }

    func reconnect() {
        wsClient.disconnect()
        isPolling = false
        startRealtimeLoop()
    }

    func stop() {
        isStarted = false
        reconnectWorkItem?.cancel()
        wsClient.disconnect()
    }

    private func connectWebSocket() {
        guard isStarted, let base = URL(string: AppSettings.shared.serverBaseURL) else { return }
        var comps = URLComponents(url: base, resolvingAgainstBaseURL: false)
        comps?.scheme = (base.scheme?.lowercased() == "https") ? "wss" : "ws"
        comps?.path = "/ws"
        let token = AppSettings.shared.authToken
        if !token.isEmpty {
            comps?.queryItems = [URLQueryItem(name: "token", value: token)]
        }
        if let wsURL = comps?.url {
            wsClient.connect(url: wsURL, authToken: token)
        }
    }

    private func scheduleReconnect() {
        reconnectWorkItem?.cancel()
        guard isStarted else { return }
        let item = DispatchWorkItem { [weak self] in
            self?.connectWebSocket()
        }
        reconnectWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.0, execute: item)
    }

    private func startLongPollIfNeeded() {
        guard isStarted, !isPolling else { return }
        isPolling = true
        pollNext()
    }

    private func pollNext() {
        guard isStarted else {
            isPolling = false
            return
        }
        guard let req = makeRequest(path: "/api/events/poll?since=\(lastSeq)&timeout=20", method: "GET") else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 5.0) { [weak self] in
                self?.pollNext()
            }
            return
        }

        session.dataTask(with: req) { [weak self] data, _, error in
            guard let self = self else { return }
            if let data = data,
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if let latest = json["latest_seq"] as? Int, latest > self.lastSeq {
                    self.lastSeq = latest
                }
                if let events = json["events"] as? [[String: Any]] {
                    for ev in events {
                        self.handleEventDictionary(ev)
                    }
                }
                if !self.isConnected {
                    DispatchQueue.main.async {
                        self.isConnected = true
                        self.delegate?.serverClient(self, didChangeConnection: true)
                    }
                }
                DispatchQueue.main.async {
                    self.pollNext()
                }
            } else {
                let delay: TimeInterval = (error != nil) ? 4.0 : 2.0
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    self.pollNext()
                }
            }
        }.resume()
    }

    // MARK: - REST API

    func checkHealth(completion: @escaping (Bool) -> Void) {
        guard let req = makeRequest(path: "/health", method: "GET") else {
            completion(false)
            return
        }
        session.dataTask(with: req) { _, resp, _ in
            let ok = (resp as? HTTPURLResponse)?.statusCode == 200
            DispatchQueue.main.async { completion(ok) }
        }.resume()
    }

    func uploadVoiceTask(audioFileURL: URL?, previewText: String, completion: @escaping (Result<TaskRecordDTO, Error>) -> Void) {
        let boundary = "Boundary-\(UUID().uuidString)"
        guard var req = makeRequest(path: "/api/tasks", method: "POST") else {
            completion(.failure(NSError(domain: "ServerClient", code: -1, userInfo: [NSLocalizedDescriptionKey: "Некорректный URL сервера"])))
            return
        }
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

        var body = Data()
        func appendField(name: String, value: String) {
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".data(using: .utf8)!)
            body.append("\(value)\r\n".data(using: .utf8)!)
        }

        appendField(name: "preview_text", value: previewText)
        appendField(name: "device_id", value: "iphone6-ios12")

        if let audioURL = audioFileURL, let audioData = try? Data(contentsOf: audioURL) {
            let filename = audioURL.lastPathComponent
            let mime = audioURL.pathExtension.lowercased() == "wav" ? "audio/wav" : "audio/m4a"
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"audio\"; filename=\"\(filename)\"\r\n".data(using: .utf8)!)
            body.append("Content-Type: \(mime)\r\n\r\n".data(using: .utf8)!)
            body.append(audioData)
            body.append("\r\n".data(using: .utf8)!)
        }
        body.append("--\(boundary)--\r\n".data(using: .utf8)!)
        req.httpBody = body

        session.dataTask(with: req) { data, resp, error in
            self.decodeTaskResponse(data: data, resp: resp, error: error, completion: completion)
        }.resume()
    }

    func sendTextTask(prompt: String, completion: @escaping (Result<TaskRecordDTO, Error>) -> Void) {
        guard var req = makeRequest(path: "/api/tasks/text", method: "POST") else {
            completion(.failure(NSError(domain: "ServerClient", code: -1, userInfo: [NSLocalizedDescriptionKey: "Некорректный URL сервера"])))
            return
        }
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let payload: [String: Any] = ["prompt": prompt, "device_id": "iphone6-ios12"]
        req.httpBody = try? JSONSerialization.data(withJSONObject: payload)

        session.dataTask(with: req) { data, resp, error in
            self.decodeTaskResponse(data: data, resp: resp, error: error, completion: completion)
        }.resume()
    }

    func triggerDebugCall(completion: @escaping (Bool) -> Void) {
        guard var req = makeRequest(path: "/api/debug/call", method: "POST") else {
            completion(false)
            return
        }
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["generate_tts": true])
        session.dataTask(with: req) { _, resp, _ in
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            DispatchQueue.main.async { completion((200...299).contains(code)) }
        }.resume()
    }

    func downloadAudio(relativePath: String, completion: @escaping (URL?) -> Void) {
        guard let req = makeRequest(path: relativePath, method: "GET") else {
            completion(nil)
            return
        }
        session.dataTask(with: req) { data, resp, _ in
            guard let data = data, !data.isEmpty,
                  let http = resp as? HTTPURLResponse,
                  (200...299).contains(http.statusCode) else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            let ext = http.mimeType?.contains("wav") == true ? "wav" : "mp3"
            let dst = FileManager.default.temporaryDirectory.appendingPathComponent("bob-tts-\(UUID().uuidString).\(ext)")
            do {
                try data.write(to: dst)
                DispatchQueue.main.async { completion(dst) }
            } catch {
                DispatchQueue.main.async { completion(nil) }
            }
        }.resume()
    }

    // MARK: - Helpers

    private func makeRequest(path: String, method: String) -> URLRequest? {
        let baseStr = AppSettings.shared.serverBaseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let normalizedPath = path.hasPrefix("/") ? path : "/\(path)"
        guard let url = URL(string: baseStr + normalizedPath) else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = method
        let token = AppSettings.shared.authToken
        if !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        return req
    }

    private func decodeTaskResponse(data: Data?, resp: URLResponse?, error: Error?, completion: @escaping (Result<TaskRecordDTO, Error>) -> Void) {
        if let error = error {
            DispatchQueue.main.async { completion(.failure(error)) }
            return
        }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(code), let data = data else {
            let msg = data.flatMap { String(data: $0, encoding: .utf8) } ?? "HTTP \(code)"
            DispatchQueue.main.async {
                completion(.failure(NSError(domain: "ServerClient", code: code, userInfo: [NSLocalizedDescriptionKey: msg])))
            }
            return
        }
        do {
            let dto = try JSONDecoder().decode(TaskRecordDTO.self, from: data)
            DispatchQueue.main.async { completion(.success(dto)) }
        } catch {
            DispatchQueue.main.async { completion(.failure(error)) }
        }
    }

    private func handleEventDictionary(_ dict: [String: Any]) {
        if let seq = dict["seq"] as? Int {
            if seq <= lastSeq {
                return
            }
            lastSeq = seq
        }
        guard let type = dict["type"] as? String,
              let taskId = dict["task_id"] as? String,
              let payload = dict["payload"] as? [String: Any] else {
            return
        }

        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            switch type {
            case "task_updated":
                let status = (payload["status"] as? String) ?? "running"
                let transcript = payload["transcript"] as? String
                self.delegate?.serverClient(self, didReceiveTaskUpdate: taskId, status: status, transcript: transcript)
            case "task_progress":
                if let chunk = payload["chunk"] as? String {
                    self.delegate?.serverClient(self, didReceiveProgress: taskId, chunk: chunk)
                }
            case "call_event":
                if let callPayload = CallEventPayload(taskId: taskId, dictionary: payload) {
                    self.delegate?.serverClient(self, didReceiveCallEvent: callPayload)
                }
            default:
                break
            }
        }
    }

    // MARK: - WebSocketClientDelegate

    func webSocketDidConnect(_ client: WebSocketClient) {
        isConnected = true
        delegate?.serverClient(self, didChangeConnection: true)
    }

    func webSocket(_ client: WebSocketClient, didReceiveText text: String) {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return
        }
        if let type = json["type"] as? String, type == "hello", let seq = json["latest_seq"] as? Int {
            if seq > lastSeq { lastSeq = seq }
            return
        }
        handleEventDictionary(json)
    }

    func webSocketDidDisconnect(_ client: WebSocketClient, error: Error?) {
        isConnected = false
        delegate?.serverClient(self, didChangeConnection: false)
        scheduleReconnect()
    }
}
