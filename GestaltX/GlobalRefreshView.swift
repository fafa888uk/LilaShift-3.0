// SPDX-License-Identifier: GPL-3.0-only
import AVFoundation
import Combine
import AVKit
import CoreMedia
import QuartzCore
import SwiftUI
import UIKit

/// A start request owns a readiness budget AND a fresh callback budget.
/// Every transition, including cancellation and timeout, must belong to it.
struct GlobalRefreshLifecycle: Equatable {
    enum Failure: String, Equatable {
        case unsupported, foreground, audio, playback, unavailable, denied, timedOut, interrupted

        var explanation: String {
            switch self {
            case .unsupported:
                return LilaCopy.localized("此设备不支持画中画。", "This device does not support Picture in Picture.")
            case .foreground:
                return LilaCopy.localized("请回到紫序前台再启动。", "Return to LilaShift before starting.")
            case .audio:
                return LilaCopy.localized("音频会话未能激活。请结束其他播放或通话后重试。",
                                          "Audio session unavailable. End other playback or calls and retry.")
            case .playback:
                return LilaCopy.localized("播放时间轴初始化失败，请重新启动实验。", "Playback clock setup failed. Retry the experiment.")
            case .unavailable:
                return LilaCopy.localized("画中画尚未就绪，未发送启动请求。请检查画中画设置后重试。",
                                          "PiP was not ready. No start was requested. Check PiP settings and retry.")
            case .denied:
                return LilaCopy.localized("系统拒绝了画中画启动请求。请关闭其他画中画后重试。",
                                          "The system rejected PiP. Close any other PiP window and retry.")
            case .timedOut:
                return LilaCopy.localized("已请求启动，等待系统确认超时。请保持紫序在前台后重试。",
                                          "No confirmation after requesting PiP. Retry in the foreground.")
            case .interrupted:
                return LilaCopy.localized("画中画启动已中断。请在前台重试。", "PiP start interrupted. Retry in the foreground.")
            }
        }
    }

    enum Phase: Equatable {
        case idle, waiting, requesting, running, failed(Failure), stopping, stopped
    }

    static let readyBudget: Duration = .seconds(5)
    static let responseBudget: Duration = .seconds(6)
    private(set) var operation: UUID?
    private(set) var phase: Phase = .idle

    var isStarting: Bool { phase == .waiting || phase == .requesting }

    mutating func begin() -> UUID? {
        guard operation == nil else { return nil }
        let id = UUID()
        operation = id
        phase = .waiting
        return id
    }

    @discardableResult
    mutating func transition(_ next: Phase, id: UUID) -> Bool {
        guard operation == id else { return false }
        switch (phase, next) {
        case (.waiting, .requesting), (.requesting, .running),
             (.waiting, .stopping), (.requesting, .stopping), (.running, .stopping):
            break
        case (.waiting, .failed), (.requesting, .failed), (.stopping, .stopped):
            operation = nil
        default: return false
        }
        phase = next
        return true
    }
}

/// Legacy tiny layout, kept only as mode C's contrast scheme.
/// On device the 2x2, alpha-0.01 transparent-frame scheme did
/// not lift the refresh rate, so mode A no longer uses it.
enum GlobalRefreshPiPLayout {
    static let contentSize = CGSize(width: 2, height: 2)
    static let alpha: CGFloat = 0.01
}

/// The three switchable high-refresh PiP modes (58000049).
/// Clean-room implementation; the public parameter *facts* of
/// the upstream default combination (video-call PiP, height
/// squeezed to 0.1pt at normal width, clear non-opaque content
/// at full alpha, real changing content at 30 fps) are aligned
/// in mode A after the legacy scheme failed on device. No code
/// is copied (Yoroin/GlobalRefresh-PiP carries no licence; see
/// THIRD_PARTY_NOTICES).
/// - A `videoCall`: 300x0.1pt video-call PiP, clear non-opaque
///   content at alpha 1, a real changing view updated 30 fps.
/// - B `playback`: playback-type sample-buffer PiP at a real
///   video size, opaque, 60 fps enqueue. The system minimum size
///   is large and the window is visible — that trade-off is stated
///   in the UI, never hidden.
/// - C `minimal`: smallest video-call PiP (1x1) with a 5 fps
///   enqueue, for the least power/heat.
enum GlobalRefreshMode: String, CaseIterable, Identifiable, Sendable {
    case videoCall
    case playback
    case minimal

