import Foundation
import Network

protocol WebSocketClientDelegate: AnyObject {
    func webSocketDidConnect(_ client: WebSocketClient)
    func webSocket(_ client: WebSocketClient, didReceiveText text: String)
    func webSocketDidDisconnect(_ client: WebSocketClient, error: Error?)
}

/// Minimal RFC 6455 WebSocket client built on Network.framework (iOS 12.0+ compatible).
final class WebSocketClient {
    weak var delegate: WebSocketClientDelegate?

    private let queue = DispatchQueue(label: "com.mytalkingbob.ws")
    private var connection: NWConnection?
    private var receiveBuffer = Data()
    private var handshakeCompleted = false
    private var isStopped = false
    private var pingTimer: DispatchSourceTimer?

    private(set) var isConnected = false

    func connect(url: URL, authToken: String?) {
        queue.async { [weak self] in
            self?.disconnectInternal(notify: false)
            self?.isStopped = false
            self?.startConnection(url: url, authToken: authToken)
        }
    }

    func disconnect() {
        queue.async { [weak self] in
            self?.isStopped = true
            self?.disconnectInternal(notify: false)
        }
    }

    func send(text: String) {
        queue.async { [weak self] in
            guard let self = self, self.isConnected, let data = text.data(using: .utf8) else { return }
            let frame = self.buildClientFrame(opcode: 0x1, payload: data)
            self.connection?.send(content: frame, completion: .contentProcessed { _ in })
        }
    }

    private func startConnection(url: URL, authToken: String?) {
        guard let hostName = url.host else { return }
        let isSecure = (url.scheme?.lowercased() == "wss")
        let defaultPort: UInt16 = isSecure ? 443 : 80
        let portValue = UInt16(url.port ?? Int(defaultPort))

        let parameters: NWParameters
        if isSecure {
            parameters = NWParameters(tls: NWProtocolTLS.Options(), tcp: NWProtocolTCP.Options())
        } else {
            parameters = NWParameters.tcp
        }

        guard let nwPort = NWEndpoint.Port(rawValue: portValue) else { return }
        let conn = NWConnection(host: NWEndpoint.Host(hostName), port: nwPort, using: parameters)
        self.connection = conn
        self.handshakeCompleted = false
        self.receiveBuffer = Data()

        conn.stateUpdateHandler = { [weak self] state in
            guard let self = self else { return }
            switch state {
            case .ready:
                self.sendHandshake(url: url, hostHeader: "\(hostName):\(portValue)", authToken: authToken)
                self.receiveLoop()
            case .failed(let err):
                self.handleDisconnect(error: err)
            case .cancelled:
                self.handleDisconnect(error: nil)
            default:
                break
            }
        }
        conn.start(queue: queue)
    }

    private func sendHandshake(url: URL, hostHeader: String, authToken: String?) {
        var keyBytes = [UInt8](repeating: 0, count: 16)
        for i in 0..<keyBytes.count {
            keyBytes[i] = UInt8.random(in: 0...255)
        }
        let wsKey = Data(keyBytes).base64EncodedString()

        var path = url.path.isEmpty ? "/" : url.path
        if let query = url.query, !query.isEmpty {
            path += "?\(query)"
        }

        var lines = [
            "GET \(path) HTTP/1.1",
            "Host: \(hostHeader)",
            "Upgrade: websocket",
            "Connection: Upgrade",
            "Sec-WebSocket-Key: \(wsKey)",
            "Sec-WebSocket-Version: 13"
        ]
        if let token = authToken, !token.isEmpty {
            lines.append("Authorization: Bearer \(token)")
        }
        lines.append("\r\n")
        let reqString = lines.joined(separator: "\r\n")
        guard let reqData = reqString.data(using: .utf8) else { return }
        connection?.send(content: reqData, completion: .contentProcessed { _ in })
    }

