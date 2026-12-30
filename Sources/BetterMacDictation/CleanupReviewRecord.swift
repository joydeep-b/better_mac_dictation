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
    let serviceTier: String
    let returnedServiceTier: String?
    let maxOutputTokens: Int
    let httpStatusCode: Int?
    let succeeded: Bool
    let returnedRawFallback: Bool
    let parsedCleanedText: String?
    let rawOutputJSON: String?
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
            Requested service tier: \(serviceTier)
            Returned service tier: \(returnedServiceTier ?? "(not reported)")
            Max output tokens: \(maxOutputTokens)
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

            Raw output JSON
            \(rawOutputJSON ?? "(not available)")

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

    /// Directory where failed cleanup passes are archived for later inspection.
    static var logsDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library")
            .appendingPathComponent("Logs")
            .appendingPathComponent("BetterMacDictation")
            .appendingPathComponent("cleanup")
    }

    static func prepareLogsDirectory(_ directory: URL) throws {
        let files = FileManager.default
        let permissions: [FileAttributeKey: Any] = [.posixPermissions: 0o700]
        try files.createDirectory(at: directory, withIntermediateDirectories: true, attributes: permissions)
        // Earlier builds may have already created this directory with broader permissions.
        let attributes = try files.attributesOfItem(atPath: directory.path)
        guard attributes[.type] as? FileAttributeType == .typeDirectory else {
            throw CocoaError(.fileWriteNoPermission)
        }
        try files.setAttributes(permissions, ofItemAtPath: directory.path)
    }

    func saveFailureIfEnabled(_ enabled: Bool, in directory: URL = Self.logsDirectory) throws -> URL? {
        guard enabled, !succeeded, returnedRawFallback else { return nil }
        try Self.prepareLogsDirectory(directory)
        let stamp = Self.filenameFormatter.string(from: timestamp)
        let url = directory.appendingPathComponent("cleanup-\(stamp)-\(UUID().uuidString).txt")
        guard FileManager.default.createFile(
            atPath: url.path, contents: Data(copyAllText.utf8), attributes: [.posixPermissions: 0o600]
        ) else {
            throw CocoaError(.fileWriteUnknown)
        }
        return url
    }

    private static let timestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .medium
        return formatter
    }()

    private static let filenameFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        return formatter
    }()
}
