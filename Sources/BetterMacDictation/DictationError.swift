import Foundation

enum DictationError: LocalizedError {
    case audio(String)
    case network(String)
    case permission(String)

    var errorDescription: String? {
        switch self {
        case .audio(let message), .network(let message), .permission(let message):
            return message
        }
    }
}
