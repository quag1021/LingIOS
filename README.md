# Ling for iPhone

Status: **Source and project prepared on Windows. Not compiled, not signed, not run on a device from here.**

This repository is https://github.com/quag1021/LingIOS (private). Clone it once on the Mac, do the Apple account / team / device setup once, and after that pull and Run. There is no zip transfer and no weekly project rebuild.

Ling is a small SwiftUI voice-note prototype for iOS 26. It records microphone audio to app-local storage while transcribing on device, shows provisional text separately from finalized text, saves dated memos, and exports UTF-8 text through the iOS share sheet.

See `MAC-FIRST-RUN.md` for the Mac clone/build/run steps and the physical-device test sequence.

Open `LingIOS.xcodeproj` in Xcode. There are no package dependencies, servers, API keys, or Windows paths in the project.

## What is implemented

- One universal iPhone/iPad target with an iOS 26.0 deployment target.
- Phone-first Quiet Paper UI using system fonts and symbols.
- English (`en-US`) and Mandarin Chinese (`zh-CN`) choices, shown only when an on-device Apple transcriber reports support at runtime.
- `SpeechTranscriber` with live progressive results when supported by the device.
- Automatic fallback to `DictationTranscriber.progressiveLongDictation` when `SpeechTranscriber` is unavailable on older hardware. Both paths use `SpeechAnalyzer` and on-device assets; no network transcription is enabled.
- Microphone capture through `AVAudioEngine`, converted to the format requested by `SpeechAnalyzer`.
- Provisional results replace one another. Only final results are appended and persisted, preventing duplicate saved text.
- Stop closes microphone input, finishes the audio stream, asks the analyzer to finalize through the end of input, and waits for the result consumer to end naturally before committing the complete transcript and marking the memo Saved. Result-task cancellation is reserved for abort/error teardown.
- A stable memo UUID, start date, exact supported locale, transcriber kind, final transcript, status, note, and audio filename are persisted as JSON in Application Support.
- Each recording is written as a `.caf` recovery file under Application Support/Ling/Audio. Audio remains until the app is uninstalled. Playback, trimming, audio sharing, and deletion are deliberately absent.
- Final text is durably rewritten after every finalized result. Memo changes are published to the UI only after the atomic index write succeeds. An unfinished memo found at next launch becomes Interrupted instead of Saved.
- A missing index starts a new empty library. A read, decode, or write failure leaves the existing index untouched, blocks further recording/index replacement for that app run, and shows a storage error instead of silently presenting an empty writable library.
- Recording continues through screen lock and app switching. `Info.plist` declares `UIBackgroundModes` as an array containing `audio` and the capture session stays active, so a recording started in the foreground keeps capturing, transcribing and checkpointing while the phone is locked. Leaving the foreground still cancels a recording that is only *preparing*.
- The background-audio declaration is a real checked-in `Info.plist` beside `LingIOS.xcodeproj`, wired through `INFOPLIST_FILE` in both configurations, not an `INFOPLIST_KEY_` build setting: an arbitrary `INFOPLIST_KEY_` entry is not guaranteed to reach a generated Info.plist. `GENERATE_INFOPLIST_FILE` stays on, so Xcode merges bundle identity, the microphone purpose string, the scene manifest, the launch screen and orientations into that file at build time. The file sits outside the synchronized `LingIOS/` folder so it is never also copied in as a raw resource.
- As a second line of defence the running app reads its own `UIBackgroundModes` and shows a plain warning in the recording panel if the built app does not carry `audio`. That is a diagnostic, not the configuration.
- The memo index and the recovery audio file are written with `completeUntilFirstUserAuthentication` data protection, which is iOS's normal default class, stated explicitly so checkpoints keep working while the screen is locked. No protection is lowered or disabled anywhere.
- The recording controls do not scroll. Language, Record/Stop, status, a fixed-height transcript viewport, and the Export/Copy row form a pinned block; only the transcript library below the divider scrolls. Transcript length can never push Stop or Copy off the screen.
- The transcript viewport is sized from the available screen height (about 30% in portrait, clamped, smaller in landscape) and grows with the reader's text size. It stays the same height when empty, so nothing below it moves as text arrives.
- Live text is followed only while the reader is already at the bottom of the viewport. Scrolling up to read older text stops the auto-scroll; a small **Latest** button returns to following.
- Export sits at the left edge of the action row and Copy at the right edge, under the transcript box, for right-thumb reach. Both become usable only after the transcript is finalized and saved.
- While the phase is actually `recording`, the Record/Stop button carries a light-blue breathing ring. Preparing, processing, idle, saved and error states leave it off. Reduce Motion replaces the pulse with a steady ring. It indicates the recording phase, not the presence of speech.
- A black-line wind-chime app icon on a warm light background. The editable source is `design/AppIcon.svg`; `design/make_app_icon.py` regenerates both the SVG and the 1024x1024 PNG in the asset catalog from one set of numbers.
- Calls/audio interruptions, input-route loss and audio-service reset stop the session without automatic resume. Preparation and capture resources are owned by a unique session, so delayed work from an interrupted preparation cannot start a microphone or tear down a newer session. Captured text and audio are retained.
- Copy for one memo, UTF-8 `.txt` export for one memo, and one `.txt` containing all persisted memos for a selected date.
- No delete control, iCloud, analytics, account, summaries, tags, editing suite, or automatic email. The only background mode is `audio`, used for recording through the lock screen; there is no lock-screen control, no Now Playing entry, and no recording after a force quit.

