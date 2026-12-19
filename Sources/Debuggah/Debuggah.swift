#if DEBUG
import AVFoundation
import ReplayKit
import SwiftUI
import UIKit

/// Install once on the app's content window. One recording can run at a time.
@MainActor public enum Debuggah {
    public static func install(in window: UIWindow) {
        Recorder.shared.install(window)
    }

    /// Opens the controls. The tester still has to press Start and approve capture.
    @discardableResult public static func present() -> Bool {
        Recorder.shared.show()
    }

    public static func uninstall() {
        Recorder.shared.detach()
    }
}

public extension View {
    /// Apply to a stable root view. Pass false to disable the recorder on production backends.
    @MainActor func debuggah(enabled: Bool = true) -> some View {
        background(Installation(enabled: enabled).allowsHitTesting(false))
    }
}

private struct Installation: UIViewRepresentable {
    let enabled: Bool
    func makeUIView(context: Context) -> Anchor { Anchor() }
    func updateUIView(_ view: Anchor, context: Context) { view.update(enabled) }

    final class Anchor: UIView {
        private var enabled = false
        private weak var attached: UIWindow?

        func update(_ enabled: Bool) {
            self.enabled = enabled
            let target = enabled ? window : nil
            guard target !== attached else { return }
            if let attached, Recorder.shared.window === attached { Debuggah.uninstall() }
            attached = target
            if let target { Debuggah.install(in: target) }
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            update(enabled)
        }
    }
}

@MainActor final class Recorder: NSObject, ObservableObject {
    static let shared = Recorder()
    enum Phase { case idle, requesting, active, saving }
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var takes: [Take] = []
    @Published var live = false
    @Published var touches = true
    @Published var message: String?

    private(set) weak var window: UIWindow?
    private weak var sheet: UIViewController?
    private let library = Library()
    private let shakes = Shakes()
    private var shortcut: UILongPressGestureRecognizer?
    private var tracking: TouchObserver?
    private var overlay: RecordingOverlay?
    private var writer: SessionWriter?
    private var current: UUID?
    private var stopRequested = false
    private var cleanup: Timer?
    private var capturedScreen: RPScreenRecorder?
    private var lastDelegate: (any RPScreenRecorderDelegate)?
    private var originalMic = false
    private var originalCamera = false

