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
    // Recognition returns ordinary Chinese homophones, not musical symbols.
    static let aliases = [
        ["do","doe","哆","多","都","朵","躲","豆","兜"],
        ["re","ray","来","莱","瑞","蕊","锐","睿","雷"],
        ["mi","me","咪","米","蜜","迷","密","眯"],
        ["fa","发","法","罚","乏","伐"],
        ["sol","so","索","嗦","唆","梭","搜","嗖","锁","所","缩"],
        ["la","拉","啦","蜡","腊","辣"],
        ["si","ti","西","希","稀","溪","吸","锡","丝","斯","思","司","嘶"]
    ]
    static var recognitionHints: [String] { names + aliases.flatMap { $0 } }
    /// No target-dependent guessing: require one standalone note, optionally in an explicit answer phrase.
    static func parse(_ text: String) -> Int? {
        var cleaned = text.lowercased().filter { $0.isLetter }
        if let exact = aliases.firstIndex(where: { $0.contains(cleaned) }) { return exact }
        let prefixes = ["我说的是", "这个音是", "音符是", "唱名是", "音名是", "答案是", "这个是", "这是", "音名", "答案", "是"]
        if let prefix = prefixes.first(where: { cleaned.hasPrefix($0) }) { cleaned.removeFirst(prefix.count) }
        let suffixes = ["这个音", "的音", "音", "呀", "啊", "呢"]
        if let suffix = suffixes.first(where: { cleaned.hasSuffix($0) }) { cleaned.removeLast(suffix.count) }
        if let exact = aliases.firstIndex(where: { $0.contains(cleaned) }) { return exact }
        // The recognizer may repeat a held syllable, e.g. 咪咪. Distinct notes remain ambiguous.
        for (index, forms) in aliases.enumerated() {
            if forms.contains(where: { cleaned == $0 + $0 || cleaned == $0 + $0 + $0 }) { return index }
        }
        return nil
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


// Learning stages are an app practice rule, not a diagnostic measure of reading ability.
enum NoteStudyStage: Int, CaseIterable, Codable, Identifiable {
    case trebleThree, trebleFive, trebleSeven, bassThree, bassFive, bassSeven, mixed, phraseTwo, phraseThree
    case trebleTwoOctaves, bassTwoOctaves, mixedTwoOctaves
    var id: Int { rawValue }
    var title: String {
        ["高音 · 3个音", "高音 · 5个音", "高音 · 7个音", "低音 · 3个音", "低音 · 5个音", "低音 · 7个音", "高低音混合", "两个音乐句", "三个音乐句", "高音 · 两个八度", "低音 · 两个八度", "混合 · 两个八度"][rawValue]
    }
    var phraseLength: Int { self == .phraseThree ? 3 : self == .phraseTwo ? 2 : 1 }
    var pool: [StudyNote] {
        let naturals = [0,2,4,5,7,9,11]
        if rawValue >= NoteStudyStage.trebleTwoOctaves.rawValue {
            let high = (60...84).filter { naturals.contains($0 % 12) }.map { StudyNote(midi: $0, bass: false) }
            let low = (36...60).filter { naturals.contains($0 % 12) }.map { StudyNote(midi: $0, bass: true) }
            if self == .trebleTwoOctaves { return high }
            if self == .bassTwoOctaves { return low }
            return high + low
        }
        let count = [3,5,7,3,5,7,7,7,7][rawValue]
        let high = naturals.prefix(count).map { StudyNote(midi: 60 + $0, bass: false) }
        let low = naturals.prefix(count).map { StudyNote(midi: 48 + $0, bass: true) }
        if rawValue < 3 { return high }
        if rawValue < 6 { return low }
        return high + low
    }
    var hint: String {
        if rawValue < 3 { return "高音谱表：中央 Do 在下加一线上，Re 在它上方的间里，Mi 在第一线上。" }
        if rawValue < 6 { return "低音谱表：Do 在第二间，Re 在第三线，Mi 在第三间。" }
        return "先看谱号，再找位置。高音谱表第二线是 Sol；低音谱表第四线是 Fa。"
    }
}
struct StudyNote: Codable, Equatable, Hashable {
    let midi: Int
    let bass: Bool
    var key: String { "\(bass ? "b" : "t"):\(midi)" }
}
struct StudyQuestion {
    let notes: [StudyNote]
    let review: Bool
}
struct NoteStudyProgress: Codable {
    struct Skill: Codable {
        var streak = 0
        var seen = 0
        var due: Int?
    }
    private(set) var stage: NoteStudyStage = .trebleThree
    private(set) var skills: [String: Skill] = [:]
    private(set) var recent: [Bool] = []
    private(set) var completed = 0
    private(set) var strongestStage = 0
    private func key(_ note: StudyNote) -> String { "\(stage.rawValue):" + note.key }
    func streak(for note: StudyNote) -> Int { skills[key(note)]?.streak ?? 0 }
    var mastered: Int { stage.pool.filter { streak(for: $0) >= 3 }.count }
    var ready: Bool {
        recent.count >= 12 && recent.filter { $0 }.count >= 11 && mastered == stage.pool.count
    }
    mutating func select(_ stage: NoteStudyStage) {
        self.stage = stage; recent = []
    }
    mutating func markMistake(_ note: StudyNote) {
        let id = key(note)
        var skill = skills[id] ?? Skill()
        skill.streak = 0
        if skill.due == nil { skill.due = completed + 3 }
        skills[id] = skill
    }
    mutating func record(_ note: StudyNote, firstAttempt: Bool) {
        let id = key(note)
        var skill = skills[id] ?? Skill()
        skill.seen += 1
        skill.streak = firstAttempt ? skill.streak + 1 : 0
        if firstAttempt { skill.due = nil }
        else if skill.due == nil { skill.due = completed + 3 }
        skills[id] = skill
        recent.append(firstAttempt); recent = Array(recent.suffix(12))
    }
    mutating func finishQuestion() { completed += 1 }
    func question(previous: StudyNote?, choice: Int = Int.random(in: 0..<10000)) -> StudyQuestion {
        let pool = stage.pool
        let due = pool.filter { (skills[key($0)]?.due ?? Int.max) <= completed }
        var candidates = due.isEmpty ? pool.filter {
            $0 != previous && (skills[key($0)]?.due == nil)
        } : due
        if candidates.isEmpty { candidates = pool }
        // Prefer less secure positions; within that group, balance exposure.
        let weakest = candidates.map { min(3, streak(for: $0)) }.min() ?? 0
        candidates = candidates.filter { min(3, streak(for: $0)) == weakest }
        let leastSeen = candidates.map { skills[key($0)]?.seen ?? 0 }.min() ?? 0
        candidates = candidates.filter { (skills[key($0)]?.seen ?? 0) == leastSeen }
        let first = candidates[abs(choice % candidates.count)]
        var notes = [first]
        if stage.phraseLength > 1 {
            let staff = pool.filter { $0.bass == first.bass }.sorted { $0.midi < $1.midi }
            var index = staff.firstIndex(of: first) ?? 0
            let ascending = choice % 2 == 0
            for _ in 1..<stage.phraseLength {
                let step = ascending ? 1 : -1
                let proposed = index + step
                index = staff.indices.contains(proposed) ? proposed : index - step
                notes.append(staff[index])
            }
        }
        return StudyQuestion(notes: notes, review: !due.isEmpty)
    }
}


struct SpokenAnswerResult {
    let text: String
    let noteIndex: Int?
    let expectedIndex: Int?
    init(text: String, expectedMidi: Int) {
        self.text = text; noteIndex = SpokenNote.parse(text); expectedIndex = SpokenNote.index(for: expectedMidi)
    }
    var correct: Bool? { noteIndex.map { $0 == expectedIndex } }
    var message: String {
        guard let noteIndex else { return "没有认清音名，未判对错，请再说一次。" }
        return "识别为 " + SpokenNote.names[noteIndex] + (correct == true ? " · 答对啦 🌸" : " · 还没答对，再试一次")
    }
}


struct ReadingQuestionClock {
    private var started: Double?
    private var accumulated = 0.0
    mutating func begin(at time: Double) { accumulated = 0; started = time }
    mutating func pause(at time: Double) {
        if let started { accumulated += max(0, time - started) }
        started = nil
    }
    mutating func resume(at time: Double) { if started == nil { started = time } }
    func elapsed(at time: Double) -> Double { accumulated + (started.map { max(0, time - $0) } ?? 0) }
}

struct NoteReadingMetrics {
    private(set) var notes = 0
    private(set) var firstCorrect = 0
    private(set) var seconds = 0.0
    private(set) var completedNotes = 0
    var accuracy: Int? { notes == 0 ? nil : Int((Double(firstCorrect) / Double(notes) * 100).rounded()) }
    var averageSeconds: Double? { completedNotes == 0 ? nil : seconds / Double(completedNotes) }
    mutating func firstAttempt(correct: Bool) { notes += 1; if correct { firstCorrect += 1 } }
    mutating func complete(seconds: Double) {
        completedNotes += 1
        self.seconds += seconds.isFinite ? max(0, seconds) : 0
    }
    var award: String {
        guard notes >= 6 else { return "🌱 小芽正在积累" }
        if (accuracy ?? 0) >= 90 { return (averageSeconds ?? 100) <= 5 ? "🌟 稳准小明星" : "🌷 细心识谱星" }
        return (accuracy ?? 0) >= 70 ? "🎹 成长小琴童" : "🐰 勇敢练习星"
    }
    var accuracyComment: String {
        guard notes > 0 else { return "先认准，再慢慢变熟练。" }
        if (accuracy ?? 0) >= 90 { return "认得很稳，保持这份细心！" }
        return "看看线和间，易错的位置会再陪你练。"
    }
    var paceComment: String {
        guard notes >= 6, (accuracy ?? 0) >= 85 else { return "先把音认准，不着急比速度。" }
        let average = averageSeconds ?? 0
        return average <= 3 ? "读谱很流畅！" : average <= 6 ? "从容读谱，做得很好。" : "慢慢认清也很好，熟悉后会更顺手。"
    }
}