    var id: String { rawValue }

    var title: String {
        switch self {
        case .videoCall:
            return LilaCopy.localized("A 视频通话型透明小窗", "A Video-Call Transparent")
        case .playback:
            return LilaCopy.localized("B 播放型小窗", "B Playback")
        case .minimal:
            return LilaCopy.localized("C 极小低帧", "C Minimal Low-Frame")
        }
    }

    var summary: String {
        switch self {
        case .videoCall:
            return LilaCopy.localized(
                "300×0.1pt 视频通话型小窗，只压高度，内容真实变化 30 帧/秒。推荐方案，几乎不可见。",
                "300x0.1pt video-call window, height only squeezed, real changing content at 30 fps. Recommended; nearly invisible.")
        case .playback:
            return LilaCopy.localized(
                "播放型画中画，320×180 不透明，60 帧/秒入队。系统最小尺寸较大，小窗可见，可能显示为黑块。",
                "Playback PiP, 320x180 opaque, 60 fps enqueue. The window is visible and may show as a black block.")
        case .minimal:
            return LilaCopy.localized(
                "1×1 近透明小窗，5 帧/秒入队。最省电发热，效果可能弱于 A。",
                "1x1 near-transparent window, 5 fps enqueue. Least power and heat; may be weaker than A.")
        }
    }

    var contentSize: CGSize {
        switch self {
        case .videoCall: return CGSize(width: 300, height: 0.1)
        case .playback: return CGSize(width: 320, height: 180)
        case .minimal: return CGSize(width: 1, height: 1)
        }
    }

    var alpha: CGFloat {
        switch self {
        case .videoCall, .playback: return 1
        case .minimal: return GlobalRefreshPiPLayout.alpha
        }
    }

    /// Mode A hosts a real changing view (scrolling counter text)
    /// instead of transparent sample-buffer frames, which the
    /// compositor may treat as unchanged content.
    var usesChangingViewContent: Bool { self == .videoCall }

    /// Frames enqueued into the sample-buffer layer per second.
    var frameRate: Int32 {
        switch self {
        case .videoCall: return 30
        case .playback: return 60
        case .minimal: return 5
        }
    }

    var pixelBufferSize: (width: Int, height: Int) {
        switch self {
        case .videoCall: return (16, 16)
        case .playback: return (160, 90)
        case .minimal: return (8, 8)
        }
    }

    /// Video-call PiP hosts a view hierarchy (tiny + transparent);
    /// playback PiP renders the sample-buffer layer directly.
    var usesVideoCallContent: Bool { self != .playback }
}

/// Created for exactly one controller. Duplicate and late delegate deliveries
/// retain neither an old controller nor the next attempt's operation ID.
fileprivate final class GlobalRefreshDelegate: NSObject, AVPictureInPictureControllerDelegate {
    enum Event { case started, denied, stopped }
    let operation: UUID
    weak var owner: GlobalRefreshController?

    init(_ operation: UUID, owner: GlobalRefreshController) {
        self.operation = operation
        self.owner = owner
    }

    private func report(_ event: Event, from controller: AVPictureInPictureController) {
        let identity = ObjectIdentifier(controller)
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.owner?.received(event, from: identity, id: self.operation)
        }
    }

    func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) {
        report(.started, from: controller)
    }

    func pictureInPictureController(_ controller: AVPictureInPictureController,
                                    failedToStartPictureInPictureWithError error: Error) {
        report(.denied, from: controller)
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        report(.stopped, from: controller)
    }
}

