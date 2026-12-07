import Foundation

struct RhythmLesson: Identifiable {
    let id: String
    let title: String
    let beats: [Double]
    let length: Double
    static let all = [
        RhythmLesson(id: "quarter", title: "小兔走路 · 四分音符", beats: [0,1,2,3,4,5,6,7], length: 8),
        RhythmLesson(id: "half", title: "大象慢走 · 二分音符", beats: [0,2,4,6], length: 8),
        RhythmLesson(id: "eighth", title: "小马跑跑 · 八分音符", beats: (0..<16).map { Double($0) / 2 }, length: 8),
        RhythmLesson(id: "rest", title: "拍一拍，歇一歇 · 休止", beats: [0,2,3,4,6], length: 8),
        RhythmLesson(id: "mixed", title: "跳跳糖 · 四分与八分", beats: [0,1,1.5,2,3,4,4.5,5,6,7,7.5], length: 8),
        RhythmLesson(id: "dotted", title: "摇摇船 · 附点节奏", beats: [0,1.5,2,3.5,4,5.5,6,7.5], length: 8)
    ]
}
struct RhythmAttempt {
    let lesson: RhythmLesson
    let bpm: Double
    var errors: [Int: Double] = [:]
    var extras = 0
    private var lastHit = -Double.infinity
    init(lesson: RhythmLesson, bpm: Double) { self.lesson = lesson; self.bpm = bpm }
    var secondsPerBeat: Double { 60 / min(120, max(40, bpm)) }
    var tolerance: Double { min(0.14, secondsPerBeat * 0.20) }
    mutating func hit(at elapsed: Double) -> Double? {
        guard elapsed >= -tolerance, elapsed < lesson.length * secondsPerBeat, elapsed - lastHit >= 0.08 else { return nil }
        lastHit = elapsed
        let candidates = lesson.beats.indices.filter { errors[$0] == nil }
        guard let index = candidates.min(by: { abs(lesson.beats[$0] * secondsPerBeat - elapsed) < abs(lesson.beats[$1] * secondsPerBeat - elapsed) }), abs(lesson.beats[index] * secondsPerBeat - elapsed) <= secondsPerBeat * 0.42 else { extras += 1; return nil }
        let error = elapsed - lesson.beats[index] * secondsPerBeat
        errors[index] = error
        return error
    }
    var misses: Int { lesson.beats.count - errors.count }
    var early: Int { errors.values.filter { $0 < -tolerance }.count }
    var late: Int { errors.values.filter { $0 > tolerance }.count }
    var score: Int {
        let sum = errors.values.reduce(0.0) { $0 + max(0, 1 - abs($1) / (secondsPerBeat * 0.42)) }
        return Int((100 * sum / Double(max(1, lesson.beats.count + extras))).rounded())
    }
}
enum NoteClef: String, CaseIterable {
    case treble = "高音谱号", bass = "低音谱号", mixed = "高低音混合"
    var pool: [Int] {
        let range = self == .treble ? 60...84 : self == .bass ? 36...60 : 36...84
        return range.filter { [0,2,4,5,7,9,11].contains($0 % 12) }
    }
}
enum SpokenNote {
    static let names = ["Do", "Re", "Mi", "Fa", "Sol", "La", "Si"]
    static func index(for midi: Int) -> Int? { [0,2,4,5,7,9,11].firstIndex(of: midi % 12) }
    /// Accept one explicit note only; ambiguous multi-note utterances are never graded.
    static func parse(_ text: String) -> Int? {
        let aliases = [["do","哆","多","都"], ["re","来","莱","瑞"], ["mi","咪","米"], ["fa","发","法"], ["sol","so","索","嗦","唆"], ["la","拉","啦"], ["si","ti","西","希","稀"]]
        let cleaned = text.lowercased().filter { $0.isLetter }
        return aliases.firstIndex { $0.contains(cleaned) }
    }
}
struct TrainingRecord: Codable, Identifiable {
    var id = UUID()
    var date = Date()
    let title: String
    let score: Int
    let detail: String
}

