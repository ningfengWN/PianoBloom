import AVFoundation
import Foundation

@main struct RecordingChecks {
    static func main() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("rhythm-record-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let wave = (0..<16000).map { Float(sin(Double($0) * 2 * .pi * 440 / 16000) * 0.12) }
        func finish(_ recorder: RhythmAudioRecorder, keep: Bool) throws -> URL? {
            let gate = DispatchSemaphore(value: 0)
            var result: Result<URL?, Error>?
            recorder.finish(keep: keep) { value in result = value; gate.signal() }
            guard gate.wait(timeout: .now() + 10) == .success, let result else { throw NSError(domain: "Test", code: 1) }
            return try result.get()
        }
        let recorder = try RhythmAudioRecorder(folder: folder)
        recorder.begin(at: 4)
        for i in 0..<6 { recorder.append(wave, sampleRate: 16000, startTime: Double(i)) }
        guard let url = try finish(recorder, keep: true) else { fatalError("recording missing") }
        let file = try AVAudioFile(forReading: url)
        let seconds = Double(file.length) / file.processingFormat.sampleRate
        precondition(seconds >= 1.9 && seconds <= 2.2, "count-in must be excluded")
        let old = try Data(contentsOf: url)
        let onlyTouch = try RhythmAudioRecorder(folder: folder)
        onlyTouch.begin(at: 0); onlyTouch.append(wave, sampleRate: 16000, startTime: 0)
        let skipped = try finish(onlyTouch, keep: false)
        let unchanged = try Data(contentsOf: url)
        precondition(skipped == nil)
        precondition(unchanged == old, "touch-only session must preserve previous sound recording")
        let replacement = try RhythmAudioRecorder(folder: folder)
        replacement.begin(at: 0)
        for i in 0..<3 { replacement.append(wave, sampleRate: 16000, startTime: Double(i)) }
        guard let changed = try finish(replacement, keep: true) else { fatalError("replacement missing") }
        let newFile = try AVAudioFile(forReading: changed)
        precondition(Double(newFile.length) / newFile.processingFormat.sampleRate >= 2.9, "latest recording must replace previous audio")
        print("PASS: recording count-in exclusion, touch-only preservation, AAC readback and replacement")
    }
}
