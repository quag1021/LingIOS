import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var store: MemoStore
    @EnvironmentObject private var transcriber: TranscriptionCoordinator
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("selectedLanguage") private var selectedLanguageID = "en-US"
    @State private var sharePayload: SharePayload?
    @State private var breathing = false
    @State private var followsLiveText = true
    @State private var readerScrolling = false
    @State private var reviewingWeek = false
    @State private var week: [Memo] = []

    /// The transcript box never shrinks below one comfortable paragraph, and it
    /// grows with the reader's text size instead of a fixed pixel height.
    @ScaledMetric(relativeTo: .body) private var transcriptFloor: CGFloat = 132

    private let transcriptBottomAnchor = "ling.transcript.bottom"

    var body: some View {
        NavigationStack {
            // The recording controls are a fixed block; only the library below
            // the divider scrolls. Transcript text can never push Stop, Copy or
            // Export off the screen during a long dictation.
            GeometryReader { proxy in
                VStack(alignment: .leading, spacing: 0) {
                    readableColumn {
                        recordingPanel(available: proxy.size.height)
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 10)
                    .padding(.bottom, 12)

                    Divider().overlay(LingTheme.hairline)

                    ScrollView {
                        readableColumn { library }
                            .padding(.horizontal, 20)
                            .padding(.vertical, 16)
                    }
                    .frame(maxHeight: .infinity)
                }
            }
            .background(LingTheme.paper)
            .navigationTitle("Ling")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NoteEmail(memo: savedMemo, compact: true)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(LingTheme.paper, for: .navigationBar)
        }
        .lingPage()
        .task {
            await transcriber.refreshLanguageSupport()
            if !transcriber.supportedLanguages.contains(where: { $0.id == selectedLanguageID }),
               let first = transcriber.supportedLanguages.first {
                selectedLanguageID = first.id
            }
            syncBreathing(to: isRecording)
        }
        .onChange(of: scenePhase) { _, newPhase in
            transcriber.handleScenePhase(newPhase)
        }
        .onChange(of: transcriber.phase) { previous, current in
            syncBreathing(to: current == .recording)
            if current == .recording && previous != .paused {
                readerScrolling = false
                followsLiveText = true
            }
        }
        .alert("Ling", isPresented: Binding(
            get: { transcriber.presentedError != nil },
            set: { if !$0 { transcriber.presentedError = nil } }
        )) {
            if transcriber.offersSettingsLink {
                Button("Open Settings") { transcriber.openSettings() }
            }
            Button("OK", role: .cancel) {}
        } message: {
            Text(transcriber.presentedError ?? "")
        }
        .sheet(isPresented: $reviewingWeek, onDismiss: { week = [] }) {
            NavigationStack {
                WeeklyExport(memos: week)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Close") { reviewingWeek = false }
                        }
                    }
            }
            .tint(LingTheme.accent)
        }
        .sheet(item: $sharePayload) { payload in
            ActivityView(activityItems: [payload.url])
                .presentationDetents([.medium, .large])
        }
    }

    // MARK: - Recording panel

    private func recordingPanel(available: CGFloat) -> some View {
        let compact = available > 0 && available < 520
        return VStack(alignment: .leading, spacing: compact ? 9 : 13) {
            if !compact {
                Text("VOICE NOTES")
                    .font(.caption.weight(.semibold))
                    .tracking(1.2)
                    .foregroundStyle(LingTheme.muted)
            }

            if let storageError = store.storageError {
                notice(storageError, systemImage: "externaldrive.badge.exclamationmark")
            }

            if !transcriber.recordsThroughScreenLock {
                notice(
                    "This build cannot keep recording while the screen is locked: its audio background mode is missing. Rebuild from the current project settings.",
                    systemImage: "lock.slash"
                )
            }

            languageControl
            HStack(spacing: 12) {
                if transcriber.phase.canStop {
                    pauseButton
                }
                recordButton
            }
            statusRow
            transcriptViewport(height: viewportHeight(available: available, compact: compact))
            actionRow
        }
    }

    private func viewportHeight(available: CGFloat, compact: Bool) -> CGFloat {
        guard available > 0 else { return transcriptFloor }
        let floor = compact ? min(transcriptFloor, 100) : transcriptFloor
        let ceiling = compact ? max(floor, 170) : max(floor, min(360, available * 0.42))
        let target = available * (compact ? 0.26 : 0.30)
        return min(max(target, floor), ceiling)
    }

    private var languageControl: some View {
        Group {
            if transcriber.supportedLanguages.count > 1 {
                Picker("Language", selection: $selectedLanguageID) {
                    ForEach(transcriber.supportedLanguages) { language in
                        Text(language.title).tag(language.id)
                    }
                }
                .pickerStyle(.segmented)
                .disabled(transcriber.phase.isBusy)
            } else if let language = transcriber.supportedLanguages.first {
                Label(language.title, systemImage: "globe")
                    .foregroundStyle(LingTheme.bodyInk)
            }
        }
    }

    private var pauseButton: some View {
        let paused = transcriber.phase == .paused
        return Button {
            if paused {
                transcriber.resume()
            } else {
                transcriber.pause()
            }
        } label: {
            Label(paused ? "Resume" : "Pause", systemImage: paused ? "play.fill" : "pause.fill")
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.roundedRectangle(radius: 12))
        .accessibilityHint(paused ? "Continues this note" : "Pauses microphone capture without ending this note")
    }

    private var recordButton: some View {
        Button {
            if transcriber.phase.canStop {
                Task { await transcriber.stop() }
            } else {
                Task { await transcriber.start(languageID: selectedLanguageID) }
            }
        } label: {
            Label(recordButtonTitle, systemImage: transcriber.phase.canStop ? "stop.fill" : "mic.fill")
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.roundedRectangle(radius: 12))
        .tint(transcriber.phase.canStop ? Color(red: 0.79, green: 0.14, blue: 0.17) : LingTheme.accent)
        .disabled(recordButtonDisabled)
        .overlay { breathingRing }
        .accessibilityValue(transcriber.phase.canStop ? transcriber.statusText : "")
        .accessibilityHint(transcriber.phase.canStop ? "Stops recording and finalizes the transcript" : "Starts a new voice note")
    }

    /// Shown only while audio is actually being captured. `preparing`,
    /// `processing`, `idle`, `saved` and error states leave it off, so the glow
    /// never implies a recording that is not running. It indicates the
    /// recording phase, not the presence of speech in any given buffer.
    private var breathingRing: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .stroke(LingTheme.breath, lineWidth: 3)
            .shadow(color: LingTheme.breath.opacity(isRecording && breathing ? 0.55 : 0), radius: 11)
            .opacity(ringOpacity)
            .allowsHitTesting(false)
    }

    private var ringOpacity: Double {
        guard isRecording else { return 0 }
        if reduceMotion { return 0.9 }
        return breathing ? 0.95 : 0.26
    }

    private func syncBreathing(to recording: Bool) {
        // Reduce Motion keeps a steady ring instead of a pulse.
        guard recording, !reduceMotion else {
            withAnimation(.easeInOut(duration: 0.25)) { breathing = false }
            return
        }
        breathing = false
        withAnimation(.easeInOut(duration: 1.7).repeatForever(autoreverses: true)) {
            breathing = true
        }
    }

    private var statusRow: some View {
        HStack(spacing: 8) {
            if transcriber.phase == .preparing || transcriber.phase == .processing {
                ProgressView().controlSize(.small)
            } else if isRecording {
                Image(systemName: "waveform").foregroundStyle(LingTheme.accent)
            }
            Text(transcriber.statusText)
                .font(.subheadline)
                .foregroundStyle(LingTheme.muted)
                .lineLimit(2)
            Spacer(minLength: 0)
        }
    }

    // MARK: - Transcript viewport

    private func transcriptViewport(height: CGFloat) -> some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if hasTranscriptText {
                        Text(transcriber.finalizedTranscript)
                            .foregroundStyle(LingTheme.bodyInk)
                        if !transcriber.provisionalTranscript.isEmpty {
                            Text(transcriber.provisionalTranscript)
                                .foregroundStyle(LingTheme.muted)
                        }
                    } else {
                        Text(transcriptPlaceholder)
                            .foregroundStyle(LingTheme.muted)
                    }
                    Color.clear
                        .frame(height: 1)
                        .id(transcriptBottomAnchor)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
            }
            .font(.body)
            .textSelection(.enabled)
            .scrollBounceBehavior(.basedOnSize)
            // Content growth can move the bottom without a gesture. Only a
            // reader-initiated scroll may pause following, including its coast.
            .onScrollPhaseChange { _, phase, context in
                if phase == .interacting {
                    readerScrolling = true
                    followsLiveText = false
                } else if phase == .idle && readerScrolling {
                    readerScrolling = false
                    let geometry = context.geometry
                    followsLiveText = geometry.visibleRect.maxY >= geometry.contentSize.height - 24
                    follow(scroll)
                }
            }
            .onScrollGeometryChange(for: CGSize.self) { geometry in
                geometry.contentSize
            } action: { _, _ in
                follow(scroll)
            }
            .onChange(of: transcriber.finalizedTranscript) { _, _ in follow(scroll) }
            .onChange(of: transcriber.provisionalTranscript) { _, _ in follow(scroll) }
            .overlay(alignment: .bottomTrailing) {
                if !followsLiveText && transcriber.phase.canStop {
                    Button {
                        readerScrolling = false
                        followsLiveText = true
                        follow(scroll)
                    } label: {
                        Label("Latest", systemImage: "arrow.down")
                            .font(.caption)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .tint(LingTheme.accent)
                    .padding(9)
                }
            }
        }
        // A fixed box, present even when empty, so nothing below it moves as
        // text arrives.
        .frame(height: height)
        .frame(maxWidth: .infinity)
        .background(LingTheme.hairline.opacity(0.28), in: RoundedRectangle(cornerRadius: 10))
    }

    private func follow(_ scroll: ScrollViewProxy) {
        guard followsLiveText else { return }
        scroll.scrollTo(transcriptBottomAnchor, anchor: .bottom)
    }

    private var hasTranscriptText: Bool {
        !transcriber.finalizedTranscript.isEmpty || !transcriber.provisionalTranscript.isEmpty
    }

    private var transcriptPlaceholder: String {
        switch transcriber.phase {
        case .recording: "Listening…"
        case .paused: "Tap Resume to continue this note."
        case .preparing: "Preparing…"
        case .processing: "Finishing the last words…"
        default: "Your live transcript appears here."
        }
    }

    // MARK: - Action row

    /// Export sits at the left edge and Copy at the right edge, directly under
    /// the transcript box, so the right thumb reaches Copy without scrolling.
    /// Both stay visible for a stable layout and become usable only once the
    /// transcript is finalized and saved.
    private var actionRow: some View {
        HStack(spacing: 12) {
            Button {
                if let memo = savedMemo, let url = try? store.exportMemo(memo) {
                    sharePayload = SharePayload(url: url)
                }
            } label: {
                Label("Export text", systemImage: "square.and.arrow.up")
            }
            .buttonStyle(.bordered)
            .disabled(savedMemo == nil)

            Spacer(minLength: 8)

            Button {
                if let memo = savedMemo { transcriber.copy(memo) }
            } label: {
                Label("Copy", systemImage: "doc.on.doc")
            }
            .buttonStyle(.borderedProminent)
            .tint(LingTheme.accent)
            .disabled(savedMemo == nil)
            .accessibilityHint("Copies the finalized transcript of the recording you just saved")
        }
    }

    private var savedMemo: Memo? {
        guard case let .saved(id) = transcriber.phase else { return nil }
        return store.memo(id: id)
    }

    // MARK: - Library

    private var library: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack {
                Text("TRANSCRIPTS")
                    .font(.caption.weight(.semibold))
                    .tracking(1.2)
                    .foregroundStyle(LingTheme.muted)
                Spacer()
                Button {
                    week = store.pastSevenDays()
                    reviewingWeek = true
                } label: {
                    Label("Past 7 days", systemImage: "calendar")
                }
                .disabled(transcriber.phase.isBusy)
            }

            if store.memos.isEmpty {
                Text("Completed and interrupted recordings will appear here.")
                    .foregroundStyle(LingTheme.muted)
            } else {
                ForEach(store.memosGroupedByDay(), id: \.date) { group in
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(MemoStore.displayDate.string(from: group.date))
                                .font(.headline)
                            Spacer()
                            Button {
                                if let url = try? store.exportDate(group.date) { sharePayload = SharePayload(url: url) }
                            } label: {
                                Label("Export day", systemImage: "square.and.arrow.up")
                                    .labelStyle(.iconOnly)
                            }
                            .accessibilityLabel("Export all transcripts for this date")
                        }
                        ForEach(group.memos) { memo in
                            NavigationLink {
                                MemoDetailView(memoID: memo.id)
                            } label: {
                                MemoRow(memo: memo)
                            }
                            .buttonStyle(.plain)
                            .disabled(transcriber.phase.isBusy)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Helpers

    private func readableColumn<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
    }

    private func notice(_ message: String, systemImage: String) -> some View {
        Label {
            Text(message)
        } icon: {
            Image(systemName: systemImage)
        }
        .font(.callout)
        .foregroundStyle(LingTheme.accent)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LingTheme.hairline.opacity(0.28), in: RoundedRectangle(cornerRadius: 10))
    }

    private var isRecording: Bool { transcriber.phase == .recording }

    private var recordButtonTitle: String {
        switch transcriber.phase {
        case .recording, .paused: "Stop"
        case .preparing: "Preparing…"
        case .processing: "Processing…"
        default: "Record"
        }
    }

    private var recordButtonDisabled: Bool {
        if transcriber.phase.canStop { return false }
        return !store.canWrite || transcriber.supportedLanguages.isEmpty || transcriber.phase == .preparing || transcriber.phase == .processing
    }
}

private struct MemoRow: View {
    let memo: Memo

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(MemoStore.displayTime.string(from: memo.startedAt))
                .font(.caption.monospacedDigit())
                .foregroundStyle(LingTheme.muted)
                .frame(width: 74, alignment: .leading)
            VStack(alignment: .leading, spacing: 4) {
                Text(memo.transcript.isEmpty ? "No finalized text" : memo.transcript)
                    .lineLimit(2)
                    .foregroundStyle(LingTheme.bodyInk)
                Text("\(memo.languageName) · \(memo.status.title)")
                    .font(.caption)
                    .foregroundStyle(memo.status == .completed ? LingTheme.muted : LingTheme.accent)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(LingTheme.muted)
        }
        .padding(.vertical, 7)
    }
}
