import AVFoundation
import Foundation

enum LatestRhythmAudio {
    static var folder: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("RhythmRecordings", isDirectory: true)
    }
    static var url: URL { folder.appendingPathComponent("latest-rhythm.m4a") }
    static var existing: URL? { FileManager.default.fileExists(atPath: url.path) ? url : nil }
}

/// Serial disk writes keep file I/O off the real-time audio callback. The old recording survives failures.
final class RhythmAudioRecorder {
    private let queue = DispatchQueue(label: "com.pianobloom.rhythm-recording")
    private let pending: URL
    private let destination: URL
    private var startTime: Double?
    private var file: AVAudioFile?
    private var frames: AVAudioFramePosition = 0
    private var failure: Error?
    private var closed = false
    init(folder: URL = LatestRhythmAudio.folder) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        pending = folder.appendingPathComponent("pending-\(UUID().uuidString).m4a")
        destination = folder.appendingPathComponent("latest-rhythm.m4a")
    }
    func begin(at time: Double) { queue.async { self.startTime = time } }
    func append(_ samples: [Float], sampleRate: Double, startTime: Double) {
        queue.async {
            guard !self.closed, self.failure == nil, let beginning = self.startTime, sampleRate >= 8000 else { return }
            let skip = max(0, Int(ceil((beginning - startTime) * sampleRate)))
            guard skip < samples.count else { return }
            do {
                if self.file == nil {
                    self.file = try AVAudioFile(forWriting: self.pending, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 64000], commonFormat: .pcmFormatFloat32, interleaved: false)
                }
                guard let file = self.file, abs(file.processingFormat.sampleRate - sampleRate) < 1,
                      let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(samples.count - skip)),
                      let output = buffer.floatChannelData?[0] else {
                    throw NSError(domain: "RhythmRecording", code: 1, userInfo: [NSLocalizedDescriptionKey: "录音输入格式发生变化。"])
                }
                buffer.frameLength = buffer.frameCapacity
                samples.withUnsafeBufferPointer { source in
                    if let base = source.baseAddress { output.update(from: base + skip, count: samples.count - skip) }
                }
                try file.write(from: buffer); self.frames += AVAudioFramePosition(buffer.frameLength)
            } catch { self.failure = error }
        }
    }
    func finish(keep: Bool, completion: @escaping (Result<URL?, Error>) -> Void) {
        queue.async {
            guard !self.closed else { return }
            self.closed = true
            self.file = nil // Finalize the compressed audio container before publishing it.
            do {
                if keep, let error = self.failure { throw error }
                guard keep, self.frames > 0 else {
                    try? FileManager.default.removeItem(at: self.pending)
                    completion(.success(nil)); return
                }
                let check = try AVAudioFile(forReading: self.pending)
                guard check.length > 0 else { throw NSError(domain: "RhythmRecording", code: 2, userInfo: [NSLocalizedDescriptionKey: "没有录到有效声音。"]) }
                if FileManager.default.fileExists(atPath: self.destination.path) {
                    _ = try FileManager.default.replaceItemAt(self.destination, withItemAt: self.pending)
                } else { try FileManager.default.moveItem(at: self.pending, to: self.destination) }
                #if os(iOS)
                try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: self.destination.path)
                #endif
                completion(.success(self.destination))
            } catch {
                try? FileManager.default.removeItem(at: self.pending)
                completion(.failure(error))
            }
        }
    }
}