/// Experimental transparent sample-buffer PiP, clean room; see
/// THIRD_PARTY_NOTICES re Yoroin/GlobalRefresh-PiP. The system determines
/// the actual refresh rate. AVKit events only establish the PiP state.
@MainActor
final class GlobalRefreshController: NSObject, ObservableObject,
    AVPictureInPictureSampleBufferPlaybackDelegate {
    static let shared = GlobalRefreshController()

    @Published private(set) var lifecycle = GlobalRefreshLifecycle()
    /// The mode of the current (or most recent) start attempt.
    @Published private(set) var mode: GlobalRefreshMode = .videoCall
    /// Display-link frames per second measured in this app while
    /// PiP runs — a reference reading, not proof another app's
    /// refresh rate changed. `nil` until a full second is counted.
    @Published private(set) var measuredFPS: Int?
    private var fpsLink: CADisplayLink?
    private var fpsFrameCount = 0
    private var fpsWindowStart: CFTimeInterval = 0
    private var pip: AVPictureInPictureController?
    private var delegate: GlobalRefreshDelegate?
    private var startup: Task<Void, Never>?
    private var observers = Set<AnyCancellable>()
    private var layer: AVSampleBufferDisplayLayer?
    private var hostView: UIView?
    private var callViewController: AVPictureInPictureVideoCallViewController?
    private var timer: Timer?
    private var audioActive = false
    private var frameIndex: Int64 = 0
    private var changingLabel: UILabel?

    var isRunning: Bool { lifecycle.phase == .running }
    var isStarting: Bool { lifecycle.isStarting }
    var isSupported: Bool { AVPictureInPictureController.isPictureInPictureSupported() }

    func start(in window: UIWindow?, mode: GlobalRefreshMode = .videoCall) {
        guard let id = lifecycle.begin() else { return }
        self.mode = mode
        measuredFPS = nil
        guard isSupported else { fail(.unsupported, id: id); return }
        guard let window, let scene = window.windowScene, scene.activationState == .foregroundActive else {
            fail(.foreground, id: id)
            return
        }
        do {
            try AVAudioSession.sharedInstance().setCategory(
                .playback, mode: .default, options: [.mixWithOthers])
            try AVAudioSession.sharedInstance().setActive(true)
            audioActive = true
        } catch {
            fail(.audio, id: id)
            return
        }
        let size = mode.contentSize
        let displayLayer = AVSampleBufferDisplayLayer()
        displayLayer.frame = CGRect(origin: .zero, size: size)
        displayLayer.backgroundColor = mode.usesVideoCallContent
            ? UIColor.clear.cgColor : UIColor.black.cgColor
        displayLayer.opacity = Float(mode.alpha)
        displayLayer.videoGravity = .resizeAspectFill

        // Clear source view anchors the PiP animation in-window.
        // Mode A stays at alpha 1 with a clear, non-opaque view:
        // near-zero alpha layers can be skipped by the compositor
        // and never join refresh-rate arbitration.
        let host = UIView(frame: CGRect(origin: .zero, size: size))
        host.backgroundColor = mode.usesVideoCallContent ? .clear : .black
        host.isOpaque = !mode.usesVideoCallContent
        host.alpha = mode.alpha
        host.isUserInteractionEnabled = false
        window.addSubview(host)

        let source: AVPictureInPictureController.ContentSource
        if mode.usesVideoCallContent {
            let content = UIView(frame: CGRect(origin: .zero, size: size))
            content.backgroundColor = .clear
            content.isOpaque = false
            content.alpha = mode.alpha
            content.isUserInteractionEnabled = false
            if mode.usesChangingViewContent {
                // Real changing content at 30 fps: a counter label
                // whose text and position move every tick, so the
                // window is genuinely active content.
                let label = UILabel(frame: CGRect(x: 0, y: 0, width: 300, height: 20))
                label.backgroundColor = .clear
                label.isOpaque = false
                label.textColor = .clear
                label.font = .systemFont(ofSize: 12)
                label.text = "0"
                content.addSubview(label)
                changingLabel = label
            } else {
                content.layer.addSublayer(displayLayer)
            }
            let callViewController = AVPictureInPictureVideoCallViewController()
            callViewController.preferredContentSize = size
            callViewController.view.backgroundColor = .clear
            callViewController.view.isOpaque = false
            callViewController.view.alpha = mode.alpha
            content.translatesAutoresizingMaskIntoConstraints = false
            callViewController.view.addSubview(content)
            NSLayoutConstraint.activate([
                content.leadingAnchor.constraint(equalTo: callViewController.view.leadingAnchor),
                content.trailingAnchor.constraint(equalTo: callViewController.view.trailingAnchor),
                content.topAnchor.constraint(equalTo: callViewController.view.topAnchor),
                content.bottomAnchor.constraint(equalTo: callViewController.view.bottomAnchor),
            ])
            self.callViewController = callViewController
            source = AVPictureInPictureController.ContentSource(
                activeVideoCallSourceView: host, contentViewController: callViewController)
        } else {
            // Playback PiP renders the sample-buffer layer itself
            // at a real video size; the host view carries the layer
            // in-window so the PiP animation has an anchor.
            host.layer.addSublayer(displayLayer)
            self.callViewController = nil
            source = AVPictureInPictureController.ContentSource(
                sampleBufferDisplayLayer: displayLayer, playbackDelegate: self)
        }
        let controller = AVPictureInPictureController(contentSource: source)
        let callbacks = GlobalRefreshDelegate(id, owner: self)
        delegate = callbacks
        controller.delegate = callbacks
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        layer = mode.usesChangingViewContent ? nil : displayLayer
        hostView = host
        pip = controller

        if !mode.usesChangingViewContent {
            // Keep 58000044's timebase and queued frames; never reuse the previous PTS.
            var timebase: CMTimebase?
            guard CMTimebaseCreateWithSourceClock(
                allocator: kCFAllocatorDefault, sourceClock: CMClockGetHostTimeClock(),
                timebaseOut: &timebase) == noErr, let timebase,
                CMTimebaseSetTime(timebase, time: .zero) == noErr,
                CMTimebaseSetRate(timebase, rate: 1.0) == noErr else {
                fail(.playback, id: id)
                return
            }
            displayLayer.controlTimebase = timebase
            frameIndex = 0
            for _ in 0..<5 { enqueueFrame() }
        }
        let identity = ObjectIdentifier(controller)
        let timer = Timer(timeInterval: 1.0 / Double(mode.frameRate), repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.matches(identity, id: id) else { return }
                if self.mode.usesChangingViewContent {
                    self.tickChangingContent()
                } else {
                    self.enqueueFrame()
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        observeScene(scene, identity: identity, id: id)
        startup = Task { @MainActor [weak self, weak controller] in
            guard let self, let controller else { return }
            let clock = ContinuousClock()
            let deadline = clock.now.advanced(by: GlobalRefreshLifecycle.readyBudget)
            while !controller.isPictureInPicturePossible {
                guard !Task.isCancelled, self.matches(identity, id: id) else { return }
                guard clock.now < deadline else {
                    self.fail(.unavailable, id: id)
                    return
                }
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
            }
            guard !Task.isCancelled, self.matches(identity, id: id) else { return }
            guard scene.activationState == .foregroundActive else {
                self.fail(.foreground, id: id)
                return
            }
            guard self.lifecycle.transition(.requesting, id: id) else { return }
            controller.startPictureInPicture()
            do { try await Task.sleep(for: GlobalRefreshLifecycle.responseBudget) } catch { return }
            guard !Task.isCancelled, self.matches(identity, id: id),
                  self.lifecycle.phase == .requesting else { return }
            self.fail(.timedOut, id: id)
        }
    }

    private func observeScene(_ scene: UIWindowScene, identity: ObjectIdentifier, id: UUID) {
        for name in [UIScene.didEnterBackgroundNotification, UIScene.didActivateNotification,
                     UIScene.didDisconnectNotification] {
            NotificationCenter.default.publisher(for: name, object: scene)
                .sink { [weak self] _ in
                    Task { @MainActor in
                        guard let self, self.matches(identity, id: id) else { return }
                        if name == UIScene.didDisconnectNotification {
                            self.stop()
                        } else if name == UIScene.didEnterBackgroundNotification, self.isStarting {
                            self.fail(.interrupted, id: id)
                        } else if name == UIScene.didActivateNotification,
                                  self.isRunning, self.pip?.isPictureInPictureActive != true {
                            self.stop()
                        }
                    }
                }
                .store(in: &observers)
        }
    }

    private func matches(_ identity: ObjectIdentifier, id: UUID) -> Bool {
        guard lifecycle.operation == id, let pip else { return false }
        return ObjectIdentifier(pip) == identity
    }

    fileprivate func received(_ event: GlobalRefreshDelegate.Event, from identity: ObjectIdentifier, id: UUID) {
        guard matches(identity, id: id) else { return }
        switch event {
        case .started:
            guard lifecycle.transition(.running, id: id) else { return }
            startup?.cancel()
            startup = nil
            startFPSMeter()
        case .denied:
            fail(.denied, id: id)
        case .stopped:
            if isStarting { fail(.interrupted, id: id) } else { stop() }
        }
    }

    private func fail(_ reason: GlobalRefreshLifecycle.Failure, id: UUID) {
        guard lifecycle.transition(.failed(reason), id: id) else { return }
        teardown()
    }

    func stop() {
        guard let id = lifecycle.operation, lifecycle.transition(.stopping, id: id) else { return }
        teardown()
        lifecycle.transition(.stopped, id: id)
    }

    /// Counts this app's display-link callbacks while PiP runs so
    /// the diagnostics card can show a measured frame rate. The
    /// link asks for the panel maximum; the count is what the
    /// system actually delivered to this app.
    private func startFPSMeter() {
        stopFPSMeter()
        fpsFrameCount = 0
        fpsWindowStart = 0
        let link = CADisplayLink(target: self, selector: #selector(fpsTick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(
            minimum: 80, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        fpsLink = link
    }

    private func stopFPSMeter() {
        fpsLink?.invalidate()
        fpsLink = nil
    }

    @objc private func fpsTick(_ link: CADisplayLink) {
        if fpsWindowStart == 0 || link.timestamp <= fpsWindowStart {
            fpsWindowStart = link.timestamp
            fpsFrameCount = 0
            return
        }
        fpsFrameCount += 1
        let elapsed = link.timestamp - fpsWindowStart
        if elapsed >= 1 {
            let value = Int((Double(fpsFrameCount) / elapsed).rounded())
            if measuredFPS != value { measuredFPS = value }
            fpsFrameCount = 0
            fpsWindowStart = link.timestamp
        }
    }

    /// Advance the mode-A changing view: new text and a shifted
    /// position every tick, so each frame differs from the last.
    private func tickChangingContent() {
        guard let label = changingLabel else { return }
        frameIndex += 1
        label.text = "\(frameIndex)"
        label.frame.origin.x = CGFloat(frameIndex % 60)
    }

    private func teardown() {
        startup?.cancel()
        startup = nil
        stopFPSMeter()
        observers.removeAll()
        timer?.invalidate()
        timer = nil
        pip?.delegate = nil
        delegate = nil
        pip?.stopPictureInPicture()
        pip = nil
        layer?.flushAndRemoveImage()
        layer?.removeFromSuperlayer()
        layer = nil
        hostView?.removeFromSuperview()
        hostView = nil
        changingLabel = nil
        callViewController = nil
        if audioActive {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            audioActive = false
        }
    }

    private func enqueueFrame() {
        guard let layer else { return }
        if layer.status == .failed { layer.flush() }
        var pixelBuffer: CVPixelBuffer?
        let attrs: [String: Any] = [
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
        ]
        guard CVPixelBufferCreate(kCFAllocatorDefault,
                                  mode.pixelBufferSize.width, mode.pixelBufferSize.height,
                                  kCVPixelFormatType_32BGRA,
                                  attrs as CFDictionary, &pixelBuffer) == kCVReturnSuccess,
              let pixelBuffer else { return }
        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        if let base = CVPixelBufferGetBaseAddress(pixelBuffer) {
            memset(base, 0, CVPixelBufferGetDataSize(pixelBuffer))
        }
        CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
        var format: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault, imageBuffer: pixelBuffer,
            formatDescriptionOut: &format) == noErr, let format else { return }
        frameIndex += 1
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: mode.frameRate),
            presentationTimeStamp: CMTime(value: frameIndex, timescale: mode.frameRate),
            decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault, imageBuffer: pixelBuffer,
            formatDescription: format, sampleTiming: &timing,
            sampleBufferOut: &sample) == noErr, let sample else { return }
        layer.enqueue(sample)
    }

    // MARK: Playback delegate

    nonisolated func pictureInPictureControllerTimeRangeForPlayback(
        _ controller: AVPictureInPictureController) -> CMTimeRange {
        CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity)
    }

    nonisolated func pictureInPictureControllerIsPlaybackPaused(
        _ controller: AVPictureInPictureController) -> Bool { false }

    nonisolated func pictureInPictureController(
        _ controller: AVPictureInPictureController, didTransitionToRenderSize newRenderSize: CMVideoDimensions) {}

    nonisolated func pictureInPictureController(
        _ controller: AVPictureInPictureController, setPlaying playing: Bool) {}

    nonisolated func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        skipByInterval skipInterval: CMTime,
        completion completionHandler: @escaping () -> Void) {
        completionHandler()
    }

    nonisolated func pictureInPictureControllerShouldProhibitBackgroundAudioPlayback(
        _ controller: AVPictureInPictureController) -> Bool { true }

}

