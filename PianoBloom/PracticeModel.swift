import SwiftUI

struct PracticeResult: Codable, Identifiable {
    var id = UUID()
    let title: String
    let date: Date
    let count: Int
    let mistakes: Int
    let accuracy: Int
    let seconds: Int
    var rhythm: Int?
    var missed: Int?
    var hands: String?
    var source: String?
    var early: Int?
    var late: Int?
    var mode: String?
    var stallSections: Int?
    var denseErrorSections: Int?
}

enum PianoInput: String, CaseIterable { case microphone = "麦克风", midi = "USB MIDI" }
final class PracticeModel: ObservableObject {
    @Published private(set) var photoScores: [PhotoScoreRecord] = []
    var availableScores: [PianoScore] { PianoScore.all + photoScores.compactMap { try? $0.draft.score(id: $0.id) } }
    func savePhotoScore(_ record: PhotoScoreRecord, photos: [Data]) throws {
        let score = try record.draft.score(id: record.id)
        try PhotoScoreStore.save(record, photos: photos)
        photoScores.append(record); select(score)
    }
    @Published private(set) var score = PianoScore.all[0]
    @Published private(set) var hands: PracticeHands = .both
    @Published private(set) var style: PlayStyle = .follow
    @Published private(set) var practiceMode: PracticeMode = .performance
    @Published private(set) var input: PianoInput = .microphone
    @Published private(set) var bpm = 60.0
    @Published private(set) var sectionBar: Int?
    @Published private(set) var performance = Performance(score: PianoScore.all[0], hands: .both, style: .follow, bpm: 60, waitForCorrect: true)
    @Published private(set) var heard = Set<Int>()
    @Published private(set) var feedback = "小兔准备好啦，一起弹琴吧！"
    @Published private(set) var reference: Double
    @Published private(set) var calibrated: Bool
    @Published private(set) var calibrating = false
    @Published private(set) var running = false
    @Published private(set) var exploring = false
    @Published private(set) var now = ProcessInfo.processInfo.systemUptime
    @Published private(set) var lastGrade: NoteGrade?
    @Published private(set) var results: [PracticeResult] = []
    @Published private(set) var latestResult: PracticeResult?
    @Published var showResult = false
    @Published private(set) var guided = false
    @Published private(set) var journey = GuidedJourney()
    @Published private(set) var completedJourney: GuidedJourney?
    private var demoPreparation: Task<Void, Never>?
    @Published private(set) var demonstrating = false
    @Published private(set) var demoPosition = 0
    @Published private(set) var demoBeat = 0.0
    @Published var notationScale: Double { didSet { defaults.set(notationScale, forKey: "notationScale") } }
    @Published var countdownSound: Bool { didSet { defaults.set(countdownSound, forKey: "countdownSound") } }
    @Published var recognitionEngine: RecognitionEngine { didSet { defaults.set(recognitionEngine.rawValue, forKey: "recognitionEngine") } }
    @Published var modelAddress: String { didSet { defaults.set(modelAddress, forKey: "modelAddress") } }
    @Published var modelToken: String { didSet { defaults.set(modelToken, forKey: "modelToken") } }
    private let countInSound = CountInSound()
    private let metronomeSound = CountInSound()
    @Published private(set) var metronomeEnabled = false
    func setMetronome(_ enabled: Bool) {
        metronomeEnabled = enabled
        if enabled { countInSound.stop(); startMetronome() }
        else { metronomeSound.stop() }
    }
    private func startMetronome() {
        let seconds = 60 / bpm
        let bar = Double(score.beatsPerBar)
        let currentBeat = running ? performance.beat(at: ProcessInfo.processInfo.systemUptime) : 0
        let phase = (currentBeat.truncatingRemainder(dividingBy: bar) + bar).truncatingRemainder(dividingBy: bar)
        metronomeSound.play(beats: score.beatsPerBar, secondsPerBeat: seconds,
                            remaining: (bar - phase) * seconds, looping: true)
    }
    func changePracticeTempo(_ value: Double) {
        let value = min(120, max(30, value.rounded()))
        guard value != bpm else { return }
        let resume = running || microphone.requesting
        let replayDemo = demonstrating
        let enabled = metronomeEnabled
        pause(); bpm = value; restart()
        if resume { toggle() }
        else if replayDemo { demonstrate() }
        else if enabled { startMetronome() }
    }
    @Published var voiceHints: Bool { didSet { defaults.set(voiceHints, forKey: "voiceHints") } }
    private let demonstrator = PianoDemonstrator()
    private var demoTimer: Timer?
    private var demoScore: PianoScore?
    var visualPosition: Int { demonstrating ? demoPosition : performance.position }
    var usesOnsetsModel: Bool { input == .microphone && recognitionEngine == .onsetsVelocities }
    var visualBeat: Double {
        if demonstrating { return demoBeat }
        if usesOnsetsModel && running, let through = microphone.processedThrough { return performance.beat(at: through) }
        return beat
    }
    private var scoringTime: Double {
        if usesOnsetsModel { return microphone.processedThrough ?? ((performance.epoch ?? now) - 1) }
        return now - (input == .microphone ? 0.25 : 0.02)
    }
    private var pauseTime: Double { usesOnsetsModel ? min(now, microphone.processedThrough ?? now) : now }
    var flowReview: FlowReview { FlowReview(score: performance.score, judgments: performance.judgments) }
    var displayMap: ScoreDisplayMap { ScoreDisplayMap(score: score, sectionBar: sectionBar) }
    var notationPosition: Int { displayMap.globalIndex(visualPosition) ?? score.events.count }
    var notationFocus: Int { displayMap.globalIndex(min(visualPosition, max(0, performance.score.events.count - 1))) ?? 0 }
    var notationBeat: Double { visualBeat + displayMap.beatOffset }
    var phraseCount: Int { max(1, Int(ceil(score.length / Double(score.beatsPerBar * 2)))) }
    var guidedTitle: String { journey.wholeSong ? (journey.stage == .concert ? "整曲演奏" : "整曲 · \(journey.stage.title)") : journey.stage.title }
    var guidedRange: String { journey.wholeSong ? "完整曲谱" : "第 \(journey.phrase * 2 + 1)–\(min(journey.phrase * 2 + 2, Int(ceil(score.length / Double(score.beatsPerBar))))) 小节" }
    var weakBars: [Int] {
        let positions = performance.mistakePositions.union(performance.judgments.filter { $0.value.grade != .perfect }.map(\.key))
        return Array(Set(positions.filter { $0 < performance.score.events.count }.map { Int(performance.score.events[$0].beat) / score.beatsPerBar })).sorted()
    }

