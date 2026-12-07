import AVFoundation
import SwiftUI

enum SolfegeActivity: String, CaseIterable { case listen = "听唱谱", sing = "我来唱" }

/// Collects system Chinese speech in memory. Rendering, not pitchMultiplier,
/// tunes the voiced syllables to exact score periods and lengths.
private final class SolfegeVoiceBank: NSObject, AVSpeechSynthesizerDelegate {
    private var speech: AVSpeechSynthesizer?
    private var utterance: AVSpeechUtterance?
    private var samples: [String: SolfegeVoiceSample] = [:]
    private var generation = UUID()
    private var collected: [Float] = []
    private var rate = 22050.0
    private var finishWord: ((Result<SolfegeVoiceSample, Error>) -> Void)?
    func stop() {
        generation = UUID(); finishWord = nil; utterance = nil
        speech?.delegate = nil
        if speech?.isSpeaking == true { speech?.stopSpeaking(at: .immediate) }
        speech = nil; collected = []
    }
    func prepare(words: [String], progress: @escaping (Int, Int) -> Void,
                 completion: @escaping (Result<[String: SolfegeVoiceSample], Error>) -> Void) {
        stop()
        let id = generation
        func next(_ index: Int) {
            guard self.generation == id else { return }
            if index == words.count { completion(.success(self.samples)); return }
            progress(index, words.count)
            let word = words[index]
            if self.samples[word] != nil { next(index + 1); return }
            guard let voice = AVSpeechSynthesisVoice(language: "zh-CN") else {
                completion(.failure(VoiceError.unavailable)); return
            }
            // A fresh writer avoids cancel/requeue races with an earlier utterance.
            let writer = AVSpeechSynthesizer()
            writer.delegate = self
            self.speech = writer
            self.collected = []; self.rate = 22050
            let utterance = AVSpeechUtterance(string: word)
            utterance.voice = voice; utterance.rate = 0.42
            self.utterance = utterance
            self.finishWord = { result in
                guard self.generation == id else { return }
                switch result {
                case .failure(let error): self.stop(); completion(.failure(error))
                case .success(let sample):
                    self.samples[word] = sample
                    // Leave the writer's terminal callback before preparing the next syllable.
                    DispatchQueue.main.async { next(index + 1) }
                }
            }
            writer.write(utterance) { [weak self, weak writer] buffer in
                guard let pcm = buffer as? AVAudioPCMBuffer else { return }
                let count = Int(pcm.frameLength), channels = Int(pcm.format.channelCount)
                let sampleRate = pcm.format.sampleRate
                var values = [Float](repeating: 0, count: count)
                if channels > 0, let data = pcm.floatChannelData {
                    for frame in 0..<count {
                        for channel in 0..<channels {
                            values[frame] += pcm.format.isInterleaved ? data[0][frame * channels + channel] / Float(channels) : data[channel][frame] / Float(channels)
                        }
                    }
                } else if channels > 0, let data = pcm.int16ChannelData {
                    for frame in 0..<count {
                        for channel in 0..<channels {
                            let value = pcm.format.isInterleaved ? data[0][frame * channels + channel] : data[channel][frame]
                            values[frame] += Float(value) / (32768 * Float(channels))
                        }
                    }
                }
                DispatchQueue.main.async {
                    guard let self, let writer, self.generation == id,
                          self.speech === writer, self.finishWord != nil else { return }
                    if count <= 1 { self.completeWord() }
                    else {
                        self.collected += values; self.rate = sampleRate
                        if self.collected.count > Int(sampleRate * 5) { self.failWord(VoiceError.unavailable) }
                    }
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self, weak writer] in
                guard let self, let writer, self.generation == id, self.speech === writer,
                      self.finishWord != nil else { return }
                self.failWord(VoiceError.timeout)
            }
        }
        next(0)
    }
    private func completeWord() {
        guard let finish = finishWord else { return }
        finishWord = nil
        guard !collected.isEmpty else { finish(.failure(VoiceError.unavailable)); return }
        finish(.success(SolfegeVoiceSample(samples: collected, sampleRate: rate)))
    }
    private func failWord(_ error: Error) {
        let finish = finishWord; finishWord = nil; finish?(.failure(error))
    }
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.speech === synthesizer, self.utterance === utterance else { return }
            self.completeWord()
        }
    }
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.speech === synthesizer, self.utterance === utterance else { return }
            self.failWord(VoiceError.unavailable)
        }
    }
    enum VoiceError: LocalizedError {
        case unavailable, render, timeout, playback
        var errorDescription: String? {
            switch self {
            case .unavailable: return "系统中文语音暂不可用。请在系统设置的朗读内容中下载中文语音，再返回重试。"
            case .render: return "当前中文语音无法合成唱谱，请更换中文语音后重试。"
            case .timeout: return "唱谱准备超时，已停止。可以点击重试；若仍失败，请确认系统中文语音已下载。"
            case .playback: return "唱谱声音未能开始播放，请重试。"
            }
        }
    }
}

