// SPDX-License-Identifier: GPL-3.0-only
import AVFoundation
import Combine
import AVKit
import CoreMedia
import QuartzCore
import SwiftUI
import UIKit

/// 全局高刷 (clean-room, 2026-12-20): a tiny transparent
/// picture-in-picture surface whose sample-buffer layer keeps
/// receiving frames at about 30 fps. While it runs, scenes the
/// system was capping near 80 Hz can return to the panel's
/// adaptive maximum (up to 120 Hz on ProMotion). The idea was
/// cross-checked against Yoroin/GlobalRefresh-PiP (no license
/// file; no code copied — see THIRD_PARTY_NOTICES). Public
/// AVKit API only; every failure is reported, never a crash.
@MainActor
final class GlobalRefreshController: NSObject, ObservableObject,
    AVPictureInPictureSampleBufferPlaybackDelegate,
    AVPictureInPictureControllerDelegate {
    static let shared = GlobalRefreshController()

    @Published private(set) var isRunning = false
    @Published private(set) var isStarting = false
    @Published private(set) var failure: String?

    private var pip: AVPictureInPictureController?
    private var layer: AVSampleBufferDisplayLayer?
    private var hostView: UIView?
    private var timer: Timer?
    private var frameIndex: Int64 = 0

    var isSupported: Bool { AVPictureInPictureController.isPictureInPictureSupported() }

    func start() {
        guard !isRunning else { return }
        failure = nil
        guard isSupported else {
            failure = LilaCopy.localized(
                "此设备不支持画中画，无法开启全局高刷。",
                "Picture in Picture is not supported on this device.")
            return
        }
        // Another app's PiP (video call, video) owns the single
        // PiP slot; starting ours would fight it. Detect via an
        // already-active controller is not public, so rely on
        // the start-failure delegate and surface it plainly.
        // PiP silently refuses to start without an active
        // playback audio session (the audio background mode is
        // declared in Info.plist); activate it first and report
        // refusal instead of doing nothing.
        do {
            try AVAudioSession.sharedInstance().setCategory(
                .playback, mode: .default, options: [.mixWithOthers])
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            failure = LilaCopy.localized(
                "开启失败：音频会话激活被系统拒绝（\(error.localizedDescription)）。请关闭其他画中画/通话后重试。",
                "Could not start: audio session refused (\(error.localizedDescription)).")
            return
        }
        let displayLayer = AVSampleBufferDisplayLayer()
        displayLayer.frame = CGRect(x: 0, y: 0, width: 32, height: 18)
        displayLayer.backgroundColor = UIColor.clear.cgColor
        displayLayer.opacity = 0.01
        displayLayer.videoGravity = .resizeAspectFill

        guard let window = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .flatMap(\.windows)
            .first(where: \.isKeyWindow) else {
            failure = LilaCopy.localized(
                "找不到当前窗口，请回到紫序前台后重试。",
                "No active window; return to LilaShift and try again.")
            return
        }
        let host = UIView(frame: CGRect(x: 0, y: 0, width: 32, height: 18))
        host.backgroundColor = .clear
        host.isUserInteractionEnabled = false
        host.layer.addSublayer(displayLayer)
        window.addSubview(host)

        let source = AVPictureInPictureController.ContentSource(
            sampleBufferDisplayLayer: displayLayer, playbackDelegate: self)
        let controller = AVPictureInPictureController(contentSource: source)
        controller.delegate = self
        controller.requiresLinearPlayback = true
        // No private KVC sizing: the 2pt transparent source keeps
        // the floating window minimal on the public API path.
        layer = displayLayer
        hostView = host
        pip = controller
        // Sample-buffer PiP needs a running control timebase and
        // frames already queued, or isPictureInPicturePossible
        // stays false and start is silently dropped.
        var timebase: CMTimebase?
        if CMTimebaseCreateWithSourceClock(
            allocator: kCFAllocatorDefault,
            sourceClock: CMClockGetHostTimeClock(),
            timebaseOut: &timebase) == noErr, let timebase {
            CMTimebaseSetTime(timebase, time: .zero)
            CMTimebaseSetRate(timebase, rate: 1.0)
            displayLayer.controlTimebase = timebase
        }
        for _ in 0..<5 { enqueueFrame() }
        isStarting = true
        // isPictureInPicturePossible often flips true a beat after
        // the first frames land; wait for it instead of failing
        // immediately, then start. The 6s watchdog below reports
        // if the system never allows it.
        Task { @MainActor [weak self] in
            for _ in 0..<50 {
                guard let self, self.isStarting, !self.isRunning,
                      let controller = self.pip else { return }
                if controller.isPictureInPicturePossible {
                    controller.startPictureInPicture()
                    return
                }
                self.enqueueFrame()
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        // Never stay silent: if neither didStart nor failure
        // arrives shortly, report and clean up.
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(6))
            guard let self, self.isStarting, !self.isRunning else { return }
            self.failure = LilaCopy.localized(
                "开启失败：系统未响应画中画请求。请关闭其他画中画、在设置中确认画中画已开启，回到紫序前台后重试。",
                "Could not start: the system did not respond to the PiP request.")
            self.teardown()
        }
        // Frames keep flowing at ~30 fps while PiP is active;
        // the timer only runs in this state.
        let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.enqueueFrame() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        pip?.stopPictureInPicture()
        teardown()
    }

    private func teardown() {
        timer?.invalidate()
        timer = nil
        hostView?.removeFromSuperview()
        hostView = nil
        layer = nil
        pip = nil
        isRunning = false
        isStarting = false
        try? AVAudioSession.sharedInstance().setActive(
            false, options: .notifyOthersOnDeactivation)
    }

    private func enqueueFrame() {
        guard let layer else { return }
        if layer.status == .failed { layer.flush() }
        var pixelBuffer: CVPixelBuffer?
        let attrs: [String: Any] = [
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
        ]
        guard CVPixelBufferCreate(kCFAllocatorDefault, 16, 16,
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
            duration: CMTime(value: 1, timescale: 30),
            presentationTimeStamp: CMTime(value: frameIndex, timescale: 30),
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

    // MARK: Controller delegate

    nonisolated func pictureInPictureControllerDidStartPictureInPicture(
        _ controller: AVPictureInPictureController) {
        Task { @MainActor in self.isRunning = true; self.isStarting = false }
    }

    nonisolated func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        failedToStartPictureInPictureWithError error: Error) {
        Task { @MainActor in
            self.failure = LilaCopy.localized(
                "开启失败：可能已有其他画中画在运行，或系统拒绝了请求。请关闭其他画中画后重试。",
                "Could not start: another Picture in Picture may be active, or the system refused. Close other PiP windows and try again.")
            self.teardown()
        }
    }

    nonisolated func pictureInPictureControllerDidStopPictureInPicture(
        _ controller: AVPictureInPictureController) {
        Task { @MainActor in self.teardown() }
    }
}

/// Persistent refresh-rate hint for LilaShift's own heavy pages:
/// while scrolling, ask the panel for up to 120 Hz; release the
/// hint when idle so it never fights power management.
@MainActor
final class RefreshRateHint {
    static let shared = RefreshRateHint()
    private var link: CADisplayLink?

    func activate() {
        guard link == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.preferredFrameRateRange = CAFrameRateRange(
            minimum: 80, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func release() {
        link?.invalidate()
        link = nil
    }

    @objc private func tick() {}
}

struct GlobalRefreshView: View {
    @ObservedObject private var controller = GlobalRefreshController.shared

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: LilaSpacing.large) {
                LilaGlassCard {
                    VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                        Label(
                            controller.isRunning
                                ? LilaCopy.localized("全局高刷运行中", "Global high refresh is on")
                                : controller.isStarting
                                ? LilaCopy.localized("全局高刷开启中…", "Starting…")
                                : LilaCopy.localized("全局高刷未开启", "Global high refresh is off"),
                            systemImage: controller.isRunning ? "bolt.fill" : "bolt.slash")
                            .font(LilaTypography.body.bold())
                        Text(LilaCopy.localized(
                            "开启后会显示一个极小的透明画中画，让被系统限制在约 80Hz 的场景恢复到屏幕自适应最高刷新率（ProMotion 机型最高 120Hz）。",
                            "Starts a tiny transparent Picture in Picture so scenes capped near 80 Hz can return to the panel's adaptive maximum (up to 120 Hz on ProMotion)."))
                            .font(LilaTypography.body)
                            .foregroundStyle(LilaColors.muted)
                        if let failure = controller.failure {
                            Text(failure)
                                .font(LilaTypography.body)
                                .foregroundStyle(LilaColors.error)
                        }
                        Button {
                            controller.isRunning ? controller.stop() : controller.start()
                        } label: {
                            Text(controller.isRunning
                                 ? LilaCopy.localized("停止全局高刷", "Stop")
                                 : LilaCopy.localized("开启全局高刷", "Start"))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(LilaAuroraPrimaryButtonStyle())
                        .disabled(controller.isStarting)
                    }
                }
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
        .background(LilaAuroraBackground())
        .navigationTitle(LilaCopy.localized("全局高刷", "Global High Refresh"))
        .navigationBarTitleDisplayMode(.inline)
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
