#if DEBUG
import CoreMotion
import UIKit

/// Observes touch locations without handling, delaying or cancelling the app's gestures.
@MainActor final class TouchObserver: UIGestureRecognizer {
    weak var overlay: RecordingOverlay?
    private var observed = Set<ObjectIdentifier>()

    init() {
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        requiresExclusiveTouchType = false
    }

    override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        for touch in touches {
            observed.insert(ObjectIdentifier(touch))
            overlay?.mark(touch, began: true)
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        for touch in touches { overlay?.mark(touch, began: false) }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        for touch in touches {
            observed.remove(ObjectIdentifier(touch))
            overlay?.forget(touch)
        }
        if observed.isEmpty { state = .failed }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        touchesEnded(touches, with: event)
    }

    override func reset() {
        observed.removeAll()
        super.reset()
    }
}

/// Use foreground acceleration samples so the host keeps its own responder chain and shake-to-undo.
@MainActor final class Shakes {
    private let motion = CMMotionManager()
    private var lastImpact: TimeInterval?
    private var cooldown: TimeInterval = 0

    func start(_ show: @escaping @MainActor () -> Void) {
        guard motion.isAccelerometerAvailable, !motion.isAccelerometerActive,
              Bundle.main.object(forInfoDictionaryKey: "NSMotionUsageDescription") != nil else { return }
        motion.accelerometerUpdateInterval = 1.0 / 25
        motion.startAccelerometerUpdates(to: .main) { [weak self] sample, _ in
            guard let sample else { return }
            let a = sample.acceleration
            guard a.x * a.x + a.y * a.y + a.z * a.z > 5 else { return }
            let t = sample.timestamp
            MainActor.assumeIsolated {
                guard let self, self.motion.isAccelerometerActive, t > self.cooldown else { return }
                if let last = self.lastImpact, (0.09...0.52).contains(t - last) {
                    self.cooldown = t + 1.4
                    self.lastImpact = nil
                    show()
                } else if self.lastImpact == nil || t - (self.lastImpact ?? t) > 0.52 {
                    self.lastImpact = t
                }
            }
        }
    }

    func stop() {
        motion.stopAccelerometerUpdates()
        lastImpact = nil
    }
}

@MainActor final class RecordingOverlay: UIWindow {
    private let button = UIButton(type: .custom)
    private let startedAt = Date()
    private var clock: Timer?
    private var hasMoved = false
    private var points: [ObjectIdentifier: CGPoint] = [:]
    private let end: () -> Void

    init(scene: UIWindowScene, end: @escaping () -> Void) {
        self.end = end
        super.init(windowScene: scene)
        windowLevel = .alert - 1
        backgroundColor = .clear
        let root = UIViewController()
        root.view.backgroundColor = .clear
        rootViewController = root
        root.view.addSubview(button)
        button.frame.size = CGSize(width: 106, height: 44)
        button.backgroundColor = .systemRed
        button.layer.cornerRadius = 22
        button.tintColor = .white
        button.setImage(UIImage(systemName: "stop.fill"), for: .normal)
        button.setTitleColor(.white, for: .normal)
        button.titleLabel?.font = .monospacedDigitSystemFont(ofSize: 15, weight: .bold)
        button.accessibilityLabel = "Stop recording"
        button.accessibilityHint = "Double-tap to save the recording."
        let drag = UIPanGestureRecognizer(target: self, action: #selector(dragTimer(_:)))
        button.addGestureRecognizer(drag)
        button.addTarget(self, action: #selector(stop), for: .touchUpInside)
        tick()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        clock = timer
        isHidden = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var canBecomeKey: Bool { false }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        button.hitTest(button.convert(point, from: self), with: event)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let parent = button.superview else { return }
        let frame = parent.safeAreaLayoutGuide.layoutFrame.insetBy(dx: 8, dy: 8)
        if !hasMoved { button.frame.origin = CGPoint(x: frame.maxX - button.bounds.width, y: frame.minY) }
        button.frame.origin.x = max(frame.minX, min(button.frame.minX, frame.maxX - button.bounds.width))
        button.frame.origin.y = max(frame.minY, min(button.frame.minY, frame.maxY - button.bounds.height))
    }

    private func tick() {
        let elapsed = max(0, Int(-startedAt.timeIntervalSinceNow))
        button.setTitle(String(format: " %02d:%02d", elapsed / 60, elapsed % 60), for: .normal)
    }

    @objc private func dragTimer(_ gesture: UIPanGestureRecognizer) {
        hasMoved = true
        let delta = gesture.translation(in: self)
        button.center.x += delta.x
        button.center.y += delta.y
        gesture.setTranslation(.zero, in: self)
        setNeedsLayout()
    }

    @objc private func stop() { end() }

    func close() {
        clock?.invalidate()
        clock = nil
        isHidden = true
        windowScene = nil
    }

    func forget(_ touch: UITouch) { points[ObjectIdentifier(touch)] = nil }

    func mark(_ touch: UITouch, began: Bool) {
        guard let source = touch.window, let layerHost = rootViewController?.view else { return }
        let position = layerHost.convert(touch.location(in: source), from: source)
        let id = ObjectIdentifier(touch)
        let path: UIBezierPath
        if let prior = points[id], !began {
            guard hypot(position.x - prior.x, position.y - prior.y) >= 2.5 else { return }
            path = UIBezierPath()
            path.move(to: prior)
            path.addLine(to: position)
        } else {
            path = UIBezierPath(ovalIn: CGRect(x: position.x - 13, y: position.y - 13, width: 26, height: 26))
        }
        points[id] = position
        let ink = CAShapeLayer()
        ink.path = path.cgPath
        ink.lineCap = .round
        ink.lineWidth = began ? 2 : 5
        ink.fillColor = UIColor.systemCyan.withAlphaComponent(0.68).cgColor
        ink.strokeColor = (began ? UIColor.white : UIColor.systemCyan).cgColor
        layerHost.layer.insertSublayer(ink, below: button.layer)
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        fade.duration = began ? 0.48 : 0.30
        ink.opacity = 0
        ink.add(fade, forKey: "fade")
        DispatchQueue.main.asyncAfter(deadline: .now() + fade.duration) { ink.removeFromSuperlayer() }
    }
}
#endif
