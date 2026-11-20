import Foundation

/// Something speech recognition did on its own, for the debug log and, when
/// the reader would otherwise wonder why the words stopped, the screen.
struct SpeechNote: Equatable {
    enum Kind: Equatable {
        /// Recognition stalled or stopped and is starting again.
        case restarting
        case info
    }

    let kind: Kind
    let text: String
}

protocol SpeechRecognizing: AnyObject {
    var transcript: String { get }
    var state: ListeningState { get }
    var onTranscriptUpdate: ((String) -> Void)? { get set }
    var onStateChange: ((ListeningState) -> Void)? { get set }
    /// Restarts and stalls, in words, for the debug log.
    var onNote: ((SpeechNote) -> Void)? { get set }
    var contextualStrings: [String] { get set }
    func requestPermissions() async -> Bool
    func start(language: ReadingLanguage) async throws
    func stop()
    /// Where speech is recognized, for the debug log.
    var recognitionMode: String { get }
}

extension SpeechRecognizing {
    var recognitionMode: String { "" }
}
