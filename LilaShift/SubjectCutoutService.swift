// SPDX-License-Identifier: GPL-3.0-only
//
//  SubjectCutoutService.swift
//  On-device subject cutout for the wallpaper studio (line H,
//  S-33): Vision's foreground-instance mask separates the
//  subject from the background image, and a CoreImage blend
//  renders the subject as a transparent PNG layer — the
//  foreground layer the studio otherwise needs the user to
//  supply by hand. Everything runs locally (Vision + Core
//  Image, no entitlement, no network); the result is only a
//  studio layer — nothing is written to the system until the
//  user exports or installs the composed wallpaper through
//  the existing paths.
//
//  Method follows Samae Studio's SubjectCutoutService
//  (Samae by Mikasa-san, GPL-3.0,
//  https://github.com/Mikasa-san/Samae): VNGenerateForeground-
//  InstanceMaskRequest + generateScaledMaskForImage +
//  CIBlendWithMask. Adapted to LilaShift's error copy and
//  size handling. See THIRD_PARTY_NOTICES.md.
//
import CoreImage
import UIKit
import Vision

enum SubjectCutoutError: LocalizedError, Equatable {
    case invalidImage
    case noSubjectDetected
    case maskRenderFailed

    var errorDescription: String? {
        switch self {
        case .invalidImage:
            return LilaCopy.localized(
                "这张图读不出像素数据，无法抠图。",
                "This image's pixel data could not be read; cutout is impossible.")
        case .noSubjectDetected:
            return LilaCopy.localized(
                "这张图里没有识别到清晰的主体，换一张主体更突出的图再试。",
                "No distinct foreground subject was detected; try an image with a clearer subject.")
        case .maskRenderFailed:
            return LilaCopy.localized(
                "主体蒙版合成失败，未生成前景层。",
                "Compositing the subject mask failed; no foreground layer was generated.")
        }
    }
}

enum SubjectCutoutService {
    /// Default wallpaper canvas the cutout is rendered at.
    static let defaultTargetPixelSize = CGSize(width: 1170, height: 2532)

    /// Aspect-fill crop rect for rendering `source` into
    /// `target` (pure, unit-tested).
    static func aspectFillCrop(source: CGSize, target: CGSize) -> CGRect {
        guard source.width > 0, source.height > 0,
              target.width > 0, target.height > 0 else {
            return CGRect(origin: .zero, size: source)
        }
        let scale = max(target.width / source.width, target.height / source.height)
        let width = target.width / scale
        let height = target.height / scale
        return CGRect(x: (source.width - width) / 2,
                      y: (source.height - height) / 2,
                      width: width, height: height)
    }

    /// Extracts the foreground subject of `sourceImage` into an
    /// alpha-transparent image at `targetPixelSize`.
    static func extractForegroundSubject(
        from sourceImage: UIImage,
        targetPixelSize: CGSize = defaultTargetPixelSize
    ) async throws -> UIImage {
        let normalized = aspectFilled(sourceImage, to: targetPixelSize)
        guard let cgImage = normalized.cgImage else {
            throw SubjectCutoutError.invalidImage
        }
        return try await Task.detached(priority: .userInitiated) {
            let request = VNGenerateForegroundInstanceMaskRequest()
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            try handler.perform([request])
            guard let observation = request.results?.first,
                  !observation.allInstances.isEmpty else {
                throw SubjectCutoutError.noSubjectDetected
            }
            let maskPixelBuffer = try observation.generateScaledMaskForImage(
                forInstances: observation.allInstances, from: handler)
            let inputCI = CIImage(cgImage: cgImage)
            let maskCI = CIImage(cvPixelBuffer: maskPixelBuffer)
            let clearBG = CIImage(color: .clear).cropped(to: inputCI.extent)
            guard let blend = CIFilter(name: "CIBlendWithMask") else {
                throw SubjectCutoutError.maskRenderFailed
            }
            blend.setValue(inputCI, forKey: kCIInputImageKey)
            blend.setValue(clearBG, forKey: kCIInputBackgroundImageKey)
            blend.setValue(maskCI, forKey: kCIInputMaskImageKey)
            let context = CIContext(options: [.useSoftwareRenderer: false])
            guard let output = blend.outputImage,
                  let outCG = context.createCGImage(output, from: inputCI.extent)
            else { throw SubjectCutoutError.maskRenderFailed }
            return UIImage(cgImage: outCG, scale: 1.0, orientation: .up)
        }.value
    }

    /// CGImage convenience used by the studio, whose layers are
    /// CGImages end to end.
    static func extractForegroundSubject(
        from cgImage: CGImage,
        targetPixelSize: CGSize = defaultTargetPixelSize
    ) async throws -> CGImage {
        let image = UIImage(cgImage: cgImage)
        let cutout = try await extractForegroundSubject(
            from: image, targetPixelSize: targetPixelSize)
        guard let result = cutout.cgImage else {
            throw SubjectCutoutError.maskRenderFailed
        }
        return result
    }

    private static func aspectFilled(_ image: UIImage, to target: CGSize) -> UIImage {
        let crop = aspectFillCrop(
            source: CGSize(width: image.size.width * image.scale,
                           height: image.size.height * image.scale),
            target: target)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            let scale = max(target.width / crop.width, target.height / crop.height)
            let drawSize = CGSize(width: image.size.width * scale,
                                  height: image.size.height * scale)
            image.draw(in: CGRect(
                x: (target.width - drawSize.width) / 2,
                y: (target.height - drawSize.height) / 2,
                width: drawSize.width, height: drawSize.height))
        }
    }
}