    @Published var sensitivity: Double { didSet { defaults.set(sensitivity, forKey: "sensitivity") } }
    @Published var latencyMS: Double { didSet { defaults.set(latencyMS, forKey: "latencyMS") } }
    let microphone = Microphone()
    let midi = MIDIInput()
    private let defaults: UserDefaults
    private var gate = NoteGate()
    private var polyGate = PolyphonicGate()
    private var calibrator = CentralCCalibrator()
    private var timer: Timer?
    private var calibrationTimer: Timer?
    private var lastFrameTime: Double?
    private var startedAt: Double?
    private var elapsed = 0.0
    private var recordingResult = false
    var threshold: Double { 0.012 * pow(0.10, sensitivity) }
    var isEstimate: Bool { input == .microphone }
    var currentScore: PianoScore { score.excerpt(sectionBar) }
    var beat: Double { performance.beat(at: now) }
    var countIn: Int? {
        guard running, beat < 0 else { return nil }
        return max(1, Int(ceil(-beat)))
    }
    var target: Set<Int> {
        guard performance.position < performance.score.events.count else { return [] }
        return performance.score.events[performance.position].pitches(hands)
    }
    var inputDescription: String {
        if input == .midi { return midi.message }
        if usesOnsetsModel { return "O&V · Mac 实验引擎 · 延迟 " + String(format: "%.1f 秒", microphone.recognitionDelay) }
        return "基础麦克风识音 · 实验模式"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        _photoScores = Published(initialValue: PhotoScoreStore.load())
        countdownSound = defaults.object(forKey: "countdownSound") == nil ? true : defaults.bool(forKey: "countdownSound")
        recognitionEngine = RecognitionEngine(rawValue: defaults.string(forKey: "recognitionEngine") ?? "") ?? .basic
        modelAddress = defaults.string(forKey: "modelAddress") ?? ""
        modelToken = defaults.string(forKey: "modelToken") ?? ""
        let savedScale = defaults.double(forKey: "notationScale")
        notationScale = savedScale == 0 ? 1.35 : min(1.7, max(1, savedScale))
        voiceHints = defaults.object(forKey: "voiceHints") == nil ? true : defaults.bool(forKey: "voiceHints")
        let stored = defaults.double(forKey: "centralC")
        reference = (245...280).contains(stored) ? stored : Music.standardC
        calibrated = (245...280).contains(stored)
        sensitivity = defaults.object(forKey: "sensitivity") == nil ? 0.5 : min(1, max(0, defaults.double(forKey: "sensitivity")))
        latencyMS = min(300, max(-300, defaults.double(forKey: "latencyMS")))
        if let data = defaults.data(forKey: "results"), let history = try? JSONDecoder().decode([PracticeResult].self, from: data) { results = history }
        microphone.onFrame = { [weak self] in self?.receive($0) }
        microphone.onModelEvents = { [weak self] events in
            guard let self else { return }
            self.heard = Set(events.last?.notes ?? [])
            guard self.running, self.input == .microphone else { return }
            for event in events where self.running { self.accept(Set(event.notes), at: event.time) }
        }
        microphone.onReady = { [weak self] in if self?.calibrating == false && self?.exploring == false { self?.beginClock() } }
        microphone.onStop = { [weak self] in self?.didStop() }
        midi.onNote = { [weak self] note, on, time in
            guard let self, self.input == .midi, self.running else { return }
            self.heard = self.midi.active
            if on { self.accept([note], at: time) }
        }
        midi.onDisconnect = { [weak self] in self?.pause(); self?.feedback = "钢琴连接断开了，接好后可以继续。" }
    }
    #if DEBUG
    func prepareScreenshot() {
        select(HanonScores.all[0])
        if ProcessInfo.processInfo.arguments.contains("--preview-guided") { beginGuided(); return }
        if ProcessInfo.processInfo.arguments.contains("--preview-played") {
            let start = ProcessInfo.processInfo.systemUptime - 4
            performance.start(at: start)
            for (index, event) in performance.score.events.prefix(6).enumerated() {
                _ = performance.play(event.pitches(hands), at: start + Double(score.beatsPerBar) * 60 / bpm + Double(index) * 0.3)
            }
            now = ProcessInfo.processInfo.systemUptime; performance.pause(at: pauseTime)
            lastGrade = .perfect; feedback = "界面预览 · 绿色小花为测试音符示例"
            return
        }
        performance.start(at: ProcessInfo.processInfo.systemUptime)
        performance.pause(at: ProcessInfo.processInfo.systemUptime)
    }
    #endif
    deinit { timer?.invalidate(); calibrationTimer?.invalidate(); demoTimer?.invalidate() }
    func select(_ score: PianoScore) { pause(); guided = false; self.score = score; sectionBar = nil; restart() }
    func configure(hands: PracticeHands? = nil, style: PlayStyle? = nil, input: PianoInput? = nil, bpm: Double? = nil) {
        pause()
        guided = false
        if let hands { self.hands = hands }
        if let style { self.style = style; practiceMode = style == .follow ? .performance : .flow }
        if let input { self.input = input }
        if let bpm { self.bpm = min(120, max(30, bpm)) }
        restart()
    }
    /// A hand change starts a fresh attempt of the same excerpt; it never mixes scores across hands.
    /// If input was active, reconnect it automatically with the new mono/polyphonic analysis mode.
    func selectHandsDuringPractice(_ selection: PracticeHands) {
        guard selection != hands || guided else { return }
        let resume = running || microphone.requesting
        let replayDemo = demonstrating
        pause()
        hands = selection
        // Explicit choices leave the suggested journey. Mode and range stay independent.
        guided = false; completedJourney = nil
        restart()
        feedback = "已切换到\(selection.rawValue) · \(practiceMode.rawValue)，从当前范围开头继续。"
        if resume { toggle() }
        else if replayDemo { demonstrate() }
    }
    func selectPracticeMode(_ selection: PracticeMode) {
        guard selection != practiceMode || guided else { return }
        let resume = running || microphone.requesting
        let replayDemo = demonstrating
        pause(); guided = false; completedJourney = nil
        practiceMode = selection; style = selection.style
        restart()
        feedback = selection.instruction
        if resume { toggle() }
        else if replayDemo { demonstrate() }
    }
    func selectPracticeRange(_ bar: Int?) {
        guided = false; completedJourney = nil
        selectSection(bar)
    }
    func selectSection(_ bar: Int?) { sectionBar = bar; restart() }
    func restart() {
        pause()
        performance = Performance(score: currentScore, hands: hands, style: style, bpm: bpm, waitForCorrect: practiceMode.waitsForCorrect, adaptiveFlow: practiceMode == .flow)
        elapsed = 0; recordingResult = false; latestResult = nil; showResult = false; lastGrade = nil
        feedback = practiceMode.instruction
    }
    func beginGuided() {
        pause(); guided = true
        if let data = defaults.data(forKey: "journey-" + score.id), let saved = try? JSONDecoder().decode(GuidedJourney.self, from: data), !saved.complete, saved.phrase < phraseCount { journey = saved }
        else { journey = GuidedJourney() }
        applyJourney()
    }
    func beginFree() { pause(); guided = false }
    private func applyJourney() {
        hands = journey.stage.hands; style = journey.stage.style
        practiceMode = style == .follow ? .performance : .flow
        sectionBar = journey.wholeSong ? nil : journey.phrase * 2
        restart(); feedback = journey.stage.instruction
        if voiceHints { demonstrator.speak(journey.stage.instruction) }
    }
    func continueGuided() { guard guided, !journey.complete else { return }; applyJourney() }
    func repeatGuided() {
        guard let completedJourney else { restart(); return }
        journey = completedJourney; saveJourney(); applyJourney()
    }
    private func saveJourney() {
        if let data = try? JSONEncoder().encode(journey) { defaults.set(data, forKey: "journey-" + score.id) }
    }
    func replayWeakBar(_ localBar: Int) {
        let global = (sectionBar ?? 0) + localBar
        guided = false; selectSection(global)
    }
    func speakInstruction() {
        pause(); demonstrator.speak(guided ? journey.stage.instruction : "先听示范，再弹亮起来的音符。")
    }
    func demonstrate() {
        pause()
        let excerpt = currentScore
        let selectedHands = hands, selectedBPM = bpm
        guard !excerpt.events.isEmpty else { return }
        demonstrating = true; demoBeat = 0; demoPosition = 0
        feedback = "正在准备所选范围的试听…"
        demoPreparation = Task { @MainActor [weak self] in
            let render = Task.detached(priority: .userInitiated) {
                try PianoPreviewAudio.file(score: excerpt, hands: selectedHands, bpm: selectedBPM)
            }
            do {
                let file = try await withTaskCancellationHandler(operation: { try await render.value }, onCancel: { render.cancel() })
                guard !Task.isCancelled, let self else { try? FileManager.default.removeItem(at: file); return }
                try self.demonstrator.play(file: file)
                self.demoScore = excerpt
                self.feedback = self.demonstrator.outputDescription
                self.demoTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
                    guard let self else { return }
                    let beat = self.demonstrator.playbackTime * selectedBPM / 60
                    self.demoBeat = beat
                    if beat >= excerpt.length { self.pause(); self.feedback = "示范结束，轮到你来试试。"; return }
                    guard self.demonstrator.isPlaying else {
                        self.pause(); self.feedback = "试听已中断，请重新点击试听，并检查音量和音频输出。"; return
                    }
                    guard let index = excerpt.events.lastIndex(where: { $0.beat <= beat }) else { self.heard = []; return }
                    self.demoPosition = index
                    self.heard = excerpt.events.prefix(index + 1).reduce(into: Set<Int>()) { active, event in
                        active.formUnion(event.pitches(selectedHands).filter { beat < event.beat + event.duration(for: $0) })
                    }
                }
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.pause(); self.feedback = error.localizedDescription
            }
        }
    }
    func toggle() {
        if demonstrating { pause(); return }
        if running || microphone.requesting { pause(); return }
        demonstrator.stop()
        if performance.finished { restart() }
        gate.reset(); polyGate.reset(); lastFrameTime = nil
        if input == .midi {
            midi.start()
            if midi.listening { beginClock() } else { feedback = midi.message }
        } else {
            prepareMicrophone()
            microphone.polyphonic = hands == .both
            microphone.reference = reference
            microphone.start()
        }
    }
    private func beginClock() {
        guard !running else { return }
        now = ProcessInfo.processInfo.systemUptime
        performance.start(at: now); running = true; startedAt = now
        if metronomeEnabled { startMetronome() }
        else if countdownSound {
            countInSound.play(beats: score.beatsPerBar, secondsPerBeat: performance.secondsPerBeat,
                              remaining: max(0, (performance.epoch ?? now) - now))
        }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in self?.tick() }
        feedback = "预备，一起数拍子。"
    }
    private func tick() {
        now = ProcessInfo.processInfo.systemUptime
        guard running else { return }
        let before = performance.missedCount
        performance.tick(at: scoringTime - (usesOnsetsModel ? latencyMS / 1000 + 0.02 : 0))
        if performance.missedCount > before {
            lastGrade = .missed
            feedback = practiceMode == .flow ? "保持音乐向前，结束后一起看需要练习的小节。" : "这颗星星先放过，跟上下一拍吧。"
        }
        if performance.finished { finish() }
        else if beat >= 0, feedback == "预备，一起数拍子。" { feedback = style == .follow ? "请弹亮起来的音符。" : "跟着节拍，让星星亮起来。" }
    }
    func pause() {
        metronomeSound.stop()
        countInSound.stop()
        demoPreparation?.cancel(); demoPreparation = nil
        demonstrating = false; demoTimer?.invalidate(); demoTimer = nil; demoScore = nil; demonstrator.stop()
        now = ProcessInfo.processInfo.systemUptime
        performance.pause(at: pauseTime)
        if let startedAt { elapsed += max(0, now - startedAt) }
        startedAt = nil; running = false
        timer?.invalidate(); timer = nil
        midi.stop(); microphone.stop()
        heard = []; gate.reset(); polyGate.reset()
    }
    private func didStop() {
        metronomeSound.stop()
        countInSound.stop()
        if running {
            now = ProcessInfo.processInfo.systemUptime; performance.pause(at: pauseTime)
            if let startedAt { elapsed += max(0, now - startedAt) }
            startedAt = nil; running = false; timer?.invalidate(); timer = nil
            feedback = "聆听暂停了，准备好后可以继续。"
        }
        calibrating = false; exploring = false; calibrationTimer?.invalidate(); calibrationTimer = nil
        heard = []; gate.reset(); polyGate.reset()
    }
    private func prepareMicrophone() {
        microphone.recognitionEngine = recognitionEngine
        microphone.modelAddress = modelAddress; microphone.modelToken = modelToken
    }
    func selectRecognitionEngine(_ engine: RecognitionEngine) {
        pause(); recognitionEngine = engine
    }
    func explore() {
        pause(); exploring = true
        microphone.recognitionEngine = .basic // Input diagnostics must not depend on a remote Mac service.
        microphone.polyphonic = false; microphone.reference = reference
        microphone.start()
    }
    func calibrate() {
        pause(); calibrator.reset(); calibrating = true
        microphone.recognitionEngine = .basic // Single-frequency calibration, never used as the O&V engine.
        microphone.polyphonic = false
        feedback = "请弹中央 C（C4），保持一秒，不要踩踏板。"
        let deadline = ProcessInfo.processInfo.systemUptime + 15
        calibrationTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            guard let self else { return }
            if ProcessInfo.processInfo.systemUptime > deadline { self.pause(); self.feedback = "没有听到稳定的中央 C，请靠近钢琴后再试。" }
        }
        microphone.start()
    }
    func resetCalibration() {
        pause(); reference = Music.standardC; calibrated = false
        defaults.removeObject(forKey: "centralC"); feedback = "已恢复标准音高。"
    }
    private func receive(_ frame: PitchFrame) {
        if calibrating {
            if let c = calibrator.process(frame, threshold: threshold) {
                reference = c; calibrated = true; defaults.set(c, forKey: "centralC")
                pause(); feedback = "校准好啦！松开琴键，再进入小小音乐会。"
            }
            return
        }
        if exploring {
            if let f = frame.frequency, frame.rms >= threshold { heard = [Int(Music.pitch(f, reference: reference).rounded())] } else { heard = [] }
            return
        }
        guard running, input == .microphone else { return }
        if let lastFrameTime, frame.time - lastFrameTime > 0.4 { gate.reset(); polyGate.reset() }
        lastFrameTime = frame.time
        if hands == .both, let poly = frame.polyphony {
            heard = poly.rms >= threshold ? poly.notes : []
            if let (notes, time) = polyGate.process(poly, threshold: threshold) { accept(notes, at: time) }
        } else {
            if let f = frame.frequency, frame.rms >= threshold { heard = [Int(Music.pitch(f, reference: reference).rounded())] } else { heard = [] }
            if let note = gate.process(frame, reference: reference, threshold: threshold) { accept([note], at: frame.onsetTime ?? (frame.time - 0.07)) }
        }
    }
    private func accept(_ notes: Set<Int>, at time: Double) {
        guard running else { return }
        let corrected = time - (input == .microphone ? latencyMS / 1000 : 0)
        guard let grade = performance.play(notes, at: corrected, groupingWindow: min(0.09, performance.window)) else { return }
        lastGrade = grade
        switch grade {
        case .perfect: feedback = "真棒！又点亮一颗小星星。"
        case .early: feedback = "音弹对啦，再等一点点节拍。"
        case .late: feedback = "音弹对啦，下次早一点点。"
        case .wrong:
            if practiceMode == .performance {
                let expected = target.sorted().map { "\(Music.solfege($0))（\(Music.name($0))）" }.joined(separator: "、")
                feedback = "再试一次：请弹 \(expected)，弹对后继续。"
            } else { feedback = "这一音已记下，继续弹下一个亮起的音符。" }
        case .missed: break
        }
        if practiceMode == .flow && grade != .perfect { feedback = "继续跟着节拍，结束后一起看需要练习的地方。" }
        if performance.finished { finish() }
    }
    private func finish() {
        guard !recordingResult else { return }
        recordingResult = true
        let seconds = Int(elapsed + (startedAt.map { max(0, now - $0) } ?? 0))
        let result = PracticeResult(title: score.title + (sectionBar.map { " · 第 \($0 + 1) 小节起" } ?? ""), date: Date(), count: performance.correctCount,
                                    mistakes: performance.mistakes, accuracy: performance.pitchScore, seconds: seconds,
                                    rhythm: performance.rhythmScore, missed: performance.missedCount, hands: hands.rawValue,
                                    source: input == .microphone ? (usesOnsetsModel ? "O&V Mac 估算" : "麦克风估算") : "MIDI",
                                    early: performance.earlyCount, late: performance.lateCount, mode: practiceMode.rawValue,
                                    stallSections: practiceMode == .flow ? flowReview.stallSections : nil,
                                    denseErrorSections: practiceMode == .flow ? flowReview.denseErrorSections : nil)
        if guided {
            completedJourney = journey
            journey.record(pitch: result.accuracy, rhythm: result.rhythm, phraseCount: phraseCount)
            saveJourney()
        }
        latestResult = result; results.insert(result, at: 0); results = Array(results.prefix(30))
        if let data = try? JSONEncoder().encode(results) { defaults.set(data, forKey: "results") }
        pause(); showResult = true
    }
}
