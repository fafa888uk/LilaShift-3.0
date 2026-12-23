// SPDX-License-Identifier: GPL-3.0-only
//
//  CustomCallTone.swift
//  Custom call-recording disclosure tone replacement
//  (AirBeepSwap increment). Upstream AirBeepSwap (FlechazoPh,
//  GPL-3.0, checked at eeb1c24 2026-12-20; per-file check: no
//  SPDX headers, repository LICENSE is GPL v3, About credits
//  AirBeep GPLv3 and airlift MIT research) transcodes a user
//  audio file to the tone container with waveform preview.
//  No upstream code is copied: this converts the user's audio
//  into each original tone file's own format and exact frame
//  count (trim or silence-pad), reusing CallToneStore's backup,
//  hotd0g write, read-back verify and one-tap restore. The
//  legal notice stays in the UI: replacing or silencing the
//  disclosure tone may leave the other party unaware that
//  recording started; follow local law and get consent.

import AVFAudio
import Foundation

struct PreparedCustomTone: Sendable {
    let displayName: String
    let sourceDurationSeconds: Double
    /// Normalized waveform peaks (0...1) for preview.
    let peaks: [Float]
}

enum CustomCallTone {
    static let maxSourceSeconds: Double = 120
    static let peakBuckets = 60

    /// Pure peak bucketing over mono samples, for tests/preview.
    static func peaks(samples: [Float], buckets: Int = peakBuckets) -> [Float] {
        guard !samples.isEmpty, buckets > 0 else { return [] }
        let perBucket = max(1, samples.count / buckets)
        var result: [Float] = []
        var index = 0
        while index < samples.count && result.count < buckets {
            let end = min(samples.count, index + perBucket)
            let peak = samples[index..<end].map { abs($0) }.max() ?? 0
            result.append(min(1, peak))
            index = end
        }
        return result
    }

    /// Decode + validate the user's file and build the preview.
    /// Throws with a plain reason; nothing is written here.
    static func prepare(sourceURL: URL) throws -> PreparedCustomTone {
        let scoped = sourceURL.startAccessingSecurityScopedResource()
        defer { if scoped { sourceURL.stopAccessingSecurityScopedResource() } }
        let source: AVAudioFile
        do {
            source = try AVAudioFile(forReading: sourceURL)
        } catch {
            throw CallToneError.zh(
                "无法读取所选音频（格式不支持或受保护），未写入。",
                "Could not read the selected audio (unsupported or protected); nothing written.")
        }
        guard source.length > 0 else {
            throw CallToneError.zh("所选音频为空，未写入。",
                                   "The selected audio is empty; nothing written.")
        }
        let duration = Double(source.length) / source.processingFormat.sampleRate
        guard duration <= maxSourceSeconds else {
            throw CallToneError.zh(
                "音频太长（\(Int(duration)) 秒），请选择 120 秒以内的文件，未写入。",
                "Audio is too long (\(Int(duration))s); choose a file under 120s. Nothing written.")
        }
        let samples = try monoSamples(of: source)
        guard samples.contains(where: { abs($0) > 0.0001 }) else {
            throw CallToneError.zh("所选音频没有声音，未写入。",
                                   "The selected audio contains no sound; nothing written.")
        }
        return PreparedCustomTone(displayName: sourceURL.lastPathComponent,
                                  sourceDurationSeconds: duration,
                                  peaks: peaks(samples: samples))
    }

    /// Convert the user's audio into the original tone's exact
    /// format and frame count (trim longer, silence-pad shorter),
    /// so the replacement keeps the disclosure timing.
    static func convert(sourceURL: URL, matching original: Data,
                        fileName: String) throws -> Data {
        let scoped = sourceURL.startAccessingSecurityScopedResource()
        defer { if scoped { sourceURL.stopAccessingSecurityScopedResource() } }
        let suffix = (fileName as NSString).pathExtension.lowercased()
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("CustomCallTone-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let originalURL = folder.appendingPathComponent("original")
            .appendingPathExtension(suffix)
        let outputURL = folder.appendingPathComponent("output")
            .appendingPathExtension(suffix)
        try original.write(to: originalURL)
        let originalFile = try AVAudioFile(forReading: originalURL)
        let targetFrames = originalFile.length
        guard targetFrames > 0 else {
            throw CallToneError.zh("原始提示音为空，未写入。",
                                   "Original tone is empty; nothing written.")
        }
        let source = try AVAudioFile(forReading: sourceURL)
        let targetFormat = originalFile.processingFormat
        guard let converter = AVAudioConverter(from: source.processingFormat,
                                               to: targetFormat) else {
            throw CallToneError.zh("音频转换失败，未写入。",
                                   "Audio conversion failed; nothing written.")
        }
        let writer = try AVAudioFile(forWriting: outputURL,
                                     settings: originalFile.fileFormat.settings,
                                     commonFormat: .pcmFormatFloat32,
                                     interleaved: false)
        var written: AVAudioFramePosition = 0
        var inputExhausted = false
        while written < targetFrames {
            let want = AVAudioFrameCount(min(AVAudioFramePosition(8192),
                                             targetFrames - written))
            guard let outBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat,
                                                   frameCapacity: want) else {
                throw CallToneError.zh("音频转换失败，未写入。",
                                       "Audio conversion failed; nothing written.")
            }
            var conversionError: NSError?
            let status = converter.convert(to: outBuffer, error: &conversionError) { _, outStatus in
                if inputExhausted {
                    outStatus.pointee = .endOfStream
                    return nil
                }
                let capacity = AVAudioFrameCount(8192)
                guard let inBuffer = AVAudioPCMBuffer(
                    pcmFormat: source.processingFormat, frameCapacity: capacity) else {
                    outStatus.pointee = .endOfStream
                    return nil
                }
                do {
                    try source.read(into: inBuffer, frameCount: capacity)
                } catch {
                    outStatus.pointee = .endOfStream
                    return nil
                }
                if inBuffer.frameLength == 0 {
                    inputExhausted = true
                    outStatus.pointee = .endOfStream
                    return nil
                }
                outStatus.pointee = .haveData
                return inBuffer
            }
            if status == .error {
                throw CallToneError.zh("音频转换失败，未写入。",
                                       "Audio conversion failed; nothing written.")
            }
            if outBuffer.frameLength == 0 {
                // Source ended early: silence-pad to exact length.
                guard let pad = AVAudioPCMBuffer(pcmFormat: targetFormat,
                                                 frameCapacity: want) else { break }
                pad.frameLength = want
                if let channels = pad.floatChannelData {
                    for channel in 0..<Int(pad.format.channelCount) {
                        memset(channels[channel], 0,
                               Int(want) * MemoryLayout<Float>.size)
                    }
                }
                try writer.write(from: pad)
                written += AVAudioFramePosition(want)
            } else {
                try writer.write(from: outBuffer)
                written += AVAudioFramePosition(outBuffer.frameLength)
            }
        }
        let result = try Data(contentsOf: outputURL)
        guard !result.isEmpty else {
            throw CallToneError.zh("自定义提示音生成失败，未写入。",
                                   "Custom tone generation failed; nothing written.")
        }
        return result
    }

