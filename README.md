![Debuggah. Record your screen, voice, and taps in one iOS demo.](docs/images/debuggah.png)

# Debuggah

Shake your iPhone, tap **Start recording**, and talk through a bug. Debuggah saves one MP4 with your screen and voice in sync. Blue dots and trails show where you tapped and swiped.

Keep the video on your phone, share a take, or turn on **Live review on Mac** so a developer or coding agent can investigate while you keep testing.

[Try the demo](Examples/Demo/README.md) · [Add to an app](#add-to-an-app) · [Install the Codex skill](#install-the-codex-skill) · [Review on Mac](docs/live-review.md)

## Try a recording

<table>
<tr>
<td width="33%"><img src="docs/images/demo.png" alt="Demo Studio with a tap counter, swipe card, note field, and drag target"></td>
<td width="33%"><img src="docs/images/controls.png" alt="Debuggah panel with tap trails on and Live review off"></td>
<td width="33%"><img src="docs/images/live-review.png" alt="Dark mode with Live review on Mac enabled for this take"></td>
</tr>
<tr>
<td valign="top"><b>1. Open the controls</b><br>Shake the phone or hold two fingers on the app for a second.</td>
<td valign="top"><b>2. Choose what to show</b><br>Leave touch trails on to show the exact gesture that failed.</td>
<td valign="top"><b>3. Choose who can follow</b><br>Enable Live review for this take if you want a paired Mac to copy short clips.</td>
</tr>
</table>

Tap **Start recording** and approve the iOS prompts. Use test data. Say what you expect just before you tap. If the red timer covers a control, drag it out of the way.

Tap the timer to save. Leaving the app also stops the recording. Open Debuggah again to play, share, or delete the take.

## Add to an app

You need an iOS 17+ target you can edit and a Swift 6 toolchain. The Swift package has no external dependencies. For React Native or Flutter, use the native iOS host.

1. In Xcode, choose **File → Add Package Dependencies**. Paste `https://github.com/kbdevs/debuggah.git`, select **0.1.0**, and add **Debuggah** to your app target.
2. Add `NSMicrophoneUsageDescription` to the QA build. For example, “Record your voice with the screen during a test.” For shake support, add `NSMotionUsageDescription` with a reason such as “Shake to open recording controls.” The two-finger shortcut works without motion access.
3. Connect the recorder to one app window. Use your app’s QA environment check for `isQA`. Keep it false for production and unknown backends.

### SwiftUI

Apply the modifier once on a stable root view. Replace `ContentView()` with your app’s content.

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

Guard the import as above. Call this from your scene delegate after you create the content window and whenever the backend changes.

```swift
#if DEBUG
if isQA, let window {
    Debuggah.install(in: window)
} else {
    Debuggah.uninstall()
}
#endif
```

Call `Debuggah.uninstall()` when the scene disconnects. A debug menu can call `Debuggah.present()` to open the controls. The tester still starts capture.

The package compiles the recorder only with `DEBUG`. Guard each host import and call. Check that your distribution build omits `DEBUG` and that a Debug build cannot open the controls on a production backend. See the [integration checklist](AGENTS.md#check-an-app-integration).

## Install the Codex skill

The [skill](skills/debuggah/SKILL.md) helps an agent integrate the package, review a video, or follow a test on a paired Mac. The app works without it.

```sh
git clone https://github.com/kbdevs/debuggah.git
cd debuggah
./install-skill.sh
```

Keep the clone in place. The installer links the skill into `$CODEX_HOME/skills` or `~/.codex/skills`. Open a new Codex session in your app repository and try one of these requests.

> Use $debuggah to add recording to our QA build. Verify that Release and production backends have no recording controls.

> Use $debuggah to review the attached MP4. Give me the timestamp, gesture, expected behavior, and actual result for each issue.

> Use $debuggah to follow the next 15 minutes of my test on the paired iPhone. Investigate each issue as I describe it. Leave the app running.

## What stays on the device

| Data | Where it goes |
| --- | --- |
| Full MP4 | The app keeps it in `Application Support/Debuggah`, excluded from backups. You control sharing and deletion. |
| Live review clips | When enabled, the app writes microphone audio and timestamped images in ten-second batches. The [Mac reader](docs/live-review.md) copies closed batches over the paired device connection. Live review resets after the take. |
| Mac copies | Clips and optional transcripts stay in the directory you choose. Deleting the phone copy leaves the Mac copy intact. |

Debuggah has no upload service. ReplayKit captures the screen and microphone. The camera stays off and the writer skips app audio. Your microphone can still pick up the speaker and nearby voices. System windows, keyboards, and protected video can be missing from a recording.

**If the app crashes**, open Debuggah and look for **Interrupted**. The writer saves one-second movie fragments. A crash can cost the last fragment or leave a file that cannot play. Keep a copy of the original before trying to recover it.

[Demo instructions](Examples/Demo/README.md) · [Live review and troubleshooting](docs/live-review.md) · [Contributor and agent guide](AGENTS.md)
