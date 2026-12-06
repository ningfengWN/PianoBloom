import Foundation

enum PracticeHands: String, CaseIterable, Codable { case right = "右手", left = "左手", both = "双手" }
enum PlayStyle: String, CaseIterable { case follow = "跟谱练习", rhythm = "节奏挑战" }
enum PracticeMode: String, CaseIterable {
    case performance = "演奏", flow = "心流"
    var style: PlayStyle { self == .performance ? .follow : .rhythm }
    var waitsForCorrect: Bool { self == .performance }
    var instruction: String {
        self == .performance ? "纠错练习：弹错停在当前音符，弹对后自动继续。" : "连贯弹奏：不中断，结束后汇总错漏音、节奏和卡顿。"
    }
}

struct ScoreEvent: Equatable {
    let beat: Double
    let duration: Double
    let right: [Int]
    let left: [Int]
    var noteDurations: [Int: Double] = [:]
    func duration(for note: Int) -> Double { noteDurations[note] ?? duration }
    func notationDuration(lower: Bool) -> Double {
        (lower ? left : right).map { duration(for: $0) }.min() ?? duration
    }
    func pitches(_ hands: PracticeHands) -> Set<Int> {
        Set(hands == .right ? right : hands == .left ? left : right + left)
    }
}

struct PianoScore: Identifiable {
    let id: String
    let title: String
    let detail: String
    let beatsPerBar: Int
    let events: [ScoreEvent]
    var isHanon: Bool { id.hasPrefix("hanon-") }
    var length: Double { (events.last.map { $0.beat + $0.duration }) ?? 0 }
    func excerpt(_ bar: Int?) -> PianoScore {
        guard let bar else { return self }
        let start = Double(bar * beatsPerBar)
        let selected = events.filter { $0.beat >= start && $0.beat < start + Double(beatsPerBar * 2) }
        return PianoScore(id: id, title: title, detail: "第 \(bar + 1)–\(bar + 2) 小节", beatsPerBar: beatsPerBar,
                          events: selected.map { ScoreEvent(beat: $0.beat - start, duration: $0.duration, right: $0.right, left: $0.left, noteDurations: $0.noteDurations) })
    }
    static let all: [PianoScore] = starters + HanonScores.all + [innocence, innocenceRepeated]
    static let starters: [PianoScore] = [
        PianoScore(id: "star", title: "小星星", detail: "双手启蒙改编 · 一起摘星星", beatsPerBar: 4, events: melody(
            [60,60,67,67,69,69,67,65,65,64,64,62,62,60,67,67,65,65,64,64,62,67,67,65,65,64,64,62,60,60,67,67,69,69,67,65,65,64,64,62,62,60],
            longAt: [6,13,20,27,34,41], bass: [48,53,48,55,48,55,48,55,48,53,48,55])),
        PianoScore(id: "ode", title: "欢乐颂", detail: "双手启蒙改编 · 小小音乐会", beatsPerBar: 4, events: melody(
            [64,64,65,67,67,65,64,62,60,60,62,64,64,62,62], longAt: [14], bass: [48,55,48,55])),
        PianoScore(id: "scale", title: "彩虹音阶", detail: "C 大调 · 双手相隔一个八度", beatsPerBar: 4,
                   events: [60,62,64,65,67,69,71,72,71,69,67,65,64,62,60].enumerated().map {
                       ScoreEvent(beat: Double($0.offset), duration: $0.offset == 14 ? 2 : 1, right: [$0.element], left: [$0.element - 12])
                   })
    ]
    private static func melody(_ notes: [Int], longAt: Set<Int>, bass: [Int]) -> [ScoreEvent] {
        var beat = 0.0
        return notes.enumerated().map { index, note in
            let duration = longAt.contains(index) ? 2.0 : 1.0
            defer { beat += duration }
            // One lower note per melody onset keeps both hands visible and individually testable.
            return ScoreEvent(beat: beat, duration: duration, right: [note], left: [bass[min(bass.count - 1, Int(beat) / 4)]])
        }
    }
}

/// Maps a practiced two-bar excerpt onto the complete, scrollable score.
/// Judgments remain local to the attempt; rendering never changes scoring scope.
struct ScoreDisplayMap {
    let indices: [Int]
    let beatOffset: Double
    init(score: PianoScore, sectionBar: Int?) {
        let offset = Double(sectionBar ?? 0) * Double(score.beatsPerBar)
        beatOffset = offset
        indices = score.events.indices.filter { index in
            sectionBar == nil || (score.events[index].beat >= offset && score.events[index].beat < offset + Double(score.beatsPerBar * 2))
        }
    }
    func globalIndex(_ localIndex: Int) -> Int? {
        indices.indices.contains(localIndex) ? indices[localIndex] : nil
    }
    func judgments(_ local: [Int: EventJudgment]) -> [Int: EventJudgment] {
        Dictionary(uniqueKeysWithValues: local.compactMap { index, value in globalIndex(index).map { ($0, value) } })
    }
    func positions(_ local: Set<Int>) -> Set<Int> { Set(local.compactMap(globalIndex)) }
}

/// Row boundaries follow measures, independent of the number or duration of notes.
struct ScoreRowLayout {
    struct Row {
        let bars: Range<Int>
        let events: Range<Int>
    }
    let rows: [Row]
    init(score: PianoScore) {
        let totalBars = Int(ceil(score.length / Double(score.beatsPerBar)))
        var result: [Row] = []
        var index = 0
        for firstBar in stride(from: 0, to: totalBars, by: 3) {
            let lastBar = min(totalBars, firstBar + 3)
            let start = index
            while index < score.events.count, score.events[index].beat < Double(lastBar * score.beatsPerBar) { index += 1 }
            result.append(Row(bars: firstBar..<lastBar, events: start..<index))
        }
        rows = result
    }
    func row(forEvent index: Int) -> Int {
        rows.firstIndex(where: { $0.events.contains(index) }) ?? max(0, rows.count - 1)
    }
}

enum NoteGrade: String { case perfect, early, late, wrong, missed }
struct EventJudgment {
    let grade: NoteGrade
    let error: Double?
    let heard: Set<Int>
}

/// Review classifications are derived from judgments, never from UI frame rate.
/// A silent run is only a hesitation candidate after >=2 attacks spanning >=1 beat.
/// These flags change annotation colors, not the original pitch/rhythm grades.
struct FlowReview {
    let stalledPositions: Set<Int>
    let denseErrorPositions: Set<Int>
    let stallSections: Int
    let denseErrorSections: Int
    init(score: PianoScore, judgments: [Int: EventJudgment]) {
        let silent = Self.runs(score: score, judgments: judgments, grade: .missed).filter { run in
            run.count >= 2 && run.reduce(0.0) { $0 + score.events[$1].duration } >= 1
        }
        let wrong = Self.runs(score: score, judgments: judgments, grade: .wrong).filter { $0.count >= 3 }
        stalledPositions = Set(silent.flatMap { $0 })
        denseErrorPositions = Set(wrong.flatMap { $0 })
        stallSections = silent.count; denseErrorSections = wrong.count
    }
    var grayPositions: Set<Int> { stalledPositions.union(denseErrorPositions) }
    private static func runs(score: PianoScore, judgments: [Int: EventJudgment], grade: NoteGrade) -> [[Int]] {
        var result: [[Int]] = [], current: [Int] = []
        for index in score.events.indices {
            if judgments[index]?.grade == grade { current.append(index) }
            else if !current.isEmpty { result.append(current); current = [] }
        }
        if !current.isEmpty { result.append(current) }
        return result
    }
}

