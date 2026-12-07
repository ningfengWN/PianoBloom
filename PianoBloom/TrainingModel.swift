import SwiftUI
import AVFoundation
import Speech

/// Speech is explicitly local; unsupported devices retain piano and button answers.
final class NoteSpeech: ObservableObject {
    @Published private(set) var active = false
    @Published private(set) var message = ""
    var answer: ((String) -> Void)?
    var retrySilence: (() -> Void)?
    private var engine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recognition: SFSpeechRecognitionTask?
    private var deadline: DispatchWorkItem?
    private var stableUtterance: DispatchWorkItem?
    private var generation = UUID()
    private var lease: UUID?
    private var text = ""
    func start() {
        stop(); active = true; message = "正在申请语音权限…"
        let token = generation
        SFSpeechRecognizer.requestAuthorization { [weak self] status in
            DispatchQueue.main.async {
                guard let self, self.generation == token else { return }
                guard status == .authorized else { self.fail("语音权限未开启，可使用弹琴或点击音名回答。"); return }
                AVAudioSession.sharedInstance().requestRecordPermission { [weak self] granted in
                    DispatchQueue.main.async {
                        guard let self, self.generation == token else { return }
                        if granted { self.open(token) } else { self.fail("麦克风权限未开启，请在系统设置中允许。"); }
                    }
                }
            }
        }
        timeout(after: 15, token: token)
    }
    private func open(_ token: UUID) {
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN")), recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
            fail("此设备的本机中文语音识别暂不可用，可改用弹琴或点击音名。"); return
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker])
            try session.setActive(true); lease = AudioSessionOwnership.shared.claim(capturing: true)
            let e = AVAudioEngine(), req = SFSpeechAudioBufferRecognitionRequest()
            req.requiresOnDeviceRecognition = true; req.shouldReportPartialResults = true
            req.contextualStrings = ["哆", "来", "咪", "发", "嗦", "拉", "西", "Do", "Re", "Mi", "Fa", "Sol", "La", "Si"]
            text = ""
            let input = e.inputNode, format = e.inputNode.outputFormat(forBus: 0)
            guard format.channelCount > 0, format.sampleRate > 0 else { throw NSError(domain: "NoteSpeech", code: 1, userInfo: [NSLocalizedDescriptionKey: "没有可用的麦克风输入。"]) }
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in req.append(buffer) }
            engine = e; request = req
            recognition = recognizer.recognitionTask(with: req) { [weak self] result, error in
                DispatchQueue.main.async {
                    guard let self, self.generation == token else { return }
                    if let result {
                        let value = result.bestTranscription.formattedString
                        if value != self.text {
                            self.text = value; self.message = "听到：\(value)"
                            self.stableUtterance?.cancel()
                            if SpokenNote.parse(value) != nil {
                                let item = DispatchWorkItem { [weak self] in
                                    guard let self, self.generation == token else { return }
                                    self.deliver()
                                }
                                self.stableUtterance = item
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.65, execute: item)
                            }
                        }
                    }
                    if result?.isFinal == true { self.deliver() }
                    else if error != nil { self.fail("没能识别清楚，请再说一次，或点击音名回答。") }
                }
            }
            try e.start(); message = "说一个音名，识别后会自动提交。"
            timeout(after: 12, token: token)
        } catch { fail("语音启动失败：" + error.localizedDescription) }
    }
    func finish() {
        guard request != nil else { fail("语音尚未准备完成，请稍后重试。"); return }
        request?.endAudio(); engine?.stop(); timeout(after: 1.5, token: generation)
    }
    func clearMessage() { message = "" }
    private func timeout(after seconds: Double, token: UUID) {
        deadline?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.generation == token else { return }
            if self.text.isEmpty {
                let canRetry = self.request != nil
                self.fail("没听清音名，继续等待；也可以点击音名回答。")
                if canRetry { self.retrySilence?() }
            } else { self.deliver() }
        }
        deadline = item; DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
    }
    private func deliver() { let value = text; stop(); message = "听到：\(value)"; answer?(value) }
    private func fail(_ value: String) { stop(); message = value }
    func stop() {
        generation = UUID(); deadline?.cancel(); deadline = nil; stableUtterance?.cancel(); stableUtterance = nil
        engine?.stop(); engine?.inputNode.removeTap(onBus: 0); engine = nil
        request?.endAudio(); request = nil; recognition?.cancel(); recognition = nil; active = false
        if let lease { self.lease = nil; if AudioSessionOwnership.shared.release(lease) { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) } }
    }
}