    private static func monoSamples(of file: AVAudioFile) throws -> [Float] {
        let format = file.processingFormat
        var samples: [Float] = []
        let chunk = AVAudioFrameCount(16384)
        while file.framePosition < file.length {
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format,
                                                frameCapacity: chunk) else { break }
            try file.read(into: buffer, frameCount: chunk)
            guard buffer.frameLength > 0, let channels = buffer.floatChannelData else { break }
            for frame in 0..<Int(buffer.frameLength) {
                var sum: Float = 0
                for channel in 0..<Int(format.channelCount) {
                    sum += channels[channel][frame]
                }
                samples.append(sum / Float(max(1, format.channelCount)))
            }
        }
        return samples
    }
}

extension CallToneStore {
    private static var customMarkerURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CallToneBackups", isDirectory: true)
            .appendingPathComponent("custom-marker.plist")
    }

    /// Replace every present disclosure tone with the user's
    /// audio (converted per original format/length). Originals
    /// are backed up first; read-back verified; rollback on any
    /// mismatch. Restore stays one-tap via `restore()`.
    static func setCustom(sourceURL: URL, lockAfter: Bool = false) throws -> CallToneStatus {
        _ = try CustomCallTone.prepare(sourceURL: sourceURL)
        let files = try existingFilesForCustom()
        guard !files.isEmpty else {
            throw CallToneError.zh(
                "没找到通话录音提示音文件。需要 令牌通道，且系统版本包含该文件。",
                "No call-recording tone files found. This needs the token channel and an OS build that ships them.")
        }
        try backupOriginalsForCustom(files: files)
        var written: [(path: String, original: Data)] = []
        var hashes: [String: String] = [:]
        do {
            for file in files {
                try? Hotd0g.setLocked(file.path, false)
                // Convert against the backed-up original so a
                // second custom replace keeps true timing/format.
                let backup = backupDirectoryForCustom.appendingPathComponent(file.name)
                let original = (try? Data(contentsOf: backup)) ?? file.data
                let custom = try CustomCallTone.convert(
                    sourceURL: sourceURL, matching: original, fileName: file.name)
                try Hotd0g.write(file.path, custom)
                // Rollback registration BEFORE the read-back check
                // (60000009, F-04 — same fix as CallToneStore).
                written.append((file.path, file.data))
                guard try Hotd0g.readOptional(file.path) == custom else {
                    throw CallToneError.zh("写入后回读不一致，已回滚。",
                                           "Read-back mismatch; rolled back.")
                }
                hashes[file.name] = BackupEngine.sha256Hex(of: custom)
            }
        } catch {
            for entry in written { try? Hotd0g.write(entry.path, entry.original) }
            throw error
        }
        let marker = try PropertyListSerialization.data(
            fromPropertyList: hashes, format: .binary, options: 0)
        try marker.write(to: customMarkerURL, options: .atomic)
        if lockAfter {
            for file in files { try? Hotd0g.setLocked(file.path, true) }
        }
        return try status()
    }

    /// True when current tone bytes match the last custom write.
    static func isCustomized() -> Bool {
        guard let data = try? Data(contentsOf: customMarkerURL),
              let hashes = try? PropertyListSerialization.propertyList(
                  from: data, options: [], format: nil) as? [String: String],
              !hashes.isEmpty,
              let files = try? existingFilesForCustom() else { return false }
        return files.contains { file in
            hashes[file.name] == BackupEngine.sha256Hex(of: file.data)
        }
    }

    static func clearCustomMarker() {
        try? FileManager.default.removeItem(at: customMarkerURL)
    }
}