/// Persistent refresh-rate hint for LilaShift's own heavy pages:
/// while scrolling, ask the panel for up to 120 Hz; release the
/// hint when idle so it never fights power management.
@MainActor
final class RefreshRateHint: ObservableObject {
    enum Stop: Equatable { case manual, timeout, inactive, limited }
    @Published private(set) var recording = false
    @Published private(set) var lastReport: W8ScrollCadence.Report?
    @Published private(set) var lastStop: Stop?
    private var owners = ScrollHintOwners()
    private var sample: W8ScrollCadence?
    private var timer: Task<Void, Never>?
    static let shared = RefreshRateHint()
    private var link: CADisplayLink?

    nonisolated static func permitsHint(active: Bool, maxFPS: Int, lowPower: Bool,
                                        thermal: ProcessInfo.ThermalState) -> Bool {
        active && maxFPS > 60 && !lowPower && (thermal == .nominal || thermal == .fair)
    }

    private var permitted: Bool {
        let process = ProcessInfo.processInfo
        let display = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive && $0.windows.contains(where: \.isKeyWindow) }?.screen
        return Self.permitsHint(active: UIApplication.shared.applicationState == .active,
                                maxFPS: display?.maximumFramesPerSecond ?? 0,
                                lowPower: process.isLowPowerModeEnabled, thermal: process.thermalState)
    }

    private var constrained: Bool {
        let process = ProcessInfo.processInfo
        return process.isLowPowerModeEnabled || process.thermalState == .serious || process.thermalState == .critical
    }

    func startCapture() {
        guard !recording else { return }
        lastReport = nil
        guard UIApplication.shared.applicationState == .active else { lastStop = .inactive; return }
        guard !constrained else { lastStop = .limited; return }
        sample = W8ScrollCadence()
        lastStop = nil
        recording = true
        startLinkIfNeeded()
        timer = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(30)) } catch { return }
            guard !Task.isCancelled else { return }
            self?.finishCapture(.timeout)
        }
    }

    func finishCapture(_ reason: Stop) {
        guard recording else { return }
        timer?.cancel()
        timer = nil
        recording = false
        lastStop = reason
        lastReport = sample?.report()
        sample = nil
        if owners.isEmpty || !permitted { stopLink() }
    }

    private var observers: [NSObjectProtocol] = []
    private init() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: UIApplication.willResignActiveNotification,
                                             object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.suspend(.inactive) }
        })
        for name in [ProcessInfo.thermalStateDidChangeNotification, Notification.Name.NSProcessInfoPowerStateDidChange] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, self.constrained else { return }
                    self.suspend(.limited)
                }
            })
        }
    }

    func activate(_ owner: UUID) {
        owners.activate(owner)
        startLinkIfNeeded()
    }

    func release(_ owner: UUID) {
        owners.release(owner)
        if owners.isEmpty { stopLink() }
    }

    private func suspend(_ reason: Stop) {
        owners.clear()
        stopLink()
        finishCapture(reason)
    }

    private func startLinkIfNeeded() {
        guard link == nil, !owners.isEmpty, !constrained,
              UIApplication.shared.applicationState == .active else { return }
        let highRefresh = permitted
        // Standard displays use their default cadence and only need a link
        // during an explicit sample. No additional per-frame observable state.
        guard highRefresh || recording else { return }
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        if highRefresh {
            link.preferredFrameRateRange = CAFrameRateRange(
                minimum: 80, maximum: 120, preferred: 120)
        }
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    private func stopLink() {
        link?.invalidate()
        link = nil
        sample?.split()
    }

    @objc private func tick(_ sender: CADisplayLink) {
        if sender === link { sample?.record(sender.timestamp) }
    }
}

