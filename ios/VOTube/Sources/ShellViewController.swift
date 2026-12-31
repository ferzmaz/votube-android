import SwiftUI
import UIKit
import WebKit

struct ShellView: UIViewControllerRepresentable {
    let browser: Browser
    let openSettings: () -> Void
    func makeUIViewController(context: Context) -> ShellViewController {
        ShellViewController(browser: browser, openSettings: openSettings)
    }
    func updateUIViewController(_ controller: ShellViewController, context: Context) {}
}

/// Feed page at the bottom, player card above it, settings button on top.
final class ShellViewController: UIViewController, UIGestureRecognizerDelegate {
    enum State: String { case hidden, expanded, mini }

    private let browser: Browser
    private let openSettings: () -> Void
    private let background = UIColor(red: 15 / 255, green: 15 / 255, blue: 15 / 255, alpha: 1)

    private let topStrip = UIView()
    private let shadow = UIView()
    private let card = UIView()
    private let poster = UIImageView()
    private let spinner = UIActivityIndicatorView(style: .large)
    private let controls = UIView()
    private let playButton = UIButton(type: .system)
    private let progress = UIView()
    private let pill = UIButton(type: .system)
    private lazy var swipe = UIPanGestureRecognizer(target: self, action: #selector(onSwipe))

    private(set) var state = State.hidden
    var swipeBlocked = false
    private var video = CGRect(x: 0, y: 0, width: 1, height: 9.0 / 16)
    private var mini = CGRect.zero
    private var dragStart = CGRect.zero
    private var laidOut = CGRect.zero
    private var progressValue: CGFloat = 0
    private var pillHome: CGPoint?
    private var posterVideo: String?
    #if targetEnvironment(simulator)
    /// What the settings button received, for the UI tests.
    private(set) var pillEvents = ""
    #endif

    init(browser: Browser, openSettings: @escaping () -> Void) {
        self.browser = browser
        self.openSettings = openSettings
        super.init(nibName: nil, bundle: nil)
        browser.shell = self
    }

    required init?(coder: NSCoder) { fatalError("Created in code only") }

    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = background
        view.addSubview(browser.browse.web)

        topStrip.backgroundColor = background
        topStrip.isHidden = true
        view.addSubview(topStrip)

        shadow.backgroundColor = .black
        shadow.layer.shadowOpacity = 0.5
        shadow.layer.shadowRadius = 10
        shadow.layer.shadowOffset = CGSize(width: 0, height: 4)
        shadow.isHidden = true
        view.addSubview(shadow)

        card.backgroundColor = background
        card.clipsToBounds = true
        card.isHidden = true
        card.addSubview(browser.player.web)
        poster.contentMode = .scaleAspectFill
        poster.clipsToBounds = true
        poster.backgroundColor = .black
        poster.isHidden = true
        card.addSubview(poster)
        spinner.color = .white
        card.addSubview(spinner)
        view.addSubview(card)
        swipe.delegate = self
        swipe.maximumNumberOfTouches = 1
        card.addGestureRecognizer(swipe)
        browser.player.web.scrollView.panGestureRecognizer.require(toFail: swipe)

        setupControls()
        setupPill()
    }