final class SolfegeModel: ObservableObject {
    let score: PianoScore
    let bpm: Double
    let countdownSound: Bool
    let microphone = Microphone()
    @Published var activity: SolfegeActivity = .sing
    @Published var mode: SingingMode = .follow
    @Published private(set) var following: SingingFollowAssessment
    @Published var hand: PracticeHands = .right
    @Published var octave = 0
    @Published var automaticVoiceRange = true
    @Published private(set) var heardVoice = "等待人声"
    private var voiceRange = SingingVoiceRange()
    private var lastVoiceDisplay = -Double.infinity
    var voiceRangeStatus: String {
        guard automaticVoiceRange else { return "按所选音区判断" }
        guard let shift = voiceRange.semitones else { return "先唱稳第一个音，自动确定人声音区" }
        return shift == 0 ? "人声音区：原谱" : "人声音区：\(shift > 0 ? "高" : "低")\(abs(shift) / 12)个八度"
    }
    @Published private(set) var preparing = false
    @Published private(set) var preparationProgress = 0.0
    @Published private(set) var preparationFailed = false
    @Published private(set) var running = false
    @Published private(set) var completed = false
    @Published private(set) var elapsed = 0.0
    @Published private(set) var assessment: SingingAssessment
    @Published private(set) var feedback = "先听 App 唱一遍，再试着自己唱。"
    @Published private(set) var diagnosing = false
    @Published private(set) var savingDiagnostic = false
    @Published private(set) var latestDiagnostic: URL?
    @Published private(set) var diagnosticMessage = ""
    private var diagnosticRecorder: RhythmAudioRecorder?
    private var diagnosticDeadline: DispatchWorkItem?
    private static var diagnosticFolder: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("SingingDiagnostic", isDirectory: true)
    }
    private static var diagnosticURL: URL { diagnosticFolder.appendingPathComponent("latest-rhythm.m4a") }
    private let bank = SolfegeVoiceBank()
    private let countSound = CountInSound()
    private let renderQueue = DispatchQueue(label: "com.pianobloom.solfege.render", qos: .userInitiated)
    private var playbackSessionToken: UUID?
    private var player: AVAudioPlayer?
    private var timer: Timer?
    private var epoch: Double?
    private var generation = UUID()
    private var preparationJob: SolfegePreparationJob?
    var notes: [SingingNote] { assessment.notes }
    var position: Int {
        if activity == .sing { return mode == .follow ? following.position : assessment.position }
        return notes.lastIndex(where: { $0.start <= elapsed }) ?? 0
    }
    var scorePosition: Int { completed && activity == .listen ? score.events.count : (position < notes.count ? notes[position].sourceIndex : score.events.count) }
    var countIn: Int? { running && activity == .sing && elapsed < 0 ? Int(ceil(-elapsed / (60 / bpm))) : nil }
    var singingResults: [Int: SingingResult] { mode == .follow ? following.results : assessment.results }
    var singingPitchScore: Int { singingResults.isEmpty ? 0 : singingResults.values.reduce(0) { $0 + $1.pitchScore } / singingResults.count }
    func startPractice() { stop(); activity = .sing; toggle() }
    func listen() { stop(); activity = .listen; toggle() }
    var judgments: [Int: EventJudgment] {
        Dictionary(uniqueKeysWithValues: singingResults.map { index, result in
            let note = notes[index]
            let heard: Set<Int> = result.cents.map { Set([Int((Double(note.midi) + $0 / 100).rounded())]) } ?? []
            return (note.sourceIndex, EventJudgment(grade: result.grade, error: result.timingError, heard: heard))
        })
    }
    init(score: PianoScore, bpm: Double, countdownSound: Bool) {
        self.score = score; self.bpm = bpm; self.countdownSound = countdownSound
        if FileManager.default.fileExists(atPath: Self.diagnosticURL.path) { latestDiagnostic = Self.diagnosticURL }
        let initialAssessment = SingingAssessment(score: score, hand: .right, bpm: bpm, octave: 0)
        assessment = initialAssessment
        following = SingingFollowAssessment(notes: initialAssessment.notes)
        microphone.recognitionEngine = .basic // Human voice uses single-pitch YIN, never the piano model.
        microphone.polyphonic = false
        microphone.humanVoice = true
        microphone.onReady = { [weak self] in
            guard let self else { return }
            if self.diagnosing { self.startDiagnosticClock() } else { self.startSingingClock() }
        }
        microphone.onFrame = { [weak self] frame in self?.receive(frame) }
        microphone.onStop = { [weak self] in
            guard let self else { return }
            if self.diagnosing {
                if self.microphone.state == .denied { self.diagnosticMessage = "需要允许麦克风权限后才能录音。"; return }
                self.stop(); return
            }
            guard self.running, self.activity == .sing else { return }
            self.stop(); self.feedback = "聆听已暂停。"
        }
    }
    deinit { timer?.invalidate(); preparationJob?.cancel() }
    func configure() {
        stop()
        voiceRange = SingingVoiceRange(); heardVoice = "等待人声"; lastVoiceDisplay = -Double.infinity
        assessment = SingingAssessment(score: score, hand: hand, bpm: bpm, octave: automaticVoiceRange && activity == .sing ? 0 : octave)
        following = SingingFollowAssessment(notes: assessment.notes)
        completed = false; elapsed = 0
    }
    func toggle() {
        if running || preparing || microphone.requesting { stop(); return }
        configure()
        guard !notes.isEmpty else { feedback = "这个声部没有可唱的音符。"; return }
        if activity == .listen { prepareSong() }
        else { microphone.start() }
    }
    func stop() {
        diagnosing = false; diagnosticDeadline?.cancel(); diagnosticDeadline = nil
        microphone.onAudioSamples = nil
        if let recorder = diagnosticRecorder {
            diagnosticRecorder = nil; savingDiagnostic = true
            recorder.finish(keep: true) { [weak self] result in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.savingDiagnostic = false
                    switch result {
                    case .success(let url):
                        if let url { self.latestDiagnostic = url; self.diagnosticMessage = "录音已保存，可分享用于排查；不会自动上传。" }
                        else { self.diagnosticMessage = "没有录到新声音，旧录音保留。" }
                    case .failure(let error): self.diagnosticMessage = "录音未保存：" + error.localizedDescription
                    }
                }
            }
        }
        preparationJob?.cancel(); preparationJob = nil
        generation = UUID(); running = false; preparing = false
        timer?.invalidate(); timer = nil
        player?.stop(); player = nil; bank.stop(); countSound.stop()
        microphone.stop()
        if let token = playbackSessionToken {
            playbackSessionToken = nil
            if AudioSessionOwnership.shared.release(token) { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
        }
    }
    func recordDiagnostic() {
        guard !savingDiagnostic else { return }
        stop(); activity = .sing
        do {
            let recorder = try RhythmAudioRecorder(folder: Self.diagnosticFolder)
            diagnosticRecorder = recorder; diagnosing = true
            diagnosticMessage = "请先安静一秒，再用自然音量唱彩虹音阶前几个音。"
            microphone.onAudioSamples = { samples, rate, time in recorder.append(samples, sampleRate: rate, startTime: time) }
            microphone.start()
        } catch { diagnosticMessage = error.localizedDescription }
    }
    private func startDiagnosticClock() {
        diagnosticRecorder?.begin(at: ProcessInfo.processInfo.systemUptime)
        let work = DispatchWorkItem { [weak self] in self?.stop() }
        diagnosticDeadline = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: work)
    }
    private func prepareSong() {
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            try AVAudioSession.sharedInstance().setActive(true)
            playbackSessionToken = AudioSessionOwnership.shared.claim()
        } catch { feedback = error.localizedDescription; return }
        preparing = true; preparationFailed = false; preparationProgress = 0
        feedback = "正在准备中文唱名…"
        let id = generation, sequence = notes, length = assessment.length
        guard length <= 600 else { preparing = false; feedback = "曲子较长，请先选一个小段唱谱。"; return }
        let job = SolfegePreparationJob(timeout: 30)
        preparationJob = job
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in
            guard let self, self.generation == id, self.preparing else { return }
            self.failPreparation(SolfegeVoiceBank.VoiceError.timeout, id: id)
        }
        bank.prepare(words: Array(Set(notes.map { Solfege.word($0.midi) })).sorted(), progress: { [weak self] index, total in
            guard let self, self.generation == id else { return }
            self.preparationProgress = Double(index) / Double(max(1, total)) * 0.4
            self.feedback = "正在准备唱名 \(index + 1)/\(total)…"
        }) { [weak self] result in
            guard let self, self.generation == id else { return }
            switch result {
            case .failure(let error): self.failPreparation(error, id: id)
            case .success(let voices):
                self.renderQueue.async {
                    let rate = 16000.0
                    // Analyze each syllable once; reuse its voiced grain across pitches and lengths.
                    var grains: [String: SolfegeVoiceGrain] = [:]
                    for (word, voice) in voices {
                        guard let grain = SolfegeVoiceRenderer.prepare(voice, shouldCancel: { job.isCancelled }) else {
                            DispatchQueue.main.async {
                                self.failPreparation(job.isCancelled ? SolfegeVoiceBank.VoiceError.timeout : .render, id: id)
                            }; return
                        }
                        grains[word] = grain
                    }
                    var waveform = [Float](repeating: 0, count: Int((length + 0.15) * rate))
                    var cache: [String: [Float]] = [:]
                    for (index, note) in sequence.enumerated() {
                        guard !job.isCancelled else { return }
                        DispatchQueue.main.async {
                            guard self.generation == id, self.preparing else { return }
                            self.preparationProgress = 0.4 + 0.55 * Double(index) / Double(max(1, sequence.count))
                            self.feedback = "正在合成旋律 \(index + 1)/\(sequence.count)…"
                        }
                        let key = "\(note.midi)-\(note.duration)"
                        if cache[key] == nil {
                            guard let grain = grains[Solfege.word(note.midi)],
                                  let rendered = SolfegeVoiceRenderer.render(grain, midi: note.midi, duration: note.duration * 0.95, shouldCancel: { job.isCancelled }) else {
                                DispatchQueue.main.async {
                                    guard self.generation == id else { return }
                                    self.failPreparation(job.isCancelled ? SolfegeVoiceBank.VoiceError.timeout : .render, id: id)
                                }; return
                            }
                            cache[key] = rendered
                        }
                        let start = Int(note.start * rate)
                        for (offset, value) in cache[key]!.enumerated() where start + offset < waveform.count { waveform[start + offset] += value }
                    }
                    guard !job.isCancelled else { return }
                    let data = Self.wav(waveform, rate: UInt32(rate))
                    DispatchQueue.main.async {
                        guard self.generation == id else { return }
                        do {
                            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
                            try AVAudioSession.sharedInstance().setActive(true)
                            self.playbackSessionToken = AudioSessionOwnership.shared.claim()
                            self.player = try AVAudioPlayer(data: data)
                            guard let player = self.player, player.prepareToPlay(), player.play() else {
                                self.failPreparation(SolfegeVoiceBank.VoiceError.playback, id: id); return
                            }
                            self.preparationJob = nil; self.preparationProgress = 1
                            self.preparing = false; self.running = true
                            self.feedback = "合成唱谱示范 · 跟着亮起的音符一起唱。"
                            self.startTimer()
                        } catch { self.failPreparation(error, id: id) }
                    }
                }
            }
        }
    }
    private func failPreparation(_ error: Error, id: UUID) {
        guard generation == id else { return }
        stop() // Invalidates all late speech/render callbacks before a retry.
        preparationFailed = true; feedback = error.localizedDescription
    }
    private func startSingingClock() {
        guard activity == .sing else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let countDuration = Double(score.beatsPerBar) * 60 / bpm
        epoch = now + countDuration; elapsed = -countDuration; running = true
        feedback = "预备，跟着倒计时，再唱亮起来的音符。"
        if countdownSound { countSound.play(beats: score.beatsPerBar, secondsPerBeat: 60 / bpm, remaining: countDuration) }
        startTimer()
    }
    private func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            guard let self, self.running else { return }
            if self.activity == .listen {
                self.elapsed = self.player?.currentTime ?? self.elapsed
                if self.elapsed >= self.assessment.length || self.player?.isPlaying == false {
                    self.stop(); self.completed = true; self.feedback = "听完啦，切换到“我来唱”试一试。"
                }
            } else if let epoch = self.epoch {
                self.elapsed = ProcessInfo.processInfo.systemUptime - epoch
                if self.mode == .flow { self.assessment.tick(self.elapsed) }
                else if self.elapsed >= 0, self.position < self.notes.count { self.elapsed = self.notes[self.position].start }
                if self.position == self.notes.count {
                    self.stop(); self.completed = true; self.feedback = "唱完啦！看看音高和节奏，再练一次。"
                }
            }
        }
    }
    private func receive(_ frame: PitchFrame) {
        guard (running || diagnosing), activity == .sing else { return }
        // Show raw capture and detected pitch separately: silence and a mismatched note are different states.
        if frame.time - lastVoiceDisplay >= 0.1 {
            lastVoiceDisplay = frame.time
            if let f = frame.frequency, f.isFinite, f > 0, frame.rms >= 0.0015 {
                heardVoice = "听到 \(Music.name(Int(Music.pitch(f, reference: Music.standardC).rounded()))) · \(Int(f)) Hz"
            } else { heardVoice = frame.rms >= 0.0015 ? "收到声音，音高还不稳定" : "声音较小，请靠近麦克风唱" }
        }
        guard !diagnosing, let epoch else { return }
        // Pitch describes the middle of the YIN window; onset describes the attack.
        let time = frame.time - epoch - 0.064
        guard time >= 0 else { return }
        let frequency = automaticVoiceRange && !notes.isEmpty ? voiceRange.normalize(frame.frequency, rms: frame.rms, firstMidi: notes[0].midi) : frame.frequency
        if mode == .follow {
            let previous = following.position
            following.accept(frequency: frequency, rms: frame.rms, time: time, onset: frame.onsetTime.map { $0 - epoch }, canAdvance: !automaticVoiceRange || voiceRange.semitones != nil)
            if following.finished { stop(); completed = true; feedback = "唱完啦！" }
            else if following.position > previous { feedback = "对啦，继续下一个音。" }
            else { feedback = following.status }
        } else {
            assessment.accept(frequency: frequency, rms: frame.rms, time: time, onset: frame.onsetTime.map { $0 - epoch })
            if elapsed >= 0 { feedback = "保持连贯，结束后一起看音高和节奏。" }
        }
    }
    private static func wav(_ values: [Float], rate: UInt32) -> Data {
        var data = Data()
        func word(_ value: UInt32, _ count: Int) { for i in 0..<count { data.append(UInt8((value >> (8 * i)) & 255)) } }
        let size = UInt32(values.count * 2)
        data.append(Data("RIFF".utf8)); word(36 + size, 4)
        data.append(Data("WAVEfmt ".utf8)); word(16, 4); word(1, 2); word(1, 2)
        word(rate, 4); word(rate * 2, 4); word(2, 2); word(16, 2)
        data.append(Data("data".utf8)); word(size, 4)
        let peak = max(0.5, values.map { abs($0) }.max() ?? 1)
        for value in values { word(UInt32(UInt16(bitPattern: Int16(max(-1, min(1, value / peak)) * 26000))), 2) }
        return data
    }
}
