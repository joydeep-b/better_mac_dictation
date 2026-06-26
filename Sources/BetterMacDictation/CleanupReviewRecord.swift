import Foundation

struct TranscriptCleanupResult: Sendable {
    let text: String
    let reviewRecord: CleanupReviewRecord?
}

struct CleanupReviewRecord: Sendable {
    let timestamp: Date
    let endpoint: String
    let requestHeaders: [String: String]
    let requestJSON: String
    let model: String
    let reasoningEffort: String
    let maxCompletionTokens: Int
    let httpStatusCode: Int?
    let succeeded: Bool
    let returnedRawFallback: Bool
    let parsedCleanedText: String?
    let rawChoiceJSON: String?
    let responseJSON: String?
    let rawResponseBody: String?
    let metadataSummary: String
    let errorDescription: String?

    var copyAllText: String {
        var sections: [String] = []
        sections.append(
            """
            Summary
            Timestamp: \(Self.timestampFormatter.string(from: timestamp))
            Status: \(succeeded ? "Succeeded" : "Failed")
            Returned raw fallback: \(returnedRawFallback ? "Yes" : "No")
            Endpoint: \(endpoint)
            Model: \(model)
            Reasoning effort: \(reasoningEffort)
            Max completion tokens: \(maxCompletionTokens)
            HTTP status: \(httpStatusCode.map(String.init) ?? "No HTTP response")

            \(metadataSummary)
            """
        )

        sections.append(
            """
            Request Headers
            \(requestHeaders.map { "\($0.key): \($0.value)" }.sorted().joined(separator: "\n"))

            Request JSON
            \(requestJSON)
            """
        )

        sections.append(
            """
            Parsed Cleaned Text
            \(parsedCleanedText ?? "(not available)")

            Raw choices[0] JSON
            \(rawChoiceJSON ?? "(not available)")

            Full Response JSON / Body
            \(responseJSON ?? rawResponseBody ?? "(not available)")
            """
        )

        if let errorDescription {
            sections.append(
                """
                Error
                \(errorDescription)
                """
            )
        }

        return sections.joined(separator: "\n\n---\n\n")
    }

    private static let timestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .medium
        return formatter
    }()
}