    private func setupControls() {
        controls.isHidden = true
        controls.clipsToBounds = true
        controls.layer.cornerRadius = 14
        controls.accessibilityIdentifier = "miniPlayer"
        view.addSubview(controls)

        let close = UIButton(type: .system)
        for (button, icon, label, action) in [
            (playButton, "pause.fill", "Пауза", #selector(onPlayPause)),
            (close, "xmark", "Закрыть", #selector(onClose))] {
            button.setImage(UIImage(systemName: icon, withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .bold)), for: .normal)
            button.tintColor = .white
            button.backgroundColor = UIColor.black.withAlphaComponent(0.5)
            button.layer.cornerRadius = 18
            button.accessibilityLabel = label
            button.addTarget(self, action: action, for: .touchUpInside)
            button.frame = CGRect(x: 6, y: 6, width: 36, height: 36)
            controls.addSubview(button)
        }
        close.autoresizingMask = .flexibleLeftMargin
        controls.frame = CGRect(x: 0, y: 0, width: 200, height: 112)
        close.frame.origin.x = 200 - 42
        progress.backgroundColor = UIColor(red: 1, green: 0.1, blue: 0.1, alpha: 1)
        controls.addSubview(progress)

        let drag = UIPanGestureRecognizer(target: self, action: #selector(onDrag))
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(onPinch))
        let tap = UITapGestureRecognizer(target: self, action: #selector(onTap))
        for gesture in [drag, pinch, tap] { gesture.delegate = self; controls.addGestureRecognizer(gesture) }
    }

    private func setupPill() {
        var style = UIButton.Configuration.filled()
        style.title = "VOT"
        style.image = UIImage(systemName: "waveform")
        style.imagePadding = 6
        style.cornerStyle = .capsule
        style.baseBackgroundColor = UIColor(white: 0.12, alpha: 0.92)
        style.baseForegroundColor = .white
        style.background.strokeColor = UIColor(white: 1, alpha: 0.18)
        style.background.strokeWidth = 1
        pill.configuration = style
        pill.accessibilityLabel = "Настройки VOT"
        pill.addTarget(self, action: #selector(onPill), for: .touchUpInside)
        pill.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(onPillDrag)))
        #if targetEnvironment(simulator)
        for (event, mark) in [(UIControl.Event.touchDown, "d"), (.touchUpInside, "u"), (.touchUpOutside, "o"), (.touchCancel, "c")] {
            pill.addAction(UIAction { [weak self] _ in self?.pillEvents += mark }, for: event)
        }
        #endif
        view.addSubview(pill)
    }

    // MARK: Layout

    private var content: CGRect { view.bounds.inset(by: view.safeAreaInsets) }
    private var videoBox: CGRect {
        CGRect(x: video.minX * content.width, y: video.minY * content.width,
               width: video.width * content.width, height: video.height * content.width)
    }
    private var miniBounds: CGRect { content.insetBy(dx: 8, dy: 8) }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard content != laidOut, content.width > 0 else { return }
        laidOut = content
        browser.browse.web.frame = content
        topStrip.frame = CGRect(x: 0, y: 0, width: view.bounds.width, height: content.minY)
        browser.player.web.frame = CGRect(origin: .zero, size: content.size)
        layoutPoster()
        restorePlacement()
        pill.sizeToFit()
        pill.frame = CGRect(x: content.maxX - pill.bounds.width - 12, y: content.maxY - 108, width: pill.bounds.width, height: 44)
        pillHome = nil
        updatePill()
        apply(state == .mini ? 1 : 0)
        avoidPill()
    }

    private func layoutPoster() {
        poster.frame = CGRect(x: 0, y: 0, width: content.width, height: min(content.width * 9 / 16, content.height))
        spinner.center = CGPoint(x: poster.frame.midX, y: poster.frame.midY)
    }

    private func apply(_ t: CGFloat) {
        guard content.width > 0 else { return }
        let place = MiniPlayerGeometry.placement(card: content, video: videoBox, mini: mini, t: t)
        card.bounds = place.clip
        card.transform = CGAffineTransform(scaleX: place.scale, y: place.scale)
        card.center = place.center
        card.layer.cornerRadius = 14 * t / place.scale
        controls.frame = mini
        layoutProgress()
        shadow.frame = mini
        shadow.layer.cornerRadius = 14
        topStrip.alpha = 1 - t
    }

    private func layoutProgress() {
        progress.frame = CGRect(x: 0, y: controls.bounds.height - 3, width: controls.bounds.width * progressValue, height: 3)
    }

