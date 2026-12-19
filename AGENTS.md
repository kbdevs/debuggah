# Contributor guide

Debuggah is an iOS 17+ Swift package. Keep recorder code inside `#if DEBUG` in
the library and guard every host app import and call the same way. The tester
must open the controls and tap **Start recording** before capture begins.

## Where to work

| Change | Start here |
| --- | --- |
| Window attachment, permissions, or lifecycle | [Debuggah.swift](Sources/Debuggah/Debuggah.swift) |
| Gesture handling or timer | [Controls.swift](Sources/Debuggah/Controls.swift) |
| Recorder controls and saved takes | [Panel.swift](Sources/Debuggah/Panel.swift) |
| Audio, video timestamps, or clip boundaries | [SessionWriter.swift](Sources/Debuggah/SessionWriter.swift) |
| File storage, deletion, or cache expiry | [Library.swift](Sources/Debuggah/Library.swift) |
| Mac reader and agent workflow | [review.py](skills/debuggah/scripts/review.py) and [SKILL.md](skills/debuggah/SKILL.md) |

Edit [project.yml](Examples/Demo/project.yml) to change the demo project.
Regenerate it with XcodeGen. Keep generated Xcode projects out of commits.

## Check a change

From the package root, set `SIMULATOR_ID` to the identifier of an available iOS simulator. Run both test suites.

```sh
xcodebuild -scheme Debuggah -destination "platform=iOS Simulator,id=$SIMULATOR_ID" test
python3 -m unittest discover -s Tests -p 'test*.py'
```

Use synthetic samples to test timestamp changes. Cover audio arriving before
video and a stop between samples. If you change clip names or the folder
layout, update the writer, reader, tests, and [Mac guide](docs/live-review.md)
together. Report which checks ran on a simulator and which used an iPhone.

## Check an app integration

Check a Debug build on the QA backend. Open the panel,
choose touch trails and Live review for the test, start capture, and confirm
that stopping or backgrounding the app saves a take. Check that production
backend selection keeps the panel unavailable. Verify the Release build has
`DEBUG` absent, contains no recorder controls, and has the intended microphone
and motion usage strings in its built `Info.plist`.

## Preserve the recording contract

- Keep videos in Application Support and live clips in Caches. Do not add
  network transfer or upload behavior.
- Keep live review opt-in for each take. Keep microphone permission and the
  explicit Start action in the recording path.
- Treat recordings, transcripts, and screenshots as sensitive user data.
  Never add real credentials or private account data to fixtures or commits.
- Keep interrupted MP4 files visible and preserve them until the user chooses
  to delete them. An incomplete MP4 can lack its final fragment or fail to play.
- Keep review clip timestamps in Unix milliseconds and frame names as seconds
  within each ten-second clip. The local reader copies only closed clips.

For documentation images, use the [demo app](Examples/Demo/README.md) with
sample data. Check the whole screen for private text. For installer checks,
run `CODEX_HOME="$(mktemp -d)" ./install-skill.sh` to keep the current Codex
installation unchanged.