## Runtime checks and permissions

Before recording, Ling checks:

1. Microphone authorization.
2. `SpeechTranscriber.isAvailable` and an exact supported locale equivalent.
3. `DictationTranscriber` locale support if the primary transcriber is unavailable.
4. Required speech assets through `AssetInventory.assetInstallationRequest(supporting:)`.
5. A compatible analyzer audio format and a valid microphone format.

The first use of a language may download Apple-managed model assets and therefore may need internet access. Those assets live in system storage and are managed by iOS. Ling requests only microphone permission. Apple’s shipped SpeechAnalyzer sample also configures only `NSMicrophoneUsageDescription`; the SpeechAnalyzer/Transcriber path does not use the legacy `SFSpeechRecognizer` authorization prompt.

If microphone access is denied, Ling explains the problem and offers a route to the app’s Settings page. If language/model/device support is missing, Record remains unavailable or the start attempt reports the exact failure.

The system microphone permission sheet temporarily makes the app inactive. Ling tracks that specific request so accepting the first-use prompt does not cancel startup. A real transition to the background still invalidates preparation; every later suspension point checks the same session identity before creating analysis resources or starting capture.

## Storage and recovery

The memo index and audio files are local to the app container. They normally survive rebuilding an update over the same installed app with the same bundle identifier. Uninstalling Ling removes this local data. Export important transcripts to Files or Mail before uninstalling, changing the bundle identifier, or doing a reinstall that may remove the app container.

Recovery audio is intentionally not exposed in the first UI. It exists so a later recovery tool can retranscribe a failed or interrupted memo; Ling never silently deletes it.

## Known limits

- The app has not been compiled by Xcode, run in Simulator, or tested on an iPhone from this Windows PC.
- Apple-framework compilation and strict-concurrency diagnostics remain to be checked with the installed stable Xcode SDK.
- `SpeechTranscriber` hardware availability on the user’s iPhone 13 Pro is not assumed. The runtime fallback is implemented but both paths still need physical-device validation.
- Exact English/Chinese locale availability, first-use asset installation, transcription accuracy, and 5–10 minute behavior need device testing.
- Recording through screen lock is implemented but **not verified on a device**. Apple's background `audio` mode keeps microphone capture alive; it does not by itself prove that the `SpeechAnalyzer` / `SpeechTranscriber` path keeps producing results while the screen is locked on this iPhone. If audio continues but transcription does not, that must be reported rather than worked around: a record-now / transcribe-after-unlock fallback is a decision, not a substitution to make quietly.
- Starting a recording from the lock screen, lock-screen transport controls, and recording after a force quit are all out of scope.
- Recovery audio is uncompressed and follows the microphone's native format, roughly 10 MB per minute. A 10-minute memo is around 100 MB and nothing prunes it. This has not been a problem yet but will need a decision before long daily use.
- An abrupt process kill can prevent the last in-memory audio buffer or provisional words from being written. Already finalized text and written audio remain.
- A transcript-library error intentionally disables Record for the remainder of that app run. Do not reinstall or delete the app as a first response; capture the displayed error so the existing index can be recovered without replacement.
- No mixed-language auto-detection is advertised. Choose English or Mandarin before each memo.
- No audio playback/export and no delete UI in this iteration.
- The app icon ships as a single 1024x1024 marketing asset. iOS downscales it for every home-screen size; per-size artwork, a dark variant and a tinted variant are not provided.

