import SwiftUI

struct MemoDetailView: View {
    @EnvironmentObject private var store: MemoStore
    @EnvironmentObject private var transcriber: TranscriptionCoordinator
    let memoID: UUID
    @State private var sharePayload: SharePayload?

    var body: some View {
        Group {
            if let memo = store.memo(id: memoID) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        Text(MemoStore.displayDate.string(from: memo.startedAt))
                            .font(.headline)
                        Text("Started \(MemoStore.displayTime.string(from: memo.startedAt)) · \(memo.languageName)")
                            .font(.subheadline)
                            .foregroundStyle(LingTheme.muted)

                        HStack {
                            Label(memo.status.title, systemImage: memo.status == .completed ? "checkmark.circle" : "exclamationmark.circle")
                            Spacer()
                            Text(memo.transcriberName)
                                .font(.caption)
                                .foregroundStyle(LingTheme.muted)
                        }
                        if let note = memo.statusNote {
                            Text(note)
                                .font(.callout)
                                .foregroundStyle(LingTheme.muted)
                        }
                        NoteEmail(memo: memo)
                        Divider().overlay(LingTheme.hairline)
                        Text(memo.transcript.isEmpty ? "No finalized text was recovered." : memo.transcript)
                            .font(.body)
                            .foregroundStyle(LingTheme.bodyInk)
                            .textSelection(.enabled)
                        HStack {
                            Button("Copy") { transcriber.copy(memo) }
                                .buttonStyle(.borderedProminent)
                            Button {
                                if let url = try? store.exportMemo(memo) { sharePayload = SharePayload(url: url) }
                            } label: {
                                Label("Export text", systemImage: "square.and.arrow.up")
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    .frame(maxWidth: 760, alignment: .leading)
                    .padding(20)
                    .frame(maxWidth: .infinity)
                }
            } else {
                ContentUnavailableView("Transcript not found", systemImage: "doc.text.magnifyingglass")
            }
        }
        .navigationTitle("Transcript")
        .navigationBarTitleDisplayMode(.inline)
        .lingPage()
        .sheet(item: $sharePayload) { payload in
            ActivityView(activityItems: [payload.url])
                .presentationDetents([.medium, .large])
        }
    }
}
