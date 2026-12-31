// SPDX-License-Identifier: GPL-3.0-only
// W-20e (media/image preview) and audit 1-13 (Quick Look +
// "Open As" switching). Images open in a full-screen zoomable
// preview, audio/video play in place, and every file also gets
// a Quick Look entry backed by QLPreviewController — all
// public API. Switching viewers is the hub's job: a media file
// lists the media preview, Quick Look and every other
// applicable viewer side by side.
import AVKit
import QuickLook
import SwiftUI
import UIKit

enum W6MediaKind: Equatable {
    case image, video, audio, other

    static func of(_ url: URL) -> W6MediaKind {
        switch url.pathExtension.lowercased() {
        case "jpg", "jpeg", "png", "gif", "heic", "heif", "webp", "bmp", "tiff", "tif":
            return .image
        case "mp4", "mov", "m4v", "3gp":
            return .video
        case "mp3", "m4a", "wav", "aac", "flac", "ogg", "aiff", "caf":
            return .audio
        default:
            return .other
        }
    }
}

// MARK: - Image preview (full-screen, pinch zoom + pan)

struct W6ImagePreviewView: View {
    let url: URL

    @State private var image: UIImage?
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .scaleEffect(scale)
                    .offset(offset)
                    .gesture(
                        MagnifyGesture()
                            .onChanged { value in scale = lastScale * value.magnification }
                            .onEnded { _ in lastScale = scale }
                    )
                    .simultaneousGesture(
                        DragGesture()
                            .onChanged { value in
                                offset = CGSize(width: lastOffset.width + value.translation.width,
                                                height: lastOffset.height + value.translation.height)
                            }
                            .onEnded { _ in lastOffset = offset }
                    )
                    .onTapGesture(count: 2) {
                        scale = 1; lastScale = 1; offset = .zero; lastOffset = .zero
                    }
            } else {
                ProgressView().tint(.white)
            }
        }
        .navigationTitle(L("Image Preview"))
        .task {
            image = UIImage(contentsOfFile: url.path)
        }
    }
}

// MARK: - Media player

struct W6MediaPlayerView: View {
    let url: URL

    @State private var player: AVPlayer?
    @State private var isPlaying = false

    private var isVideo: Bool { W6MediaKind.of(url) == .video }

    var body: some View {
        Group {
            if let player {
                if isVideo {
                    VideoPlayer(player: player)
                } else {
                    VStack(spacing: 16) {
                        Image(systemName: "music.note")
                            .font(.system(size: 64))
                            .foregroundStyle(.secondary)
                        Button(isPlaying ? L("Pause") : L("Play")) {
                            if isPlaying { player.pause() } else { player.play() }
                            isPlaying.toggle()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
            } else {
                ProgressView(L("Loading…"))
            }
        }
        .navigationTitle(L("Media Player"))
        .task {
            player = AVPlayer(url: url)
        }
        .onDisappear { player?.pause() }
    }
}

// MARK: - Quick Look (1-13)

struct W6QuickLookPreview: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: QLPreviewController, context: Context) {
        context.coordinator.url = url
        controller.reloadData()
    }

    func makeCoordinator() -> Coordinator { Coordinator(url: url) }

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        var url: URL
        init(url: URL) { self.url = url }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
            url as NSURL
        }
    }
}

struct W6QuickLookView: View {
    let url: URL

    var body: some View {
        W6QuickLookPreview(url: url)
            .navigationTitle(L("Quick Look"))
            .ignoresSafeArea(edges: .bottom)
    }
}