## Apple sources checked

Checked 2026-09-07:

- [WWDC25: Bring advanced speech-to-text to your app with SpeechAnalyzer](https://developer.apple.com/videos/play/wwdc2025/277/)
- [SpeechAnalyzer documentation](https://developer.apple.com/documentation/speech/speechanalyzer)
- [SpeechTranscriber documentation](https://developer.apple.com/documentation/speech/speechtranscriber)
- [DictationTranscriber documentation](https://developer.apple.com/documentation/speech/dictationtranscriber)
- [Apple’s SpeechAnalyzer sample](https://developer.apple.com/documentation/speech/bringing-advanced-speech-to-text-capabilities-to-your-app)
- [Xcode SDK and system requirements](https://developer.apple.com/xcode/system-requirements)
- [Running on physical devices and signing](https://developer.apple.com/documentation/xcode/running-your-app-on-simulated-or-physical-devices)
- [Developer account / Personal Team limits](https://developer.apple.com/help/account/basics/about-your-developer-account)
- [Developer Mode](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device)

The implementation follows the current shipped sample’s important details: create the result consumer before starting the analyzer, install assets before asking for the compatible format, use `AVAudioConverter.primeMethod = .none`, keep volatile and final results separate, finish the input builder, and call `finalizeAndFinishThroughEndOfInput()`.

`BufferConverter.swift` is adapted from that Apple sample under the terms copied in `APPLE-SAMPLE-LICENSE.txt`.

## Windows checks performed 2026-09-07 (first iteration)

Performed 2026-09-07:

- Parsed all three asset-catalog JSON files with PowerShell `ConvertFrom-Json`: passed.
- Parsed the shared scheme and workspace XML with PowerShell’s XML parser: passed.
- Audited all 15 Xcode project object identifiers: every reference has a definition; project braces are balanced.
- Checked every Swift file for balanced brace delimiters: passed. This is a structural inspection, not Swift type checking.
- Confirmed the project contains the iOS 26.0 target, iPhone+iPad device families, microphone usage description, automatic signing, and iPhone/device plus Simulator platforms.
- Confirmed the source/project/configuration contains no Windows absolute path, no package dependency, and no background-mode declaration.
- Inspected start/stop/finalize ordering, per-final-result persistence, provisional/final separation, session-ID stale-result guards, audio interruption/route-change handling, foreground exit handling, export generation from persisted records, and recovery-on-launch paths.
- Re-inspected the revision-2 cases: successful finalization drains the result task before the final commit; Stop is idempotent once Processing begins; each preparation owns separate analyzer/audio/task resources; ownership is rechecked after permission, locale, asset, format, and analyzer-start suspension; backgrounding cancels asset preparation; the system permission sheet is distinguished from a real background transition; and stale callbacks can only address their matching session.
- Inspected all storage branches: a missing index permits an empty library; valid JSON is decoded and sorted; malformed/unreadable JSON blocks writes without touching its bytes; atomic write failure leaves the previously published `memos` array unchanged and blocks later replacement; and successfully committed JSON is the only state published for later reopening.
- Executed bounded PowerShell source assertions for those order/ownership/storage invariants; all passed. These assertions inspect source structure and ordering—they do not execute Swift or simulate iOS lifecycle events.
- Compared the Speech setup and conversion signatures to Apple’s current documentation and downloaded official sample.
- Confirmed no Swift/Apple SDK toolchain is installed on this Windows PC. No Swift compiler/type checker, `xcodebuild`, iOS Simulator, signing, app launch, microphone capture, asset download, or physical-device transcription was executed here.

These checks do not establish that Apple frameworks compile or work on the target device. The first meaningful executable check is an Xcode build on the Mac, followed by the physical iPhone sequence in `MAC-FIRST-RUN.md`.

## Windows checks performed 2026-09-08 (this pass)

`python3 tools/check_project.py` is the repeatable version of these checks. It passes 16 assertions:

- `project.pbxproj` delimiters balanced; both app-target build configurations parse.
- `INFOPLIST_FILE = Info.plist`, `GENERATE_INFOPLIST_FILE = YES`, a real microphone purpose string, `ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon`, automatic signing and the expected bundle identifier are present in **both** Debug and Release, and no `INFOPLIST_KEY_UIBackgroundModes` remains anywhere.
- `Info.plist` parses as a property list whose `UIBackgroundModes` is an **array** of strings containing `audio` and nothing else, and it sits outside the synchronized `LingIOS/` source folder.
- `DEVELOPMENT_TEAM` is empty, or a plausible 10-character Apple Team ID, and identical across configurations.
- The shared scheme still references the app product.
- Every `Contents.json` in the asset catalog is valid JSON and every filename it references exists.
- The app icon is a 1024x1024 PNG with no alpha channel.
- All 10 Swift files are structurally balanced under a lexer that skips comments and string literals.
- Lifecycle regressions: the old `interruptForForegroundExit` is gone; the replacement cancels only the `.preparing` phase; audio-interruption, route-change, media-reset, microphone-permission, foreground-confirmation and `finalizeAndFinishThroughEndOfInput` paths are all still present; both the `SpeechTranscriber` and `DictationTranscriber` routes remain.
- The runtime background-mode self-check is present.
- The memo index still writes atomically, with a lock-tolerant protection class, and nothing sets `FileProtectionType.none`.
- The capture session still uses `playAndRecord`, and recovery audio still gets a lock-tolerant protection class.
- The recording panel is out of the page `ScrollView`, the transcript viewport is height-bounded, follow gating exists, and Reduce Motion is handled.
- `.gitignore` covers Xcode user state, build output, signing material and recordings; no such artifact exists on disk in the repository.

The app icon was rendered and inspected at 1024, 180, 120, 80 and 60 pixels (`design/AppIcon-size-preview.png`).

These are static checks. **No Swift compiler, no `xcodebuild`, no Simulator, no signing, no device, and no audio ran on Windows.** They read the source `Info.plist`, never the merged one Xcode actually builds. They cannot show that the project opens in Xcode, that it compiles, that the icon appears on a home screen, or that anything is transcribed while the phone is locked.

## Working between Windows and the Mac

This repository is the source of truth for the iOS app. Local Windows files stay the working record for everything else; they are not in this repository.

On the Mac, once:

```sh
gh auth login                 # once: GitHub.com, HTTPS, authenticate Git, browser
cd ~/Documents
git clone https://github.com/quag1021/LingIOS.git Ling-iOS
cd ~/Documents/Ling-iOS
open LingIOS.xcodeproj
```

The repository is private, so the `gh auth login` step is what makes the clone possible at all. A GitHub account password is never a valid Git password. The clone folder is deliberately `Ling-iOS`, not `LingIOS`, so it cannot collide with an earlier hand-built project.

Then Apple account, Personal Team, device trust and microphone consent — see `MAC-FIRST-RUN.md`, which walks these one step at a time.

After that, for every later change:

- Windows: edit, `git commit`, `git push`.
- Mac: `git pull`, then Run. No new project, no file transfer, no re-import.
- If a change is made on the Mac (including Xcode writing the signing team into `project.pbxproj`): `git add -A && git commit && git push` on the Mac, and `git pull` on Windows **before** editing there.

GitHub is a repository. It does not update the phone, does not rebuild the app, and does not extend Apple's seven-day free-signing expiry. A source change reaches the iPhone only when the Mac pulls it and Runs.

### Signing team across pulls

`DEVELOPMENT_TEAM` is committed empty. The first time the Mac selects the Personal Team in **Signing & Capabilities**, Xcode writes that Team ID into `project.pbxproj`. Commit and push that one-line change from the Mac. From then on every pull already carries the team and the selection does not reset, with no recurring conflict — this is the only machine that builds.

An Apple Team ID is an account identifier, not a credential. Certificates, private keys, provisioning profiles and passwords are excluded by `.gitignore` and must never be committed or pasted into a chat.
