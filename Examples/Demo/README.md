# Demo Studio

Use this small SwiftUI app to try Debuggah before you change your own app. The demo uses the package from this checkout. You can test it without an account or a backend.

<img src="../../docs/images/demo.png" alt="Demo Studio after one tap on Add" width="290">

## Open in Xcode

Use Xcode with Swift 6 and [XcodeGen](https://github.com/yonaskolb/XcodeGen) 2.38 or newer. If you use Homebrew, install it with `brew install xcodegen`. From the repository root, run these commands.

```sh
cd Examples/Demo
xcodegen generate
open DebuggahDemo.xcodeproj
```

Choose **DebuggahDemo** and run the Debug configuration. A simulator can show the controls. Use a physical iPhone with iOS 17 or later to test ReplayKit and microphone permissions.

For a device build, select your team in **Signing & Capabilities**. If the bundle identifier is unavailable, set a unique value in [project.yml](project.yml) and regenerate. Use that same identifier for [Live review](../../docs/live-review.md).

## Record a short take

1. Tap **Open Debuggah**, shake the phone, or hold two fingers on the app for a second.
2. Leave **Show taps and swipes** on. For a local MP4, keep **Live review on Mac** off. Tap **Start recording** and allow access.
3. Say “Add” as you tap **Add** twice. Check that **Taps** increases by two.
4. Swipe horizontally across **Swipe this card**. Type “Demo” in **Write a note**. Drag the blue dots across the gray area.
5. Tap the red timer. Open Debuggah and play the take. Listen for “Add” as the tap marks appear. Check the swipe and drag trails.

Repeat the test and send the app to the background during capture. On return, check that the second take appears. If iOS reports that capture is unavailable, stop any other screen recording and try again on the phone.

## Use the sample in your app

[DebuggahDemoApp.swift](Sources/DebuggahDemoApp.swift) shows the root modifier and an explicit button to open the panel. This sample has no production backend. In your own app, pass the result of your QA check to [`.debuggah(enabled:)`](../../README.md#swiftui). Keep the import, modifier, and menu button inside `#if DEBUG`.

The Release build should show the interaction cards without **Open Debuggah**. The sample adds the microphone and motion descriptions only in Debug.
