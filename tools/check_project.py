#!/usr/bin/env python3
"""Windows-side checks for the Ling iOS project.

These are static checks only. They cannot compile Swift, cannot run Xcode, and
cannot prove anything about signing, the simulator, or a physical iPhone.
What they do prove is that the versioned project is internally consistent:
settings that must exist exist, the asset catalog points at files that are
really there, every Swift file is structurally balanced, and the lifecycle
rules this app depends on have not been reverted.

    python3 tools/check_project.py
"""

from __future__ import annotations

import json
import os
import plistlib
import re
import struct
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PBXPROJ = os.path.join(ROOT, "LingIOS.xcodeproj", "project.pbxproj")
INFO_PLIST_NAME = "Info.plist"
SCHEME = os.path.join(
    ROOT, "LingIOS.xcodeproj", "xcshareddata", "xcschemes", "LingIOS.xcscheme"
)
SOURCE_DIR = os.path.join(ROOT, "LingIOS")
CATALOG = os.path.join(SOURCE_DIR, "Assets.xcassets")

failures: list[str] = []
notes: list[str] = []


def fail(message: str) -> None:
    failures.append(message)


def ok(message: str) -> None:
    notes.append(message)


def read(path: str) -> str:
    with open(path, encoding="utf-8") as handle:
        return handle.read()


# --------------------------------------------------------------------------
# 1. project.pbxproj
# --------------------------------------------------------------------------

def check_pbxproj() -> None:
    if not os.path.exists(PBXPROJ):
        fail("project.pbxproj is missing")
        return
    text = read(PBXPROJ)

    for opener, closer in (("{", "}"), ("(", ")")):
        if text.count(opener) != text.count(closer):
            fail(
                f"project.pbxproj is unbalanced: {text.count(opener)} '{opener}' "
                f"vs {text.count(closer)} '{closer}'"
            )
    ok("project.pbxproj delimiters balanced")

    blocks = re.findall(
        r"/\* (Debug|Release) \*/ = \{isa = XCBuildConfiguration; buildSettings = \{(.*?)\}; name = (?:Debug|Release); \};",
        text,
        re.S,
    )
    target_blocks = [body for _, body in blocks if "PRODUCT_BUNDLE_IDENTIFIER" in body]
    if len(target_blocks) != 2:
        fail(
            f"expected 2 app-target build configurations, parsed {len(target_blocks)}"
        )
        return
    ok("parsed both app-target build configurations")

    required = {
        "INFOPLIST_FILE": INFO_PLIST_NAME,
        "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon",
        "CODE_SIGN_STYLE": "Automatic",
        "PRODUCT_BUNDLE_IDENTIFIER": "com.jimz.LingIOS",
        "GENERATE_INFOPLIST_FILE": "YES",
    }
    teams: list[str] = []
    for index, body in enumerate(target_blocks):
        label = ("Debug", "Release")[index]
        settings = dict(
            re.findall(r'^\s*"?([A-Za-z0-9_\[\]=\.\*]+)"?\s*=\s*(.+);\s*$', body, re.M)
        )
        for key, expected in required.items():
            actual = settings.get(key, "").strip().strip('"')
            if actual != expected:
                fail(f"{label}: {key} is {actual!r}, expected {expected!r}")
        purpose = settings.get("INFOPLIST_KEY_NSMicrophoneUsageDescription", "").strip('"')
        if len(purpose) < 20:
            fail(f"{label}: microphone purpose string is missing or too short")
        team = settings.get("DEVELOPMENT_TEAM", '""').strip().strip('"')
        # Empty = nobody has chosen a signing team yet. A 10-character Apple
        # Team ID = the Mac chose one and committed it, which is the documented
        # way to stop the team selection from resetting on every pull. A Team ID
        # is an account identifier, not a credential; keys and profiles are
        # ignored by .gitignore and checked for below.
        if team and not re.fullmatch(r"[A-Z0-9]{10}", team):
            fail(
                f"{label}: DEVELOPMENT_TEAM is {team!r}, which is neither empty "
                "nor a 10-character Apple Team ID"
            )
        teams.append(team)
    if "INFOPLIST_KEY_UIBackgroundModes" in text:
        fail(
            "INFOPLIST_KEY_UIBackgroundModes is back in project.pbxproj. An "
            "arbitrary INFOPLIST_KEY_ setting is not guaranteed to reach a "
            "generated Info.plist; the background mode belongs in Info.plist"
        )
    ok("required build settings present in Debug and Release")
    ok("background mode is not declared through a speculative build setting")
    if any(teams):
        if len(set(teams)) == 1:
            ok(f"signing team pinned to {teams[0]} in both configurations")
        else:
            fail(f"Debug and Release disagree on DEVELOPMENT_TEAM: {teams}")
    else:
        ok("DEVELOPMENT_TEAM is empty; the Mac will choose it on first setup")

    if not os.path.exists(SCHEME):
        fail("shared scheme LingIOS.xcscheme is missing")
    elif "LingIOS.app" not in read(SCHEME):
        fail("shared scheme does not reference the LingIOS.app product")
    else:
        ok("shared scheme references the app product")


