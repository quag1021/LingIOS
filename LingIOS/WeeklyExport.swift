import MessageUI
import SwiftUI

struct WeeklyExport: View {
    let memos: [Memo]
    @AppStorage("personalRecipient") private var personal = ""
    @State private var excluded: Set<UUID> = []
    @State private var draft: NoteDraft?
    @State private var failed = false

    var body: some View {
        List {
            if memos.isEmpty {
                ContentUnavailableView("No notes in the past 7 days", systemImage: "calendar")
            } else {
                Section {
                    ForEach(memos) { memo in
                        let included = !excluded.contains(memo.id)
                        Button {
                            if included { excluded.insert(memo.id) }
                            else { excluded.remove(memo.id) }
                        } label: {
                            HStack(alignment: .top, spacing: 12) {
                                Image(systemName: included ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(included ? LingTheme.accent : LingTheme.muted)
                                    .font(.title3)
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(memo.startedAt.formatted(date: .abbreviated, time: .shortened))
                                        .font(.subheadline.weight(.semibold))
                                    Text(memo.transcript.isEmpty ? "No finalized text" : memo.transcript)
                                        .lineLimit(3)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityValue(included ? "Selected" : "Excluded")
                    }
                } header: {
                    Text("\(memos.count - excluded.count) of \(memos.count) selected · Oldest first")
                }
            }
        }
        .navigationTitle("Past 7 days")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            if !memos.isEmpty {
                VStack(spacing: 8) {
                    if personal.isEmpty {
                        Text("Set your Personal address in Ling’s envelope menu under Email settings.")
                    } else if !MFMailComposeViewController.canSendMail() {
                        Text("Set up an account in Apple Mail to email the file.")
                    } else {
                        Text(verbatim: personal)
                            .font(.footnote)
                        Button(action: compose) {
                            Label("Email Personal · 1 text file", systemImage: "paperclip")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(excluded.count == memos.count)
                    }
                }
                .padding()
                .frame(maxWidth: .infinity)
                .background(.bar)
            }
        }
        .sheet(item: $draft) { message in
            NoteComposer(message: message) { didFail in
                draft = nil
                failed = didFail
            }
            .ignoresSafeArea()
            .interactiveDismissDisabled()
        }
        .alert("Mail couldn’t send the file", isPresented: $failed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Your selection is still here. Try again.")
        }
    }

    private func compose() {
        let selected = memos.filter { !excluded.contains($0.id) }
        guard !selected.isEmpty, !personal.isEmpty, MFMailComposeViewController.canSendMail() else { return }
        draft = NoteDraft(recipient: personal, subject: "Ling · Past 7 days",
                          body: "Selected notes: \(selected.count)",
                          attachment: Data(MemoStore.exportBody(selected).utf8))
    }
}
