import SwiftUI
import AVFoundation
import Speech

/// Speech is explicitly local; unsupported devices retain piano and button answers.
final class NoteSpeech: ObservableObject {
    @Published private(set) var active = false
    @Published private(set) var message = ""
    var answer: ((String) -> Void)?
    private var engine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recognition: SFSpeechRecognitionTask?
    private var deadline: DispatchWorkItem?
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
                    if let result { self.text = result.bestTranscription.formattedString; self.message = "听到：\(self.text)" }
                    if result?.isFinal == true { self.deliver() }
                    else if error != nil { self.fail("没能识别清楚，请再说一次，或点击音名回答。") }
                }
            }
            try e.start(); message = "说一个音名，结束后点“说完了”。"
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
            if self.text.isEmpty { self.fail("没有听清音名，请重试或点击音名回答。") } else { self.deliver() }
        }
        deadline = item; DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
    }
    private func deliver() { let value = text; stop(); message = "听到：\(value)"; answer?(value) }
    private func fail(_ value: String) { stop(); message = value }
    func stop() {
        generation = UUID(); deadline?.cancel(); deadline = nil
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
    @Published var note = 60
    @Published var lower = false
    @Published var correct = false
    @Published var revealed = false
    @Published var question = 1
    @Published var firstCorrect = 0
    @Published var quizDone = false
    private var wrongThisQuestion = false
    private var gate = NoteGate()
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
        running = false; timer?.invalidate(); timer = nil; sound.stop(); demo.stop()
        microphone.onReady = nil; microphone.onFrame = nil; microphone.onStop = nil
        microphone.stop(); speech.stop(); epoch = nil
    }
    func demoRhythm(_ lesson: RhythmLesson, bpm: Double) {
        stop(); rhythmDone = false; feedback = "先听一遍，再跟着练。"
        let events = lesson.beats.enumerated().map { i, beat in
            ScoreEvent(beat: beat, duration: lesson.id == "rest" ? 0.5 : (i + 1 < lesson.beats.count ? lesson.beats[i + 1] : lesson.length) - beat, right: [72], left: [])
        }
        do { let file = try PianoPreviewAudio.file(score: PianoScore(id: "demo", title: "", detail: "", beatsPerBar: 4, events: events), hands: .right, bpm: bpm); try demo.play(file: file) }
        catch { feedback = error.localizedDescription }
    }
    func startRhythm(_ lesson: RhythmLesson, bpm: Double, piano: Bool) {
        stop(); rhythmDone = false; attempt = RhythmAttempt(lesson: lesson, bpm: bpm); lastAttack = -.infinity
        feedback = piano ? "正在打开麦克风…" : "倒计时后，点击大圆鼓跟拍。"
        if piano {
            microphone.onReady = { [weak self] in self?.beginRhythm() }
            microphone.onFrame = { [weak self] frame in
                guard let self, self.running, frame.rms >= 0.008, let attack = frame.onsetTime, attack > self.lastAttack + 0.08 else { return }
                self.lastAttack = attack; self.rhythmHit(at: attack)
            }
            microphone.onStop = { [weak self] in
                guard let self, self.running else { return }
                self.stop(); self.feedback = "麦克风已中断，请重新开始这一轮。"
            }
            microphone.start()
        } else { beginRhythm() }
    }
    private func beginRhythm() {
        guard let attempt else { return }
        epoch = ProcessInfo.processInfo.systemUptime + 4 * attempt.secondsPerBeat
        elapsed = -4 * attempt.secondsPerBeat; running = true
        sound.play(beats: 4, secondsPerBeat: attempt.secondsPerBeat, remaining: 4 * attempt.secondsPerBeat)
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            guard let self, let epoch = self.epoch, let attempt = self.attempt else { return }
            self.elapsed = ProcessInfo.processInfo.systemUptime - epoch
            if self.elapsed >= attempt.lesson.length * attempt.secondsPerBeat + 0.2 {
                self.stop(); self.rhythmDone = true
                self.feedback = "完成啦！\(attempt.score) 分 · 漏拍 \(attempt.misses) · 多拍 \(attempt.extras) · 偏早 \(attempt.early) · 偏晚 \(attempt.late)"
                self.save(TrainingRecord(title: attempt.lesson.title, score: attempt.score, detail: self.feedback))
            }
        }
    }
    func rhythmHit(at time: Double = ProcessInfo.processInfo.systemUptime) {
        guard running, let epoch, time >= epoch else { return }
        if let error = attempt?.hit(at: time - epoch), let attempt {
            feedback = abs(error) <= attempt.tolerance ? "真稳！🌸" : error < 0 ? "早了一点，等一等。" : "晚了一点，再跟紧一些。"
        } else { feedback = "这一下没有对到拍点，继续跟拍。" }
    }
    func resetQuiz(_ clef: NoteClef) { stop(); question = 1; firstCorrect = 0; quizDone = false; nextNote(clef) }
    func nextNote(_ clef: NoteClef) {
        stop(); speech.clearMessage(); correct = false; revealed = false; wrongThisQuestion = false; gate.reset()
        note = clef.pool.filter { $0 != note }.randomElement() ?? 60
        lower = clef == .bass || (clef == .mixed && note < 60)
        feedback = "看清音符，弹出来或说出音名。"
    }
    func nextQuestion(_ clef: NoteClef) {
        guard correct else { return }
        if question >= 10 {
            stop(); quizDone = true; feedback = "完成十道题！首次答对 \(firstCorrect) / 10。"
            save(TrainingRecord(title: "识谱 · " + clef.rawValue, score: firstCorrect * 10, detail: feedback))
        } else { question += 1; nextNote(clef) }
    }
    func reveal() { wrongThisQuestion = true; revealed = true; feedback = "这是 \(Music.solfege(note))（\(Music.name(note))）。再试一次吧。" }
    func submit(_ index: Int?, pitch: Int? = nil) {
        guard !correct, !quizDone else { return }
        guard let index = index ?? (pitch == nil ? nil : 0) else { feedback = "请只说一个音名，例如“咪”或 Mi。"; return }
        let matches = pitch.map { $0 == note } ?? (index == SpokenNote.index(for: note))
        if matches {
            correct = true; if !wrongThisQuestion { firstCorrect += 1 }; stop(); feedback = "答对啦！🌸 点下一题继续。"
        } else { wrongThisQuestion = true; feedback = "还差一点，看看音符在线上还是间里，再试一次。" }
    }
    func listenPiano() {
        stop(); gate.reset(); feedback = "一次弹一个音，注意音区。"
        microphone.onFrame = { [weak self] frame in
            guard let self, !self.correct else { return }
            if let pitch = self.gate.process(frame, reference: self.microphone.reference, threshold: 0.008) { self.submit(SpokenNote.index(for: pitch), pitch: pitch) }
        }
        microphone.start()
    }
    func speak() {
        if speech.active { speech.finish(); return }
        stop(); speech.answer = { [weak self] text in self?.submit(SpokenNote.parse(text)) }; speech.start()
    }
}