# --------------------------------------------------------------------------
# 2. Info.plist: the background-audio declaration that must reach the app
# --------------------------------------------------------------------------

def check_info_plist() -> None:
    path = os.path.join(ROOT, INFO_PLIST_NAME)
    if not os.path.exists(path):
        fail(
            f"{INFO_PLIST_NAME} is missing. Without it nothing in source "
            "declares the audio background mode and recording stops at screen lock"
        )
        return
    try:
        with open(path, "rb") as handle:
            plist = plistlib.load(handle)
    except Exception as error:  # malformed plist fails the build, so fail here
        fail(f"{INFO_PLIST_NAME} does not parse as a property list: {error}")
        return
    if not isinstance(plist, dict):
        fail(f"{INFO_PLIST_NAME} root is {type(plist).__name__}, expected a dictionary")
        return

    modes = plist.get("UIBackgroundModes")
    if modes is None:
        fail(f"{INFO_PLIST_NAME} has no UIBackgroundModes key")
        return
    if not isinstance(modes, list):
        fail(
            f"UIBackgroundModes is {type(modes).__name__}, expected an array. "
            "iOS ignores a string here and the app is suspended at screen lock"
        )
        return
    if not all(isinstance(mode, str) for mode in modes):
        fail("UIBackgroundModes contains a non-string element")
        return
    if "audio" not in modes:
        fail(f"UIBackgroundModes is {modes}, which does not include 'audio'")
        return
    unexpected = [mode for mode in modes if mode != "audio"]
    if unexpected:
        fail(f"UIBackgroundModes declares modes this app does not use: {unexpected}")
    ok(f"{INFO_PLIST_NAME} declares UIBackgroundModes as an array containing 'audio'")

    # An Info.plist inside the file-system-synchronized LingIOS/ folder would be
    # copied into the bundle as an unprocessed resource and collide with the
    # processed one.
    if os.path.commonpath([os.path.abspath(path), os.path.abspath(SOURCE_DIR)]) == os.path.abspath(SOURCE_DIR):
        fail(
            f"{INFO_PLIST_NAME} sits inside the synchronized LingIOS/ source folder; "
            "it would also be copied in as a raw resource"
        )
    else:
        ok(f"{INFO_PLIST_NAME} sits outside the synchronized source folder")

    if plist.keys() - {"UIBackgroundModes"}:
        # Not a failure, but worth stating: everything else is expected to come
        # from GENERATE_INFOPLIST_FILE, and a duplicate here would win silently.
        ok(f"note: {INFO_PLIST_NAME} also sets {sorted(plist.keys() - {'UIBackgroundModes'})}")


# --------------------------------------------------------------------------
# 3. Asset catalog
# --------------------------------------------------------------------------

