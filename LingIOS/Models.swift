import Foundation

enum MemoStatus: String, Codable, CaseIterable {
    case incomplete
    case completed
    case interrupted

    var title: String {
        switch self {
        case .incomplete: "Incomplete"
        case .completed: "Saved"
        case .interrupted: "Interrupted"
        }
    }
}

struct Memo: Identifiable, Codable, Hashable {
    let id: UUID
    let startedAt: Date
    var updatedAt: Date
    let localeIdentifier: String
    let languageName: String
    let transcriberName: String
    let audioFileName: String
    var transcript: String
    var status: MemoStatus
    var statusNote: String?
}

struct LanguageChoice: Identifiable, Hashable {
    let id: String
    let title: String

    static let candidates = [
        LanguageChoice(id: "en-US", title: "English"),
        LanguageChoice(id: "zh-CN", title: "中文（普通话）")
    ]
}

enum TranscriberKind: String {
    case speech = "SpeechTranscriber"
    case dictation = "DictationTranscriber"
}

struct ResolvedLanguage {
    let choice: LanguageChoice
    let locale: Locale
    let kind: TranscriberKind
}