/// Uses an absolute beat grid: late notes never move the grid or improve future scores.
/// Pause shifts its epoch; count-in and the final note's duration are part of the session.
struct Performance {
    let score: PianoScore
    let hands: PracticeHands
    let style: PlayStyle
    let bpm: Double
    let waitForCorrect: Bool
    let adaptiveFlow: Bool
    private var flowCursor = 0
    private var phaseOffset = 0.0
    private var recovery: (index: Int, time: Double)?
    private(set) var judgments: [Int: EventJudgment] = [:]
    private(set) var position = 0
    private(set) var epoch: Double?
    private(set) var pauseTime: Double?
    private(set) var mistakes = 0
    private(set) var mistakePositions = Set<Int>()
    private(set) var finished = false
    private var pending: Set<Int> = []
    private var pendingTime: Double?
    private var suppressUntil = -Double.infinity
    var secondsPerBeat: Double { 60 / bpm }
    // At slow tempos a sixteenth note still has its own nonoverlapping window.
    var window: Double {
        let spacing = score.events.dropFirst().enumerated().map { $0.element.beat - score.events[$0.offset].beat }.filter { $0 > 0 }.min() ?? 1
        return min(0.23, spacing * secondsPerBeat * 0.48)
    }
    var correctCount: Int { judgments.values.filter { $0.grade != .wrong && $0.grade != .missed }.count }
    var missedCount: Int { judgments.values.filter { $0.grade == .missed }.count }
    var earlyCount: Int { judgments.values.filter { $0.grade == .early }.count }
    var lateCount: Int { judgments.values.filter { $0.grade == .late }.count }
    var pitchScore: Int {
        let pendingMistakes = waitForCorrect ? mistakePositions.filter { judgments[$0] == nil }.count : 0
        let denominator = finished ? score.events.filter { !$0.pitches(hands).isEmpty }.count : judgments.count + pendingMistakes
        let correctedMistakes = mistakePositions.filter { judgments[$0] != nil }.count
        let firstTryCorrect = (waitForCorrect || adaptiveFlow) ? max(0, correctCount - correctedMistakes) : correctCount
        return Int((100 * Double(firstTryCorrect) / Double(max(1, denominator))).rounded())
    }
    var rhythmScore: Int? {
        guard style == .rhythm, !judgments.isEmpty else { return nil }
        let sum = judgments.values.reduce(0.0) { value, judgment in
            guard let error = judgment.error, judgment.grade != .wrong && judgment.grade != .missed else { return value }
            return value + max(0, 1 - abs(error) / window)
        }
        let denominator = finished ? score.events.filter { !$0.pitches(hands).isEmpty }.count : judgments.count
        return Int((100 * sum / Double(max(1, denominator))).rounded())
    }
    init(score: PianoScore, hands: PracticeHands, style: PlayStyle, bpm: Double, waitForCorrect: Bool = false, adaptiveFlow: Bool = false) {
        self.score = score; self.hands = hands; self.style = style; self.bpm = min(160, max(20, bpm))
        self.waitForCorrect = waitForCorrect && style == .follow
        self.adaptiveFlow = adaptiveFlow && style == .rhythm
    }
    mutating func start(at time: Double) {
        if let pauseTime, let epoch { self.epoch = epoch + time - pauseTime; self.pauseTime = nil }
        else if epoch == nil { epoch = time + Double(score.beatsPerBar) * secondsPerBeat }
        pending = []; pendingTime = nil; suppressUntil = -Double.infinity; recovery = nil
        if style == .follow { skipSilentStaff() }
    }
    private mutating func skipSilentStaff() {
        while position < score.events.count, score.events[position].pitches(hands).isEmpty { position += 1 }
        if position == score.events.count { finished = true }
    }
    mutating func pause(at time: Double) {
        guard epoch != nil, pauseTime == nil else { return }
        pauseTime = time; pending = []; pendingTime = nil
    }
    func beat(at time: Double) -> Double { ((pauseTime ?? time) - (epoch ?? time) - phaseOffset) / secondsPerBeat }
    func expectedTime(_ index: Int) -> Double { (epoch ?? 0) + score.events[index].beat * secondsPerBeat + phaseOffset }
    mutating func tick(at time: Double) {
        guard style == .rhythm, epoch != nil, pauseTime == nil, !finished else { return }
        while position < score.events.count, time > expectedTime(position) + window {
            if !score.events[position].pitches(hands).isEmpty && judgments[position] == nil { judgments[position] = EventJudgment(grade: .missed, error: nil, heard: []) }
            position += 1; pending = []; pendingTime = nil
        }
        if position == score.events.count, time >= (epoch ?? time) + score.length * secondsPerBeat + phaseOffset {
            if !adaptiveFlow || flowCursor >= score.events.count || time > (epoch ?? time) + score.length * secondsPerBeat + phaseOffset + 30 { finished = true }
        }
    }
    @discardableResult mutating func play(_ notes: Set<Int>, at time: Double, groupingWindow: Double = 0.09) -> NoteGrade? {
        guard !finished, pauseTime == nil, let epoch, !notes.isEmpty else { return nil }
        if adaptiveFlow { return playAligned(notes, at: time, groupingWindow: groupingWindow) }
        if style == .rhythm { tick(at: time); if time < epoch - window { return nil } }
        else if time < epoch { return nil }
        guard position < score.events.count, time >= suppressUntil else { return nil }
        let target = score.events[position].pitches(hands)
        guard !target.isEmpty else { return nil }
        let error = time - expectedTime(position)
        if style == .rhythm && error < -window { return nil }
        if let pendingTime, time - pendingTime > groupingWindow { pending = []; self.pendingTime = nil }
        if pendingTime == nil { pendingTime = time }
        pending.formUnion(notes)
        if !pending.isSubset(of: target) {
            mistakePositions.insert(position)
            mistakes += 1
            let heard = pending
            pending = []; pendingTime = nil
            // Other packets from the same chord are ignored in both modes.
            suppressUntil = time + max(0, min(groupingWindow, window))
            if waitForCorrect { return .wrong }
            judgments[position] = EventJudgment(grade: .wrong, error: style == .rhythm ? error : nil, heard: heard)
            position += 1
            if style == .follow { skipSilentStaff() }
            return .wrong
        }
        guard pending == target else { return nil } // One hand alone never passes a two-hand event.
        let onsetError = (pendingTime ?? time) - expectedTime(position)
        let grade: NoteGrade = style == .follow || abs(onsetError) <= window * 0.3 ? .perfect : (onsetError < 0 ? .early : .late)
        judgments[position] = EventJudgment(grade: grade, error: style == .rhythm ? onsetError : nil, heard: pending)
        pending = []; pendingTime = nil
        position += 1
        if style == .follow { skipSilentStaff() }
        return grade
    }
    // Keep a score cursor separate from the clock. Two consecutive onsets are required to skip ahead.
    private mutating func playAligned(_ notes: Set<Int>, at time: Double, groupingWindow: Double) -> NoteGrade? {
        guard time >= (epoch ?? time), time >= suppressUntil else { return nil }
        while flowCursor < score.events.count && score.events[flowCursor].pitches(hands).isEmpty { flowCursor += 1 }
        guard flowCursor < score.events.count else { return nil }
        if let pendingTime, time - pendingTime > groupingWindow { pending = []; self.pendingTime = nil }
        if pendingTime == nil { pendingTime = time }
        pending.formUnion(notes)
        let target = score.events[flowCursor].pitches(hands)
        if pending.isSubset(of: target) {
            guard pending == target else { return nil }
            recovery = nil
            let grade = commitAligned(flowCursor, at: pendingTime ?? time)
            pending = []; pendingTime = nil
            return grade
        }
        let heard = pending; pending = []; pendingTime = nil
        if let candidate = recovery {
            let next = ((candidate.index + 1)..<score.events.count).first { !score.events[$0].pitches(hands).isEmpty }
            if let next, time > candidate.time + groupingWindow, time - candidate.time < 8, score.events[next].pitches(hands) == heard {
                for skipped in flowCursor..<candidate.index where !score.events[skipped].pitches(hands).isEmpty {
                    if judgments[skipped] == nil { judgments[skipped] = EventJudgment(grade: .missed, error: nil, heard: []) }
                }
                _ = commitAligned(candidate.index, at: candidate.time)
                recovery = nil
                return commitAligned(next, at: time)
            }
        }
        let limit = min(score.events.count, flowCursor + 5)
        if let next = ((flowCursor + 1)..<limit).first(where: { score.events[$0].pitches(hands) == heard }) {
            recovery = (next, time)
            return nil
        }
        recovery = nil
        mistakePositions.insert(flowCursor); mistakes += 1
        judgments[flowCursor] = EventJudgment(grade: .wrong, error: time - expectedTime(flowCursor), heard: heard)
        suppressUntil = time + groupingWindow
        return .wrong
    }
    private mutating func commitAligned(_ index: Int, at time: Double) -> NoteGrade {
        let error = time - expectedTime(index)
        let grade: NoteGrade = abs(error) <= window * 0.3 ? .perfect : error < 0 ? .early : .late
        judgments[index] = EventJudgment(grade: grade, error: error, heard: score.events[index].pitches(hands))
        // Correct the position clock after recording the timing error, so pauses still lower the rhythm score.
        phaseOffset += error
        flowCursor = index + 1; position = flowCursor
        return grade
    }

}