final class TrainingModel: ObservableObject {
    let microphone = Microphone()
    let speech = NoteSpeech()
    @Published var records: [TrainingRecord] = []
    @Published var feedback = "准备好了吗？"
    @Published var running = false
    @Published var elapsed = -4.0
    @Published var attempt: RhythmAttempt?
    @Published var rhythmDone = false
    @Published var rhythmDemo = false
    @Published private(set) var rhythmCycle = 0
    @Published private(set) var endlessRhythm = false
    private var rhythmRounds: [Int: RhythmAttempt] = [:]
    @Published var tapCount = 0
    @Published var tapFlash = false
    @Published private(set) var quizProgress = ContinuousQuizProgress()
    var answered: Int { quizProgress.completed }
    var firstCorrect: Int { quizProgress.firstCorrect }
    var quizDone: Bool { quizProgress.ended }
    var question: Int { max(1, quizProgress.completed + (correct ? 0 : 1)) }
    private enum AnswerMode { case manual, piano, speech }
    private var answerMode: AnswerMode = .manual
    private var quizClef: NoteClef = .treble
    private var quizTask: DispatchWorkItem?
    private var quizToken = UUID()
    @Published var note = 60
    @Published var lower = false
    @Published var correct = false
    @Published var revealed = false
    private var wrongThisQuestion = false
    private var gate = NoteGate()
    private var waitForPianoRelease = false
    private var pianoQuietSince: Double?
    private var timer: Timer?
    private let sound = CountInSound()
    private let demo = PianoDemonstrator()
    private var epoch: Double?
    private var lastAttack = -Double.infinity
    init() {
        let stored = UserDefaults.standard.double(forKey: "centralC")
        if stored > 240 && stored < 285 { microphone.reference = stored }
        if let data = UserDefaults.standard.data(forKey: "trainingRecords"), let saved = try? JSONDecoder().decode([TrainingRecord].self, from: data) { records = saved }
    }
    func save(_ record: TrainingRecord) {
        records.insert(record, at: 0); records = Array(records.prefix(30))
        if let data = try? JSONEncoder().encode(records) { UserDefaults.standard.set(data, forKey: "trainingRecords") }
    }
    func stop() {
        quizToken = UUID(); quizTask?.cancel(); quizTask = nil; answerMode = .manual
        running = false; rhythmDemo = false; timer?.invalidate(); timer = nil; sound.stop(); demo.stop()
        microphone.onReady = nil; microphone.onFrame = nil; microphone.onClap = nil; microphone.onStop = nil
        microphone.stop(); speech.stop(); epoch = nil
    }
    func demoRhythm(_ lesson: RhythmLesson, bpm: Double) {
        stop(); rhythmDone = false; attempt = nil; rhythmCycle = 0; endlessRhythm = false; feedback = "先听一遍，再跟着练。"
        let events = lesson.beats.enumerated().map { i, beat in
            ScoreEvent(beat: beat, duration: lesson.id == "rest" ? 1 : (i + 1 < lesson.beats.count ? lesson.beats[i + 1] : lesson.length) - beat, right: [72], left: [])
        }
        do { let file = try PianoPreviewAudio.file(score: PianoScore(id: "demo", title: "", detail: "", beatsPerBar: 4, events: events), hands: .right, bpm: bpm); try demo.play(file: file)
            rhythmDemo = true; elapsed = 0
            timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
                guard let self else { return }
                self.elapsed = self.demo.playbackTime
                if self.elapsed >= lesson.length * 60 / bpm || !self.demo.isPlaying {
                    self.stop(); self.feedback = "示范结束啦，点击开始练习，再跟着亮点拍。"
                }
            }
            if let timer { RunLoop.main.add(timer, forMode: .common) }
        }
        catch { feedback = error.localizedDescription }
    }
    func startRhythm(_ lesson: RhythmLesson, bpm: Double, piano: Bool) {
        stop(); rhythmDone = false; attempt = RhythmAttempt(lesson: lesson, bpm: bpm); tapCount = 0; lastAttack = -.infinity
        endlessRhythm = piano; rhythmCycle = 0; rhythmRounds = [0: RhythmAttempt(lesson: lesson, bpm: bpm)]
        feedback = piano ? "正在打开麦克风，准备弹琴打拍…" : "正在打开麦克风，准备拍手打拍…"
        microphone.onReady = { [weak self] in self?.beginRhythm() }
        if piano {
            microphone.onFrame = { [weak self] frame in
                guard let self, self.running, let epoch = self.epoch, frame.rms >= 0.008, let attack = frame.onsetTime, attack >= epoch, attack > self.lastAttack + 0.08 else { return }
                self.lastAttack = attack; self.rhythmHit(at: attack)
            }
        } else {
            microphone.onClap = { [weak self] attack in
                guard let self, self.running, let epoch = self.epoch, attack >= epoch else { return }
                self.rhythmHit(at: attack)
            }
        }
        microphone.onStop = { [weak self] in
            guard let self, self.running else { return }
            self.stop(); self.feedback = "麦克风已中断，请重新开始这一轮。"
        }
        microphone.start()
    }
    private func beginRhythm() {
        guard let attempt else { return }
        feedback = "先数四拍，预备结束后再拍手或弹琴。"
        epoch = ProcessInfo.processInfo.systemUptime + 4 * attempt.secondsPerBeat
        elapsed = -4 * attempt.secondsPerBeat; running = true
        sound.play(beats: 4, secondsPerBeat: attempt.secondsPerBeat, remaining: 4 * attempt.secondsPerBeat)
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            guard let self, let epoch = self.epoch, let attempt = self.attempt else { return }
            let total = ProcessInfo.processInfo.systemUptime - epoch
            let period = attempt.lesson.length * attempt.secondsPerBeat
            if self.endlessRhythm && total >= 0 {
                let cycle = Int(total / period)
                if self.rhythmRounds[cycle] == nil { self.rhythmRounds[cycle] = RhythmAttempt(lesson: attempt.lesson, bpm: attempt.bpm) }
                self.rhythmCycle = cycle; self.attempt = self.rhythmRounds[cycle]
                self.elapsed = total - Double(cycle) * period
            } else { self.elapsed = total }
            if !self.endlessRhythm && total >= period + 0.2 { self.finishRhythm() }
        }
        if let timer { RunLoop.main.add(timer, forMode: .common) }
    }
    func rhythmError(cycle: Int, index: Int) -> Double? {
        rhythmRounds[cycle]?.errors[index]
    }
    func finishRhythm() {
        guard running, let epoch, let attempt else { stop(); return }
        let total = ProcessInfo.processInfo.systemUptime - epoch
        guard total >= 0 else { stop(); rhythmDone = false; feedback = "已取消预备，准备好后再开始。"; return }
        let period = attempt.lesson.length * attempt.secondsPerBeat
        var totals = RhythmTotals()
        if endlessRhythm {
            let finalCycle = Int(total / period)
            for cycle in 0...finalCycle {
                let round = rhythmRounds[cycle] ?? RhythmAttempt(lesson: attempt.lesson, bpm: attempt.bpm)
                let partial = cycle == finalCycle ? total - Double(cycle) * period : nil
                if cycle < finalCycle || (partial ?? 0) > 0.02 { totals.add(round, through: partial) }
            }
        } else { totals.add(self.attempt ?? attempt, through: min(total, period)) }
        stop(); rhythmDone = true
        feedback = "完成啦！\(totals.score) 分 · 跟上 \(totals.hits - totals.early - totals.late) · 漏拍 \(totals.misses) · 多拍 \(totals.extras) · 偏早 \(totals.early) · 偏晚 \(totals.late)"
        save(TrainingRecord(title: attempt.lesson.title + " · \(Int(attempt.bpm)) BPM", score: totals.score, detail: feedback))
    }
    private func rhythmHit(at time: Double) {
        guard running, let epoch, time >= epoch, let current = attempt else { return }
        tapCount += 1; tapFlash.toggle()
        let total = time - epoch
        let period = current.lesson.length * current.secondsPerBeat
        let cycle = endlessRhythm ? Int(total / period) : 0
        var round = endlessRhythm ? (rhythmRounds[cycle] ?? RhythmAttempt(lesson: current.lesson, bpm: current.bpm)) : current
        let error = round.hit(at: total - Double(cycle) * period)
        rhythmRounds[cycle] = round
        if !endlessRhythm || cycle == rhythmCycle { attempt = round }
        if let error {
            feedback = abs(error) <= round.tolerance ? "真稳！跟上啦 🌸" : error < 0 ? "早了一点，等一等。" : "晚了一点，再跟紧一些。"
        } else { feedback = "这一下没有对到拍点，继续跟拍。" }
    }
    func resetQuiz(_ clef: NoteClef) {
        stop(); quizClef = clef; quizProgress.reset(); nextNote(clef)
    }
    func nextNote(_ clef: NoteClef) {
        stop(); speech.clearMessage(); correct = false; revealed = false; wrongThisQuestion = false; gate.reset()
        let candidates = clef.pool.filter { $0 % 12 != note % 12 }
        note = candidates.randomElement() ?? 60
        lower = clef == .bass || (clef == .mixed && note < 60)
        feedback = "看清音符，弹出来或说出音名；答对会自动换题。"
    }
    func nextQuestion(_ clef: NoteClef) {
        guard correct, !quizDone else { return }
        nextNote(clef)
    }
    func endQuiz() {
        guard !quizDone else { return }
        stop(); quizProgress.end()
        let score = quizProgress.score
        feedback = "本轮完成 \(answered) 题，首次答对 \(firstCorrect) 题。"
        save(TrainingRecord(title: "识谱 · " + quizClef.rawValue, score: score, detail: feedback))
    }
    private func continueQuiz(mode: AnswerMode, advance: Bool) {
        let token = quizToken
        let task = DispatchWorkItem { [weak self] in
            guard let self, self.quizToken == token, !self.quizDone else { return }
            if advance { self.nextQuestion(self.quizClef) }
            switch mode {
            case .manual: break
            case .piano: self.listenPiano(waitForRelease: advance)
            case .speech: self.startSpeaking()
            }
        }
        quizTask?.cancel(); quizTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + (advance ? 0.8 : 0.7), execute: task)
    }
    func reveal() { wrongThisQuestion = true; revealed = true; feedback = "这是 \(Music.solfege(note))（\(Music.name(note))）。再试一次吧。" }
    func submit(_ index: Int?, pitch: Int? = nil) {
        guard !correct, !quizDone else { return }
        guard let index = index ?? (pitch == nil ? nil : 0) else {
            feedback = "请只说一个音名，例如“咪”或 Mi。"
            if answerMode == .speech { continueQuiz(mode: .speech, advance: false) }
            return
        }
        let matches = pitch.map { $0 == note } ?? (index == SpokenNote.index(for: note))
        if matches {
            let mode = answerMode
            correct = true; quizProgress.record(firstAttemptCorrect: !wrongThisQuestion)
            stop(); feedback = "答对啦！🌸 马上出下一题。"
            continueQuiz(mode: mode, advance: true)
        } else {
            wrongThisQuestion = true; feedback = "还差一点，看看音符在线上还是间里，再试一次。"
            if answerMode == .speech { continueQuiz(mode: .speech, advance: false) }
        }
    }
    func listenPiano(waitForRelease: Bool = false) {
        stop(); answerMode = .piano; gate.reset(); waitForPianoRelease = waitForRelease; pianoQuietSince = nil; feedback = "一次弹一个音，注意音区；答对后继续弹下一题。"
        microphone.onFrame = { [weak self] frame in
            guard let self, !self.correct else { return }
            if self.waitForPianoRelease {
                if frame.rms < 0.008 {
                    if self.pianoQuietSince == nil { self.pianoQuietSince = frame.time }
                    if frame.time - (self.pianoQuietSince ?? frame.time) >= 0.08 { self.waitForPianoRelease = false; self.gate.reset() }
                } else { self.pianoQuietSince = nil; self.feedback = "先松开上一个琴键，让余音变轻，再弹新音。" }
                return
            }
            if let pitch = self.gate.process(frame, reference: self.microphone.reference, threshold: 0.008) { self.submit(SpokenNote.index(for: pitch), pitch: pitch) }
        }
        microphone.start()
    }
    func speak() {
        if speech.active { stop(); feedback = "语音已暂停，点击说音名可继续。"; return }
        startSpeaking()
    }
    private func startSpeaking() {
        guard !quizDone, !correct else { return }
        stop(); answerMode = .speech
        speech.answer = { [weak self] text in self?.submit(SpokenNote.parse(text)) }
        speech.retrySilence = { [weak self] in
            guard let self, self.answerMode == .speech, !self.quizDone else { return }
            self.continueQuiz(mode: .speech, advance: false)
        }
        speech.start()
    }
}
