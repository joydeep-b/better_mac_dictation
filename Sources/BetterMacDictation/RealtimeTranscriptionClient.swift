@preconcurrency import Foundation

final class RealtimeTranscriptionClient: @unchecked Sendable {
    var onDelta: ((String) -> Void)?
    var onCompleted: ((String) -> Void)?
    var onError: ((String) -> Void)?

    private let apiKey: String
    private let settings: OpenAISettings
    private lazy var session = URLSession(configuration: .default)
    private var task: URLSessionWebSocketTask?
    private let sendQueue = DispatchQueue(label: "BetterMacDictation.RealtimeSend")
    private var isConnected = false

    init(apiKey: String, settings: OpenAISettings = OpenAISettingsStore.load()) {
        self.apiKey = apiKey
        self.settings = settings.normalized
    }

    func connect() async throws {
        var components = URLComponents(string: "wss://api.openai.com/v1/realtime")!
        components.queryItems = [URLQueryItem(name: "intent", value: "transcription")]
        guard let url = components.url else {
            throw DictationError.network("Could not build Realtime WebSocket URL.")
        }

        var request = URLRequest(url: url)
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")

        let task = session.webSocketTask(with: request)
        self.task = task
        task.resume()
        isConnected = true
        receiveLoop()
        sendJSON([
            "type": "session.update",
            "session": [
                "type": "transcription",
                "audio": [
                    "input": [
                        "format": [
                            "type": "audio/pcm",
                            "rate": 24_000
                        ],
                        "transcription": [
                            "model": settings.transcriptionModel,
                            "language": settings.transcriptionLanguage,
                            "delay": settings.transcriptionDelay.rawValue
                        ],
                        "turn_detection": NSNull()
                    ]
                ]
            ]
        ])
    }

    func sendAudio(_ data: Data) {
        guard isConnected, !data.isEmpty else { return }
        let encoded = data.base64EncodedString()
        sendJSON([
            "type": "input_audio_buffer.append",
            "audio": encoded
        ])
    }

    func commitAudio() {
        guard isConnected else { return }
        sendJSON(["type": "input_audio_buffer.commit"])
    }

    func close() {
        isConnected = false
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
    }

    private func sendJSON(_ object: [String: Any]) {
        let text: String
        do {
            let data = try JSONSerialization.data(withJSONObject: object)
            text = String(decoding: data, as: UTF8.self)
        } catch {
            onError?(error.localizedDescription)
            return
        }

        sendQueue.async { [weak self] in
            guard let self, let task = self.task else { return }
            task.send(.string(text)) { [weak self] error in
                if let self, self.isConnected, let error {
                    self.reportError("Realtime send failed: \(error.localizedDescription)")
                }
            }
        }
    }

    private func receiveLoop() {
        task?.receive { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let message):
                self.handle(message)
                if self.isConnected {
                    self.receiveLoop()
                }
            case .failure(let error):
                if self.isConnected {
                    self.reportError("Realtime receive failed: \(error.localizedDescription); closeCode=\(self.task?.closeCode.rawValue ?? -1)")
                }
            }
        }
    }

    private func handle(_ message: URLSessionWebSocketTask.Message) {
        let data: Data
        switch message {
        case .data(let messageData):
            data = messageData
        case .string(let text):
            data = Data(text.utf8)
        @unknown default:
            return
        }

        guard
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let type = object["type"] as? String
        else {
            return
        }

        switch type {
        case "conversation.item.input_audio_transcription.delta":
            if let delta = object["delta"] as? String {
                onDelta?(delta)
            }
        case "conversation.item.input_audio_transcription.completed":
            if let transcript = object["transcript"] as? String {
                onCompleted?(transcript)
            }
        case "error":
            let errorObject = object["error"] as? [String: Any]
            let message = errorObject?["message"] as? String ?? "Unknown Realtime API error."
            let type = errorObject?["type"] as? String
            let code = errorObject?["code"] as? String
            let param = errorObject?["param"] as? String
            let details = [
                type.map { "type=\($0)" },
                code.map { "code=\($0)" },
                param.map { "param=\($0)" }
            ].compactMap { $0 }.joined(separator: ", ")
            reportError(details.isEmpty ? message : "\(message) (\(details))")
            close()
        default:
            break
        }
    }

    private func reportError(_ message: String) {
        onError?(message)
    }
}
