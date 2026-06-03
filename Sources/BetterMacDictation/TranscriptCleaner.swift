import Foundation

final class TranscriptCleaner: @unchecked Sendable {
    private let apiKey: String
    // private let model = "gpt-5.4-mini"
    private let model = "gpt-5.5"
    private let session: URLSession
    private let log: @Sendable (String) -> Void

    init(apiKey: String, log: @escaping @Sendable (String) -> Void = { _ in }) {
        self.apiKey = apiKey
        self.log = log
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 8
        configuration.timeoutIntervalForResource = 12
        session = URLSession(configuration: configuration)
    }

    func clean(_ raw: String) async -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return raw }

        do {
            return try await requestCleanup(for: trimmed)
        } catch {
            log("CLEANUP failed model=\(model) error=\"\(error.localizedDescription)\"")
            return raw
        }
    }

    private func requestCleanup(for raw: String) async throws -> String {
        guard let url = URL(string: "https://api.openai.com/v1/chat/completions") else {
            throw DictationError.network("Could not build cleanup URL.")
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": model,
            "reasoning_effort": "low",
            "max_completion_tokens": maxCompletionTokens(for: raw),
            "messages": [
                [
                    "role": "system",
                    "content": systemPrompt
                ],
                [
                    "role": "user",
                    "content": raw
                ]
            ]
        ])

        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw DictationError.network("Cleanup request did not return an HTTP response.")
        }

        guard (200..<300).contains(httpResponse.statusCode) else {
            throw DictationError.network("Cleanup request failed with HTTP \(httpResponse.statusCode): \(apiErrorSummary(from: data))")
        }
        guard
            let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            let choices = object["choices"] as? [[String: Any]],
            let first = choices.first,
            let message = first["message"] as? [String: Any],
            let content = message["content"] as? String
        else {
            throw DictationError.network("Cleanup response did not include text.")
        }

        let cleaned = content.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty {
            throw DictationError.network("Cleanup response was empty.")
        }
        return cleaned
    }

    private func maxCompletionTokens(for raw: String) -> Int {
        min(max(128, raw.count / 3 + 64), 1024)
    }

    private func apiErrorSummary(from data: Data) -> String {
        guard
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let error = object["error"] as? [String: Any]
        else {
            return "api_error=unparseable"
        }

        let fields = [
            ("type", error["type"] as? String),
            ("code", error["code"] as? String),
            ("param", error["param"] as? String),
            ("message", error["message"] as? String)
        ]

        let summary = fields.compactMap { key, value -> String? in
            guard let value, !value.isEmpty else { return nil }
            return "\(key)=\"\(value.abbreviatedForCleanupLog)\""
        }.joined(separator: " ")

        return summary.isEmpty ? "api_error=missing_fields" : summary
    }

    private var systemPrompt: String {
        """
        Clean up the following result of speech to text transcription. Make appropriate edits to remove disfluencies, awkward spoken flaws, etc. The result should preserve the original intent and wording as much as possible while formatting it as if it were typed on the keyboard.
        
        Return only the cleaned text, with no explanation, no markdown, and no surrounding quotes.
        """
    }
}

private extension String {
    var abbreviatedForCleanupLog: String {
        if count <= 240 {
            return self
        }
        let end = index(startIndex, offsetBy: 237)
        return String(self[..<end]) + "..."
    }
}
