import Foundation
import Testing
import os
@testable import BetterMacDictation

@Test func settingsPreserveSavedTiersAndRequireOptIn() throws {
    let name = "BetterMacDictationTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }

    var settings = OpenAISettingsStore.load(from: defaults)
    #expect(settings.cleanupServiceTier == .priority)
    #expect(!settings.saveFailedCleanupReports)
    for tier in CleanupServiceTier.allCases {
        settings.cleanupServiceTier = tier
        settings.saveFailedCleanupReports = true
        OpenAISettingsStore.save(settings, to: defaults)
        #expect(OpenAISettingsStore.load(from: defaults) == settings)
    }
    OpenAISettingsStore.save(.defaults, to: defaults)
    #expect(!OpenAISettingsStore.load(from: defaults).saveFailedCleanupReports)
}

// Intercept every request in the test session. No API key or live account is needed.
private final class CleanupStub: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let success = request.value(forHTTPHeaderField: "Authorization") == "Bearer sample-success"
        let response = HTTPURLResponse(url: request.url!, statusCode: success ? 200 : 503,
                                       httpVersion: nil, headerFields: nil)!
        let json = success
            ? #"{"service_tier":"default","output_text":"Hello."}"#
            : #"{"error":{"message":"sample-failure rejected private dictation"}}"#
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Test func successfulCleanupReportsBothTiersWithoutSaving() async throws {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [CleanupStub.self]
    let cleaner = TranscriptCleaner(apiKey: "sample-success", settings: .defaults, configuration: config)
    let result = await cleaner.clean("hello")
    let record = try #require(result.reviewRecord)
    #expect(result.text == "Hello.")
    #expect(record.copyAllText.contains("Requested service tier: Priority (priority)"))
    #expect(record.copyAllText.contains("Returned service tier: default"))
    #expect(!record.copyAllText.contains("sample-success"))
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let saved = try record.saveFailureIfEnabled(true, in: directory)
    #expect(saved == nil)
    #expect(!FileManager.default.fileExists(atPath: directory.path))
}

@Test func failedCleanupRetriesOnceAndOnlyWritesPrivateReportsWithConsent() async throws {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [CleanupStub.self]
    let logs = OSAllocatedUnfairLock(initialState: [String]())
    let cleaner = TranscriptCleaner(apiKey: "sample-failure", settings: .defaults, configuration: config) { line in
        logs.withLock { $0.append(line) }
    }
    let result = await cleaner.clean("private dictation")
    let record = try #require(result.reviewRecord)
    #expect(result.text == "private dictation")
    #expect(record.returnedRawFallback)
    let lines = logs.withLock { $0 }
    #expect(lines.filter { $0.contains("retry") }.count == 1)
    #expect(!lines.joined().contains("private dictation"))
    #expect(!lines.joined().contains("sample-failure"))

    let files = FileManager.default
    let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? files.removeItem(at: directory) }
    let skipped = try record.saveFailureIfEnabled(false, in: directory)
    #expect(skipped == nil)
    #expect(!files.fileExists(atPath: directory.path))

    try files.createDirectory(at: directory, withIntermediateDirectories: false)
    try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.path)
    let url = try #require(try record.saveFailureIfEnabled(true, in: directory))
    let report = try String(contentsOf: url, encoding: .utf8)
    #expect(report.contains("private dictation"))
    #expect(!report.contains("sample-failure"))
    let folderAttributes = try files.attributesOfItem(atPath: directory.path)
    let reportAttributes = try files.attributesOfItem(atPath: url.path)
    #expect(folderAttributes[.posixPermissions] as? Int == 0o700)
    #expect(reportAttributes[.posixPermissions] as? Int == 0o600)
}