    private func animate(_ changes: @escaping () -> Void, then done: @escaping () -> Void = {}) {
        UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0 : 0.36, delay: 0, usingSpringWithDamping: 0.9,
                       initialSpringVelocity: 0, options: [.allowUserInteraction, .beginFromCurrentState], animations: changes) { _ in done() }
    }

    // MARK: State

    func expand(animated: Bool = true) {
        let appearing = state == .hidden
        set(.expanded)
        controls.isHidden = true
        shadow.isHidden = true
        card.isHidden = false
        topStrip.isHidden = false
        guard animated else { return apply(0) }
        if appearing {
            apply(0)
            card.transform = CGAffineTransform(translationX: 0, y: content.height)
            topStrip.alpha = 0
        }
        animate { self.apply(0) }
    }

    func minimize(animated: Bool = true) {
        guard state != .hidden else { return }
        set(.mini)
        let finish = {
            guard self.state == .mini else { return }
            self.controls.isHidden = false
            self.shadow.isHidden = false
            self.avoidPill()
        }
        guard animated else { apply(1); return finish() }
        animate({ self.apply(1) }, then: finish)
    }

    func hide() {
        guard state != .hidden else { return }
        set(.hidden)
        controls.isHidden = true
        shadow.isHidden = true
        UIView.animate(withDuration: 0.2) {
            self.card.alpha = 0
            self.topStrip.alpha = 0
        } completion: { _ in
            self.card.alpha = 1
            guard self.state == .hidden else { return }
            self.card.isHidden = true
            self.topStrip.isHidden = true
        }
        avoidPill()
    }

    /// In landscape the video fills the screen, so nothing may cover it.
    private func updatePill() { pill.isHidden = state == .expanded && content.width > content.height }

    private func set(_ new: State) {
        state = new
        updatePill()
        browser.player.run("window.__yttShell && __yttShell.setMini(\(new == .mini))")
    }

    func setVideoRect(_ rect: CGRect) {
        guard rect.width > 0.1, rect.height > 0.1, rect != video else { return }
        video = rect
        mini = MiniPlayerGeometry.constrain(mini, in: miniBounds, heightPerWidth: rect.height / rect.width)
        if state == .mini { apply(1) }
    }

    func setProgress(_ value: Double) {
        progressValue = CGFloat(min(max(value, 0), 1))
        layoutProgress()
    }

    func setPlaying(_ playing: Bool) {
        playButton.setImage(UIImage(systemName: playing ? "pause.fill" : "play.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .bold)), for: .normal)
        playButton.accessibilityLabel = playing ? "Пауза" : "Воспроизвести"
    }

    func setStripColor(_ color: UIColor?) {
        UIView.animate(withDuration: 0.8, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.topStrip.backgroundColor = color ?? self.background
        }
    }

    func showPoster(_ id: String) {
        posterVideo = id
        poster.image = nil
        poster.isHidden = false
        spinner.startAnimating()
        layoutPoster()
        Task {
            guard let url = URL(string: "https://i.ytimg.com/vi/\(id)/hqdefault.jpg"),
                  let (data, _) = try? await URLSession.shared.data(from: url), posterVideo == id else { return }
            poster.image = UIImage(data: data)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in
            if self?.posterVideo == id { self?.hidePoster() }
        }
    }

    func hidePoster() {
        posterVideo = nil
        poster.isHidden = true
        spinner.stopAnimating()
    }

    // MARK: Mini window

    private func restorePlacement() {
        let saved = UserDefaults.standard.array(forKey: "miniPlacement") as? [Double]
        let bounds = miniBounds
        let ratio = video.height / video.width
        let width = bounds.width * CGFloat(saved?[2] ?? Double(MiniPlayerGeometry.defaultWidth))
        var start = CGPoint(x: bounds.maxX - width, y: bounds.maxY - 56 - width * ratio)
        if let saved { start = CGPoint(x: bounds.minX + bounds.width * CGFloat(saved[0]), y: bounds.minY + bounds.height * CGFloat(saved[1])) }
        mini = MiniPlayerGeometry.constrain(CGRect(origin: start, size: CGSize(width: width, height: width * ratio)),
                                            in: bounds, heightPerWidth: ratio)
    }

    private func settle(velocity: CGPoint) {
        let thrown = mini.offsetBy(dx: velocity.x * 0.12, dy: velocity.y * 0.12)
        mini = MiniPlayerGeometry.constrain(thrown, in: miniBounds, heightPerWidth: video.height / video.width)
        let bounds = miniBounds
        UserDefaults.standard.set([Double((mini.minX - bounds.minX) / bounds.width), Double((mini.minY - bounds.minY) / bounds.height),
                                   Double(mini.width / bounds.width)], forKey: "miniPlacement")
        animate { self.apply(1) }
        avoidPill()
    }

    /// The settings button steps aside when the mini window lands on it, and returns afterwards.
    private func avoidPill() {
        let home = pillHome ?? pill.center
        var target = home
        let size = pill.bounds.size
        let area = CGRect(x: home.x - size.width / 2, y: home.y - size.height / 2, width: size.width, height: size.height).insetBy(dx: -8, dy: -8)
        if state == .mini, area.intersects(mini) {
            let above = mini.minY - 8 - size.height / 2
            target.y = above - size.height / 2 > content.minY + 8 ? above : mini.maxY + 8 + size.height / 2
        }
        pillHome = target == home ? nil : home
        animate { self.pill.center = target }
    }

    @objc private func onDrag(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .changed:
            let move = gesture.translation(in: view)
            gesture.setTranslation(.zero, in: view)
            mini = mini.offsetBy(dx: move.x, dy: move.y)
            apply(1)
        case .ended, .cancelled: settle(velocity: gesture.velocity(in: view))
        default: break
        }
    }

    @objc private func onPinch(_ gesture: UIPinchGestureRecognizer) {
        switch gesture.state {
        case .changed:
            mini = MiniPlayerGeometry.scale(mini, by: gesture.scale, around: gesture.location(in: view))
            gesture.scale = 1
            apply(1)
        case .ended, .cancelled: settle(velocity: .zero)
        default: break
        }
    }

    @objc private func onTap() { expand() }
    @objc private func onPlayPause() { browser.togglePlayback() }
    @objc private func onClose() { browser.closePlayer() }
    @objc private func onPill() { openSettings() }

    @objc private func onPillDrag(_ gesture: UIPanGestureRecognizer) {
        let move = gesture.translation(in: view)
        gesture.setTranslation(.zero, in: view)
        let half = CGSize(width: pill.bounds.width / 2 + 8, height: pill.bounds.height / 2 + 8)
        pill.center = CGPoint(x: min(max(pill.center.x + move.x, content.minX + half.width), content.maxX - half.width),
                              y: min(max(pill.center.y + move.y, content.minY + half.height), content.maxY - half.height))
        pillHome = nil
        if gesture.state == .ended || gesture.state == .cancelled {
            let x = pill.center.x > content.midX ? content.maxX - half.width : content.minX + half.width
            animate { self.pill.center.x = x }
        }
    }

    // MARK: Swipe down on the video

    @objc private func onSwipe(_ gesture: UIPanGestureRecognizer) {
        let distance = max(mini.midY - content.minY - videoBox.midY, 160)
        let t = min(max(gesture.translation(in: view).y / distance, 0), 1)
        switch gesture.state {
        case .changed: apply(t)
        case .ended:
            let speed = gesture.velocity(in: view).y
            if speed > 500 || (t > 0.3 && speed > -200) { minimize() } else { expand() }
        case .cancelled, .failed: expand()
        default: break
        }
    }

    func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        guard gesture === swipe else { return true }
        let move = swipe.translation(in: view)
        return state == .expanded && !swipeBlocked && move.y > 0 && move.y > abs(move.x) * 1.3
            && videoBox.contains(swipe.location(in: browser.player.web))
    }

    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        !(touch.view is UIButton)
    }

    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        gesture !== swipe && other !== swipe && gesture.view === controls && other.view === controls
    }
}