/// The RefreshRateHint as a reusable scroll modifier, so every
/// primary scroll surface asks for the high rate the same way:
/// activate while the surface is scrolling, release when it
/// settles, and release when the surface leaves the screen (a
/// tab switch mid-scroll must not leave the hint running).
/// The hint also follows the effects policy: when the user has
/// turned visual effects down (lightweight mode, low power or
/// thermal pressure) the 120 Hz display link is the one per-frame
/// activity that used to keep running regardless — it now stays
/// off, and an already-held hint is released the moment the
/// policy turns lightweight.
private struct LilaRefreshRateHintModifier: ViewModifier {
    @State private var owner = UUID()
    @Environment(\.lilaLightweightEffects) private var lightweight

    func body(content: Content) -> some View {
        content
            .onScrollPhaseChange { _, phase in
                if phase == .idle || phase == .tracking || lightweight {
                    RefreshRateHint.shared.release(owner)
                } else {
                    RefreshRateHint.shared.activate(owner)
                }
            }
            .onChange(of: lightweight) { _, isLight in
                if isLight { RefreshRateHint.shared.release(owner) }
            }
            .onDisappear { RefreshRateHint.shared.release(owner) }
    }
}

extension View {
    /// Ask the panel for up to 120 Hz while this scroll surface
    /// is scrolling (see RefreshRateHint). Apply to the scroll
    /// view itself (ScrollView / List), not to a wrapper.
    func lilaRefreshRateHint() -> some View {
        modifier(LilaRefreshRateHintModifier())
    }
}

