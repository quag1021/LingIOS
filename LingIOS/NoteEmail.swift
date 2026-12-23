import MessageUI
import SwiftUI

struct NoteDraft: Identifiable {
    let id = UUID()
    let recipient: String
    let subject: String
    let body: String
    var attachment: Data? = nil
}

struct NoteEmail: View {
    let memo: Memo?
    var compact = false

    @AppStorage("workRecipient") private var work = ""
    @AppStorage("personalRecipient") private var personal = ""
    @State private var editing = false
    @State private var draft: NoteDraft?
    @State private var problem: String?

    var body: some View {
        Group {
            if compact {
                Menu {
                    destinations
                } label: {
                    Label("Email note", systemImage: "envelope")
                }
            } else {
                HStack {
                    destinations
                }
                .buttonStyle(.bordered)
            }
        }
        .sheet(isPresented: $editing) {
            RecipientSettings(work: work, personal: personal) { newWork, newPersonal in
                work = newWork
                personal = newPersonal
            }
        }
        .sheet(item: $draft) { message in
            NoteComposer(message: message) { failed in
                draft = nil
                if failed { problem = "Mail couldn’t send this note. Try again or use Export text." }
            }
            .ignoresSafeArea()
            .interactiveDismissDisabled()
        }
        .alert("Email unavailable", isPresented: Binding(
            get: { problem != nil },
            set: { if !$0 { problem = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(problem ?? "")
        }
    }

    @ViewBuilder private var destinations: some View {
        Button { compose(to: work) } label: {
            Label("Work", systemImage: "briefcase")
        }
        .disabled(!hasText)
        Button { compose(to: personal) } label: {
            Label("Personal", systemImage: "envelope")
        }
        .disabled(!hasText)
        Button { editing = true } label: {
            if compact {
                Label("Email settings", systemImage: "gearshape")
            } else {
                Label("Email settings", systemImage: "gearshape").labelStyle(.iconOnly)
            }
        }
    }

    private var hasText: Bool {
        guard let memo else { return false }
        return !memo.transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func compose(to address: String) {
        guard let memo, hasText else { return }
        guard !address.isEmpty else {
            editing = true
            return
        }
        let subject = "Ling · " + memo.startedAt.formatted(date: .abbreviated, time: .shortened)
        let message = NoteDraft(recipient: address, subject: subject, body: memo.transcript)
        guard MFMailComposeViewController.canSendMail() else {
            problem = "Set up an account in Apple Mail, or use Export text to share the file with another app."
            return
        }
        draft = message
    }
}

private struct RecipientSettings: View {
    @Environment(\.dismiss) private var dismiss
    @State var work: String
    @State var personal: String
    let save: (String, String) -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Work email", text: $work)
                    TextField("Personal email", text: $personal)
                } header: {
                    Text("Send notes to")
                } footer: {
                    Text("Enter one address per destination. You can leave either blank. Check the recipient in Mail before tapping Send.")
                }
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                if !valid {
                    Text("Check the email addresses.").foregroundStyle(.red)
                }
            }
            .navigationTitle("Email settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        save(clean(work), clean(personal))
                        dismiss()
                    }
                    .disabled(!valid)
                }
            }
        }
    }

    private func clean(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var valid: Bool {
        [work, personal].map(clean).allSatisfy { address in
            address.isEmpty || address.range(
                of: #"^[A-Za-z0-9._%+'-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$"#,
                options: .regularExpression
            ) != nil
        }
    }
}

struct NoteComposer: UIViewControllerRepresentable {
    let message: NoteDraft
    let finish: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(finish: finish) }

    func makeUIViewController(context: Context) -> MFMailComposeViewController {
        let controller = MFMailComposeViewController()
        controller.mailComposeDelegate = context.coordinator
        controller.setToRecipients([message.recipient])
        controller.setSubject(message.subject)
        controller.setMessageBody(message.body, isHTML: false)
        if let data = message.attachment {
            controller.addAttachmentData(data, mimeType: "text/plain", fileName: "Ling-Past-7-days.txt")
        }
        return controller
    }

    func updateUIViewController(_ controller: MFMailComposeViewController, context: Context) {}

    final class Coordinator: NSObject, MFMailComposeViewControllerDelegate {
        let finish: (Bool) -> Void

        init(finish: @escaping (Bool) -> Void) { self.finish = finish }

        func mailComposeController(_ controller: MFMailComposeViewController,
                                   didFinishWith result: MFMailComposeResult, error: Error?) {
            finish(result == .failed || error != nil)
        }
    }
}