/// Byte-stream parser shared by all CoreMIDI packets for one source.
/// Handles running status, realtime interleaving, sysex, note-off and velocity zero.
struct MIDIByteParser {
    private var status: UInt8 = 0
    private var data: [UInt8] = []
    private var sysex = false
    mutating func feed(_ bytes: [UInt8]) -> [(note: Int, on: Bool)] {
        var events: [(Int, Bool)] = []
        for byte in bytes {
            if byte >= 0xF8 { continue }
            if byte == 0xF0 { sysex = true; status = 0; data = []; continue }
            if byte == 0xF7 { sysex = false; continue }
            if sysex { continue }
            if byte & 0x80 != 0 { status = byte < 0xF0 ? byte : 0; data = []; continue }
            guard status != 0 else { continue }
            data.append(byte)
            let length = (status & 0xF0 == 0xC0 || status & 0xF0 == 0xD0) ? 1 : 2
            if data.count == length {
                let command = status & 0xF0
                if command == 0x90 || command == 0x80 { events.append((Int(data[0]), command == 0x90 && data[1] > 0)) }
                data = []
            }
        }
        return events
    }
}

// A serializable learning path. Unlocks depend on completed attempts, never elapsed app time.
enum GuidedStage: String, Codable, CaseIterable {
    case right, left, both, flow, concert, finished
    var title: String {
        switch self {
        case .right: return "右手小段"
        case .left: return "左手小段"
        case .both: return "双手合练"
        case .flow: return "节奏挑战"
        case .concert: return "小小演奏家"
        case .finished: return "整曲完成"
        }
    }
    var hands: PracticeHands { self == .right ? .right : self == .left ? .left : .both }
    var style: PlayStyle { self == .flow ? .rhythm : .follow }
    var instruction: String {
        switch self {
        case .right: return "先听一遍，再用右手弹亮起来的音符。"
        case .left: return "轮到左手啦，右手休息一下。"
        case .both: return "两只手一起试试。音符分达到 70 分，或完整练习 3 遍，进入节奏挑战。"
        case .flow: return "跟着固定拍子弹，音符和节奏都达到 90 分，或完整练习 3 遍，进入演奏。"
        case .concert: return "弹错会停在当前音符，看看提示，弹对后继续。"
        case .finished: return "每个小乐段，都开出一朵花！"
        }
    }
}
struct GuidedJourney: Codable, Equatable {
    var phrase = 0
    var stage: GuidedStage = .right
    var attempts = 0
    var wholeSong = false
    var complete: Bool { stage == .finished }
    mutating func chooseHand(_ hands: PracticeHands) {
        stage = hands == .right ? .right : hands == .left ? .left : .both
        attempts = 0
    }
    mutating func record(pitch: Int, rhythm: Int?, phraseCount: Int) {
        guard !complete else { return }
        attempts += 1
        switch stage {
        case .right: stage = .left; attempts = 0
        case .left: stage = .both; attempts = 0
        case .both:
            if pitch >= 70 || attempts >= 3 { stage = .flow; attempts = 0 }
        case .flow:
            if (pitch >= 90 && (rhythm ?? 0) >= 90) || attempts >= 3 { stage = .concert; attempts = 0 }
        case .concert:
            guard pitch >= 90 || attempts >= 3 else { return }
            attempts = 0
            if wholeSong { stage = .finished }
            else if phrase + 1 < max(1, phraseCount) { phrase += 1; stage = .right }
            else { wholeSong = true }
        case .finished: break
        }
    }
}

