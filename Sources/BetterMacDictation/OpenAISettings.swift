import Foundation

struct OpenAISettings: Equatable, Sendable {
    var cleanupModel: String
    var cleanupReasoningEffort: CleanupReasoningEffort
    var cleanupServiceTier: CleanupServiceTier
    var cleanupMaxOutputTokens: Int?
    var saveFailedCleanupReports: Bool
    var transcriptionModel: String
    var transcriptionLanguage: String
    var transcriptionDelay: TranscriptionDelay

    static let defaults = OpenAISettings(
        cleanupModel: "gpt-5.5",
        cleanupReasoningEffort: .low,
        cleanupServiceTier: .priority,
        cleanupMaxOutputTokens: nil,
        saveFailedCleanupReports: false,
        transcriptionModel: "gpt-realtime-whisper",
        transcriptionLanguage: "en",
        transcriptionDelay: .low
    )

    var normalized: OpenAISettings {
        var value = self
        let defaults = Self.defaults
        value.cleanupModel = cleanupModel.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.cleanupModel.isEmpty {
            value.cleanupModel = defaults.cleanupModel
        }
        value.transcriptionModel = transcriptionModel.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.transcriptionModel.isEmpty {
            value.transcriptionModel = defaults.transcriptionModel
        }
        value.transcriptionLanguage = transcriptionLanguage.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.transcriptionLanguage.isEmpty {
            value.transcriptionLanguage = defaults.transcriptionLanguage
        }
        if let tokens = cleanupMaxOutputTokens, tokens <= 0 {
            value.cleanupMaxOutputTokens = nil
        }
        return value
    }
}

enum CleanupReasoningEffort: String, CaseIterable, Sendable {
    case minimal
    case low
    case medium
    case high

    var title: String {
        rawValue.capitalized
    }
}

enum CleanupServiceTier: String, CaseIterable, Sendable {
    case standard
    case flex
    case priority

    var title: String {
        rawValue.capitalized
    }

    var apiValue: String {
        switch self {
        case .standard:
            return "default"
        case .flex:
            return "flex"
        case .priority:
            return "priority"
        }
    }
}

enum TranscriptionDelay: String, CaseIterable, Sendable {
    case low
    case medium
    case high

    var title: String {
        rawValue.capitalized
    }
}

enum OpenAISettingsStore {
    private enum Key {
        static let cleanupModel = "OpenAISettings.cleanupModel"
        static let cleanupReasoningEffort = "OpenAISettings.cleanupReasoningEffort"
        static let cleanupServiceTier = "OpenAISettings.cleanupServiceTier"
        static let cleanupMaxOutputTokens = "OpenAISettings.cleanupMaxOutputTokens"
        static let transcriptionModel = "OpenAISettings.transcriptionModel"
        static let transcriptionLanguage = "OpenAISettings.transcriptionLanguage"
        static let transcriptionDelay = "OpenAISettings.transcriptionDelay"
        static let saveFailedCleanupReports = "OpenAISettings.saveFailedCleanupReports"
    }

    static func load(from defaults: UserDefaults = .standard) -> OpenAISettings {
        let fallback = OpenAISettings.defaults

        let tokens: Int?
        if defaults.object(forKey: Key.cleanupMaxOutputTokens) == nil {
            tokens = fallback.cleanupMaxOutputTokens
        } else {
            let value = defaults.integer(forKey: Key.cleanupMaxOutputTokens)
            tokens = value > 0 ? value : nil
        }

        return OpenAISettings(
            cleanupModel: defaults.string(forKey: Key.cleanupModel) ?? fallback.cleanupModel,
            cleanupReasoningEffort: CleanupReasoningEffort(rawValue: defaults.string(forKey: Key.cleanupReasoningEffort) ?? "") ?? fallback.cleanupReasoningEffort,
            cleanupServiceTier: CleanupServiceTier(rawValue: defaults.string(forKey: Key.cleanupServiceTier) ?? "") ?? fallback.cleanupServiceTier,
            cleanupMaxOutputTokens: tokens,
            saveFailedCleanupReports: defaults.bool(forKey: Key.saveFailedCleanupReports),
            transcriptionModel: defaults.string(forKey: Key.transcriptionModel) ?? fallback.transcriptionModel,
            transcriptionLanguage: defaults.string(forKey: Key.transcriptionLanguage) ?? fallback.transcriptionLanguage,
            transcriptionDelay: TranscriptionDelay(rawValue: defaults.string(forKey: Key.transcriptionDelay) ?? "") ?? fallback.transcriptionDelay
        ).normalized
    }

    static func save(_ settings: OpenAISettings, to defaults: UserDefaults = .standard) {
        let settings = settings.normalized
        defaults.set(settings.cleanupModel, forKey: Key.cleanupModel)
        defaults.set(settings.cleanupReasoningEffort.rawValue, forKey: Key.cleanupReasoningEffort)
        defaults.set(settings.cleanupServiceTier.rawValue, forKey: Key.cleanupServiceTier)
        defaults.set(settings.saveFailedCleanupReports, forKey: Key.saveFailedCleanupReports)
        if let cleanupMaxOutputTokens = settings.cleanupMaxOutputTokens {
            defaults.set(cleanupMaxOutputTokens, forKey: Key.cleanupMaxOutputTokens)
        } else {
            defaults.removeObject(forKey: Key.cleanupMaxOutputTokens)
        }
        defaults.set(settings.transcriptionModel, forKey: Key.transcriptionModel)
        defaults.set(settings.transcriptionLanguage, forKey: Key.transcriptionLanguage)
        defaults.set(settings.transcriptionDelay.rawValue, forKey: Key.transcriptionDelay)
    }

    static func reset() {
        save(.defaults)
    }
}
