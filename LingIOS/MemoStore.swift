import Combine
import Foundation

@MainActor
final class MemoStore: ObservableObject {
    @Published private(set) var memos: [Memo] = []
    @Published private(set) var storageError: String?

    private let rootURL: URL
    let audioDirectoryURL: URL
    private let exportDirectoryURL: URL
    private let indexURL: URL
    private var writesBlocked = false

    var canWrite: Bool { !writesBlocked }

    init(fileManager: FileManager = .default) {
        let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        rootURL = support.appending(path: "Ling", directoryHint: .isDirectory)
        audioDirectoryURL = rootURL.appending(path: "Audio", directoryHint: .isDirectory)
        exportDirectoryURL = rootURL.appending(path: "Exports", directoryHint: .isDirectory)
        indexURL = rootURL.appending(path: "memos.json")

        var directoryError: Error?
        do {
            // `completeUntilFirstUserAuthentication` is iOS's normal default
            // class, stated explicitly here so recording through a locked
            // screen keeps writing the memo index and the recovery audio.
            // Protection is not weakened anywhere else and nothing is written
            // with `none`.
            let attributes: [FileAttributeKey: Any] = [
                .protectionKey: FileProtectionType.completeUntilFirstUserAuthentication
            ]
            try fileManager.createDirectory(at: audioDirectoryURL, withIntermediateDirectories: true, attributes: attributes)
            try fileManager.createDirectory(at: exportDirectoryURL, withIntermediateDirectories: true, attributes: attributes)
            // Directories created by an earlier version keep their old class
            // until it is restated.
            for directory in [rootURL, audioDirectoryURL, exportDirectoryURL] {
                try? fileManager.setAttributes(attributes, ofItemAtPath: directory.path)
            }
        } catch {
            directoryError = error
        }

        do {
            try loadExistingIndex(fileManager: fileManager)
        } catch {
            blockWrites(after: error)
            return
        }
        if let directoryError {
            // A readable existing index remains visible, but no mutation is
            // permitted when its supporting directories are unavailable.
            blockWrites(after: directoryError)
            return
        }
        do {
            try recoverUnfinishedMemos()
        } catch {
            blockWrites(after: error)
        }
    }

    func beginMemo(localeIdentifier: String, languageName: String, transcriberName: String) throws -> Memo {
        let now = Date()
        let id = UUID()
        let memo = Memo(
            id: id,
            startedAt: now,
            updatedAt: now,
            localeIdentifier: localeIdentifier,
            languageName: languageName,
            transcriberName: transcriberName,
            audioFileName: "\(id.uuidString).caf",
            transcript: "",
            status: .incomplete,
            statusNote: "Recording began but has not been finalized."
        )
        var next = memos
        next.insert(memo, at: 0)
        try commit(next)
        return memo
    }

    func updateTranscript(id: UUID, transcript: String) throws {
        guard let index = memos.firstIndex(where: { $0.id == id }) else { return }
        var next = memos
        next[index].transcript = transcript
        next[index].updatedAt = Date()
        try commit(next)
    }

    func finishMemo(id: UUID, transcript: String, status: MemoStatus, note: String?) throws {
        guard let index = memos.firstIndex(where: { $0.id == id }) else { return }
        var next = memos
        next[index].transcript = transcript
        next[index].status = status
        next[index].statusNote = note
        next[index].updatedAt = Date()
        next.sort { $0.startedAt > $1.startedAt }
        try commit(next)
    }

    func memo(id: UUID) -> Memo? {
        memos.first { $0.id == id }
    }

    func audioURL(for memo: Memo) -> URL {
        audioDirectoryURL.appending(path: memo.audioFileName)
    }