    func install(_ target: UIWindow) {
        guard target !== window else { return }
        detach()
        window = target
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(held(_:)))
        hold.minimumPressDuration = 0.85
        hold.numberOfTouchesRequired = 2
        hold.cancelsTouchesInView = false
        hold.delaysTouchesBegan = false
        hold.delaysTouchesEnded = false
        hold.delegate = self
        shortcut = hold
        target.addGestureRecognizer(hold)
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(activate), name: UIScene.didActivateNotification, object: target.windowScene)
        center.addObserver(self, selector: #selector(resign), name: UIScene.willDeactivateNotification, object: target.windowScene)
        center.addObserver(self, selector: #selector(backgrounded), name: UIScene.didEnterBackgroundNotification, object: target.windowScene)
        if target.windowScene?.activationState == .foregroundActive { activate() }
    }

    func detach() {
        NotificationCenter.default.removeObserver(self)
        stop()
        shakes.stop()
        if let shortcut { window?.removeGestureRecognizer(shortcut) }
        shortcut = nil
        sheet?.dismiss(animated: false)
        sheet = nil
        window = nil
        live = false
    }

    @objc private func activate() {
        library.expireClips()
        shakes.start { [weak self] in _ = self?.show() }
    }
    @objc private func resign() { shakes.stop() }
    @objc private func backgrounded() { stop() }
    @objc private func held(_ gesture: UILongPressGestureRecognizer) {
        if gesture.state == .began { _ = show() }
    }

    func show() -> Bool {
        guard let window, window.isKeyWindow, window.windowScene?.activationState == .foregroundActive,
              sheet?.presentingViewController == nil, var presenter = window.rootViewController else { return false }
        while let next = presenter.presentedViewController { presenter = next }
        guard !presenter.isBeingDismissed, !presenter.isBeingPresented,
              !(presenter is UIAlertController) else { return false }
        refresh()
        let panel = UIHostingController(rootView: Panel(recorder: self))
        panel.sheetPresentationController?.prefersGrabberVisible = true
        sheet = panel
        presenter.present(panel, animated: true)
        return true
    }

    func delete(_ take: Take) {
        do { try library.delete(take) } catch { message = error.localizedDescription }
        refresh()
    }

    private func refresh() {
        do { takes = try library.list(except: current) } catch { message = error.localizedDescription }
    }

    private func fail(_ id: UUID, _ text: String) {
        guard current == id else { return }
        message = text
        stop()
    }

    func start() async {
        guard phase == .idle, let window, let scene = window.windowScene,
              scene.activationState == .foregroundActive, sheet?.presentingViewController != nil else { return }
        guard let reason = Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") as? String,
              !reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            message = "Add NSMicrophoneUsageDescription to this app before recording."
            return
        }
        let rp = RPScreenRecorder.shared()
        guard rp.isAvailable, !rp.isRecording else {
            message = "Screen recording is unavailable. Stop any other capture or try a physical iPhone."
            return
        }
        phase = .requesting
        message = nil
        stopRequested = false
        guard await AVAudioApplication.requestRecordPermission() else {
            message = "Allow microphone access in Settings and try again."
            phase = .idle
            return
        }
        guard !stopRequested, scene.activationState != .background,
              window === self.window, sheet?.presentingViewController != nil else {
            phase = .idle
            return
        }
        let id = UUID()
        current = id
        do {
            let file = try library.begin(id)
            let sink = try SessionWriter(movie: file, reviewDirectory: live ? library.clips(id) : nil) { [weak self] reason in
                Task { @MainActor in self?.fail(id, reason) }
            } reviewFailure: { [weak self] in
                Task { @MainActor in
                    guard let self, self.current == id else { return }
                    self.message = "Live review stopped. The full recording continues on this device."
                }
            }
            writer = sink
            lastDelegate = rp.delegate
            originalMic = rp.isMicrophoneEnabled
            originalCamera = rp.isCameraEnabled
            capturedScreen = rp
            rp.delegate = self
            rp.isCameraEnabled = false
            rp.isMicrophoneEnabled = true
            try await rp.startCapture { @Sendable [weak self, weak sink] buffer, kind, error in
                if let error {
                    let reason = error.localizedDescription
                    Task { @MainActor in self?.fail(id, reason) }
                } else {
                    sink?.receive(buffer, type: kind)
                }
            }
            phase = .active
            guard !stopRequested, scene.activationState != .background, self.window === window else {
                stop()
                return
            }
            if live {
                cleanup = .scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated { self?.library.expireClips() }
                }
            }
            sheet?.dismiss(animated: true)
            let controls = RecordingOverlay(scene: scene) { [weak self] in self?.stop() }
            overlay = controls
            if touches {
                let observer = TouchObserver()
                observer.overlay = controls
                window.addGestureRecognizer(observer)
                tracking = observer
            }
        } catch {
            message = error.localizedDescription
            reset()
        }
    }

    func stop() {
        if phase == .requesting { stopRequested = true; return }
        guard phase == .active, let writer, let id = current, let rp = capturedScreen else { return }
        phase = .saving
        if let tracking { window?.removeGestureRecognizer(tracking) }
        tracking = nil
        cleanup?.invalidate()
        cleanup = nil
        overlay?.close()
        overlay = nil
        let app = UIApplication.shared
        let task = app.beginBackgroundTask(withName: "Save Debuggah recording")
        Task {
            defer { if task != .invalid { app.endBackgroundTask(task) } }
            var stopIssue: String?
            if rp.isRecording {
                stopIssue = await withCheckedContinuation { continuation in
                    rp.stopCapture { @Sendable error in continuation.resume(returning: error?.localizedDescription) }
                }
            }
            do {
                try await writer.finish()
                try library.complete(id)
                if let stopIssue, message == nil { message = stopIssue }
            } catch {
                if message == nil { message = error.localizedDescription }
            }
            reset()
        }
    }

    private func reset() {
        if let rp = capturedScreen, rp.delegate === self {
            rp.delegate = lastDelegate
            rp.isMicrophoneEnabled = originalMic
            rp.isCameraEnabled = originalCamera
        }
        live = false
        capturedScreen = nil
        lastDelegate = nil
        writer = nil
        current = nil
        phase = .idle
        refresh()
        if sheet?.presentingViewController == nil { _ = show() }
    }
}

extension Recorder: UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        true
    }
}

extension Recorder: RPScreenRecorderDelegate {
    nonisolated func screenRecorder(_ screenRecorder: RPScreenRecorder,
                                     didStopRecordingWith previewViewController: RPPreviewViewController?,
                                     error: Error?) {
        let issue = error?.localizedDescription ?? "Recording was interrupted."
        Task { @MainActor [weak self] in
            guard let self, self.phase == .active, let id = self.current else { return }
            self.fail(id, issue)
        }
    }
}
#endif