def png_size(path: str) -> tuple[int, int, int]:
    with open(path, "rb") as handle:
        head = handle.read(33)
    if head[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError("not a PNG")
    width, height = struct.unpack(">II", head[16:24])
    colour_type = head[25]
    return width, height, colour_type


def check_assets() -> None:
    if not os.path.isdir(CATALOG):
        fail("Assets.xcassets is missing")
        return
    for dirpath, _dirnames, filenames in os.walk(CATALOG):
        if "Contents.json" not in filenames:
            continue
        contents_path = os.path.join(dirpath, "Contents.json")
        try:
            data = json.loads(read(contents_path))
        except json.JSONDecodeError as error:
            fail(f"{os.path.relpath(contents_path, ROOT)} is not valid JSON: {error}")
            continue
        for entry in data.get("images", []):
            filename = entry.get("filename")
            if not filename:
                continue
            referenced = os.path.join(dirpath, filename)
            if not os.path.exists(referenced):
                fail(
                    f"{os.path.relpath(contents_path, ROOT)} references missing file {filename}"
                )
    ok("every Contents.json parses and its referenced files exist")

    appicon = os.path.join(CATALOG, "AppIcon.appiconset")
    contents = json.loads(read(os.path.join(appicon, "Contents.json")))
    images = [image for image in contents.get("images", []) if image.get("filename")]
    if not images:
        fail("AppIcon.appiconset has no image filename; the home-screen icon would be blank")
        return
    marketing = [image for image in images if image.get("size") == "1024x1024"]
    if not marketing:
        fail("AppIcon.appiconset has no 1024x1024 entry")
        return
    icon_path = os.path.join(appicon, marketing[0]["filename"])
    width, height, colour_type = png_size(icon_path)
    if (width, height) != (1024, 1024):
        fail(f"app icon is {width}x{height}, expected 1024x1024")
    if colour_type in (4, 6):
        fail("app icon has an alpha channel; iOS app icons must be fully opaque")
    ok(f"app icon present: {marketing[0]['filename']} {width}x{height}, opaque")


# --------------------------------------------------------------------------
# 4. Swift structure
# --------------------------------------------------------------------------

def balance(source: str) -> dict[str, int]:
    counts = {"{": 0, "(": 0, "[": 0}
    closers = {"}": "{", ")": "(", "]": "["}
    index = 0
    length = len(source)
    while index < length:
        char = source[index]
        pair = source[index : index + 2]
        if pair == "//":
            index = source.find("\n", index)
            if index == -1:
                break
            continue
        if pair == "/*":
            depth = 1
            index += 2
            while index < length and depth:
                if source[index : index + 2] == "/*":
                    depth += 1
                    index += 2
                elif source[index : index + 2] == "*/":
                    depth -= 1
                    index += 2
                else:
                    index += 1
            continue
        if source[index : index + 3] == '"""':
            end = source.find('"""', index + 3)
            index = length if end == -1 else end + 3
            continue
        if char == '"':
            index += 1
            while index < length and source[index] != '"':
                index += 2 if source[index] == "\\" else 1
            index += 1
            continue
        if char in counts:
            counts[char] += 1
        elif char in closers:
            counts[closers[char]] -= 1
        index += 1
    return counts


def check_swift() -> None:
    swift_files = sorted(
        name for name in os.listdir(SOURCE_DIR) if name.endswith(".swift")
    )
    if len(swift_files) < 10:
        fail(f"expected the full Swift source set, found {len(swift_files)} files")
    for name in swift_files:
        path = os.path.join(SOURCE_DIR, name)
        source = read(path)
        if not source.strip():
            fail(f"{name} is empty")
            continue
        counts = balance(source)
        unbalanced = {key: value for key, value in counts.items() if value != 0}
        if unbalanced:
            fail(f"{name} has unbalanced delimiters: {unbalanced}")
    ok(f"{len(swift_files)} Swift files parse as balanced")


# --------------------------------------------------------------------------
# 5. Lifecycle regressions this app depends on
# --------------------------------------------------------------------------

def check_lifecycle() -> None:
    coordinator = read(os.path.join(SOURCE_DIR, "TranscriptionCoordinator.swift"))

    if "interruptForForegroundExit" in coordinator:
        fail(
            "TranscriptionCoordinator still calls interruptForForegroundExit; "
            "backgrounding would stop an active recording again"
        )
    match = re.search(
        r"private func cancelPreparationOnForegroundExit\(\) \{\s*guard phase == ([^\n]+?) else \{ return \}",
        coordinator,
    )
    if not match:
        fail("cancelPreparationOnForegroundExit is missing or reshaped")
    elif match.group(1).strip() != ".preparing":
        fail(
            "leaving the foreground now cancels phases other than .preparing: "
            f"guard is {match.group(1).strip()!r}"
        )
    else:
        ok("leaving the foreground cancels preparation only; recording continues")

    for expected, label in (
        ("AVAudioSession.interruptionNotification", "real audio interruptions"),
        ("AVAudioSession.routeChangeNotification", "route loss"),
        ("AVAudioSession.mediaServicesWereResetNotification", "media services reset"),
        ("requestMicrophoneAccess", "first microphone permission"),
        ("confirmForegroundAfterPermission", "foreground confirmation after the permission sheet"),
        ("finalizeAndFinishThroughEndOfInput", "final-word finalization"),
        ("SpeechTranscriber", "on-device SpeechAnalyzer path"),
        ("DictationTranscriber", "compatibility dictation path"),
    ):
        if expected not in coordinator:
            fail(f"{label} handling was removed ({expected} not found)")
    ok("interruption, route-loss, permission and finalization paths still present")

    if 'Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes")' not in coordinator:
        fail("the running-app background-mode self-check was removed")
    else:
        ok("app checks its own UIBackgroundModes at runtime")

    store = read(os.path.join(SOURCE_DIR, "MemoStore.swift"))
    if ".completeFileProtectionUntilFirstUserAuthentication" not in store:
        fail("memo index no longer writes with a lock-tolerant protection class")
    if "options: [.atomic" not in store:
        fail("memo index write is no longer atomic")
    if "FileProtectionType.none" in store:
        fail("MemoStore disables file protection")
    ok("memo index: atomic write, lock-tolerant protection, nothing disabled")

    capture = read(os.path.join(SOURCE_DIR, "AudioCapture.swift"))
    if "setCategory(.playAndRecord" not in capture:
        fail("audio session category changed away from playAndRecord")
    if "FileProtectionType.completeUntilFirstUserAuthentication" not in capture:
        fail("recovery audio no longer gets a lock-tolerant protection class")
    ok("capture session and recovery-audio protection intact")

    view = read(os.path.join(SOURCE_DIR, "ContentView.swift"))
    if "ScrollView {\n                    VStack(alignment: .leading, spacing: 26)" in view:
        fail("the recording panel is inside the outer page ScrollView again")
    if ".frame(height: height)" not in view:
        fail("the transcript viewport is no longer height-bounded")
    if "followsLiveText" not in view:
        fail("scroll-follow gating was removed")
    if "accessibilityReduceMotion" not in view:
        fail("Reduce Motion handling for the recording indicator was removed")
    ok("bounded transcript, pinned controls, follow gating and Reduce Motion present")

    # Pausing must gate both outputs without closing the current note.
    tap = capture.partition("inputNode.installTap")[2].partition("tapInstalled = true")[0]
    pause = capture.partition("func pause()")[2].partition("func resume()")[0]
    resume = capture.partition("func resume()")[2].partition("func stop()")[0]
    gate = tap.find("guard !self.paused else { return }")
    if gate < 0 or any(tap.find(output) < gate for output in ("file?.write", "continuation?.yield")):
        fail("paused audio could reach the file or analyzer")
    elif not re.search(r"paused = true.*engine[.]pause[(][)]", pause, re.S):
        fail("pause must block output before pausing capture")
    elif not re.search(r"try engine[.]start[(][)].*paused = false", resume, re.S):
        fail("resume must keep output blocked if the engine fails to restart")
    elif any(token in pause + resume for token in ("removeTap", "AVAudioFile(", ".finish(", ".stop(")):
        fail("pause or resume closes or replaces the capture pipeline")
    elif not all(token in coordinator for token in (
        "self == .recording || self == .paused", "guard phase.canStop,",
        "case .recording, .paused:", "guard phase == .paused, appIsActive",
    )) or not all(token in view for token in ("transcriber.pause()", "transcriber.resume()")):
        fail("pause, resume, stop or interruption handling is missing")
    else:
        ok("pause gates both audio outputs and keeps Stop available")



# --------------------------------------------------------------------------
# 6. Nothing private is versioned
# --------------------------------------------------------------------------

def check_repo_hygiene() -> None:
    ignore_path = os.path.join(ROOT, ".gitignore")
    if not os.path.exists(ignore_path):
        fail(".gitignore is missing from the iOS repository root")
        return
    rules = read(ignore_path)
    for rule in (
        "xcuserdata/",
        "*.xcuserstate",
        "build/",
        "DerivedData/",
        "*.mobileprovision",
        "*.p12",
        "*.caf",
        "*.wav",
        "*.log",
    ):
        if rule not in rules:
            fail(f".gitignore is missing the rule {rule}")
    ok(".gitignore covers Xcode user state, build output, credentials and recordings")

    banned = (".mobileprovision", ".p12", ".cer", ".caf", ".wav", ".log", ".xcuserstate")
    for dirpath, dirnames, filenames in os.walk(ROOT):
        dirnames[:] = [name for name in dirnames if name != ".git"]
        for name in filenames:
            if name.endswith(banned):
                fail(f"private artifact present in the repository: {os.path.relpath(os.path.join(dirpath, name), ROOT)}")
    ok("no signing artifacts, recordings or logs on disk in the repository")


def main() -> int:
    check_pbxproj()
    check_info_plist()
    check_assets()
    check_swift()
    check_lifecycle()
    check_repo_hygiene()

    for note in notes:
        print(f"  ok   {note}")
    for failure in failures:
        print(f"  FAIL {failure}")
    print()
    if failures:
        print(f"{len(failures)} check(s) failed.")
        return 1
    print(f"All {len(notes)} static checks passed.")
    print("Static only: no Swift compile, no Xcode, no simulator, no device.")
    print("The built Info.plist is produced by Xcode and is NOT checked here.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
