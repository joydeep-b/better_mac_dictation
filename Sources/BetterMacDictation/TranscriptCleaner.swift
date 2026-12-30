import Foundation

final class TranscriptCleaner: @unchecked Sendable {
    private let apiKey: String
    private let settings: OpenAISettings
    private let endpoint = "https://api.openai.com/v1/responses"
    private let session: URLSession
    private let log: @Sendable (String) -> Void

    init(
        apiKey: String,
        settings: OpenAISettings = OpenAISettingsStore.load(),
        configuration: URLSessionConfiguration = .ephemeral,
        log: @escaping @Sendable (String) -> Void = { _ in }
    ) {
        self.apiKey = apiKey
        self.settings = settings.normalized
        self.log = log
        // Allow for reasoning time and longer Flex queues. Enter still accepts the draft immediately.
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = self.settings.cleanupServiceTier == .flex ? 120 : 60
        session = URLSession(configuration: configuration)
    }

    func clean(_ raw: String) async -> TranscriptCleanupResult {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return TranscriptCleanupResult(text: raw, reviewRecord: nil)
        }

        let timestamp = Date()
        let maxOutputTokens = maxOutputTokens(for: trimmed)
        let requestPayload = ResponsesCleanupRequest(
            model: settings.cleanupModel,
            instructions: systemPrompt,
            input: trimmed,
            reasoning: ResponsesCleanupRequest.Reasoning(effort: settings.cleanupReasoningEffort.rawValue),
            maxOutputTokens: maxOutputTokens,
            serviceTier: settings.cleanupServiceTier.apiValue
        )
        let requestData = (try? Self.jsonEncoder.encode(requestPayload)) ?? Data()
        let requestJSON = Self.prettyJSONString(fromJSONData: requestData) ?? "(could not encode request JSON)"
        let requestHeaders = [
            "Authorization": "Bearer [REDACTED]",
            "Content-Type": "application/json"
        ]
        let model = settings.cleanupModel
        let reasoningEffort = settings.cleanupReasoningEffort.rawValue
        let serviceTier = "\(settings.cleanupServiceTier.title) (\(settings.cleanupServiceTier.apiValue))"

        // The server may echo a credential in an error. Redact it before review, copy or export.
        func redacted(_ value: String) -> String {
            value.replacingOccurrences(of: apiKey, with: "[REDACTED]")
        }

