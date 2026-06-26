import Foundation

final class TranscriptCleaner: @unchecked Sendable {
    private let apiKey: String
    // private let model = "gpt-5.4-mini"
    private let model = "gpt-5.5"
    private let endpoint = "https://api.openai.com/v1/chat/completions"
    private let reasoningEffort = "low"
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

    func clean(_ raw: String) async -> TranscriptCleanupResult {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return TranscriptCleanupResult(text: raw, reviewRecord: nil)
        }

        let timestamp = Date()
        let maxCompletionTokens = maxCompletionTokens(for: trimmed)
        let requestBody: [String: Any] = [
            "model": model,
            "reasoning_effort": reasoningEffort,
            "max_completion_tokens": maxCompletionTokens,
            "messages": [
                [
                    "role": "system",
                    "content": systemPrompt
                ],
                [
                    "role": "user",
                    "content": trimmed
                ]
            ]
        ]
        let requestJSON = Self.prettyJSONString(from: requestBody) ?? "(could not encode request JSON)"
        let requestHeaders = [
            "Authorization": "Bearer [REDACTED]",
            "Content-Type": "application/json"
        ]

        func makeRecord(
            httpStatusCode: Int? = nil,
            succeeded: Bool,
            returnedRawFallback: Bool,
            parsedCleanedText: String? = nil,
            rawChoiceJSON: String? = nil,
            responseJSON: String? = nil,
            rawResponseBody: String? = nil,
            metadataSummary: String = "Metadata\n(not available)",
            errorDescription: String? = nil
        ) -> CleanupReviewRecord {
            CleanupReviewRecord(
                timestamp: timestamp,
                endpoint: endpoint,
                requestHeaders: requestHeaders,
                requestJSON: requestJSON,
                model: model,
                reasoningEffort: reasoningEffort,
                maxCompletionTokens: maxCompletionTokens,
                httpStatusCode: httpStatusCode,
                succeeded: succeeded,
                returnedRawFallback: returnedRawFallback,
                parsedCleanedText: parsedCleanedText,
                rawChoiceJSON: rawChoiceJSON,
                responseJSON: responseJSON,
                rawResponseBody: rawResponseBody,
                metadataSummary: metadataSummary,
                errorDescription: errorDescription
            )
        }

        guard let url = URL(string: endpoint) else {
            let message = "Could not build cleanup URL."
            log("CLEANUP failed model=\(model) error=\"\(message)\"")
            return TranscriptCleanupResult(
                text: raw,
                reviewRecord: makeRecord(succeeded: false, returnedRawFallback: true, errorDescription: message)
            )
        }

        do {
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: requestBody)

            let (data, response) = try await session.data(for: request)
            let responseBody = String(data: data, encoding: .utf8) ?? "<\(data.count) bytes; not valid UTF-8>"
            let responseJSON = Self.prettyJSONString(fromJSONData: data)

            guard let httpResponse = response as? HTTPURLResponse else {
                let message = "Cleanup request did not return an HTTP response."
                log("CLEANUP failed model=\(model) error=\"\(message)\"")
                return TranscriptCleanupResult(
                    text: raw,
                    reviewRecord: makeRecord(
                        succeeded: false,
                        returnedRawFallback: true,
                        responseJSON: responseJSON,
                        rawResponseBody: responseBody,
                        errorDescription: message
                    )
                )
            }

            guard (200..<300).contains(httpResponse.statusCode) else {
                let message = "Cleanup request failed with HTTP \(httpResponse.statusCode): \(apiErrorSummary(from: data))"
                log("CLEANUP failed model=\(model) error=\"\(message)\"")
                return TranscriptCleanupResult(
                    text: raw,
                    reviewRecord: makeRecord(
                        httpStatusCode: httpResponse.statusCode,
                        succeeded: false,
                        returnedRawFallback: true,
                        responseJSON: responseJSON,
                        rawResponseBody: responseBody,
                        errorDescription: message
                    )
                )
            }

            guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                let message = "Cleanup response was not a JSON object."
                log("CLEANUP failed model=\(model) error=\"\(message)\"")
                return TranscriptCleanupResult(
                    text: raw,
                    reviewRecord: makeRecord(
                        httpStatusCode: httpResponse.statusCode,
                        succeeded: false,
                        returnedRawFallback: true,
                        responseJSON: responseJSON,
                        rawResponseBody: responseBody,
                        errorDescription: message
                    )
                )
            }

            let choices = object["choices"] as? [[String: Any]]
            let firstChoice = choices?.first
            let rawChoiceJSON = firstChoice.flatMap(Self.prettyJSONString(from:))
            let metadataSummary = metadataSummary(from: object, firstChoice: firstChoice)

            guard
                let firstChoice,
                let message = firstChoice["message"] as? [String: Any],
                let content = message["content"] as? String
            else {
                let message = "Cleanup response did not include text."
                log("CLEANUP failed model=\(model) error=\"\(message)\"")
                return TranscriptCleanupResult(
                    text: raw,
                    reviewRecord: makeRecord(
                        httpStatusCode: httpResponse.statusCode,
                        succeeded: false,
                        returnedRawFallback: true,
                        rawChoiceJSON: rawChoiceJSON,
                        responseJSON: responseJSON,
                        rawResponseBody: responseBody,
                        metadataSummary: metadataSummary,
                        errorDescription: message
                    )
                )
            }

            let cleaned = content.trimmingCharacters(in: .whitespacesAndNewlines)
            if cleaned.isEmpty {
                let message = "Cleanup response was empty."
                log("CLEANUP failed model=\(model) error=\"\(message)\"")
                return TranscriptCleanupResult(
                    text: raw,
                    reviewRecord: makeRecord(
                        httpStatusCode: httpResponse.statusCode,
                        succeeded: false,
                        returnedRawFallback: true,
                        parsedCleanedText: cleaned,
                        rawChoiceJSON: rawChoiceJSON,
                        responseJSON: responseJSON,
                        rawResponseBody: responseBody,
                        metadataSummary: metadataSummary,
                        errorDescription: message
                    )
                )
            }

            return TranscriptCleanupResult(
                text: cleaned,
                reviewRecord: makeRecord(
                    httpStatusCode: httpResponse.statusCode,
                    succeeded: true,
                    returnedRawFallback: false,
                    parsedCleanedText: cleaned,
                    rawChoiceJSON: rawChoiceJSON,
                    responseJSON: responseJSON,
                    rawResponseBody: responseBody,
                    metadataSummary: metadataSummary
                )
            )
        } catch {
            log("CLEANUP failed model=\(model) error=\"\(error.localizedDescription)\"")
            return TranscriptCleanupResult(
                text: raw,
                reviewRecord: makeRecord(
                    succeeded: false,
                    returnedRawFallback: true,
                    errorDescription: error.localizedDescription
                )
            )
        }
    }

    private func maxCompletionTokens(for raw: String) -> Int {
        max(1024, raw.count / 3 * 2 + 1024)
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
        Clean up the following result of speech to text transcription. Make appropriate edits to remove disfluencies, awkward spoken flaws, replace dictated punctuation with the appropriate keyboard punctuation, etc. The result should preserve the original intent and wording as much as possible while formatting it as if it were typed on the keyboard.
        
        Return only the cleaned text, with no explanation, no markdown, and no surrounding quotes.
        """
    }

    private func metadataSummary(from object: [String: Any], firstChoice: [String: Any]?) -> String {
        var lines = ["Metadata"]
        appendField("id", from: object, to: &lines)
        appendField("object", from: object, to: &lines)
        appendField("created", from: object, to: &lines)
        appendField("model", from: object, to: &lines)
        appendField("system_fingerprint", from: object, to: &lines)
        appendField("service_tier", from: object, to: &lines)

        if let usage = object["usage"] as? [String: Any] {
            lines.append("usage:")
            appendField("prompt_tokens", from: usage, to: &lines, indent: "  ")
            appendField("completion_tokens", from: usage, to: &lines, indent: "  ")
            appendField("total_tokens", from: usage, to: &lines, indent: "  ")
            appendNestedFields("prompt_tokens_details", from: usage, to: &lines)
            appendNestedFields("completion_tokens_details", from: usage, to: &lines)
        }

        let choices = object["choices"] as? [[String: Any]] ?? firstChoice.map { [$0] } ?? []
        for (offset, choice) in choices.enumerated() {
            lines.append("choices[\(offset)]:")
            appendField("index", from: choice, to: &lines, indent: "  ")
            appendField("finish_reason", from: choice, to: &lines, indent: "  ")
            if let message = choice["message"] as? [String: Any] {
                lines.append("  message:")
                appendField("role", from: message, to: &lines, indent: "    ")
                appendField("refusal", from: message, to: &lines, indent: "    ")
                appendPresence("content", in: message, to: &lines, indent: "    ")
                appendPresence("tool_calls", in: message, to: &lines, indent: "    ")
                appendPresence("function_call", in: message, to: &lines, indent: "    ")
            }
            appendPresence("logprobs", in: choice, to: &lines, indent: "  ")
        }

        return lines.count == 1 ? "Metadata\n(not available)" : lines.joined(separator: "\n")
    }

    private func appendNestedFields(_ key: String, from object: [String: Any], to lines: inout [String]) {
        guard let nested = object[key] as? [String: Any] else { return }
        lines.append("  \(key):")
        for nestedKey in nested.keys.sorted() {
            appendField(nestedKey, from: nested, to: &lines, indent: "    ")
        }
    }

    private func appendField(_ key: String, from object: [String: Any], to lines: inout [String], indent: String = "") {
        guard let value = object[key], !(value is NSNull) else { return }
        lines.append("\(indent)\(key): \(String(describing: value))")
    }

    private func appendPresence(_ key: String, in object: [String: Any], to lines: inout [String], indent: String = "") {
        guard let value = object[key], !(value is NSNull) else { return }
        if let text = value as? String {
            lines.append("\(indent)\(key): \(text.isEmpty ? "(empty string)" : "present (\(text.count) chars)")")
        } else {
            lines.append("\(indent)\(key): present")
        }
    }

    private static func prettyJSONString(from object: Any) -> String? {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
        else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    private static func prettyJSONString(fromJSONData data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) else { return nil }
        return prettyJSONString(from: object)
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
