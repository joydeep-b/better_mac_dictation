import Foundation

final class TranscriptCleaner: @unchecked Sendable {
    private let apiKey: String
    private let model = "gpt-5.4-mini"
    private let session: URLSession

    init(apiKey: String) {
        self.apiKey = apiKey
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
        guard let httpResponse = response as? HTTPURLResponse,
              (200..<300).contains(httpResponse.statusCode) else {
            throw DictationError.network("Cleanup request failed.")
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
        return cleaned.isEmpty ? raw : cleaned
    }

    private func maxCompletionTokens(for raw: String) -> Int {
        min(max(128, raw.count / 3 + 64), 1024)
    }

    private var systemPrompt: String {
        """
        Clean up the following raw output from a real-time speech-to-text transcription of a single user's dictation. Correct for any likely transcription errors, context-appropriate terminology (e.g., the user probably meant "SATA" not "SatA" when talking about a hard drive). Replace with any implied punctuation, including when they explicitly said things like "full stop" or "comma". Correct any capitalization errors or misspellings or punctuation errors, but hew as closely as possible to the user's dictated text.

        Some examples:
        - "Check the file cash for hits during program loop" -> "Check the file cache for hits during program loop"
        - "Write a pie thin program" -> "Write a Python program"
        - "Add a Jason field to the API" -> "Add a JSON field to the API"
        - "I am going to the office exclamation mark" -> "I am going to the office!"
        - "I am um going to the office exclamation mark" -> "I am going to the office!"
        - "Add a button to the gooey app" -> "Add a button to the GUI app"
        
        Return only the cleaned text, with no explanation, no markdown, and no surrounding quotes.
        """
    }
}