        func makeRecord(
            httpStatusCode: Int? = nil,
            succeeded: Bool,
            returnedRawFallback: Bool,
            returnedServiceTier: String? = nil,
            parsedCleanedText: String? = nil,
            rawOutputJSON: String? = nil,
            responseJSON: String? = nil,
            rawResponseBody: String? = nil,
            metadataSummary: String = "Metadata\n(not available)",
            errorDescription: String? = nil
        ) -> CleanupReviewRecord {
            CleanupReviewRecord(
                timestamp: timestamp,
                endpoint: endpoint,
                requestHeaders: requestHeaders,
                requestJSON: redacted(requestJSON),
                model: redacted(model),
                reasoningEffort: reasoningEffort,
                serviceTier: serviceTier,
                returnedServiceTier: returnedServiceTier.map(redacted),
                maxOutputTokens: maxOutputTokens,
                httpStatusCode: httpStatusCode,
                succeeded: succeeded,
                returnedRawFallback: returnedRawFallback,
                parsedCleanedText: parsedCleanedText.map(redacted),
                rawOutputJSON: rawOutputJSON.map(redacted),
                responseJSON: responseJSON.map(redacted),
                rawResponseBody: rawResponseBody.map(redacted),
                metadataSummary: redacted(metadataSummary),
                errorDescription: errorDescription.map(redacted)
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
            request.httpBody = requestData

            let maxAttempts = 2
            var attempt = 0
            var data = Data()
            var response: URLResponse = URLResponse()
            while true {
                attempt += 1
                do {
                    (data, response) = try await session.data(for: request)
                } catch {
                    if attempt < maxAttempts, Self.isTransient(error) {
                        log("CLEANUP retry after URL error \((error as NSError).code)")
                        continue
                    }
                    throw error
                }
                if attempt < maxAttempts,
                   let http = response as? HTTPURLResponse,
                   (500..<600).contains(http.statusCode) {
                    log("CLEANUP retry attempt=\(attempt) after HTTP \(http.statusCode)")
                    continue
                }
                break
            }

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
                log("CLEANUP failed HTTP \(httpResponse.statusCode)")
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

            let rawOutputJSON = object["output"].flatMap(Self.prettyJSONString(from:))
            let metadataSummary = metadataSummary(from: object)
            let returnedServiceTier = object["service_tier"] as? String

            let cleanupResponse: ResponsesCleanupResponse
            do {
                cleanupResponse = try Self.jsonDecoder.decode(ResponsesCleanupResponse.self, from: data)
            } catch {
                let message = "Cleanup response did not include text."
                log("CLEANUP failed model=\(model) error=\"\(message)\"")
                return TranscriptCleanupResult(
                    text: raw,
                    reviewRecord: makeRecord(
                        httpStatusCode: httpResponse.statusCode,
                        succeeded: false,
                        returnedRawFallback: true,
                        returnedServiceTier: returnedServiceTier,
                        rawOutputJSON: rawOutputJSON,
                        responseJSON: responseJSON,
                        rawResponseBody: responseBody,
                        metadataSummary: metadataSummary,
                        errorDescription: "\(message) Decode error: \(error.localizedDescription)"
                    )
                )
            }

            let cleaned = (cleanupResponse.cleanedText ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if cleaned.isEmpty {
                let message = "Cleanup response was empty."
                log("CLEANUP failed model=\(model) error=\"\(message)\"")
                return TranscriptCleanupResult(
                    text: raw,
                    reviewRecord: makeRecord(
                        httpStatusCode: httpResponse.statusCode,
                        succeeded: false,
                        returnedRawFallback: true,
                        returnedServiceTier: returnedServiceTier,
                        parsedCleanedText: cleaned,
                        rawOutputJSON: rawOutputJSON,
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
                    returnedServiceTier: returnedServiceTier,
                    parsedCleanedText: cleaned,
                    rawOutputJSON: rawOutputJSON,
                    responseJSON: responseJSON,
                    rawResponseBody: responseBody,
                    metadataSummary: metadataSummary
                )
            )
        } catch {
            log("CLEANUP failed with error code \((error as NSError).code)")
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

    private func maxOutputTokens(for raw: String) -> Int {
        settings.cleanupMaxOutputTokens ?? max(1024, raw.count / 3 * 2 + 1024)
    }

    /// Whether a thrown networking error is worth one automatic retry before falling back to raw text.
    private static func isTransient(_ error: Error) -> Bool {
        guard let urlError = error as? URLError else { return false }
        switch urlError.code {
        case .timedOut, .networkConnectionLost, .cannotConnectToHost:
            return true
        default:
            return false
        }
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

    private func metadataSummary(from object: [String: Any]) -> String {
        var lines = ["Metadata"]
        appendField("id", from: object, to: &lines)
        appendField("object", from: object, to: &lines)
        appendField("created", from: object, to: &lines)
        appendField("model", from: object, to: &lines)
        appendField("system_fingerprint", from: object, to: &lines)
        appendField("service_tier", from: object, to: &lines)
        appendField("status", from: object, to: &lines)

        if let usage = object["usage"] as? [String: Any] {
            lines.append("usage:")
            appendField("input_tokens", from: usage, to: &lines, indent: "  ")
            appendField("output_tokens", from: usage, to: &lines, indent: "  ")
            appendField("total_tokens", from: usage, to: &lines, indent: "  ")
            appendNestedFields("input_tokens_details", from: usage, to: &lines)
            appendNestedFields("output_tokens_details", from: usage, to: &lines)
        }

        let output = object["output"] as? [[String: Any]] ?? []
        for (offset, item) in output.enumerated() {
            lines.append("output[\(offset)]:")
            appendField("id", from: item, to: &lines, indent: "  ")
            appendField("type", from: item, to: &lines, indent: "  ")
            appendField("status", from: item, to: &lines, indent: "  ")
            appendField("role", from: item, to: &lines, indent: "  ")
            appendPresence("content", in: item, to: &lines, indent: "  ")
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

    private static let jsonEncoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()

    private static let jsonDecoder = JSONDecoder()
}

private struct ResponsesCleanupRequest: Encodable {
    let model: String
    let instructions: String
    let input: String
    let reasoning: Reasoning
    let maxOutputTokens: Int
    let serviceTier: String

    struct Reasoning: Encodable {
        let effort: String
    }

    enum CodingKeys: String, CodingKey {
        case model
        case instructions
        case input
        case reasoning
        case maxOutputTokens = "max_output_tokens"
        case serviceTier = "service_tier"
    }
}

private struct ResponsesCleanupResponse: Decodable {
    let outputText: String?
    let output: [OutputItem]?

    var cleanedText: String? {
        if let outputText, !outputText.isEmpty {
            return outputText
        }

        let pieces = output?.flatMap { item in
            item.content?.compactMap(\.text) ?? []
        } ?? []
        let text = pieces.joined()
        return text.isEmpty ? nil : text
    }

    struct OutputItem: Decodable {
        let content: [ContentItem]?
    }

    struct ContentItem: Decodable {
        let text: String?
    }

    enum CodingKeys: String, CodingKey {
        case outputText = "output_text"
        case output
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
