![Debuggah. Record your screen, voice, and taps in one iOS demo.](docs/images/debuggah.png)

# Install with your coding agent

Open your iOS app’s repository and paste this prompt into your coding agent.

```text
Install Debuggah in this iOS app. Follow the setup guide at
https://github.com/kbdevs/debuggah#add-to-an-app

Enable shake and two-finger hold only in Debug builds for QA.
Set up microphone access and tap trails. Keep recording and Live
Review opt-in. Build Debug and Release, check that production has
no recording controls, and show me how to record and replay a test
on my iPhone.
```

## Try a recording

Shake your iPhone, tap **Start recording**, and talk through a bug. Debuggah saves one MP4 with your screen and voice in sync. Blue dots and trails show where you tapped and swiped.

Keep the video on your phone, share a take, or turn on **Live review on Mac** so a developer or coding agent can investigate while you keep testing.

[Try the demo](Examples/Demo/README.md) · [Add to an app](#add-to-an-app) · [Review on Mac](docs/live-review.md)

<table>
<tr>
<td width="33%"><img src="docs/images/demo.png" alt="Demo Studio with the Open Debuggah button below the gesture controls"></td>
<td width="33%"><img src="docs/images/controls.png" alt="Debuggah with Show taps and swipes on, Live review off, and no recordings yet"></td>
<td width="33%"><img src="docs/images/live-review.png" alt="Debuggah in dark mode with Live review enabled and one saved recording"></td>
</tr>
<tr>
<td valign="top"><b>1. Open the controls</b><br>Tap <b>Open Debuggah</b> in the demo, shake the phone, or hold two fingers on the app for a second.</td>
<td valign="top"><b>2. Choose what to show</b><br>Leave touch trails on to show the exact gesture that failed.</td>
<td valign="top"><b>3. Choose who can follow</b><br>Enable Live review for this take if you want a paired Mac to copy short clips.</td>
</tr>
</table>

Tap **Start recording** and approve the iOS prompts. Use test data. Say what you expect just before you tap. If the red timer covers a control, drag it out of the way.

Tap the timer to save. Leaving the app also stops the recording. Open Debuggah again to play, share, or delete the take.

## Add to an app

You need an iOS 17+ target you can edit and a Swift 6 toolchain. The Swift package has no external dependencies. For React Native or Flutter, use the native iOS host.

If your project uses a generator, edit its source configuration and regenerate the project. Keep the app’s signing, bundle ID, and deployment target unchanged.

1. Add the **Debuggah** product from `https://github.com/kbdevs/debuggah.git` at version **0.1.0** to your app target. In Xcode, use **File → Add Package Dependencies**.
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

## What stays on the device

| Data | Where it goes |
| --- | --- |
| Full MP4 | The app keeps it in `Application Support/Debuggah`, excluded from backups. You control sharing and deletion. |
| Live review clips | When enabled, the app writes microphone audio and timestamped images in ten-second batches. The [Mac reader](docs/live-review.md) copies closed batches over the paired device connection. Live review resets after the take. |
| Mac copies | Clips and optional transcripts stay in the directory you choose. Deleting the phone copy leaves the Mac copy intact. |

Debuggah has no upload service. ReplayKit captures the screen and microphone. The camera stays off and the writer skips app audio. Your microphone can still pick up the speaker and nearby voices. System windows, keyboards, and protected video can be missing from a recording.

**If the app crashes**, open Debuggah and look for **Interrupted**. The writer saves one-second movie fragments. A crash can cost the last fragment or leave a file that cannot play. Keep a copy of the original before trying to recover it.

[Demo instructions](Examples/Demo/README.md) · [Live review and troubleshooting](docs/live-review.md) · [Contributor and agent guide](AGENTS.md)