struct ContinuousQuizProgress {
    init() {}
    private(set) var completed = 0
    private(set) var firstCorrect = 0
    private(set) var ended = false
    var score: Int { completed == 0 ? 0 : Int((100 * Double(firstCorrect) / Double(completed)).rounded()) }
    mutating func record(firstAttemptCorrect: Bool) {
        guard !ended else { return }
        completed += 1
        if firstAttemptCorrect { firstCorrect += 1 }
    }
    mutating func end() { ended = true }
    mutating func reset() { self = ContinuousQuizProgress() }
}

/// Transient detector for claps and percussive piano attacks; independent of musical pitch and score targets.
struct ClapOnsetDetector {
    private var floor = 0.001
    private var previousLevel = 0.0
    private var armed = true
    private var lastOnset = -Double.infinity
    init() {}
    mutating func process(_ samples: [Float], sampleRate: Double, startTime: Double) -> Double? {
        guard sampleRate.isFinite, sampleRate >= 8000, startTime.isFinite, !samples.isEmpty,
              samples.allSatisfy({ $0.isFinite }) else { return nil }
        let level = sqrt(samples.reduce(0.0) { $0 + Double($1 * $1) } / Double(samples.count))
        defer { previousLevel = level }
        if level < max(0.003, floor * 2) { floor = max(0.0003, floor * 0.95 + level * 0.05) }
        let threshold = max(0.006, floor * 4)
        if level < threshold * 0.65 { armed = true }
        guard armed, level >= threshold, level >= max(previousLevel * 1.7, floor * 4) else { return nil }
        let peak = samples.indices.max(by: { abs(samples[$0]) < abs(samples[$1]) }) ?? 0
        let onset = startTime + Double(peak) / sampleRate
        guard onset - lastOnset >= 0.14 else { return nil }
        armed = false; lastOnset = onset
        return onset
    }
}

struct RhythmTotals {
    private(set) var expected = 0
    private(set) var hits = 0
    private(set) var early = 0
    private(set) var late = 0
    private(set) var extras = 0
    private var quality = 0.0
    init() {}
    var misses: Int { max(0, expected - hits) }
    var score: Int { Int((100 * quality / Double(max(1, expected + extras))).rounded()) }
    mutating func add(_ attempt: RhythmAttempt, through elapsed: Double? = nil) {
        let indices = attempt.lesson.beats.indices.filter { index in
            elapsed == nil || attempt.lesson.beats[index] * attempt.secondsPerBeat <= elapsed! || attempt.errors[index] != nil
        }
        expected += indices.count; extras += attempt.extras
        for index in indices {
            guard let error = attempt.errors[index] else { continue }
            hits += 1
            if error < -attempt.tolerance { early += 1 }
            if error > attempt.tolerance { late += 1 }
            quality += max(0, 1 - abs(error) / (attempt.secondsPerBeat * 0.42))
        }
    }
}

struct RhythmNotationSymbol {
    let beat: Double
    let duration: Double
    let attackIndex: Int?
    var isRest: Bool { attackIndex == nil }
}
extension RhythmLesson {
    var notation: [RhythmNotationSymbol] {
        var symbols: [RhythmNotationSymbol] = []
        for (index, beat) in beats.enumerated() {
            let next = index + 1 < beats.count ? beats[index + 1] : length
            let duration = id == "rest" ? min(1, next - beat) : next - beat
            symbols.append(RhythmNotationSymbol(beat: beat, duration: duration, attackIndex: index))
            var cursor = beat + duration
            while cursor < next - 0.001 {
                let rest = min(1, next - cursor)
                symbols.append(RhythmNotationSymbol(beat: cursor, duration: rest, attackIndex: nil))
                cursor += rest
            }
        }
        return symbols
    }
}

struct RhythmIdleStop {
    let start: Double
    private(set) var lastInput: Double?
    init(start: Double) { self.start = start }
    mutating func record(at time: Double) {
        guard time >= start else { return }
        lastInput = max(lastInput ?? start, time)
    }
    func expired(at time: Double) -> Bool { time >= start && time - (lastInput ?? start) >= 2 }
}
struct RhythmInputGate {
    private var lastAccepted = -Double.infinity
    init() {}
    mutating func accept(at time: Double) -> Bool {
        guard time.isFinite, time - lastAccepted >= 0.12 else { return false }
        lastAccepted = time; return true
    }
}
