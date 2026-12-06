import Foundation

/// A stale recorder must never deactivate a newer playback session.
final class AudioSessionOwnership {
    static let shared = AudioSessionOwnership()
    private let lock = NSLock()
    private var owner: UUID?
    private var capturing = false
    var hasCapture: Bool { lock.lock(); defer { lock.unlock() }; return owner != nil && capturing }
    func claim(capturing: Bool = false) -> UUID {
        lock.lock(); defer { lock.unlock() }
        let token = UUID(); owner = token; self.capturing = capturing; return token
    }
    func release(_ token: UUID) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard owner == token else { return false }
        owner = nil; capturing = false; return true
    }
}

enum PianoPreviewError: LocalizedError {
    case noNotes, invalidTempo, playback
    var errorDescription: String? {
        switch self {
        case .noNotes: return "当前范围所选声部没有可试听的音符，请切换左手、右手或双手。"
        case .invalidTempo: return "试听速度无效，请重新设置速度。"
        case .playback: return "试听未能开始播放，请重新点击试听并检查音频输出。"
        }
    }
}

enum PianoPreviewAudio {
    static func wav(score: PianoScore, hands: PracticeHands, bpm: Double) throws -> Data {
        var data = Data()
        try render(score: score, hands: hands, bpm: bpm) { data.append($0) }
        return data
    }
    /// Render a whole song in small blocks, keeping memory independent of song length.
    static func file(score: PianoScore, hands: PracticeHands, bpm: Double) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("piano-preview-\(UUID().uuidString).wav")
        _ = FileManager.default.createFile(atPath: url.path, contents: nil)
        do {
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try render(score: score, hands: hands, bpm: bpm) { try handle.write(contentsOf: $0) }
            return url
        } catch { try? FileManager.default.removeItem(at: url); throw error }
    }
    private static func render(score: PianoScore, hands: PracticeHands, bpm: Double, emit: (Data) throws -> Void) throws {
        guard bpm.isFinite, (20...160).contains(bpm) else { throw PianoPreviewError.invalidTempo }
        guard score.events.contains(where: { !$0.pitches(hands).isEmpty }) else { throw PianoPreviewError.noNotes }
        let rate = 22050.0, beatSeconds = 60 / bpm
        let seconds = score.length * beatSeconds + 0.4
        guard seconds.isFinite, seconds > 0, seconds * rate < Double((UInt32.max - 36) / 2) else { throw PianoPreviewError.noNotes }
        let count = Int(seconds * rate)
        var header = Data()
        func word(_ value: UInt32, _ count: Int, into data: inout Data) {
            for i in 0..<count { data.append(UInt8((value >> (8 * i)) & 255)) }
        }
        let bytes = UInt32(count * 2)
        header.append(Data("RIFF".utf8)); word(36 + bytes, 4, into: &header)
        header.append(Data("WAVEfmt ".utf8)); word(16, 4, into: &header); word(1, 2, into: &header); word(1, 2, into: &header)
        word(UInt32(rate), 4, into: &header); word(UInt32(rate * 2), 4, into: &header)
        word(2, 2, into: &header); word(16, 2, into: &header)
        header.append(Data("data".utf8)); word(bytes, 4, into: &header)
        try emit(header)
        // Use one gain for the entire selection so block boundaries cannot change loudness.
        let voices = max(3, score.events.map { $0.pitches(hands).count }.max() ?? 3)
        let gain = min(1, 0.9 / (Double(voices) * 1.35 * 0.28))
        for base in stride(from: 0, to: count, by: Int(rate)) {
            try Task.checkCancellation()
            var samples = [Double](repeating: 0, count: min(Int(rate), count - base))
            for event in score.events {
                let start = Int(event.beat * beatSeconds * rate)
                for note in event.pitches(hands) {
                    let duration = event.duration(for: note) * beatSeconds * 0.9 + 0.1
                    let lower = max(base, start), upper = min(base + samples.count, start + Int(duration * rate))
                    guard lower < upper else { continue }
                    let frequency = Music.frequency(note)
                    for absolute in lower..<upper {
                        let t = Double(absolute - start) / rate
                        let envelope = min(1, t / 0.008) * exp(-t * 3.5) * min(1, max(0, duration - t) / 0.04)
                        let tone = sin(2 * .pi * frequency * t) + 0.25 * sin(4 * .pi * frequency * t) + 0.10 * sin(6 * .pi * frequency * t)
                        samples[absolute - base] += tone * envelope * 0.28
                    }
                }
            }
            var pcm = Data(capacity: samples.count * 2)
            for value in samples { word(UInt32(UInt16(bitPattern: Int16(max(-1, min(1, value * gain)) * 30000))), 2, into: &pcm) }
            try emit(pcm)
        }
    }
}
