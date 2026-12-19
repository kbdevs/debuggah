# Debuggah

Record an iOS demo while you talk through it. Debuggah saves a screen recording and your microphone audio in one MP4. Blue dots and trails show where you tap and swipe. If you turn on Live review, an agent on your paired Mac can follow the pass in ten-second clips.

## Add it to an app

You need an editable iOS 17+ app, Swift 6, and read access to this repository. In Xcode, add `https://github.com/kbdevs/debuggah.git` under **File → Add Package Dependencies**. Select version **0.1.0** and add the **Debuggah** product to the app target. A cross-platform app can use its native iOS host.

In the QA build, set **Privacy – Microphone Usage Description** (`NSMicrophoneUsageDescription`) to explain how the app records feedback. Set **Privacy – Motion Usage Description** (`NSMotionUsageDescription`) if you want shake to open the controls. The two-finger shortcut works without motion access.

### SwiftUI

Apply the modifier once to a stable root. Replace `isQA` with your app's environment check. Only enable it for a test backend.

```swift
import SwiftUI
#if DEBUG
import Debuggah
#endif

struct Root: View {
    let isQA: Bool

    var body: some View {
        ContentView()
            #if DEBUG
            .debuggah(enabled: isQA)
            #endif
    }
}
```

### UIKit

Add the same guarded import. When your scene connects, install on the app's content window. Call `Debuggah.uninstall()` before switching to a production backend or disconnecting the window.

```swift
#if DEBUG
if isQA, let window {
    Debuggah.install(in: window)
}
#endif
```

The recorder supports one active window. A debug menu can also call `Debuggah.present()`. It returns true if the controls opened. The package compiles the recorder only when Swift defines DEBUG. Guard all uses in the host and check the built Release app. Keep DEBUG off in distribution builds.

## Record a pass

1. Use test data. Shake the phone or hold two fingers down for about a second.
2. Choose whether to show touches. Leave **Live review on Mac** off for a local video only.
3. Tap **Start recording** and grant iOS permission. Speak as you test. Drag the red timer if it covers a control.
4. Tap the timer to finish. Leaving the app also stops the recording. Open the panel to play, share, or delete a take.

ReplayKit provides the screen and microphone. The writer ignores app audio. The camera stays off. A microphone can still pick up sound from the speaker. Touch trails cover the installed window. Keyboards, protected video, and system windows may be absent. For best results, keep the phone in one orientation. Other apps that use the microphone or ReplayKit may interrupt capture.

The app keeps each video under Application Support/Debuggah, excluded from backups. The writer requests one-second movie fragments. After a crash, nonempty unfinished files appear as **Interrupted**. An incomplete MP4 may lose its final fragment or fail to play. Keep a copy before attempting recovery. Recording is never crash-proof.

## Install the agent skill

From a local clone, run `./install-skill.sh` once. It links the skill into your Codex skills directory. Keep the clone there. Start a new session and ask, “Use $debuggah to add narrated QA to this app.” The skill also covers reviewing an existing video or following a live session.

## Review on a paired Mac

Use Xcode, Python 3, and a development-signed app on a paired iPhone. The tester must turn on Live review before starting. Record the start time on the Mac just before the pass. Set DEVICE and BUNDLE_ID to the selected device identifier and the QA app's bundle identifier.

```sh
START=$(date +%s)
PRIVATE_DIR=$(mktemp -d)
python3 skills/debuggah/scripts/review.py --device "$DEVICE" --bundle-id "$BUNDLE_ID" --since "$START" --output "$PRIVATE_DIR"
```

Run the last command again with the same values for the next batch. It uses Xcode's devicectl to copy finished clips from Library/Caches/Debuggah. Each folder contains mic.caf, timestamped JPEGs, and a local note.json. Image names give seconds within that clip. A folder ending in `_end` marks the last clip on a normal stop. Live review turns off when the recording ends.

Pillow adds a contact sheet. The optional `--transcribe` flag uses FFmpeg, openai-whisper, and a model already cached in ~/.cache/whisper. The reader runs locally. No API key is required. The [skill](skills/debuggah/SKILL.md) describes how to use the reader with a command watcher.

The app checks for cached clips older than 15 minutes when the app becomes active and during live recording. iOS may clear caches sooner. Deleting a video removes its clips on the device. Copies already on the Mac remain there until you remove them. Avoid recording real accounts, passwords, or private conversations.

## Try the demo

Install XcodeGen. From Examples/Demo run `xcodegen generate`, then open DebuggahDemo.xcodeproj. The sample uses the local package. It has a tap counter, a swipe, a text field, and a drag target. To test capture and permissions, sign the demo with your team and run it on a physical iPhone.

From the package root, run the following checks with a simulator available in Xcode.

```sh
xcodebuild -scheme Debuggah -destination "platform=iOS Simulator,id=$SIMULATOR_ID" test
python3 -m unittest discover -s Tests -p 'test*.py'
```
