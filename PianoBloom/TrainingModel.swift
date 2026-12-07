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
    private var recognizer: SFSpeechRecognizer?
    private var deadline: DispatchWorkItem?
    private var stableUtterance: DispatchWorkItem?
    private var generation = UUID()
    private var lease: UUID?
    private var text = ""
    func start() {
        stop(); text = ""; active = true; message = "正在申请语音权限…"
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
        self.recognizer = recognizer
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker])
            try session.setActive(true); lease = AudioSessionOwnership.shared.claim(capturing: true)
            let e = AVAudioEngine(), req = SFSpeechAudioBufferRecognitionRequest()
            req.requiresOnDeviceRecognition = true; req.shouldReportPartialResults = true
            req.contextualStrings = SpokenNote.recognitionHints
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
                            if !value.isEmpty {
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
                    else if error != nil {
                        if !self.text.isEmpty { self.deliver() }
                        else { self.fail("没有识别清楚，正在重新聆听；也可以点击音名回答。"); self.retrySilence?() }
                    }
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
        request?.endAudio(); request = nil; recognition?.cancel(); recognition = nil; recognizer = nil; active = false
        if let lease { self.lease = nil; if AudioSessionOwnership.shared.release(lease) { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) } }
    }
}

private final class QuizAnswerFeedback: NSObject, AVSpeechSynthesizerDelegate {
    private let speaker = AVSpeechSynthesizer()
    private var player: AVAudioPlayer?
    private var lease: UUID?
    private var utterance: AVSpeechUtterance?
    private var completion: (() -> Void)?
    private var deadline: DispatchWorkItem?
    override init() { super.init(); speaker.delegate = self }
    private func activate() throws {
        try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        try AVAudioSession.sharedInstance().setActive(true)
        lease = AudioSessionOwnership.shared.claim()
    }
    func say(_ index: Int, completion: @escaping () -> Void) {
        stop(); self.completion = completion
        do {
            try activate()
            let value = AVSpeechUtterance(string: ["哆", "来", "咪", "发", "嗦", "拉", "西"][index])
            value.voice = AVSpeechSynthesisVoice(language: "zh-CN"); value.rate = 0.40
            utterance = value; speaker.speak(value)
            let work = DispatchWorkItem { [weak self, weak value] in
                guard let self, self.utterance === value else { return }; self.complete()
            }
            deadline = work; DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
        } catch { complete() }
    }
    func wrong() { tone(correct: false) }
    func success() { tone(correct: true) }
    private func tone(correct: Bool) {
        stop()
        do {
            try activate()
            let count = 3520, rate = 16000.0
            var data = Data()
            func word(_ v: UInt32, _ n: Int) { for i in 0..<n { data.append(UInt8((v >> (i * 8)) & 255)) } }
            data.append(Data("RIFF".utf8)); word(UInt32(36 + count * 2), 4); data.append(Data("WAVEfmt ".utf8)); word(16,4); word(1,2); word(1,2); word(16000,4); word(32000,4); word(2,2); word(16,2); data.append(Data("data".utf8)); word(UInt32(count * 2),4)
            for i in 0..<count {
                let t = Double(i) / rate, local = t < 0.11 ? t : t - 0.11
                let value = sin(2 * .pi * (correct ? (t < 0.11 ? 660.0 : 880.0) : (t < 0.11 ? 330.0 : 220.0)) * local) * min(1, local / 0.004) * exp(-local * 25) * 0.25
                word(UInt32(UInt16(bitPattern: Int16(value * 30000))), 2)
            }
            let audio = try AVAudioPlayer(data: data); player = audio; audio.volume = 0.8
            guard audio.prepareToPlay(), audio.play() else { throw PianoPreviewError.playback }
            let work = DispatchWorkItem { [weak self] in self?.stop() }; deadline = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
        } catch { stop() }
    }
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        DispatchQueue.main.async { [weak self, weak utterance] in
            guard let self, self.utterance === utterance else { return }; self.complete()
        }
    }
    private func complete() { let callback = completion; stop(); callback?() }
    func stop() {
        deadline?.cancel(); deadline = nil; completion = nil; utterance = nil
        if speaker.isSpeaking { speaker.stopSpeaking(at: .immediate) }
        player?.stop(); player = nil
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
    private var idleStop: RhythmIdleStop?
    private var inputGate = RhythmInputGate()
    private var awaitingRhythmStart = false
    private var rhythmRecorder: RhythmAudioRecorder?
    private var hasAcousticInput = false
    private var queuedRhythmStart: (RhythmLesson, Double)?
    private let quizSound = QuizAnswerFeedback()
    @Published private(set) var latestRecording = LatestRhythmAudio.existing
    @Published private(set) var savingRecording = false
    @Published private(set) var recordingMessage = ""
    @Published private(set) var playingRecording = false
    private var recordedPlayer: AVAudioPlayer?
    private var recordedPlaybackLease: UUID?
    private var recordedPlaybackTimer: Timer?
    @Published var tapCount = 0
    @Published var tapFlash = false
    @Published private(set) var quizProgress = ContinuousQuizProgress()
    var answered: Int { quizProgress.completed }
    var firstCorrect: Int { quizProgress.firstCorrect }
    var quizDone: Bool { quizProgress.ended }
    var question: Int { max(1, quizProgress.completed + (correct ? 0 : 1)) }
    private enum AnswerMode { case manual, piano, speech }
    private var answerMode: AnswerMode = .manual
    @Published private(set) var study = NoteStudyProgress()
    @Published private(set) var studyNotes = [StudyNote(midi: 60, bass: false)]
    @Published private(set) var studyIndex = 0
    @Published private(set) var studyReview = false
    @Published private(set) var noteWrong = false
    @Published private(set) var spokenResult: SpokenAnswerResult?
    @Published private(set) var readingMetrics = NoteReadingMetrics()
    private var readingClock = ReadingQuestionClock()
    private var recordedFirstAttempt = false
    private var wrongThisNote = false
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
        if let data = UserDefaults.standard.data(forKey: "noteStudyV1"), let saved = try? JSONDecoder().decode(NoteStudyProgress.self, from: data) { study = saved }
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
        awaitingRhythmStart = false; idleStop = nil; queuedRhythmStart = nil; quizSound.stop()
        running = false; rhythmDemo = false; timer?.invalidate(); timer = nil; sound.stop(); demo.stop(); stopRecordingPlayback()
        microphone.onReady = nil; microphone.onFrame = nil; microphone.onClap = nil; microphone.onAudioSamples = nil; microphone.onStop = nil
        microphone.stop(); speech.stop(); epoch = nil
        if let recorder = rhythmRecorder {
            rhythmRecorder = nil; savingRecording = true
            let keep = hasAcousticInput
            recorder.finish(keep: keep) { [weak self] result in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.savingRecording = false
                    switch result {
                    case .success(let url):
                        if let url { self.latestRecording = url; self.recordingMessage = "已保存最近一轮声音录音。" }
                        else { self.recordingMessage = "本轮未保存新的声音，原录音仍保留。" }
                    case .failure(let error): self.recordingMessage = "录音未能保存，原录音仍保留：" + error.localizedDescription
                    }
                    if let next = self.queuedRhythmStart { self.queuedRhythmStart = nil; self.startRhythm(next.0, bpm: next.1) }
                }
            }
        }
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
    func startRhythm(_ lesson: RhythmLesson, bpm: Double) {
        guard !savingRecording else { queuedRhythmStart = (lesson, bpm); feedback = "正在保存上一轮录音，保存后开始新节奏。"; return }
        stop(); rhythmDone = false; attempt = RhythmAttempt(lesson: lesson, bpm: bpm); tapCount = 0
        endlessRhythm = true; rhythmCycle = 0; rhythmRounds = [0: RhythmAttempt(lesson: lesson, bpm: bpm)]
        inputGate = RhythmInputGate(); hasAcousticInput = false; awaitingRhythmStart = true; recordingMessage = ""
        do { rhythmRecorder = try RhythmAudioRecorder() } catch { recordingMessage = "录音不可用：" + error.localizedDescription }
        if let recorder = rhythmRecorder {
            microphone.onAudioSamples = { samples, rate, time in recorder.append(samples, sampleRate: rate, startTime: time) }
        }
        feedback = "正在打开麦克风；拍手、点拍或弹琴都可以。"
        microphone.onReady = { [weak self] in
            guard let self else { return }
            if self.awaitingRhythmStart { self.beginRhythm() }
        }
        microphone.onClap = { [weak self] attack in
            guard let self, self.running, let epoch = self.epoch, attack >= epoch else { return }
            self.hasAcousticInput = true
            self.rhythmHit(at: attack)
        }
        microphone.onStop = { [weak self] in
            guard let self else { return }
            if self.running { self.feedback = "收音已停止，仍可继续点拍；要重新收音请结束后再开始。" }
            else if self.awaitingRhythmStart {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.awaitingRhythmStart, !self.running else { return }
                    self.beginRhythm(); self.feedback = "麦克风暂不可用，可以点拍；预备四拍后开始。"
                }
            }
        }
        microphone.start()
    }
    func touchRhythm(_ lesson: RhythmLesson, bpm: Double) {
        if !running {
            if !microphone.requesting { startRhythm(lesson, bpm: bpm) }
            return
        }
        guard let epoch, ProcessInfo.processInfo.systemUptime >= epoch else { feedback = "现在是预备倒数，结束后再打拍。"; return }
        rhythmHit(at: ProcessInfo.processInfo.systemUptime)
    }
    private func beginRhythm() {
        guard !running, let attempt else { return }
        awaitingRhythmStart = false
        feedback = "预备 4、3、2、1！之后拍手、点拍或弹琴都可以。"
        epoch = ProcessInfo.processInfo.systemUptime + 4 * attempt.secondsPerBeat
        elapsed = -4 * attempt.secondsPerBeat; running = true
        if let epoch { idleStop = RhythmIdleStop(start: epoch); rhythmRecorder?.begin(at: epoch) }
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
            if let idle = self.idleStop, idle.expired(at: ProcessInfo.processInfo.systemUptime - 0.15) {
                let end = max(0, (idle.lastInput ?? epoch) - epoch) + (idle.lastInput == nil ? 0 : 0.001)
                self.finishRhythm(at: end); self.feedback = "两秒没有收到新的打拍，已自动结束。 " + self.feedback
            }
        }
        if let timer { RunLoop.main.add(timer, forMode: .common) }
    }
    func rhythmError(cycle: Int, index: Int) -> Double? {
        rhythmRounds[cycle]?.errors[index]
    }
    func finishRhythm(at cutoff: Double? = nil) {
        guard running, let epoch, let attempt else { stop(); return }
        let total = cutoff ?? (ProcessInfo.processInfo.systemUptime - epoch)
        guard total >= 0 else { stop(); rhythmDone = false; feedback = "已取消预备，准备好后再开始。"; return }
        let period = attempt.lesson.length * attempt.secondsPerBeat
        var totals = RhythmTotals()
        if endlessRhythm {
            let finalCycle = Int(total / period)
            for cycle in 0...finalCycle {
                let round = rhythmRounds[cycle] ?? RhythmAttempt(lesson: attempt.lesson, bpm: attempt.bpm)
                let partial = cycle == finalCycle ? total - Double(cycle) * period : nil
                if cycle < finalCycle || (partial ?? 0) > 0.02 || !round.errors.isEmpty || round.extras > 0 { totals.add(round, through: partial) }
            }
        } else { totals.add(self.attempt ?? attempt, through: min(total, period)) }
        stop(); rhythmDone = true
        feedback = "完成啦！\(totals.score) 分 · 跟上 \(totals.hits - totals.early - totals.late) · 漏拍 \(totals.misses) · 多拍 \(totals.extras) · 偏早 \(totals.early) · 偏晚 \(totals.late)"
        save(TrainingRecord(title: attempt.lesson.title + " · \(Int(attempt.bpm)) BPM", score: totals.score, detail: feedback))
    }
    private func rhythmHit(at time: Double) {
        guard running, let epoch, time >= epoch, let current = attempt, inputGate.accept(at: time) else { return }
        idleStop?.record(at: time)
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
    func playLatestRecording() {
        guard !running, !rhythmDemo, !savingRecording, !microphone.requesting else { return }
        if playingRecording { stopRecordingPlayback(); return }
        guard let url = latestRecording else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default); try session.setActive(true)
            recordedPlaybackLease = AudioSessionOwnership.shared.claim()
            let player = try AVAudioPlayer(contentsOf: url)
            guard player.prepareToPlay(), player.play() else { throw PianoPreviewError.playback }
            recordedPlayer = player; playingRecording = true
            recordedPlaybackTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
                guard let self else { return }
                if self.recordedPlayer?.isPlaying != true { self.stopRecordingPlayback() }
            }
        } catch { stopRecordingPlayback(); recordingMessage = "录音无法播放：" + error.localizedDescription }
    }
    private func stopRecordingPlayback() {
        recordedPlayer?.stop(); recordedPlayer = nil; recordedPlaybackTimer?.invalidate(); recordedPlaybackTimer = nil; playingRecording = false
        if let lease = recordedPlaybackLease {
            recordedPlaybackLease = nil
            if AudioSessionOwnership.shared.release(lease) { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
        }
    }
    private func saveStudy() {
        if let data = try? JSONEncoder().encode(study) { UserDefaults.standard.set(data, forKey: "noteStudyV1") }
    }
    func resetQuiz(stage: NoteStudyStage? = nil) {
        if let stage {
            if !quizDone, readingMetrics.notes > 0 { endQuiz() }
            study.select(stage); saveStudy()
        }
        stop(); spokenResult = nil; readingMetrics = NoteReadingMetrics(); quizProgress.reset(); newStudyQuestion()
    }
    private func newStudyQuestion() {
        stop(); speech.clearMessage(); correct = false; revealed = false; noteWrong = false
        wrongThisQuestion = false; wrongThisNote = false; recordedFirstAttempt = false; gate.reset()
        let previous = StudyNote(midi: note, bass: lower)
        let question = study.question(previous: previous)
        studyNotes = question.notes; studyIndex = 0; studyReview = question.review
        note = studyNotes[0].midi; lower = studyNotes[0].bass
        readingClock.begin(at: ProcessInfo.processInfo.systemUptime)
        feedback = studyReview ? "复习一个容易混淆的位置，再认一认。" : studyNotes.count > 1 ? "从左到右，一个音一个音读出或弹出，不要求速度。" : "先看谱号，再看线和间，答对自动下一题。"
    }
    private func nextStudyTarget() {
        guard correct, !quizDone else { return }
        if studyIndex + 1 < studyNotes.count {
            stop(); studyIndex += 1
            note = studyNotes[studyIndex].midi; lower = studyNotes[studyIndex].bass
            correct = false; revealed = false; noteWrong = false; wrongThisNote = false; recordedFirstAttempt = false; gate.reset()
            readingClock.begin(at: ProcessInfo.processInfo.systemUptime)
            feedback = "继续读右边的下一个音。"
        } else {
            let advanced = study.advanceIfReady(); saveStudy(); newStudyQuestion()
            if advanced { feedback = "这组音已经很熟悉啦！试试" + study.stage.title + "。" }
        }
    }
    func endQuiz() {
        guard !quizDone else { return }
        stop(); quizProgress.end()
        readingClock.pause(at: ProcessInfo.processInfo.systemUptime)
        let score = readingMetrics.accuracy ?? 0
        let average = String(format: "%.1f", readingMetrics.averageSeconds ?? 0)
        feedback = "本轮完成 \(answered) 题、\(readingMetrics.completedNotes) 个音 · 首答正确率 \(score)% · 每音平均 \(average) 秒。"
        saveStudy(); save(TrainingRecord(title: "识谱 · " + study.stage.title, score: score, detail: feedback))
    }
    private func continueQuiz(mode: AnswerMode, advance: Bool, delay: Double? = nil) {
        let token = quizToken
        let task = DispatchWorkItem { [weak self] in
            guard let self, self.quizToken == token, !self.quizDone else { return }
            if advance { self.nextStudyTarget() }
            switch mode {
            case .manual: break
            case .piano: self.listenPiano(waitForRelease: advance)
            case .speech: self.startSpeaking()
            }
        }
        quizTask?.cancel(); quizTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + (delay ?? (advance ? 0.8 : 0.7)), execute: task)
    }
    private func markStudyMistake() {
        if !recordedFirstAttempt { readingMetrics.firstAttempt(correct: false); recordedFirstAttempt = true }
        wrongThisQuestion = true; noteWrong = true
        if !wrongThisNote { study.markMistake(studyNotes[studyIndex]); saveStudy() }
        wrongThisNote = true
    }
    func reveal() { markStudyMistake(); revealed = true; feedback = "这是 \(Music.solfege(note))（\(Music.name(note))）。再试一次吧。" }
    func positionHint() { markStudyMistake(); feedback = study.stage.hint }
    func submit(_ index: Int?, pitch: Int? = nil) {
        guard !correct, !quizDone else { return }
        guard let index = index ?? (pitch == nil ? nil : 0) else {
            feedback = "没有认清音名，未判对错。请再说一个音名，例如“咪”或 Mi。"
            if answerMode == .speech { continueQuiz(mode: .speech, advance: false) }
            return
        }
        let matches = pitch.map { $0 == note } ?? (index == SpokenNote.index(for: note))
        if matches {
            let mode = answerMode
            correct = true; noteWrong = false
            if !recordedFirstAttempt { readingMetrics.firstAttempt(correct: true); recordedFirstAttempt = true }
            readingMetrics.complete(seconds: readingClock.elapsed(at: ProcessInfo.processInfo.systemUptime))
            readingClock.pause(at: ProcessInfo.processInfo.systemUptime)
            study.record(studyNotes[studyIndex], firstAttempt: !wrongThisNote)
            if studyIndex + 1 == studyNotes.count {
                quizProgress.record(firstAttemptCorrect: !wrongThisQuestion); study.finishQuestion()
            }
            saveStudy()
            stop(); feedback = studyIndex + 1 < studyNotes.count ? "答对啦！🌸 继续下一个音。" : "答对啦！🌸 马上出下一题。"
            if mode == .manual {
                let token = quizToken
                quizSound.say(index) { [weak self] in
                    guard let self, self.quizToken == token, !self.quizDone else { return }
                    self.continueQuiz(mode: .manual, advance: true, delay: 0.15)
                }
            } else {
                if mode == .speech { quizSound.success() }
                continueQuiz(mode: mode, advance: true, delay: mode == .speech ? 1.4 : nil)
            }
        } else {
            markStudyMistake(); feedback = "还差一点，看看音符在线上还是间里，再试一次。"
            if answerMode == .manual || answerMode == .speech { quizSound.wrong() }
            if answerMode == .speech { continueQuiz(mode: .speech, advance: false, delay: 1.2) }
        }
    }
    func pauseQuiz() {
        readingClock.pause(at: ProcessInfo.processInfo.systemUptime)
        stop(); feedback = "已暂停，用时也暂停；准备好再继续。"
    }
    func listenPiano(waitForRelease: Bool = false) {
        readingClock.resume(at: ProcessInfo.processInfo.systemUptime)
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
        if speech.active { pauseQuiz(); return }
        startSpeaking()
    }
    private func startSpeaking() {
        guard !quizDone, !correct else { return }
        readingClock.resume(at: ProcessInfo.processInfo.systemUptime)
        stop(); answerMode = .speech
        speech.answer = { [weak self] text in
            guard let self, self.answerMode == .speech, !self.quizDone else { return }
            let result = SpokenAnswerResult(text: text, expectedMidi: self.note)
            self.spokenResult = result
            self.submit(result.noteIndex)
        }
        speech.retrySilence = { [weak self] in
            guard let self, self.answerMode == .speech, !self.quizDone else { return }
            self.continueQuiz(mode: .speech, advance: false)
        }
        speech.start()
    }
}