    func exportMemo(_ memo: Memo) throws -> URL {
        let filename = "Ling-\(Self.fileDate.string(from: memo.startedAt))-\(Self.fileTime.string(from: memo.startedAt)).txt"
        let url = exportDirectoryURL.appending(path: filename)
        try Self.exportText(for: memo).write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    func pastSevenDays(now: Date = Date(), calendar: Calendar = .current) -> [Memo] {
        let today = calendar.startOfDay(for: now)
        guard let start = calendar.date(byAdding: .day, value: -6, to: today) else { return [] }
        return memos.filter { $0.startedAt >= start && $0.startedAt <= now }
            .sorted { $0.startedAt < $1.startedAt }
    }

    static func exportBody(_ notes: [Memo]) -> String {
        notes.map(Self.exportText(for:)).joined(separator: "\n\n========================================\n\n")
    }

    func exportDate(_ date: Date) throws -> URL {
        let calendar = Calendar.current
        let dayMemos = memos
            .filter { calendar.isDate($0.startedAt, inSameDayAs: date) }
            .sorted { $0.startedAt < $1.startedAt }
        let body = Self.exportBody(dayMemos)
        let url = exportDirectoryURL.appending(path: "Ling-\(Self.fileDate.string(from: date))-all.txt")
        try body.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    func memosGroupedByDay() -> [(date: Date, memos: [Memo])] {
        let calendar = Calendar.current
        let grouped = Dictionary(grouping: memos) { calendar.startOfDay(for: $0.startedAt) }
        return grouped.keys.sorted(by: >).map { day in
            (day, grouped[day, default: []].sorted { $0.startedAt > $1.startedAt })
        }
    }

    private func loadExistingIndex(fileManager: FileManager) throws {
        guard fileManager.fileExists(atPath: indexURL.path) else {
            memos = []
            return
        }

        // A read or decode failure is deliberately propagated. The existing
        // bytes remain untouched and all later index writes are blocked.
        let data = try Data(contentsOf: indexURL)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var loaded = try decoder.decode([Memo].self, from: data)
        loaded.sort { $0.startedAt > $1.startedAt }
        memos = loaded
    }

    private func recoverUnfinishedMemos() throws {
        var next = memos
        var changed = false
        for index in next.indices where next[index].status == .incomplete {
            next[index].status = .interrupted
            next[index].statusNote = "Ling closed before this recording was finalized. The saved text and recovery audio were kept."
            next[index].updatedAt = Date()
            changed = true
        }
        if changed { try commit(next) }
    }

    private func commit(_ next: [Memo]) throws {
        guard !writesBlocked else {
            throw StoreError.writesBlocked(storageError ?? "The transcript library is unavailable.")
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(next)
        do {
            // Atomic replacement keeps the previous index intact if the write
            // fails, and the protection class keeps the checkpoint writable
            // while the phone is locked mid-recording.
            try data.write(to: indexURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            // Publish only after the atomic write succeeds, so the UI never
            // presents an uncommitted mutation as durably saved.
            memos = next
        } catch {
            blockWrites(after: error)
            throw StoreError.writeFailed(error.localizedDescription)
        }
    }

    private func blockWrites(after error: Error) {
        writesBlocked = true
        storageError = "Ling could not safely read or write its transcript library. The existing memo index was not replaced. Details: \(error.localizedDescription)"
    }

    private static func exportText(for memo: Memo) -> String {
        let transcript = memo.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        return """
        Ling transcript
        Date: \(displayDate.string(from: memo.startedAt))
        Start time: \(displayTime.string(from: memo.startedAt))
        Language: \(memo.languageName) [\(memo.localeIdentifier)]
        Status: \(memo.status.title)
        \(memo.statusNote.map { "Note: \($0)" } ?? "")

        ---

        \(transcript.isEmpty ? "[No finalized text]" : transcript)
        """
    }

    static let displayDate: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .full
        formatter.timeStyle = .none
        return formatter
    }()

    static let displayTime: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter
    }()

    private static let fileDate: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private static let fileTime: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HHmm"
        return formatter
    }()

    private enum StoreError: LocalizedError {
        case writesBlocked(String)
        case writeFailed(String)

        var errorDescription: String? {
            switch self {
            case let .writesBlocked(message): message
            case let .writeFailed(message): "The transcript library could not be saved: \(message)"
            }
        }
    }
}