// Mutopia-2013/01/12-214, Bas Wassink / Collection Litolff, public domain.
// Noctave CC0 MusicXML verified against all 215 Mutopia MIDI attacks before expanding repeats.
// Individual note durations preserve sustained accompaniment beneath the moving right hand.
extension PianoScore {
    static let innocenceRepeated = PianoScore(id: "exam-innocence-op100-5-repeat", title: "天真烂漫（按原谱反复）", detail: "布格缪勒 Op.100 No.5 · 二级B组 · 公开版 · 反复展开32小节", beatsPerBar: 3, events: [
            ScoreEvent(beat: 0, duration: 0.25, right: [81], left: [53, 57, 60], noteDurations: [53: 3.0, 57: 3.0, 60: 3.0, 81: 0.25]),
            ScoreEvent(beat: 0.25, duration: 0.25, right: [79], left: [], noteDurations: [79: 0.25]),
            ScoreEvent(beat: 0.5, duration: 0.25, right: [77], left: [], noteDurations: [77: 0.25]),
            ScoreEvent(beat: 0.75, duration: 0.25, right: [76], left: [], noteDurations: [76: 0.25]),
            ScoreEvent(beat: 1.0, duration: 0.25, right: [77], left: [], noteDurations: [77: 0.25]),
            ScoreEvent(beat: 1.25, duration: 0.25, right: [76], left: [], noteDurations: [76: 0.25]),
            ScoreEvent(beat: 1.5, duration: 0.25, right: [74], left: [], noteDurations: [74: 0.25]),
            ScoreEvent(beat: 1.75, duration: 0.25, right: [72], left: [], noteDurations: [72: 0.25]),
            ScoreEvent(beat: 2.0, duration: 0.25, right: [74], left: [], noteDurations: [74: 0.25]),
            ScoreEvent(beat: 2.25, duration: 0.25, right: [72], left: [], noteDurations: [72: 0.25]),
            ScoreEvent(beat: 2.5, duration: 0.25, right: [70], left: [], noteDurations: [70: 0.25]),
            ScoreEvent(beat: 2.75, duration: 0.25, right: [69], left: [], noteDurations: [69: 0.25]),
            ScoreEvent(beat: 3, duration: 0.5, right: [72], left: [53, 55, 62], noteDurations: [53: 1.0, 55: 1.0, 62: 1.0, 72: 0.5]),
            ScoreEvent(beat: 3.5, duration: 0.5, right: [70], left: [], noteDurations: [70: 0.5]),
            ScoreEvent(beat: 4.0, duration: 1.0, right: [70], left: [53, 55, 62], noteDurations: [53: 1.0, 55: 1.0, 62: 1.0, 70: 1.0]),
            ScoreEvent(beat: 5.0, duration: 1.0, right: [], left: [53, 55, 62], noteDurations: [53: 1.0, 55: 1.0, 62: 1.0]),
            ScoreEvent(beat: 6, duration: 0.25, right: [79], left: [52, 58, 60], noteDurations: [52: 3.0, 58: 3.0, 60: 3.0, 79: 0.25]),
            ScoreEvent(beat: 6.25, duration: 0.25, right: [77], left: [], noteDurations: [77: 0.25]),
            ScoreEvent(beat: 6.5, duration: 0.25, right: [76], left: [], noteDurations: [76: 0.25]),
            ScoreEvent(beat: 6.75, duration: 0.25, right: [74], left: [], noteDurations: [74: 0.25]),
            ScoreEvent(beat: 7.0, duration: 0.25, right: [72], left: [], noteDurations: [72: 0.25]),
            ScoreEvent(beat: 7.25, duration: 0.25, right: [74], left: [], noteDurations: [74: 0.25]),
            ScoreEvent(beat: 7.5, duration: 0.25, right: [76], left: [], noteDurations: [76: 0.25]),
            ScoreEvent(beat: 7.75, duration: 0.25, right: [77], left: [], noteDurations: [77: 0.25]),
            ScoreEvent(beat: 8.0, duration: 0.25, right: [79], left: [], noteDurations: [79: 0.25]),
            ScoreEvent(beat: 8.25, duration: 0.25, right: [81], left: [], noteDurations: [81: 0.25]),
            ScoreEvent(beat: 8.5, duration: 0.25, right: [82], left: [], noteDurations: [82: 0.25]),
            ScoreEvent(beat: 8.75, duration: 0.25, right: [84], left: [], noteDurations: [84: 0.25]),
            ScoreEvent(beat: 9, duration: 0.5, right: [82], left: [53, 57, 60], noteDurations: [53: 1.0, 57: 1.0, 60: 1.0, 82: 0.5]),
            ScoreEvent(beat: 9.5, duration: 0.5, right: [81], left: [], noteDurations: [81: 0.5]),
            ScoreEvent(beat: 10.0, duration: 1.0, right: [81], left: [53, 57, 60], noteDurations: [53: 1.0, 57: 1.0, 60: 1.0, 81: 1.0]),
            ScoreEvent(beat: 11.0, duration: 1.0, right: [], left: [53, 57, 61], noteDurations: [53: 1.0, 57: 1.0, 61: 1.0]),
            ScoreEvent(beat: 12, duration: 0.25, right: [81], left: [53, 57, 62], noteDurations: [53: 2.0, 57: 2.0, 62: 2.0, 81: 0.25]),
            ScoreEvent(beat: 12.25, duration: 0.25, right: [79], left: [], noteDurations: [79: 0.25]),
            ScoreEvent(beat: 12.5, duration: 0.25, right: [77], left: [], noteDurations: [77: 0.25]),
            ScoreEvent(beat: 12.75, duration: 0.25, right: [76], left: [], noteDurations: [76: 0.25]),
            ScoreEvent(beat: 13.0, duration: 0.25, right: [77], left: [], noteDurations: [77: 0.25]),
            ScoreEvent(beat: 13.25, duration: 0.25, right: [76], left: [], noteDurations: [76: 0.25]),
            ScoreEvent(beat: 13.5, duration: 0.25, right: [74], left: [], noteDurations: [74: 0.25]),
            ScoreEvent(beat: 13.75, duration: 0.25, right: [73], left: [], noteDurations: [73: 0.25]),
            ScoreEvent(beat: 14.0, duration: 1.0, right: [74], left: [53, 57, 62], noteDurations: [53: 1.0, 57: 1.0, 62: 1.0, 74: 1.0]),
            ScoreEvent(beat: 15, duration: 0.25, right: [79], left: [55, 60, 64], noteDurations: [55: 2.0, 60: 2.0, 64: 2.0, 79: 0.25]),
            ScoreEvent(beat: 15.25, duration: 0.25, right: [77], left: [], noteDurations: [77: 0.25]),
            ScoreEvent(beat: 15.5, duration: 0.25, right: [76], left: [], noteDurations: [76: 0.25]),
            ScoreEvent(beat: 15.75, duration: 0.25, right: [74], left: [], noteDurations: [74: 0.25]),
            ScoreEvent(beat: 16.0, duration: 0.25, right: [76], left: [], noteDurations: [76: 0.25]),
            ScoreEvent(beat: 16.25, duration: 0.25, right: [74], left: [], noteDurations: [74: 0.25]),
            ScoreEvent(beat: 16.5, duration: 0.25, right: [72], left: [], noteDurations: [72: 0.25]),
            ScoreEvent(beat: 16.75, duration: 0.25, right: [71], left: [], noteDurations: [71: 0.25]),
            ScoreEvent(beat: 17.0, duration: 0.25, right: [72], left: [55, 60, 64], noteDurations: [55: 1.0, 60: 1.0, 64: 1.0, 72: 0.25]),
            ScoreEvent(beat: 17.25, duration: 0.25, right: [71], left: [], noteDurations: [71: 0.25]),
            ScoreEvent(beat: 17.5, duration: 0.25, right: [69], left: [], noteDurations: [69: 0.25]),
            ScoreEvent(beat: 17.75, duration: 0.25, right: [67], left: [], noteDurations: [67: 0.25]),
            ScoreEvent(beat: 18, duration: 0.5, right: [68], left: [55, 59, 65], noteDurations: [55: 1.0, 59: 1.0, 65: 1.0, 68: 0.5]),
            ScoreEvent(beat: 18.5, duration: 0.5, right: [67], left: [], noteDurations: [67: 0.5]),
            ScoreEvent(beat: 19.0, duration: 0.5, right: [69], left: [55, 59, 65], noteDurations: [55: 1.0, 59: 1.0, 65: 1.0, 69: 0.5]),
            ScoreEvent(beat: 19.5, duration: 0.5, right: [67], left: [], noteDurations: [67: 0.5]),
            ScoreEvent(beat: 20.0, duration: 0.5, right: [76], left: [55, 59, 65], noteDurations: [55: 1.0, 59: 1.0, 65: 1.0, 76: 0.5]),
            ScoreEvent(beat: 20.5, duration: 0.5, right: [74], left: [], noteDurations: [74: 0.5]),
            ScoreEvent(beat: 21, duration: 0.5, right: [72], left: [60, 64], noteDurations: [60: 0.5, 64: 0.5, 72: 1.0]),
            ScoreEvent(beat: 21.5, duration: 0.5, right: [], left: [60], noteDurations: [60: 0.5]),
            ScoreEvent(beat: 22.0, duration: 0.5, right: [], left: [59], noteDurations: [59: 0.5]),
            ScoreEvent(beat: 22.5, duration: 0.5, right: [], left: [60], noteDurations: [60: 0.5]),
            ScoreEvent(beat: 23.0, duration: 0.5, right: [], left: [58], noteDurations: [58: 0.5]),
            ScoreEvent(beat: 23.5, duration: 0.5, right: [], left: [55], noteDurations: [55: 0.5]),
            ScoreEvent(beat: 24, duration: 0.25, right: [81], left: [53, 57, 60], noteDurations: [53: 3.0, 57: 3.0, 60: 3.0, 81: 0.25]),
            ScoreEvent(beat: 24.25, duration: 0.25, right: [79], left: [], noteDurations: [79: 0.25]),
            ScoreEvent(beat: 24.5, duration: 0.25, right: [77], left: [], noteDurations: [77: 0.25]),
            ScoreEvent(beat: 24.75, duration: 0.25, right: [76], left: [], noteDurations: [76: 0.25]),
            ScoreEvent(beat: 25.0, duration: 0.25, right: [77], left: [], noteDurations: [77: 0.25]),
            ScoreEvent(beat: 25.25, duration: 0.25, right: [76], left: [], noteDurations: [76: 0.25]),
            ScoreEvent(beat: 25.5, duration: 0.25, right: [74], left: [], noteDurations: [74: 0.25]),
            ScoreEvent(beat: 25.75, duration: 0.25, right: [72], left: [], noteDurations: [72: 0.25]),
            ScoreEvent(beat: 26.0, duration: 0.25, right: [74], left: [], noteDurations: [74: 0.25]),
            ScoreEvent(beat: 26.25, duration: 0.25, right: [72], left: [], noteDurations: [72: 0.25]),
            ScoreEvent(beat: 26.5, duration: 0.25, right: [70], left: [], noteDurations: [70: 0.25]),
            ScoreEvent(beat: 26.75, duration: 0.25, right: [69], left: [], noteDurations: [69: 0.25]),
            ScoreEvent(beat: 27, duration: 0.5, right: [72], left: [53, 55, 62], noteDurations: [53: 1.0, 55: 1.0, 62: 1.0, 72: 0.5]),
            ScoreEvent(beat: 27.5, duration: 0.5, right: [70], left: [], noteDurations: [70: 0.5]),
            ScoreEvent(beat: 28.0, duration: 1.0, right: [70], left: [53, 55, 62], noteDurations: [53: 1.0, 55: 1.0, 62: 1.0, 70: 1.0]),
            ScoreEvent(beat: 29.0, duration: 1.0, right: [], left: [53, 55, 62], noteDurations: [53: 1.0, 55: 1.0, 62: 1.0]),
            ScoreEvent(beat: 30, duration: 0.25, right: [79], left: [52, 58, 60], noteDurations: [52: 3.0, 58: 3.0, 60: 3.0, 79: 0.25]),
            ScoreEvent(beat: 30.25, duration: 0.25, right: [77], left: [], noteDurations: [77: 0.25]),
            ScoreEvent(beat: 30.5, duration: 0.25, right: [76], left: [], noteDurations: [76: 0.25]),
            ScoreEvent(beat: 30.75, duration: 0.25, right: [74], left: [], noteDurations: [74: 0.25]),
            ScoreEvent(beat: 31.0, duration: 0.25, right: [72], left: [], noteDurations: [72: 0.25]),
            ScoreEvent(beat: 31.25, duration: 0.25, right: [74], left: [], noteDurations: [74: 0.25]),
            ScoreEvent(beat: 31.5, duration: 0.25, right: [76], left: [], noteDurations: [76: 0.25]),
            ScoreEvent(beat: 31.75, duration: 0.25, right: [77], left: [], noteDurations: [77: 0.25]),
            ScoreEvent(beat: 32.0, duration: 0.25, right: [79], left: [], noteDurations: [79: 0.25]),
            ScoreEvent(beat: 32.25, duration: 0.25, right: [81], left: [], noteDurations: [81: 0.25]),
            ScoreEvent(beat: 32.5, duration: 0.25, right: [82], left: [], noteDurations: [82: 0.25]),
            ScoreEvent(beat: 32.75, duration: 0.25, right: [84], left: [], noteDurations: [84: 0.25]),
            ScoreEvent(beat: 33, duration: 0.5, right: [82], left: [53, 57, 60], noteDurations: [53: 1.0, 57: 1.0, 60: 1.0, 82: 0.5]),
            ScoreEvent(beat: 33.5, duration: 0.5, right: [81], left: [], noteDurations: [81: 0.5]),
            ScoreEvent(beat: 34.0, duration: 1.0, right: [81], left: [53, 57, 60], noteDurations: [53: 1.0, 57: 1.0, 60: 1.0, 81: 1.0]),
            ScoreEvent(beat: 35.0, duration: 1.0, right: [], left: [53, 57, 61], noteDurations: [53: 1.0, 57: 1.0, 61: 1.0]),
            ScoreEvent(beat: 36, duration: 0.25, right: [81], left: [53, 57, 62], noteDurations: [53: 2.0, 57: 2.0, 62: 2.0, 81: 0.25]),
            ScoreEvent(beat: 36.25, duration: 0.25, right: [79], left: [], noteDurations: [79: 0.25]),
            ScoreEvent(beat: 36.5, duration: 0.25, right: [77], left: [], noteDurations: [77: 0.25]),
            ScoreEvent(beat: 36.75, duration: 0.25, right: [76], left: [], noteDurations: [76: 0.25]),
            ScoreEvent(beat: 37.0, duration: 0.25, right: [77], left: [], noteDurations: [77: 0.25]),
            ScoreEvent(beat: 37.25, duration: 0.25, right: [76], left: [], noteDurations: [76: 0.25]),
            ScoreEvent(beat: 37.5, duration: 0.25, right: [74], left: [], noteDurations: [74: 0.25]),
            ScoreEvent(beat: 37.75, duration: 0.25, right: [73], left: [], noteDurations: [73: 0.25]),
            ScoreEvent(beat: 38.0, duration: 1.0, right: [74], left: [53, 57, 62], noteDurations: [53: 1.0, 57: 1.0, 62: 1.0, 74: 1.0]),
            ScoreEvent(beat: 39, duration: 0.25, right: [79], left: [55, 60, 64], noteDurations: [55: 2.0, 60: 2.0, 64: 2.0, 79: 0.25]),
            ScoreEvent(beat: 39.25, duration: 0.25, right: [77], left: [], noteDurations: [77: 0.25]),
            ScoreEvent(beat: 39.5, duration: 0.25, right: [76], left: [], noteDurations: [76: 0.25]),
            ScoreEvent(beat: 39.75, duration: 0.25, right: [74], left: [], noteDurations: [74: 0.25]),
            ScoreEvent(beat: 40.0, duration: 0.25, right: [76], left: [], noteDurations: [76: 0.25]),
            ScoreEvent(beat: 40.25, duration: 0.25, right: [74], left: [], noteDurations: [74: 0.25]),
            ScoreEvent(beat: 40.5, duration: 0.25, right: [72], left: [], noteDurations: [72: 0.25]),
            ScoreEvent(beat: 40.75, duration: 0.25, right: [71], left: [], noteDurations: [71: 0.25]),
            ScoreEvent(beat: 41.0, duration: 0.25, right: [72], left: [55, 60, 64], noteDurations: [55: 1.0, 60: 1.0, 64: 1.0, 72: 0.25]),
            ScoreEvent(beat: 41.25, duration: 0.25, right: [71], left: [], noteDurations: [71: 0.25]),
            ScoreEvent(beat: 41.5, duration: 0.25, right: [69], left: [], noteDurations: [69: 0.25]),
            ScoreEvent(beat: 41.75, duration: 0.25, right: [67], left: [], noteDurations: [67: 0.25]),
            ScoreEvent(beat: 42, duration: 0.5, right: [68], left: [55, 59, 65], noteDurations: [55: 1.0, 59: 1.0, 65: 1.0, 68: 0.5]),
            ScoreEvent(beat: 42.5, duration: 0.5, right: [67], left: [], noteDurations: [67: 0.5]),
            ScoreEvent(beat: 43.0, duration: 0.5, right: [69], left: [55, 59, 65], noteDurations: [55: 1.0, 59: 1.0, 65: 1.0, 69: 0.5]),
            ScoreEvent(beat: 43.5, duration: 0.5, right: [67], left: [], noteDurations: [67: 0.5]),
            ScoreEvent(beat: 44.0, duration: 0.5, right: [76], left: [55, 59, 65], noteDurations: [55: 1.0, 59: 1.0, 65: 1.0, 76: 0.5]),
            ScoreEvent(beat: 44.5, duration: 0.5, right: [74], left: [], noteDurations: [74: 0.5]),
            ScoreEvent(beat: 45, duration: 0.5, right: [72], left: [60, 64], noteDurations: [60: 0.5, 64: 0.5, 72: 0.5]),
            ScoreEvent(beat: 45.5, duration: 0.5, right: [72], left: [], noteDurations: [72: 0.5]),
            ScoreEvent(beat: 46.0, duration: 0.5, right: [71], left: [], noteDurations: [71: 0.5]),
            ScoreEvent(beat: 46.5, duration: 0.5, right: [72], left: [], noteDurations: [72: 0.5]),
            ScoreEvent(beat: 47.0, duration: 0.5, right: [74], left: [], noteDurations: [74: 0.5]),
            ScoreEvent(beat: 47.5, duration: 0.5, right: [72], left: [], noteDurations: [72: 0.5]),
            ScoreEvent(beat: 48, duration: 0.5, right: [72], left: [58], noteDurations: [58: 0.5, 72: 0.5]),
            ScoreEvent(beat: 48.5, duration: 0.25, right: [72], left: [60], noteDurations: [60: 0.5, 72: 0.25]),
            ScoreEvent(beat: 48.75, duration: 0.25, right: [74], left: [], noteDurations: [74: 0.25]),
            ScoreEvent(beat: 49.0, duration: 0.5, right: [76], left: [58], noteDurations: [58: 0.5, 76: 0.5]),
            ScoreEvent(beat: 49.5, duration: 0.25, right: [76], left: [60], noteDurations: [60: 0.5, 76: 0.25]),
            ScoreEvent(beat: 49.75, duration: 0.25, right: [77], left: [], noteDurations: [77: 0.25]),
            ScoreEvent(beat: 50.0, duration: 0.5, right: [79], left: [58], noteDurations: [58: 0.5, 79: 1.0]),
            ScoreEvent(beat: 50.5, duration: 0.5, right: [], left: [60], noteDurations: [60: 0.5]),
            ScoreEvent(beat: 51, duration: 0.5, right: [77], left: [57], noteDurations: [57: 0.5, 77: 0.5]),
            ScoreEvent(beat: 51.5, duration: 0.25, right: [77], left: [60], noteDurations: [60: 0.5, 77: 0.25]),
            ScoreEvent(beat: 51.75, duration: 0.25, right: [79], left: [], noteDurations: [79: 0.25]),
            ScoreEvent(beat: 52.0, duration: 0.5, right: [81], left: [57], noteDurations: [57: 0.5, 81: 0.5]),
            ScoreEvent(beat: 52.5, duration: 0.25, right: [81], left: [60], noteDurations: [60: 0.5, 81: 0.25]),
            ScoreEvent(beat: 52.75, duration: 0.25, right: [82], left: [], noteDurations: [82: 0.25]),
            ScoreEvent(beat: 53.0, duration: 0.5, right: [84], left: [57], noteDurations: [57: 0.5, 84: 1.0]),
            ScoreEvent(beat: 53.5, duration: 0.5, right: [], left: [60], noteDurations: [60: 0.5]),
            ScoreEvent(beat: 54, duration: 0.5, right: [84], left: [58], noteDurations: [58: 0.5, 84: 0.5]),
            ScoreEvent(beat: 54.5, duration: 0.25, right: [84], left: [60], noteDurations: [60: 0.5, 84: 0.25]),
            ScoreEvent(beat: 54.75, duration: 0.25, right: [86], left: [], noteDurations: [86: 0.25]),
            ScoreEvent(beat: 55.0, duration: 0.5, right: [88], left: [58], noteDurations: [58: 0.5, 88: 0.5]),
            ScoreEvent(beat: 55.5, duration: 0.25, right: [88], left: [60], noteDurations: [60: 0.5, 88: 0.25]),
            ScoreEvent(beat: 55.75, duration: 0.25, right: [89], left: [], noteDurations: [89: 0.25]),
            ScoreEvent(beat: 56.0, duration: 0.5, right: [91], left: [58], noteDurations: [58: 0.5, 91: 1.0]),
            ScoreEvent(beat: 56.5, duration: 0.5, right: [], left: [60], noteDurations: [60: 0.5]),
            ScoreEvent(beat: 57, duration: 0.5, right: [89], left: [57], noteDurations: [57: 0.5, 89: 0.5]),
            ScoreEvent(beat: 57.5, duration: 0.25, right: [89], left: [60], noteDurations: [60: 0.5, 89: 0.25]),
            ScoreEvent(beat: 57.75, duration: 0.25, right: [91], left: [], noteDurations: [91: 0.25]),
            ScoreEvent(beat: 58.0, duration: 0.5, right: [93], left: [57], noteDurations: [57: 0.5, 93: 0.5]),
            ScoreEvent(beat: 58.5, duration: 0.25, right: [93], left: [60], noteDurations: [60: 0.5, 93: 0.25]),
            ScoreEvent(beat: 58.75, duration: 0.25, right: [94], left: [], noteDurations: [94: 0.25]),
            ScoreEvent(beat: 59.0, duration: 0.5, right: [96], left: [57], noteDurations: [57: 0.5, 96: 1.0]),
            ScoreEvent(beat: 59.5, duration: 0.5, right: [], left: [60], noteDurations: [60: 0.5]),
            ScoreEvent(beat: 60, duration: 0.25, right: [96], left: [53, 57], noteDurations: [53: 3.0, 57: 3.0, 96: 0.25]),
            ScoreEvent(beat: 60.25, duration: 0.25, right: [94], left: [], noteDurations: [94: 0.25]),
            ScoreEvent(beat: 60.5, duration: 0.25, right: [93], left: [], noteDurations: [93: 0.25]),
            ScoreEvent(beat: 60.75, duration: 0.25, right: [91], left: [], noteDurations: [91: 0.25]),
            ScoreEvent(beat: 61.0, duration: 0.25, right: [89], left: [], noteDurations: [89: 0.25]),
            ScoreEvent(beat: 61.25, duration: 0.25, right: [88], left: [], noteDurations: [88: 0.25]),
            ScoreEvent(beat: 61.5, duration: 0.25, right: [86], left: [], noteDurations: [86: 0.25]),
            ScoreEvent(beat: 61.75, duration: 0.25, right: [84], left: [], noteDurations: [84: 0.25]),
            ScoreEvent(beat: 62.0, duration: 0.25, right: [82], left: [], noteDurations: [82: 0.25]),
            ScoreEvent(beat: 62.25, duration: 0.25, right: [81], left: [], noteDurations: [81: 0.25]),
            ScoreEvent(beat: 62.5, duration: 0.25, right: [79], left: [], noteDurations: [79: 0.25]),
            ScoreEvent(beat: 62.75, duration: 0.25, right: [77], left: [], noteDurations: [77: 0.25]),
            ScoreEvent(beat: 63, duration: 0.5, right: [86], left: [58, 62], noteDurations: [58: 0.5, 62: 0.5, 86: 0.5]),
            ScoreEvent(beat: 63.5, duration: 0.25, right: [86], left: [], noteDurations: [86: 0.25]),
            ScoreEvent(beat: 63.75, duration: 0.25, right: [84], left: [], noteDurations: [84: 0.25]),
            ScoreEvent(beat: 64.0, duration: 0.5, right: [82], left: [], noteDurations: [82: 0.5]),
            ScoreEvent(beat: 64.5, duration: 0.25, right: [82], left: [], noteDurations: [82: 0.25]),
            ScoreEvent(beat: 64.75, duration: 0.25, right: [81], left: [], noteDurations: [81: 0.25]),
            ScoreEvent(beat: 65.0, duration: 0.5, right: [79], left: [], noteDurations: [79: 0.5]),
            ScoreEvent(beat: 65.5, duration: 0.25, right: [79], left: [], noteDurations: [79: 0.25]),
            ScoreEvent(beat: 65.75, duration: 0.25, right: [77], left: [], noteDurations: [77: 0.25]),
            ScoreEvent(beat: 66, duration: 0.25, right: [76], left: [48, 58], noteDurations: [48: 3.0, 58: 3.0, 76: 0.25]),
            ScoreEvent(beat: 66.25, duration: 0.25, right: [74], left: [], noteDurations: [74: 0.25]),
            ScoreEvent(beat: 66.5, duration: 0.25, right: [72], left: [], noteDurations: [72: 0.25]),
            ScoreEvent(beat: 66.75, duration: 0.25, right: [74], left: [], noteDurations: [74: 0.25]),
            ScoreEvent(beat: 67.0, duration: 0.25, right: [76], left: [], noteDurations: [76: 0.25]),
            ScoreEvent(beat: 67.25, duration: 0.25, right: [77], left: [], noteDurations: [77: 0.25]),
            ScoreEvent(beat: 67.5, duration: 0.25, right: [79], left: [], noteDurations: [79: 0.25]),
            ScoreEvent(beat: 67.75, duration: 0.25, right: [81], left: [], noteDurations: [81: 0.25]),
            ScoreEvent(beat: 68.0, duration: 0.25, right: [82], left: [], noteDurations: [82: 0.25]),
            ScoreEvent(beat: 68.25, duration: 0.25, right: [84], left: [], noteDurations: [84: 0.25]),
            ScoreEvent(beat: 68.5, duration: 0.25, right: [86], left: [], noteDurations: [86: 0.25]),
            ScoreEvent(beat: 68.75, duration: 0.25, right: [88], left: [], noteDurations: [88: 0.25]),
            ScoreEvent(beat: 69, duration: 1.0, right: [89], left: [53, 57], noteDurations: [53: 0.5, 57: 0.5, 89: 0.5]),
            ScoreEvent(beat: 70.0, duration: 2.0, right: [57, 65], left: [41], noteDurations: [41: 1.0, 57: 1.0, 65: 1.0]),
            ScoreEvent(beat: 72, duration: 0.5, right: [72], left: [58], noteDurations: [58: 0.5, 72: 0.5]),
            ScoreEvent(beat: 72.5, duration: 0.25, right: [72], left: [60], noteDurations: [60: 0.5, 72: 0.25]),
            ScoreEvent(beat: 72.75, duration: 0.25, right: [74], left: [], noteDurations: [74: 0.25]),
            ScoreEvent(beat: 73.0, duration: 0.5, right: [76], left: [58], noteDurations: [58: 0.5, 76: 0.5]),
            ScoreEvent(beat: 73.5, duration: 0.25, right: [76], left: [60], noteDurations: [60: 0.5, 76: 0.25]),
            ScoreEvent(beat: 73.75, duration: 0.25, right: [77], left: [], noteDurations: [77: 0.25]),
            ScoreEvent(beat: 74.0, duration: 0.5, right: [79], left: [58], noteDurations: [58: 0.5, 79: 1.0]),
            ScoreEvent(beat: 74.5, duration: 0.5, right: [], left: [60], noteDurations: [60: 0.5]),
            ScoreEvent(beat: 75, duration: 0.5, right: [77], left: [57], noteDurations: [57: 0.5, 77: 0.5]),
            ScoreEvent(beat: 75.5, duration: 0.25, right: [77], left: [60], noteDurations: [60: 0.5, 77: 0.25]),
            ScoreEvent(beat: 75.75, duration: 0.25, right: [79], left: [], noteDurations: [79: 0.25]),
            ScoreEvent(beat: 76.0, duration: 0.5, right: [81], left: [57], noteDurations: [57: 0.5, 81: 0.5]),
            ScoreEvent(beat: 76.5, duration: 0.25, right: [81], left: [60], noteDurations: [60: 0.5, 81: 0.25]),
            ScoreEvent(beat: 76.75, duration: 0.25, right: [82], left: [], noteDurations: [82: 0.25]),
            ScoreEvent(beat: 77.0, duration: 0.5, right: [84], left: [57], noteDurations: [57: 0.5, 84: 1.0]),
            ScoreEvent(beat: 77.5, duration: 0.5, right: [], left: [60], noteDurations: [60: 0.5]),
            ScoreEvent(beat: 78, duration: 0.5, right: [84], left: [58], noteDurations: [58: 0.5, 84: 0.5]),
            ScoreEvent(beat: 78.5, duration: 0.25, right: [84], left: [60], noteDurations: [60: 0.5, 84: 0.25]),
            ScoreEvent(beat: 78.75, duration: 0.25, right: [86], left: [], noteDurations: [86: 0.25]),
            ScoreEvent(beat: 79.0, duration: 0.5, right: [88], left: [58], noteDurations: [58: 0.5, 88: 0.5]),
            ScoreEvent(beat: 79.5, duration: 0.25, right: [88], left: [60], noteDurations: [60: 0.5, 88: 0.25]),
            ScoreEvent(beat: 79.75, duration: 0.25, right: [89], left: [], noteDurations: [89: 0.25]),
            ScoreEvent(beat: 80.0, duration: 0.5, right: [91], left: [58], noteDurations: [58: 0.5, 91: 1.0]),
            ScoreEvent(beat: 80.5, duration: 0.5, right: [], left: [60], noteDurations: [60: 0.5]),
            ScoreEvent(beat: 81, duration: 0.5, right: [89], left: [57], noteDurations: [57: 0.5, 89: 0.5]),
            ScoreEvent(beat: 81.5, duration: 0.25, right: [89], left: [60], noteDurations: [60: 0.5, 89: 0.25]),
            ScoreEvent(beat: 81.75, duration: 0.25, right: [91], left: [], noteDurations: [91: 0.25]),
            ScoreEvent(beat: 82.0, duration: 0.5, right: [93], left: [57], noteDurations: [57: 0.5, 93: 0.5]),
            ScoreEvent(beat: 82.5, duration: 0.25, right: [93], left: [60], noteDurations: [60: 0.5, 93: 0.25]),
            ScoreEvent(beat: 82.75, duration: 0.25, right: [94], left: [], noteDurations: [94: 0.25]),
            ScoreEvent(beat: 83.0, duration: 0.5, right: [96], left: [57], noteDurations: [57: 0.5, 96: 1.0]),
            ScoreEvent(beat: 83.5, duration: 0.5, right: [], left: [60], noteDurations: [60: 0.5]),
            ScoreEvent(beat: 84, duration: 0.25, right: [96], left: [53, 57], noteDurations: [53: 3.0, 57: 3.0, 96: 0.25]),
            ScoreEvent(beat: 84.25, duration: 0.25, right: [94], left: [], noteDurations: [94: 0.25]),
            ScoreEvent(beat: 84.5, duration: 0.25, right: [93], left: [], noteDurations: [93: 0.25]),
            ScoreEvent(beat: 84.75, duration: 0.25, right: [91], left: [], noteDurations: [91: 0.25]),
            ScoreEvent(beat: 85.0, duration: 0.25, right: [89], left: [], noteDurations: [89: 0.25]),
            ScoreEvent(beat: 85.25, duration: 0.25, right: [88], left: [], noteDurations: [88: 0.25]),
            ScoreEvent(beat: 85.5, duration: 0.25, right: [86], left: [], noteDurations: [86: 0.25]),
            ScoreEvent(beat: 85.75, duration: 0.25, right: [84], left: [], noteDurations: [84: 0.25]),
            ScoreEvent(beat: 86.0, duration: 0.25, right: [82], left: [], noteDurations: [82: 0.25]),
            ScoreEvent(beat: 86.25, duration: 0.25, right: [81], left: [], noteDurations: [81: 0.25]),
            ScoreEvent(beat: 86.5, duration: 0.25, right: [79], left: [], noteDurations: [79: 0.25]),
            ScoreEvent(beat: 86.75, duration: 0.25, right: [77], left: [], noteDurations: [77: 0.25]),
            ScoreEvent(beat: 87, duration: 0.5, right: [86], left: [58, 62], noteDurations: [58: 0.5, 62: 0.5, 86: 0.5]),
            ScoreEvent(beat: 87.5, duration: 0.25, right: [86], left: [], noteDurations: [86: 0.25]),
            ScoreEvent(beat: 87.75, duration: 0.25, right: [84], left: [], noteDurations: [84: 0.25]),
            ScoreEvent(beat: 88.0, duration: 0.5, right: [82], left: [], noteDurations: [82: 0.5]),
            ScoreEvent(beat: 88.5, duration: 0.25, right: [82], left: [], noteDurations: [82: 0.25]),
            ScoreEvent(beat: 88.75, duration: 0.25, right: [81], left: [], noteDurations: [81: 0.25]),
            ScoreEvent(beat: 89.0, duration: 0.5, right: [79], left: [], noteDurations: [79: 0.5]),
            ScoreEvent(beat: 89.5, duration: 0.25, right: [79], left: [], noteDurations: [79: 0.25]),
            ScoreEvent(beat: 89.75, duration: 0.25, right: [77], left: [], noteDurations: [77: 0.25]),
            ScoreEvent(beat: 90, duration: 0.25, right: [76], left: [48, 58], noteDurations: [48: 3.0, 58: 3.0, 76: 0.25]),
            ScoreEvent(beat: 90.25, duration: 0.25, right: [74], left: [], noteDurations: [74: 0.25]),
            ScoreEvent(beat: 90.5, duration: 0.25, right: [72], left: [], noteDurations: [72: 0.25]),
            ScoreEvent(beat: 90.75, duration: 0.25, right: [74], left: [], noteDurations: [74: 0.25]),
            ScoreEvent(beat: 91.0, duration: 0.25, right: [76], left: [], noteDurations: [76: 0.25]),
            ScoreEvent(beat: 91.25, duration: 0.25, right: [77], left: [], noteDurations: [77: 0.25]),
            ScoreEvent(beat: 91.5, duration: 0.25, right: [79], left: [], noteDurations: [79: 0.25]),
            ScoreEvent(beat: 91.75, duration: 0.25, right: [81], left: [], noteDurations: [81: 0.25]),
            ScoreEvent(beat: 92.0, duration: 0.25, right: [82], left: [], noteDurations: [82: 0.25]),
            ScoreEvent(beat: 92.25, duration: 0.25, right: [84], left: [], noteDurations: [84: 0.25]),
            ScoreEvent(beat: 92.5, duration: 0.25, right: [86], left: [], noteDurations: [86: 0.25]),
            ScoreEvent(beat: 92.75, duration: 0.25, right: [88], left: [], noteDurations: [88: 0.25]),
            ScoreEvent(beat: 93, duration: 1.0, right: [89], left: [53, 57], noteDurations: [53: 0.5, 57: 0.5, 89: 0.5]),
            ScoreEvent(beat: 94.0, duration: 2.0, right: [57, 65], left: [41], noteDurations: [41: 1.0, 57: 1.0, 65: 1.0])
    ])
}

