// SPDX-License-Identifier: GPL-3.0-only
// Notification-sound capture page (55000020, batch A4): the
// App Audio Library's capture entry. Drives
// NotificationSoundCaptureSession and renders its state
// exactly — including the blocked states. When the session
// lands in `.blocked(.logChannelUnavailable)` the page says
// the log channel is not yet available in the bundled device
// library and that nothing was recorded; it never shows a
// captured sound that did not come out of the parser + store.
import Combine
import SwiftUI

@MainActor
final class NotificationSoundCaptureModel: ObservableObject {
    @Published private(set) var state: NotificationSoundCaptureSession.State = .idle
    @Published private(set) var captured: [CapturedNotificationSound] = []
    @Published private(set) var hasPairingRecord = false

    private let transport: DVTNotificationSoundCaptureTransport
    private let store: CapturedSoundStore
    private let session: NotificationSoundCaptureSession
    private var pollTask: Task<Void, Never>?

    init() {
        let store = CapturedSoundStore(storage: AppDirectories.captureStorage)
        let transport = DVTNotificationSoundCaptureTransport()
        self.store = store
        self.transport = transport
        self.session = NotificationSoundCaptureSession(transport: transport, store: store)
        self.captured = store.load()
    }

    var isRunning: Bool {
        switch state {
        case .preparing, .capturing: return true
        default: return false
        }
    }

    func startCapture() {
        Task { await session.start() }
    }

    func stopCapture() {
        Task { await session.stop() }
    }

    /// Polls the session snapshot while the page is on screen
    /// (300 ms cadence; the session itself is the source of
    /// truth, this model only mirrors it).
    func startPolling() {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let snapshot = await self.session.snapshot()
                self.state = snapshot.state
                self.captured = self.store.load()
                self.hasPairingRecord = await self.transport.hasPairingRecord()
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
        }
    }

    func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }
}

struct NotificationSoundCaptureView: View {
    @StateObject private var model = NotificationSoundCaptureModel()

    var body: some View {
        List {
            Section {
                Text(LilaCopy.localized("按顺序检查配对记录、本机回环和日志服务。仅通道就绪并不代表日志服务可用。", "Checks pairing, local loopback and the log service in order. A connected tunnel alone does not establish log access."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section {
                HStack {
                    Text(L("Pairing Record"))
                    Spacer()
                    Text(L(model.hasPairingRecord ? "Saved" : "Not Saved"))
                        .foregroundStyle(.secondary)
                }
                HStack {
                    Text(L("Capture Status"))
                    Spacer()
                    Text(statusText)
                        .foregroundStyle(.secondary)
                }
                if case let .blocked(reason) = model.state {
                    Text(L(blockText(for: reason)))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if case let .failed(message) = model.state {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L("Capture failed."))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section {
                if model.isRunning {
                    Button(role: .destructive) { model.stopCapture() } label: {
                        Label(L("Stop Capture"), systemImage: "stop.circle")
                    }
                } else {
                    Button { model.startCapture() } label: {
                        Label(L("Start Capture"), systemImage: "dot.radiowaves.left.and.right")
                    }
                }
            }

            Section(L("Captured Notification Sounds")) {
                if model.captured.isEmpty {
                    Text(L("No sounds captured yet."))
                        .foregroundStyle(.secondary)
                }
                ForEach(model.captured) { entry in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(entry.bundleID).lineLimit(1)
                        Text(entry.soundPath)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .textSelection(.enabled)
                    }
                }
            }
        }
        .navigationTitle(L("Capture Notification Sounds"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { model.startPolling() }
        .onDisappear { model.stopPolling() }
    }

    private var statusText: String {
        switch model.state {
        case .idle:
            return L("Ready.")
        case .preparing(.checkingPairingRecord):
            return L("Checking the pairing record…")
        case .preparing(.probingTunnel):
            return LilaCopy.localized("正在检查本机回环…", "Checking the local loopback…")
        case .preparing(.verifyingPairing):
            return L("Verifying the pairing record…")
        case .preparing(.checkingLogService):
            return L("Checking the device log service…")
        case .preparing(.openingLogChannel):
            return L("Opening the device log channel…")
        case .capturing:
            return L("Capturing — let a notification play its sound now.")
        case .blocked:
            return L("Stopped — see below.")
        case .failed:
            return L("Capture failed.")
        case .stopped:
            return L("Capture stopped.")
        }
    }

    private func blockText(for reason: NotificationSoundCaptureSession.BlockReason) -> String {
        switch reason {
        case .noPairingRecord:
            return "No pairing record is saved. Pair this iPhone on the DVT Virtual Location page first — see the Device Pairing Guide."
        case .tunnelUnreachable:
            return LilaCopy.localized("本机服务未响应。请在「系统更新与配对」中核对回环及配对状态，再重新检测。", "No response from the local service. Check loopback and pairing in System Updates & Pairing, then retry.")
        case .pairingVerificationFailed:
            return "The saved pairing record could not be verified. Pair this iPhone again on the DVT Virtual Location page."
        case .logServiceUnavailable:
            return "This device does not offer the log service (com.apple.os_trace_relay) over the tunnel, so there is no log stream to capture from."
        case .logChannelUnavailable:
            return "The device log channel is not yet available in LilaShift's device library, so capture stops here and records nothing. The pairing, tunnel and service checks above all passed."
        }
    }
}
