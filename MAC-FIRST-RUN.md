# Ling: first build and iPhone run

The source was prepared on Windows. It must be compiled with Xcode on the Mac, then installed and tested on the iPhone. iOS is the iPhone’s operating system; it is not the development environment.

Do not uninstall any existing Ling build until important transcripts have been exported.

## 1. Check the Mac and iPhone versions first

On the Mac:

1. Click the Apple menu at the upper-left.
2. Click **About This Mac**.
3. Write down the Mac model and the complete macOS version.

On the iPhone:

1. Open **Settings**.
2. Tap **General** > **About**.
3. Tap **iOS Version** if needed and write down the complete version and build number.

Apple’s [Xcode requirements table](https://developer.apple.com/xcode/system-requirements) was checked on 2026-09-07. The current stable Xcode 26.6 requires macOS Tahoe 26.2 or later, includes the iOS 26.5 SDK, and lists physical-device support for iOS 15 or later. If the Mac is on macOS Sequoia 15.6, Xcode 26.3 is the newest listed stable release that supports it and includes an iOS 26.2 SDK. Either SDK can compile this project because its API/deployment baseline is iOS 26.0.

Use a stable Xcode that Apple’s table says supports the Mac. Do not install a beta or upgrade macOS just for this prototype. If the Mac is older than macOS Sequoia 15.6, stop and report the Mac model, macOS version, and exact iPhone iOS version to the Counselor before changing the Mac.

Install the chosen stable Xcode from the Mac App Store or Apple Developer Downloads. Open it once and let it install requested components.

## 2. Sign in to GitHub once, then clone

The project now lives in its own **private** GitHub repository. Private means Git must prove who you are before it can download anything, so sign-in comes first. Do this once; after that you only ever pull.

Everything below is Terminal. Open it with Command-Space, type `Terminal`, press Return. Run one block at a time and read the result before moving on.

### 2a. Do you already have the GitHub tool?

```sh
gh --version
```

- Prints a version: skip to **2c**.
- Says `command not found`: do **2b**.

### 2b. Install the GitHub tool

Open https://cli.github.com in Safari and download the macOS `.pkg` installer (the official instructions are on that page). Double-click the downloaded file and click through the installer. Then close Terminal, open it again, and run `gh --version` to confirm it prints a version.

### 2c. Sign in

```sh
gh auth status
```

If it already says you are logged in to github.com as your account, skip to **2d**. Otherwise:

```sh
gh auth login
```

Answer the questions with the arrow keys and Return:

1. What account do you want to log into? → **GitHub.com**
2. What is your preferred protocol for Git operations? → **HTTPS**
3. Authenticate Git with your GitHub credentials? → **Yes** (this is the step that lets `git clone` and `git push` work without asking again)
4. How would you like to authenticate? → **Login with a web browser**

It shows a one-time code. Copy it, press Return, and Safari opens GitHub. Paste the code and approve.

**Never type your GitHub account password into Terminal as a Git password.** GitHub stopped accepting that years ago. The browser step above is the sign-in.

Confirm:

```sh
gh auth status
```

### 2d. Clone

Last night's working project may still be in your Documents folder. This clone goes to a **new, separate folder** so nothing you already have is touched or overwritten:

```sh
cd ~/Documents
git clone https://github.com/quag1021/LingIOS.git Ling-iOS
```

If it says `Ling-iOS already exists`, stop and report that rather than deleting anything.

Tell Git who you are for this folder, so the commit in step 3 works:

```sh
cd ~/Documents/Ling-iOS
git config user.name "Jim Zhu"
git config user.email "z.zhujie1021@gmail.com"
```

(If you would rather not put that address in commits, GitHub gives you a private `@users.noreply.github.com` address under Settings > Emails; use that instead.)

### 2e. Open it

```sh
cd ~/Documents/Ling-iOS
open LingIOS.xcodeproj
```

Xcode should open a project with one target and the **LingIOS** scheme selected near the top.

If Xcode asks whether to trust the project, check that the path ends in `Documents/Ling-iOS`, then click **Trust and Open**. The project has no package dependencies and no build scripts.

If the target settings page is blank or unusable rather than showing editable fields, stop and report that. Do not guess through menus: a previous Windows-generated project failed exactly this way, and the fix is a comparison against a known-working project, not more clicking.

## 3. Add the free Personal Team signing account

1. In Xcode’s menu bar, click **Xcode** > **Settings**.
2. Click **Accounts** (called **Apple Accounts** in some versions).
3. Click the **+** button and sign in with your own Apple Account.
4. Close Settings. Never send the password, certificate, or verification code to a worker.
5. In Xcode’s left sidebar, click the blue **LingIOS** project icon.
6. Under **TARGETS**, click **LingIOS**.
7. Click **Signing & Capabilities**.
8. Leave **Automatically manage signing** checked.
9. For **Team**, choose the entry ending in **(Personal Team)**.

The prepared bundle identifier is `com.jimz.LingIOS`. If a Ling build is already installed on the iPhone, use whatever identifier that installed build uses so this build installs **over** it and keeps its saved transcripts. If Xcode says the identifier is unavailable, change it to something unique such as `com.yourname.personal.Ling` — but understand that a different identifier makes iOS treat this as a separate app with an empty library. Export important transcripts before doing that.

Selecting the team writes it into the project file. Save that choice once so it survives future pulls, in Terminal from `~/Documents/Ling-iOS`:

```sh
cd ~/Documents/Ling-iOS
git add LingIOS.xcodeproj/project.pbxproj
git commit -m "Use this Mac's Personal Team for signing"
git push
```

After that, every `git pull` already has the team selected.

No paid Apple Developer Program membership is needed. Apple’s Personal Team profiles expire after seven days. The installed app then needs to be rebuilt and run from Xcode again. This is acceptable for the experiment; do not enroll in a paid program or set up TestFlight.

## 4. Pair the iPhone and run

1. Connect the unlocked iPhone to the Mac with a data-capable cable.
2. If the iPhone asks whether to trust the computer, tap **Trust** and enter the iPhone passcode.
3. In Xcode’s top toolbar, click the run destination next to the **LingIOS** scheme.
4. Select the connected iPhone 13 Pro. Do not choose a Simulator for transcription acceptance.
5. If Xcode shows **Register Device**, **Pair**, or **Prepare Device**, click it and wait until the device is ready.
6. Click the triangular **Run** button or choose **Product** > **Run**.

If Xcode or the iPhone asks for Developer Mode:

1. On the iPhone open **Settings** > **Privacy & Security**.
2. Scroll to **Developer Mode**, turn it on, and tap **Restart**.
3. After restart, unlock the phone, tap **Enable**, and enter the passcode.
4. Reconnect it, choose it again in Xcode, and click Run.

While you are on **Signing & Capabilities**, confirm that **Background Modes** appears with **Audio, AirPlay, and Picture in Picture** ticked. It comes from the `Info.plist` in this repository, so it should already be there. If it is missing, the app cannot record while the screen is locked — stop and report that before testing, and do not tick it by hand until we know why the file did not take effect.

After the first successful build, check what Xcode actually produced. In Terminal:

```sh
plutil -p ~/Library/Developer/Xcode/DerivedData/LingIOS-*/Build/Products/Debug-iphoneos/LingIOS.app/Info.plist | grep -A 3 UIBackgroundModes
```

You want to see `UIBackgroundModes => [ 0 => "audio" ]`. This is the only real proof that the background mode reached the app; everything before it is source inspection. If the command prints nothing, or `plutil` says no such file, report that with the exact output.

When the build succeeds, Xcode installs and opens Ling. On the first recording, tap **Allow** when Ling requests microphone access. Keep the iPhone online for the first English and Chinese sessions because iOS may need to download Apple-managed language assets. “Preparing…” can last while that download completes.

If Ling shows **Transcript library unavailable**, stop testing and copy the full message. Do not uninstall the app or repeatedly tap Record: Ling has intentionally blocked writes so it cannot replace an unreadable existing memo index.

## 5. If the build fails

1. In Xcode press **Command-5** to open the Issue navigator.
2. Expand the first red build error under **LingIOS**.
3. Click the error and copy the first complete message, including the Swift filename and line number.
4. Also report the Xcode version from **Xcode** > **About Xcode**, the Mac/macOS version, and the exact iPhone iOS version.

Share only the first relevant compiler/signing error and the versions. Do not send the Apple Account password, verification code, certificates, provisioning-profile contents, device backups, or unrelated logs.

For signing errors, first verify that **Automatically manage signing** is checked, **Personal Team** is selected, the bundle identifier is unique, and the connected iPhone is the run destination.

## 6. Physical-device test sequence

Run these in order and write down the first failure:

1. **Initial checks:** Launch Ling. Confirm English and/or Chinese appears. Tap Record. Grant microphone access. Wait for any asset preparation to finish. Confirm the button changes to Stop and real spoken text appears—never placeholder text.
2. **30-second English:** Choose English. Record about 30 seconds. Tap Stop. Confirm “Processing…” appears, then “Saved.” Check that the final words you said are present once, not duplicated.
3. **Copy:** Tap Copy, open Notes, and paste. Confirm the complete transcript matches.
4. **Persistence:** Force-close Ling, reopen it, and confirm the memo remains under the correct date and start time.
5. **Single export:** Open the memo, tap Export text, choose **Save to Files** or **Mail**, and confirm the `.txt` file has date, start time, language, status, and transcript.
6. **Date export:** Tap the share icon beside that date. Confirm one `.txt` contains all memos for the date with clear separators.
7. **Chinese:** Choose 中文（普通话）, record a natural Mandarin session, stop, and check finalization, persistence, Copy, and export. Do not mix English and Chinese for this acceptance test.
8. **Normal duration:** Record for 5–10 minutes in the foreground. Check live updates, final words after Stop, no duplicated passages, persistence after force-close, and successful text export.
9. **Interruption:** Start a short recording and create a real microphone interruption, such as accepting a call or disconnecting the active input. Ling should stop, label the memo Interrupted, retain finalized text and recovery audio, and not resume by itself. Test this separately from the lock test below so one does not mask the other.
10. **Permission and cancellation safety:** On a device that has not yet granted the microphone, confirm the permission sheet does not itself cancel startup, and that denying it leaves Ling idle with a clear message rather than a stuck Preparing state.
11. **Recording through screen lock — the main new behaviour.** Unplug the iPhone from the Mac and launch Ling from the home screen, not from Xcode, so the debugger is not keeping it alive. Then:
    1. Start recording and say a phrase you will recognise, such as "before lock, apple orange".
    2. Lock the phone with the side button. Keep speaking normally for at least three minutes, including another marked phrase such as "still locked, banana pear".
    3. Unlock, say "after unlock, cherry plum", and tap **Stop**.
    4. Check the saved transcript contains all three marked phrases, in order, including the final spoken words, with no duplicated passage.
    5. Repeat once in Mandarin.
    If audio was clearly captured but the locked stretch is missing from the transcript, say so explicitly: that is the case where background capture works and background transcription does not, and it is a decision to bring back rather than something to patch around.
12. **Long session with a lock in the middle:** Record 5-10 minutes total, with a multi-minute locked stretch inside it. Confirm live updates resume on unlock, the status never claims something untrue, memory and battery stay reasonable, and only one memo is saved.
13. **Reachable controls:** During a long dictation, confirm **Stop** never moves, the transcript scrolls inside its own box, scrolling up to read older text does not yank you back to the bottom, the **Latest** button returns to following, and after Stop the **Copy** button at the right of the row copies the complete finalized text.
14. **Recording indicator:** Confirm the light-blue ring breathes only while recording, and stops for Preparing, Processing, Saved and idle. Turn on **Settings > Accessibility > Motion > Reduce Motion** and confirm the ring is steady instead of pulsing, and still clearly on.
15. **Icon:** Confirm the wind-chime icon appears on the home screen and is recognisable at its normal size.
16. **Layout:** Check the app in landscape and on iPad if convenient, and with **Settings > Display & Brightness > Text Size** raised, confirming the controls stay reachable.

Sending an exported file by Mail is your action in Apple’s share sheet. Ling does not send email automatically.

## 7. Every later update

On Windows, changes are committed and pushed. On the Mac:

```sh
cd ~/Documents/Ling-iOS
git pull
```

Then click Run in Xcode with the iPhone selected. No new project, no copied folder, no re-import. If nothing was pushed since the last time, a weekly signing refresh needs no pull at all — just Run.

If you change anything on the Mac, push it before going back to Windows:

```sh
cd ~/Documents/Ling-iOS
git add -A
git commit -m "short description of the change"
git push
```

and on Windows run `git pull` inside `C:\QUAGjim\ling\mobile\LingIOS` before editing there.

GitHub only moves source. It does not rebuild the app, does not update the phone, and does not extend Apple's seven-day free-signing window.

## 8. Updating without losing local memos

For later source updates, keep the same bundle identifier, connect the iPhone, and click Run again. Xcode normally installs the new build over the existing development app and preserves its app container. Do not deliberately delete Ling first.

Before any step that may uninstall the app, change its bundle identifier, erase the device, or remove its container, export each important date to Files or Mail. Uninstalling Ling removes the memo index and recovery audio. The seven-day Personal Team expiration normally requires another Xcode Run; it does not by itself require deleting the app.

## Stopping point

The first Mac action is to record the Mac model/macOS version and the iPhone’s exact iOS version, then install the compatible stable Xcode. After that, open `LingIOS.xcodeproj`, select the Personal Team and iPhone, and run the physical-device tests above.