    private func receiveLoop() {
        connection?.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self = self else { return }
            if let data = data, !data.isEmpty {
                self.receiveBuffer.append(data)
                self.processBuffer()
            }
            if isComplete || error != nil {
                self.handleDisconnect(error: error)
                return
            }
            if self.connection != nil && !self.isStopped {
                self.receiveLoop()
            }
        }
    }

    private func processBuffer() {
        if !handshakeCompleted {
            guard let marker = "\r\n\r\n".data(using: .utf8),
                  let range = receiveBuffer.range(of: marker) else {
                return
            }
            let headerData = receiveBuffer.subdata(in: 0..<range.lowerBound)
            receiveBuffer.removeSubrange(0..<range.upperBound)
            let headerStr = String(data: headerData, encoding: .utf8) ?? ""
            guard headerStr.contains("101") else {
                handleDisconnect(error: NSError(domain: "WebSocket", code: 400, userInfo: [NSLocalizedDescriptionKey: "WS upgrade rejected"]))
                return
            }
            handshakeCompleted = true
            isConnected = true
            startPingTimer()
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.delegate?.webSocketDidConnect(self)
            }
        }

        while let frame = parseNextFrame() {
            switch frame.opcode {
            case 0x1: // Text frame
                if let text = String(data: frame.payload, encoding: .utf8) {
                    DispatchQueue.main.async { [weak self] in
                        guard let self = self else { return }
                        self.delegate?.webSocket(self, didReceiveText: text)
                    }
                }
            case 0x8: // Close
                handleDisconnect(error: nil)
                return
            case 0x9: // Ping -> Pong
                let pong = buildClientFrame(opcode: 0xA, payload: frame.payload)
                connection?.send(content: pong, completion: .contentProcessed { _ in })
            case 0xA: // Pong
                break
            default:
                break
            }
        }
    }

    private func parseNextFrame() -> (opcode: UInt8, payload: Data)? {
        guard receiveBuffer.count >= 2 else { return nil }
        let b0 = receiveBuffer[receiveBuffer.startIndex]
        let b1 = receiveBuffer[receiveBuffer.startIndex + 1]
        let opcode = b0 & 0x0F
        let isMasked = (b1 & 0x80) != 0
        var length = UInt64(b1 & 0x7F)
        var offset = 2

        if length == 126 {
            guard receiveBuffer.count >= offset + 2 else { return nil }
            length = (UInt64(receiveBuffer[offset]) << 8) | UInt64(receiveBuffer[offset + 1])
            offset += 2
        } else if length == 127 {
            guard receiveBuffer.count >= offset + 8 else { return nil }
            var val: UInt64 = 0
            for i in 0..<8 {
                val = (val << 8) | UInt64(receiveBuffer[offset + i])
            }
            length = val
            offset += 8
        }

        var maskKey: [UInt8] = []
        if isMasked {
            guard receiveBuffer.count >= offset + 4 else { return nil }
            maskKey = Array(receiveBuffer[offset..<(offset + 4)])
            offset += 4
        }

        let totalNeeded = offset + Int(length)
        guard receiveBuffer.count >= totalNeeded else { return nil }

        var payload = Data(receiveBuffer[offset..<totalNeeded])
        receiveBuffer.removeSubrange(0..<totalNeeded)

        if isMasked {
            var bytes = [UInt8](payload)
            for i in 0..<bytes.count {
                bytes[i] ^= maskKey[i % 4]
            }
            payload = Data(bytes)
        }
        return (opcode, payload)
    }

    private func buildClientFrame(opcode: UInt8, payload: Data) -> Data {
        var frame = Data()
        frame.append(0x80 | (opcode & 0x0F))

        let len = payload.count
        if len < 126 {
            frame.append(0x80 | UInt8(len))
        } else if len <= 65535 {
            frame.append(0x80 | 126)
            frame.append(UInt8((len >> 8) & 0xFF))
            frame.append(UInt8(len & 0xFF))
        } else {
            frame.append(0x80 | 127)
            for shift in stride(from: 56, through: 0, by: -8) {
                frame.append(UInt8((UInt64(len) >> shift) & 0xFF))
            }
        }

        let mask: [UInt8] = (0..<4).map { _ in UInt8.random(in: 0...255) }
        frame.append(contentsOf: mask)

        var maskedPayload = [UInt8](payload)
        for i in 0..<maskedPayload.count {
            maskedPayload[i] ^= mask[i % 4]
        }
        frame.append(contentsOf: maskedPayload)
        return frame
    }

    private func startPingTimer() {
        stopPingTimer()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 20, repeating: 20)
        timer.setEventHandler { [weak self] in
            guard let self = self, self.isConnected else { return }
            self.send(text: "ping")
        }
        timer.resume()
        pingTimer = timer
    }

    private func stopPingTimer() {
        pingTimer?.cancel()
        pingTimer = nil
    }

    private func handleDisconnect(error: Error?) {
        let wasConnected = isConnected || connection != nil
        disconnectInternal(notify: wasConnected, error: error)
    }

    private func disconnectInternal(notify: Bool, error: Error? = nil) {
        stopPingTimer()
        isConnected = false
        handshakeCompleted = false
        connection?.stateUpdateHandler = nil
        connection?.cancel()
        connection = nil
        if notify {
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.delegate?.webSocketDidDisconnect(self, error: error)
            }
        }
    }
}