/// Never choose the first key window across all connected scenes.
private struct RefreshWindowReader: UIViewRepresentable {
    final class Anchor { weak var view: UIView? }
    let anchor: Anchor
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        anchor.view = view
        return view
    }
    func updateUIView(_ uiView: UIView, context: Context) { anchor.view = uiView }
}

struct GlobalRefreshView: View {
    @ObservedObject private var controller = GlobalRefreshController.shared
    @State private var anchor = RefreshWindowReader.Anchor()
    @AppStorage("LilaShift.globalRefresh.mode.v1")
    private var storedMode = GlobalRefreshMode.videoCall.rawValue

    private var selectedMode: GlobalRefreshMode {
        GlobalRefreshMode(rawValue: storedMode) ?? .videoCall
    }

    private var status: String {
        switch controller.lifecycle.phase {
        case .idle: return LilaCopy.localized("画中画未启动", "PiP is off")
        case .waiting: return LilaCopy.localized("等待系统就绪…", "Waiting for PiP availability…")
        case .requesting: return LilaCopy.localized("正在请求启动画中画…", "Requesting PiP…")
        case .running: return LilaCopy.localized("画中画已启动", "PiP started")
        case .failed: return LilaCopy.localized("画中画启动失败", "PiP start failed")
        case .stopping: return LilaCopy.localized("正在停止…", "Stopping…")
        case .stopped: return LilaCopy.localized("画中画已停止", "PiP stopped")
        }
    }