/// Derive silence independently for each hand, including held notes from earlier measures.
struct ScoreRest: Equatable {
    let beat: Double
    let duration: Double
    let wholeMeasure: Bool
}
extension PianoScore {
    func rests(hands: PracticeHands, bars: Range<Int>) -> [ScoreRest] {
        let sounding = events.flatMap { event in
            event.pitches(hands).map { note in (event.beat, event.beat + event.duration(for: note)) }
        }.sorted { $0.0 < $1.0 }
        var result: [ScoreRest] = []
        for bar in bars {
            let start = Double(bar * beatsPerBar), end = start + Double(beatsPerBar)
            let intervals = sounding.filter { $0.0 < end && $0.1 > start }
            if intervals.isEmpty {
                result.append(ScoreRest(beat: start, duration: Double(beatsPerBar), wholeMeasure: true))
                continue
            }
            func appendGap(_ from: Double, _ to: Double) {
                var cursor = from
                while to - cursor > 0.0001 {
                    let value = [2.0,1,0.5,0.25,0.125,0.0625].first {
                        $0 <= to - cursor + 0.0001 && abs(cursor / $0 - (cursor / $0).rounded()) < 0.0001
                    } ?? (to - cursor)
                    result.append(ScoreRest(beat: cursor, duration: value, wholeMeasure: false))
                    cursor += value
                }
            }
            var cursor = start
            for interval in intervals {
                let next = max(start, interval.0)
                if next > cursor { appendGap(cursor, next) }
                cursor = max(cursor, min(end, interval.1))
            }
            if cursor < end { appendGap(cursor, end) }
        }
        return result
    }
}

extension PianoScore {
    /// Single pass skips the first ending and takes the second ending: 16 played bars from 17 printed bars.
    static let innocence: PianoScore = {
        let sourceBars = Array(0..<7) + [15] + Array(16..<24)
        let events = sourceBars.enumerated().flatMap { writtenBar, expandedBar in
            innocenceRepeated.events.filter { Int($0.beat / 3) == expandedBar }.map {
                ScoreEvent(beat: $0.beat - Double(expandedBar * 3) + Double(writtenBar * 3), duration: $0.duration, right: $0.right, left: $0.left, noteDurations: $0.noteDurations)
            }
        }
        return PianoScore(id: "exam-innocence-op100-5", title: "天真烂漫（不反复）", detail: "布格缪勒 Op.100 No.5 · 二级B组 · 公开版 · 单次演奏16小节 · 使用第二结尾", beatsPerBar: 3, events: events)
    }()
}
