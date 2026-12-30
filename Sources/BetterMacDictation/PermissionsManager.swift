import ApplicationServices
import AVFoundation
import CoreGraphics

enum PermissionKind: CaseIterable {
    case microphone
    case accessibility
    case inputMonitoring

    var title: String {
        switch self {
        case .microphone: return "Microphone"
        case .accessibility: return "Accessibility"
        case .inputMonitoring: return "Input Monitoring"
        }
    }

    var sfSymbol: String {
        switch self {
        case .microphone: return "mic.fill"
        case .accessibility: return "accessibility"
        case .inputMonitoring: return "keyboard"
        }
    }

    var why: String {
        switch self {
        case .microphone:
            return "Better Mac Dictation records your voice while you hold Fn, then transcribes it to text. Nothing is recorded until you start dictating."
        case .accessibility:
            return "Accessibility lets the app find your text cursor and paste the finished transcription into whatever app you're using."
        case .inputMonitoring:
            return "Input Monitoring lets the app detect the double-press-and-hold of the Fn key from anywhere, so you can start dictating in any app."
        }
    }

    var deniedSettingsMessage: String {
        switch self {
        case .microphone:
            return "Microphone access was previously denied. Enable it in System Settings, then return here."
        case .accessibility:
            return "Enable Better Mac Dictation in Accessibility settings, then return here."
        case .inputMonitoring:
            return "Enable Better Mac Dictation in Input Monitoring settings, then return here."
        }
    }

    var isGranted: Bool {
        switch self {
        case .microphone:
            return AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        case .accessibility:
            return AXIsProcessTrusted()
        case .inputMonitoring:
            return CGPreflightListenEventAccess()
        }
    }

    var canPromptDirectly: Bool {
        switch self {
        case .microphone:
            return AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined
        case .accessibility:
            return true
        case .inputMonitoring:
            return true
        }
    }

    var settingsURLString: String {
        switch self {
        case .microphone:
            return "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
        case .accessibility:
            return "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        case .inputMonitoring:
            return "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"
        }
    }

    func request() {
        switch self {
        case .microphone:
            AVCaptureDevice.requestAccess(for: .audio) { _ in }
        case .accessibility:
            let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            AXIsProcessTrustedWithOptions(options)
        case .inputMonitoring:
            CGRequestListenEventAccess()
        }
    }
}