    private var buttonTitle: String {
        switch controller.lifecycle.phase {
        case .running, .stopping: return LilaCopy.localized("停止画中画", "Stop PiP")
        case .waiting, .requesting: return LilaCopy.localized("取消启动", "Cancel Start")
        case .failed: return LilaCopy.localized("重新尝试", "Retry")
        default: return LilaCopy.localized("启动画中画", "Start PiP")
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: LilaSpacing.large) {
                LilaGlassCard {
                    VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                        Label(status, systemImage: controller.isRunning ? "bolt.fill" : "bolt.slash")
                            .font(LilaTypography.body.bold())
                        Text(LilaCopy.localized(
                            "实验功能：使用微型画中画。启动只表示系统已开启画中画，不代表其他应用的刷新率已提高。",
                            "Experimental: starts a tiny PiP window. This does not verify a refresh-rate change in other apps."))
                            .font(LilaTypography.body)
                            .foregroundStyle(LilaColors.muted)
                            .fixedSize(horizontal: false, vertical: true)
                        if case .failed(let reason) = controller.lifecycle.phase {
                            LilaDiagnosticCard(message: reason.explanation,
                                details: "PiP · \(reason.rawValue)\n\(reason.explanation)")
                        }
                        Picker(LilaCopy.localized("小窗模式", "PiP Mode"),
                               selection: Binding(
                                   get: { selectedMode },
                                   set: { switchMode(to: $0) })) {
                            ForEach(GlobalRefreshMode.allCases) { mode in
                                Text(mode.title).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                        .accessibilityIdentifier("global-refresh-mode")
                        Text(selectedMode.summary)
                            .font(.subheadline)
                            .foregroundStyle(LilaColors.muted)
                            .fixedSize(horizontal: false, vertical: true)
                        Button {
                            if controller.isRunning || controller.isStarting {
                                controller.stop()
                            } else {
                                controller.start(in: anchor.view?.window, mode: selectedMode)
                            }
                        } label: {
                            Text(buttonTitle).frame(maxWidth: .infinity)
                        }
                        .buttonStyle(LilaAuroraPrimaryButtonStyle())
                        .disabled(controller.lifecycle.phase == .stopping)
                        .accessibilityIdentifier("global-refresh-toggle")
                    }
                }
                diagnosticsCard
                LilaGlassCard {
                    VStack(alignment: .leading, spacing: LilaSpacing.small) {
                        Text(LilaCopy.localized("使用前须知", "Before you start"))
                            .font(LilaTypography.body.bold())
                        ForEach(notes, id: \.self) { note in
                            Label(note, systemImage: "info.circle")
                                .font(.subheadline)
                                .foregroundStyle(LilaColors.muted)
                        }
                    }
                }
            }
            .padding(LilaSpacing.large)
            .lilaContentWidth()
        }
        .background(RefreshWindowReader(anchor: anchor))
        .background(LilaAuroraBackground())
        .navigationTitle(LilaCopy.localized("全局高刷", "Global High Refresh"))
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Switching mode while PiP runs restarts it in the new mode;
    /// a failed restart reports its real reason above, never a
    /// silent success.
    private func switchMode(to mode: GlobalRefreshMode) {
        storedMode = mode.rawValue
        guard controller.isRunning || controller.isStarting else { return }
        controller.stop()
        controller.start(in: anchor.view?.window, mode: mode)
    }

    /// Live diagnostics: mode, window size, alpha, enqueue rate,
    /// measured display-link frame rate and the PiP state. The
    /// measured rate is this app's own display link — labelled as
    /// a reference, not proof about other apps.
    private var diagnosticsCard: some View {
        let mode = controller.isRunning || controller.isStarting
            ? controller.mode : selectedMode
        return LilaGlassCard {
            VStack(alignment: .leading, spacing: LilaSpacing.small) {
                Text(LilaCopy.localized("实时诊断", "Live Diagnostics"))
                    .font(LilaTypography.body.bold())
                diagnosticRow(LilaCopy.localized("模式状态", "Mode"),
                              "\(mode.title) · \(status)")
                diagnosticRow(LilaCopy.localized("小窗尺寸", "Window Size"),
                              "\(Int(mode.contentSize.width))×\(Int(mode.contentSize.height)) pt")
                diagnosticRow(LilaCopy.localized("透明度", "Alpha"),
                              String(format: "%.2f", Double(mode.alpha)))
                diagnosticRow(LilaCopy.localized("入队帧率", "Enqueue Rate"),
                              "\(mode.frameRate) fps")
                diagnosticRow(LilaCopy.localized("实测帧率（本机显示链接）", "Measured FPS (this app)"),
                              controller.measuredFPS.map { "\($0) fps" }
                                  ?? LilaCopy.localized("未测量（启动后约 1 秒显示）",
                                                        "Not measured yet"))
                if case .failed(let reason) = controller.lifecycle.phase {
                    diagnosticRow(LilaCopy.localized("失败原因", "Failure"),
                                  reason.explanation)
                }
            }
        }
        .accessibilityIdentifier("global-refresh-diagnostics")
    }

    private func diagnosticRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: LilaSpacing.medium) {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(LilaColors.muted)
                .frame(width: 150, alignment: .leading)
            Text(value)
                .font(.subheadline)
                .foregroundStyle(LilaColors.ink)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    private var notes: [String] {
        [
            LilaCopy.localized("不保证固定 120 帧，实际刷新率仍由系统自适应决定。",
                               "Does not lock 120 fps; the system still adapts the rate."),
            LilaCopy.localized("本身锁 60 帧的应用不会因此变流畅。",
                               "Apps locked to 60 fps stay at 60 fps."),
            LilaCopy.localized("低电量模式与温控降频时仍会降帧。",
                               "Low Power Mode and thermal limits still reduce the rate."),
            LilaCopy.localized("可能增加耗电、阻止自动熄屏，后台时可能被系统回收而自动停止。",
                               "May use more battery, prevent auto-lock, and be reclaimed by the system in the background."),
            LilaCopy.localized("与其他画中画（视频、通话）同时只能运行一个，冲突时开启会失败并提示。",
                               "Only one Picture in Picture can run at a time; conflicts fail with a message."),
        ]
    }
}
