import Foundation

var checks = 0
func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    checks += 1
    if !condition() { fatalError("FAILED: \(message)") }
}
func frame(_ midi: Int?, _ t: Double, rms: Double = 0.06) -> PitchFrame {
    PitchFrame(frequency: midi.map { Music.frequency($0) }, rms: midi == nil ? 0 : rms, time: t)
}
// Actual PCM is fed to the production detector, including overtones and detuning.
for rate in [14700.0,16000.0,12000.0] {
    for midi in [35,36,47,48,55,60,61,64,69,72,83,88] {
        for detune in [0.0, 17.0] {
            let f = Music.frequency(midi) * pow(2, detune / 1200)
            var pcm: [Float] = []
            let step: Double = 2.0 * Double.pi * f / rate
            for i in 0..<2048 {
                let phase: Double = step * Double(i)
                let fundamental: Double = 0.18 * sin(phase)
                let harmonic2: Double = 0.10 * sin(2.0 * phase)
                let harmonic3: Double = 0.05 * sin(3.0 * phase)
                pcm.append(Float(fundamental + harmonic2 + harmonic3 + 0.03))
            }
            let result = PitchDetector.analyze(pcm, sampleRate: rate, time: 0)
            check(result.frequency != nil, "detect \(midi) at \(rate)")
            if let found = result.frequency { check(abs(1200 * log2(found/f)) < 12, "pitch error \(midi) at \(rate): \(found)") }
        }
    }
}
check(PitchDetector.analyze([Float](repeating: 0, count: 2048), sampleRate: 16000, time: 0).frequency == nil, "silence rejected")
check(PitchDetector.analyze([Float](repeating: 0.2, count: 2048), sampleRate: 16000, time: 0).frequency == nil, "DC rejected")
check(PitchDetector.analyze([], sampleRate: 16000, time: 0).frequency == nil, "short buffer rejected")
var seed: UInt64 = 42
let noise = (0..<2048).map { _ -> Float in
    seed = seed &* 6364136223846793005 &+ 1
    return Float(Double(seed >> 32) / Double(UInt32.max) - 0.5) * 0.15
}
check(PitchDetector.analyze(noise, sampleRate: 16000, time: 0).frequency == nil, "noise rejected")
var gate = NoteGate()
var events: [Int] = []
for i in 0..<50 { if let event = gate.process(frame(64, Double(i) * 0.04), reference: Music.standardC, threshold: 0.004) { events.append(event) } }
check(events == [64], "sustained note emitted once")
_ = gate.process(frame(nil, 2.1), reference: Music.standardC, threshold: 0.004)
_ = gate.process(frame(nil, 2.2), reference: Music.standardC, threshold: 0.004)
for t in [2.3,2.34,2.38] { if let event = gate.process(frame(64,t), reference: Music.standardC, threshold: 0.004) { events.append(event) } }
check(events == [64,64], "same note after silence")
for t in [2.7,2.74,2.78] { if let event = gate.process(frame(65,t), reference: Music.standardC, threshold: 0.004) { events.append(event) } }
check(events == [64,64,65], "legato pitch change")
// New attack while old note is still ringing: volume rises after decay.
_ = gate.process(frame(65,3.1,rms:0.01), reference: Music.standardC, threshold: 0.004)
for t in [3.2,3.24,3.28] { if let event = gate.process(frame(65,t,rms:0.07), reference: Music.standardC, threshold: 0.004) { events.append(event) } }
check(events == [64,64,65,65], "repeat from new attack")
var calibrator = CentralCCalibrator()
var reference: Double?
for i in 0..<10 { reference = calibrator.process(PitchFrame(frequency: 263, rms: 0.1, time: Double(i) * 0.08), threshold: 0.004) ?? reference }
check(reference == 263, "stable central C calibration")
calibrator.reset()
for i in 0..<10 { check(calibrator.process(frame(72,Double(i)*0.08), threshold:0.004) == nil, "wrong octave cannot calibrate") }
for midi in [59,61] {
    calibrator.reset()
    for i in 0..<10 { check(calibrator.process(frame(midi,Double(i)*0.08), threshold:0.004) == nil, "adjacent key cannot calibrate") }
}
var progress = PracticeProgress(notes: [60,60,62])
check(!progress.accept(64), "wrong note rejected")
check(progress.position == 0 && progress.mistakes == 1, "wrong note doesn't advance")
check(progress.accept(60) && progress.accept(60) && progress.accept(62), "correct sequence")
check(progress.complete && progress.accuracy == 75, "accuracy and completion")
check(!progress.accept(62) && progress.position == 3, "completion cannot overflow")
check(Music.staffStep(60) == 0 && Music.staffStep(72) == 7, "staff mapping")
check(abs(Music.pitch(263, reference:263) - 60) < 0.001, "calibrated note mapping")


check(Exercise.hanon.count == 20, "20 Hanon exercises")
check(Array(Exercise.hanon[0].notes.prefix(8)) == [48,52,53,55,57,55,53,52], "Hanon 1 original opening")
for exercise in Exercise.hanon {
    check(!exercise.notes.isEmpty, "nonempty Hanon score")
    check(exercise.notes.allSatisfy { (47...88).contains($0) }, "Hanon detector range")
    var run = PracticeProgress(notes: exercise.notes)
    for note in exercise.notes { _ = run.accept(note) }
    check(run.complete && run.accuracy == 100, "full Hanon follow-through")
}



// Full-score integrity and genuine two-hand attribution.
check(PianoScore.all.count == 25, "all scores available")
check(HanonScores.all[0].events.count == 465, "Hanon 1 original repeat expanded")
check(HanonScores.all[0].events[0].right == [48] && HanonScores.all[0].events[0].left == [36], "original registers, not fabricated C4 left hand")
check(HanonScores.all[19].events.last!.pitches(.both) == [36,48,52,60], "Hanon 20 closing four-note chord")
for score in PianoScore.all {
    check(!score.events.isEmpty, "nonempty score")
    check(score.events.allSatisfy { !$0.pitches(.both).isEmpty && $0.duration > 0 }, "score events have pitch and duration")
    for index in score.events.indices.dropFirst() {
        check(abs(score.events[index].beat - score.events[index - 1].beat - score.events[index - 1].duration) < 0.001, "source rhythm continuity")
    }
    let excerpt = score.excerpt(0)
    check(excerpt.events.first?.beat == 0 && excerpt.length > 0, "excerpt normalized")
}
let pair = PianoScore(id: "test", title: "Test", detail: "", beatsPerBar: 2, events: [
    ScoreEvent(beat: 0, duration: 1, right: [60], left: [48]),
    ScoreEvent(beat: 1, duration: 1, right: [62], left: [50]),
    ScoreEvent(beat: 2, duration: 2, right: [64], left: [52])])
var follow = Performance(score: pair, hands: .both, style: .follow, bpm: 60)
follow.start(at: 0)
check(follow.play([48,60], at: 1) == nil, "ignore count-in playing")
check(follow.play([60], at: 2) == nil && follow.position == 0, "right alone cannot pass both hands")
check(follow.play([48], at: 2.04) == .perfect && follow.position == 1, "two MIDI packets grouped")
check(follow.play([50,62,65], at: 3) == .wrong && follow.position == 2, "wrong note recorded and automatically advances")
check(follow.play([52,64], at: 12) == .perfect && follow.finished, "follow continues after error without restarting input")
check(follow.play([52,64], at: 13) == nil && follow.position == 3, "completion ignores further notes")
check(follow.rhythmScore == nil && follow.pitchScore == 67, "free practice never invents rhythm score")
var challenge = Performance(score: pair, hands: .both, style: .rhythm, bpm: 60)
challenge.start(at: 0)
check(challenge.play([48,60], at: 2) == .perfect, "on-grid chord perfect")
check(challenge.play([50,62], at: 3.1) == .late, "late chord recognized")
check(challenge.play([52,64], at: 3.9) == .early, "early chord recognized")
check(!challenge.finished, "final hold duration not skipped")
challenge.tick(at: 6)
check(challenge.finished && challenge.rhythmScore! < 100 && challenge.pitchScore == 100, "separate pitch and rhythm scores")
var missed = Performance(score: pair, hands: .both, style: .rhythm, bpm: 60)
missed.start(at: 0); missed.tick(at: 3.4)
check(missed.position == 2 && missed.missedCount == 2, "missed notes advance without freezing")
_ = missed.play([52,64], at: 4)
missed.tick(at: 6)
check(missed.finished && missed.rhythmScore == 33, "misses included in rhythm denominator")
var paused = Performance(score: pair, hands: .both, style: .rhythm, bpm: 60)
paused.start(at: 0); paused.pause(at: 1); paused.tick(at: 100)
check(paused.position == 0, "pause freezes count-in")
paused.start(at: 11)
check(paused.epoch == 12 && paused.play([48,60], at: 12) == .perfect, "resume preserves beat grid")
var delayedHands = Performance(score: pair, hands: .both, style: .follow, bpm: 60)
delayedHands.start(at: 0)
_ = delayedHands.play([60], at: 2)
_ = delayedHands.play([48], at: 2.3)
check(delayedHands.position == 0, "unrelated separate hand notes never fake a chord")
// MIDI transport: packet splitting, running status, real-time bytes and velocity zero.
var parser = MIDIByteParser()
check(parser.feed([0x90,60]).isEmpty, "split MIDI note")
let transport = parser.feed([0xF8,100,48,90,60,0,0x80,48,64])
check(transport.count == 4 && transport[0].on && transport[1].note == 48 && !transport[2].on && !transport[3].on, "MIDI running status and note-off")
check(parser.feed([0xF0,1,2,0x90,60,100,0xF7]).isEmpty, "ignore sysex payload")
// Feed real PCM mixtures to the polyphonic production analyzer, not expected-score mocks.
func pianoMixture(_ notes: [Int], rate: Double = 16000) -> [Float] {
    (0..<4096).map { i in
        var value = 0.0
        for note in notes {
            let f = Music.frequency(note)
            for harmonic in 1...8 where f * Double(harmonic) < rate / 2 {
                value += 0.12 / pow(Double(harmonic), 1.25) * sin(2 * .pi * f * Double(harmonic) * Double(i) / rate + Double(harmonic) * 0.17)
            }
        }
        return Float(value)
    }
}
for pitches in [[36,48], [48,60], [48,64,67], [35,47], [60], [36], [52,64], [29,41], [93], [96]] {
    let detection = PolyphonicDetector.analyze(pianoMixture(pitches), sampleRate: 16000, reference: Music.standardC, time: 1)
    check(detection.notes == Set(pitches), "polyphonic PCM \(pitches): \(detection.notes)")
}
check(PolyphonicDetector.analyze([Float](repeating: 0, count: 4096), sampleRate: 16000, reference: Music.standardC, time: 0).notes.isEmpty, "polyphonic silence")
var polyGate = PolyphonicGate()
var chordEvents = 0
for i in 0..<20 {
    if polyGate.process(PolyphonicFrame(notes: [48,60], rms: 0.1, confidence: 0.9, time: Double(i) * 0.04), threshold: 0.004) != nil { chordEvents += 1 }
}
check(chordEvents == 1, "sustained chord cannot repeatedly advance")


// Guided learning: unlocking is driven by completed attempts, pitch AND rhythm.
var journey = GuidedJourney()
check(journey.stage == .right && journey.phrase == 0, "guided starts with right hand")
journey.record(pitch: 100, rhythm: nil, phraseCount: 2)
check(journey.stage == .left, "right hand precedes left")
journey.record(pitch: 100, rhythm: nil, phraseCount: 2)
check(journey.stage == .both, "left hand precedes two hands")
journey.record(pitch: 69, rhythm: nil, phraseCount: 2)
check(journey.stage == .both && journey.attempts == 1, "69 does not unlock flow")
journey.record(pitch: 70, rhythm: nil, phraseCount: 2)
check(journey.stage == .flow && journey.attempts == 0, "70 unlocks flow")
journey.record(pitch: 100, rhythm: 89, phraseCount: 2)
check(journey.stage == .flow, "rhythm threshold enforced")
journey.record(pitch: 89, rhythm: 100, phraseCount: 2)
check(journey.stage == .flow, "pitch threshold enforced")
journey.record(pitch: 0, rhythm: 0, phraseCount: 2)
check(journey.stage == .concert, "three completed attempts unlock next practice stage")
journey.record(pitch: 90, rhythm: 90, phraseCount: 2)
check(journey.stage == .right && journey.phrase == 1, "next phrase restarts separate hands")
journey.record(pitch: 100, rhythm: nil, phraseCount: 2)
journey.record(pitch: 100, rhythm: nil, phraseCount: 2)
journey.record(pitch: 100, rhythm: nil, phraseCount: 2)
journey.record(pitch: 100, rhythm: 100, phraseCount: 2)
journey.record(pitch: 100, rhythm: 100, phraseCount: 2)
check(journey.wholeSong && journey.stage == .concert && !journey.complete, "whole song follows last phrase")
let savedJourney = try! JSONEncoder().encode(journey)
check(try! JSONDecoder().decode(GuidedJourney.self, from: savedJourney) == journey, "journey round-trip persistence")
journey.record(pitch: 100, rhythm: 100, phraseCount: 2)
check(journey.complete, "whole-song performance completes learning path")
let completed = journey
journey.record(pitch: 100, rhythm: 100, phraseCount: 2)
check(journey == completed, "completion idempotent")
var weak = Performance(score: pair, hands: .both, style: .follow, bpm: 60)
weak.start(at: 0)
_ = weak.play([61], at: 2)
check(weak.mistakePositions == [0], "wrong event retained for targeted review")


// Continuous wrong-note handling: one chord must never eat multiple score events.
var moving = Performance(score: pair, hands: .both, style: .follow, bpm: 60)
moving.start(at: 0)
check(moving.play([61], at: 2) == .wrong && moving.position == 1, "wrong first hand advances one event")
check(moving.play([48], at: 2.03) == nil && moving.position == 1, "other packet of same wrong chord is suppressed")
check(moving.judgments[0]?.grade == .wrong && moving.mistakes == 1, "wrong event has permanent review feedback")
check(moving.play([50,62], at: 3) == .perfect && moving.position == 2, "next correct chord works without start or resume")
check(moving.play([65], at: 4) == .wrong && moving.finished, "last wrong note completes free follow")
check(moving.pitchScore == 33 && moving.mistakePositions == [0,2], "wrong notes count once in accuracy denominator")
var wrongGrid = Performance(score: pair, hands: .both, style: .rhythm, bpm: 60)
wrongGrid.start(at: 0)
_ = wrongGrid.play([61], at: 2)
check(wrongGrid.position == 1 && wrongGrid.epoch == 2, "wrong rhythm note leaves fixed beat grid unchanged")
check(wrongGrid.play([50,62], at: 2.2) == nil && wrongGrid.position == 1, "new position cannot be played before its rhythm window")
_ = wrongGrid.play([50,62], at: 3)
_ = wrongGrid.play([65], at: 4)
check(!wrongGrid.finished, "final wrong rhythm note still honors final duration")
wrongGrid.tick(at: 6)
check(wrongGrid.finished && wrongGrid.pitchScore == 33 && wrongGrid.rhythmScore == 33, "wrong rhythm events included once and graded zero")
var selectableJourney = GuidedJourney(phrase: 3, stage: .flow, attempts: 2, wholeSong: false)
selectableJourney.chooseHand(.left)
check(selectableJourney.phrase == 3 && selectableJourney.stage == .left && selectableJourney.attempts == 0, "left hand freely selectable without losing phrase")
selectableJourney.chooseHand(.both)
check(selectableJourney.stage == .both, "both hands selectable without completing left")
selectableJourney.chooseHand(.right)
check(selectableJourney.stage == .right, "can go backwards to right hand")
selectableJourney.wholeSong = true
selectableJourney.chooseHand(.left)
check(selectableJourney.wholeSong, "hand change preserves full-song scope")
// A complete score stays visible while local excerpt judgments map to their original notes.
let displayScore = PianoScore.starters[0]
let entireMap = ScoreDisplayMap(score: displayScore, sectionBar: nil)
check(entireMap.indices.count == displayScore.events.count && entireMap.globalIndex(0) == 0, "whole score mapping preserves every event")
let excerptMap = ScoreDisplayMap(score: displayScore, sectionBar: 2)
let excerptScore = displayScore.excerpt(2)
check(excerptMap.indices.count == excerptScore.events.count && excerptMap.beatOffset == 8, "excerpt mapping matches scored range")
check(excerptMap.globalIndex(0).map { displayScore.events[$0].beat } == 8, "later phrase starts on original score beat")
check(excerptMap.globalIndex(excerptScore.events.count) == nil, "finished excerpt never highlights next unplayed phrase")
let mappedJudgments = excerptMap.judgments([0: EventJudgment(grade: .perfect, error: nil, heard: [60])])
check(mappedJudgments[excerptMap.indices[0]]?.grade == .perfect && mappedJudgments[0] == nil, "played flower appears on global note, not first row")
check(excerptMap.positions([0]) == [excerptMap.indices[0]], "mistake review aligns with the complete score")
check(ScoreDisplayMap(score: displayScore, sectionBar: 999).indices.isEmpty, "out of range excerpt safely maps no notes")
check(PracticeMode.allCases.count == 2 && PracticeMode.performance.style == .follow && PracticeMode.performance.waitsForCorrect, "performance mode directly selectable with correction waiting")
check(PracticeMode.performance.style == .follow && PracticeMode.flow.style == .rhythm, "independent practice modes map to existing scoring engines")
// Performance waits for correction without stopping input; flow keeps its fixed grid.
var waitingPerformance = Performance(score: pair, hands: .both, style: PracticeMode.performance.style, bpm: 60, waitForCorrect: PracticeMode.performance.waitsForCorrect)
waitingPerformance.start(at: 0)
check(waitingPerformance.play([61], at: 2) == .wrong && waitingPerformance.position == 0, "performance wrong note stays on current target")
waitingPerformance.tick(at: 30)
check(waitingPerformance.position == 0 && !waitingPerformance.finished, "performance never times out while waiting for correction")
check(waitingPerformance.play([48], at: 30) == nil && waitingPerformance.position == 0, "one correct hand alone cannot pass performance chord")
check(waitingPerformance.play([60], at: 30.03) == .perfect && waitingPerformance.position == 1, "correct chord resumes without another start")
_ = waitingPerformance.play([50,62], at: 31)
_ = waitingPerformance.play([52,64], at: 32)
check(waitingPerformance.finished && waitingPerformance.pitchScore == 67 && waitingPerformance.mistakes == 1, "performance retains original mistake after correction")
check(PracticeMode.flow.style == .rhythm && !PracticeMode.flow.waitsForCorrect, "flow uses uninterrupted timing grid")
check(challenge.earlyCount + challenge.lateCount > 0, "timing deviations available for final summary")
// Flow annotations distinguish isolated omissions from hesitation runs without changing grades.
let omission = EventJudgment(grade: .missed, error: nil, heard: [])
let badNote = EventJudgment(grade: .wrong, error: 0, heard: [61])
let goodNote = EventJudgment(grade: .perfect, error: 0, heard: [60])
let singleOmission = FlowReview(score: pair, judgments: [0: omission, 1: goodNote])
check(singleOmission.stalledPositions.isEmpty && singleOmission.stallSections == 0, "single missed note remains a red omission, not hesitation")
let silentRun = FlowReview(score: pair, judgments: [0: omission, 1: omission, 2: goodNote])
check(silentRun.stalledPositions == [0,1] && silentRun.stallSections == 1, "consecutive silent attacks form one hesitation section")
let denseErrors = FlowReview(score: pair, judgments: [0: badNote, 1: badNote, 2: badNote])
check(denseErrors.denseErrorPositions == [0,1,2] && denseErrors.denseErrorSections == 1, "three consecutive wrong onsets are gray excessive errors")
check(FlowReview(score: pair, judgments: [0: badNote, 1: goodNote, 2: badNote]).grayPositions.isEmpty, "correct onset separates error runs")
check(FlowReview(score: pair, judgments: [2: omission]).stalledPositions.isEmpty, "one long note omission is not a multi-attack hesitation")
let quickRun = PianoScore(id: "fast", title: "Fast", detail: "", beatsPerBar: 4, events: (0..<4).map { ScoreEvent(beat: Double($0) / 4, duration: 0.25, right: [60], left: []) })
check(FlowReview(score: quickRun, judgments: [0: omission, 1: omission]).grayPositions.isEmpty, "brief pair of sixteenth misses stays red")
check(FlowReview(score: quickRun, judgments: [0: omission, 1: omission, 2: omission, 3: omission]).stalledPositions.count == 4, "full beat of consecutive misses forms hesitation")
check(missed.judgments[0]?.grade == .missed && missed.rhythmScore == 33, "annotation review preserves original timing and pitch grades")
// The ML client only accepts the pinned model and monotonic capture-time events.
let readyJSON = """
{"type":"ready","model":"Onsets & Velocities","protocol":1,"source_commit":"\(OnsetsServerMessage.source)","checkpoint_sha256":"\(OnsetsServerMessage.checkpoint)","minimum_delay":0.736}
"""
let decodedReady = try! JSONDecoder().decode(OnsetsServerMessage.self, from: Data(readyJSON.utf8))
check(decodedReady.validReady(), "real model handshake identifies pinned checkpoint and source")
let eventJSON = """
{"type":"events","events":[{"time":1.25,"notes":[60,64]}],"processed_through":1.4,"captured_through":2.2,"inference_ms":120}
"""
let decodedEvents = try! JSONDecoder().decode(OnsetsServerMessage.self, from: Data(eventJSON.utf8))
check(decodedEvents.validEvents(after: 1.1) && !decodedEvents.validEvents(after: 1.5), "ML watermark cannot move backwards")
let invalidNotes = eventJSON.replacingOccurrences(of: "[60,64]", with: "[60,60]")
check(!(try! JSONDecoder().decode(OnsetsServerMessage.self, from: Data(invalidNotes.utf8))).validEvents(after: 1.1), "duplicate model chord notes are rejected")
let futureNotes = eventJSON.replacingOccurrences(of: "1.25", with: "1.6")
check(!(try! JSONDecoder().decode(OnsetsServerMessage.self, from: Data(futureNotes.utf8))).validEvents(after: 1.1), "unprocessed model onsets cannot be graded")
check(PracticeMode.allCases.map(\.rawValue) == ["演奏", "心流"], "exactly two child-facing practice modes")
// Solfege: one melodic line, independent human-voice pitch/rhythm judgments.
let singingScore = PianoScore(id: "singing-test", title: "Sing", detail: "", beatsPerBar: 4, events: [
    ScoreEvent(beat: 0, duration: 1, right: [60], left: [48]),
    ScoreEvent(beat: 1, duration: 1, right: [64], left: [52])])
var singing = SingingAssessment(score: singingScore, hand: .right, bpm: 60, octave: 0)
for time in [0.25,0.50,0.75] { singing.accept(frequency: Music.frequency(60), rms: 0.1, time: time, onset: 0) }
singing.tick(1.11)
check(singing.position == 1 && singing.results[0]?.pitchScore == 100, "voice pitch uses measured frequency against selected melody")
for time in [1.25,1.50,1.75] { singing.accept(frequency: Music.frequency(62), rms: 0.1, time: time, onset: 1.2) }
singing.tick(2.11)
check(singing.results[1]?.grade == .wrong && singing.pitchScore == 50, "wrong sung pitch remains wrong even when rhythm is observed")
check(singing.rhythmScore != nil && singing.timingCount == 2, "syllable timing is reported separately")
var silentSinging = SingingAssessment(score: singingScore, hand: .right, bpm: 60, octave: 0)
silentSinging.tick(2.2)
check(silentSinging.pitchScore == 0 && silentSinging.rhythmScore == nil, "silence cannot manufacture a voice or rhythm score")
let leftSinging = SingingAssessment(score: singingScore, hand: .left, bpm: 120, octave: 1)
check(leftSinging.notes[0].midi == 60 && leftSinging.notes[1].start == 0.5, "singing hand, octave and tempo are explicit")
check(Solfege.name(71) == "Si" && Solfege.name(61) == "♯Do", "fixed-do names cover accidentals")
let voiceSource = SolfegeVoiceSample(samples: (0..<16000).map { i in
    let phase = 2 * Double.pi * 220 * Double(i) / 16000
    return Float(sin(phase) * 0.4 + sin(phase * 2) * 0.18 + sin(phase * 4) * 0.1)
}, sampleRate: 16000)
if let sung = SolfegeVoiceRenderer.render(voiceSource, midi: 60, duration: 0.6) {
    check(sung.count == 9600, "sung syllable lasts the requested score duration")
    let f = PitchDetector.analyze(Array(sung[3200..<5248]), sampleRate: 16000, time: 0).frequency
    check(f.map { abs($0 / Music.frequency(60) - 1) < 0.03 } ?? false, "PSOLA tunes voiced syllable to actual note pitch, not speech pitch multiplier")
} else { check(false, "voiced syllable renders") }
check(SolfegeVoiceRenderer.render(SolfegeVoiceSample(samples: [Float](repeating: 0, count: 16000), sampleRate: 16000), midi: 60, duration: 1) == nil, "unavailable voice is rejected instead of being replaced with a piano tone")
if let grain = SolfegeVoiceRenderer.prepare(voiceSource),
   let cachedNote = SolfegeVoiceRenderer.render(grain, midi: 67, duration: 0.6) {
    let f = PitchDetector.analyze(Array(cachedNote[3200..<5248]), sampleRate: 16000, time: 0).frequency
    check(f.map { abs($0 / Music.frequency(67) - 1) < 0.03 } ?? false, "cached syllable grain follows a new note pitch without repeating voice analysis")
} else { check(false, "cached voice grain renders") }
let expiredSong = SolfegePreparationJob(timeout: -1)
check(expiredSong.isCancelled, "expired preparation cannot begin or revive audio")
let cancelledSong = SolfegePreparationJob(timeout: 30)
check(!cancelledSong.isCancelled, "new preparation can render")
cancelledSong.cancel()
check(SolfegeVoiceRenderer.render(voiceSource, midi: 60, duration: 0.6, shouldCancel: { cancelledSong.isCancelled }) == nil, "stopped preparation cannot keep rendering after exit or retry")
var renderProbes = 0
check(SolfegeVoiceRenderer.render(voiceSource, midi: 60, duration: 0.6, shouldCancel: { renderProbes += 1; return renderProbes > 4 }) == nil, "cancellation interrupts in-progress pitch analysis")
// Three-measure rows retain every event, including dense eighth notes and partial endings.
for score in PianoScore.all {
    let layout = ScoreRowLayout(score: score)
    check(layout.rows.flatMap { Array($0.events) } == Array(score.events.indices), "three-bar rows preserve every note in \(score.id)")
    for (index, row) in layout.rows.enumerated() {
        check(row.bars.count <= 3 && (index == layout.rows.count - 1 || row.bars.count == 3), "only the final row may contain fewer than three measures")
        for event in row.events {
            check(layout.row(forEvent: event) == index, "cursor and pop animation use the measure-based row")
            let beat = score.events[event].beat
            check(beat >= Double(row.bars.lowerBound * score.beatsPerBar) && beat < Double(row.bars.upperBound * score.beatsPerBar), "a bar is never split because of note density")
        }
    }
}
check(ScoreRowLayout(score: PianoScore.starters[0]).rows[0].events.count != ScoreRowLayout(score: HanonScores.all[0]).rows[0].events.count, "same three measures allow different note counts")
// The user's exam edition differs from the old No.27 repertoire: preserve version identity.
let examBook = PianoTextbook.examination
let gradeThreeA = examBook.entries.filter { $0.group == "3级 · A组" }
check(gradeThreeA.map(\.title) == ["练习曲", "京剧小段", "快活的猎人"] && gradeThreeA.map(\.page) == [30,32,34] && gradeThreeA.first?.credit == "舒曼", "exam repertoire matches the photographed edition and page numbers")
check(Set(examBook.entries.map(\.id)).count == examBook.entries.count, "identically named exam etudes remain distinct by grade and group")
check(PianoTextbook.thompson.entries.first?.page == 4 && PianoTextbook.thompson.entries.last?.page == 43, "Thompson book order matches the provided contents")
// Untimed singing waits for the right pitch and requires a fresh attack for repeated notes.
let followNotes = SingingAssessment(score: singingScore, hand: .right, bpm: 60, octave: 0).notes
var voiceFollow = SingingFollowAssessment(notes: followNotes)
for index in 0..<6 { voiceFollow.accept(frequency: Music.frequency(62), rms: 0.1, time: 10 + Double(index) * 0.02, onset: 10) }
check(voiceFollow.position == 0 && voiceFollow.results[0]?.grade == .wrong, "wrong singing turns red without advancing, even after a long rhythm delay")
for index in 0..<6 { voiceFollow.accept(frequency: Music.frequency(60), rms: 0.1, time: 20 + Double(index) * 0.02, onset: 20) }
check(voiceFollow.position == 1 && voiceFollow.results[0]?.timingError == nil, "corrected singing advances without grading lateness")
let repeatVoiceScore = PianoScore(id: "voice-repeat", title: "repeat", detail: "", beatsPerBar: 4, events: [ScoreEvent(beat: 0, duration: 1, right: [60], left: []), ScoreEvent(beat: 1, duration: 1, right: [60], left: [])])
var repeatedVoice = SingingFollowAssessment(notes: SingingAssessment(score: repeatVoiceScore, hand: .right, bpm: 60, octave: 0).notes)
for index in 0..<50 { repeatedVoice.accept(frequency: Music.frequency(60), rms: 0.1, time: Double(index) * 0.02, onset: 0) }
check(repeatedVoice.position == 1, "a single held syllable cannot pass repeated notes")
repeatedVoice.accept(frequency: nil, rms: 0, time: 1.1, onset: nil)
for index in 0..<6 { repeatedVoice.accept(frequency: Music.frequency(60), rms: 0.1, time: 1.2 + Double(index) * 0.02, onset: 1.2) }
check(repeatedVoice.finished, "new syllable after a breath completes the repeated note")
check(try! ScorePitchInput.read("C4 F#4 Bb3") == [60,66,58], "manual photo corrections preserve octaves and accidentals")
let scanDraft = PhotoScoreDraft(title: "Photo", beatsPerBar: 4, beatUnit: 4, warnings: [], events: [PhotoScoreEvent(beat: 0, duration: 1, right: [], left: [48]), PhotoScoreEvent(beat: 1, duration: 1, right: [60], left: [])])
let scanScore = try! scanDraft.score(id: "photo-test")
var rightScan = Performance(score: scanScore, hands: .right, style: .follow, bpm: 60, waitForCorrect: true)
rightScan.start(at: 0)
check(rightScan.position == 1, "imported left-only attack does not block right-hand practice")
_ = rightScan.play([60], at: 5)
check(rightScan.finished && rightScan.pitchScore == 100, "other-staff rests are excluded from score denominators")
var badScan = scanDraft
badScan.events[1].beat = 0
check((try? badScan.score(id: "bad")) == nil, "ambiguous duplicate attacks cannot be saved as a playable photo score")
badScan = scanDraft; badScan.beatUnit = 8
check((try? badScan.score(id: "bad")) == nil, "unsupported beat units are rejected rather than silently changed")
let quotaResponse = Data(#"{"error":{"code":"insufficient_quota","message":"quota reached"}}"#.utf8)
do { _ = try PhotoScoreResponse.decode(quotaResponse, status: 429); check(false, "quota must fail") }
catch PhotoScoreError.quota { check(true, "quota response triggers persisted automatic recognition stop") }
catch { check(false, "quota response must be distinguished from retryable errors") }
let rateResponse = Data(#"{"error":{"code":"rate_limit_exceeded"}}"#.utf8)
do { _ = try PhotoScoreResponse.decode(rateResponse, status: 429); check(false, "rate limit must end request") }
catch PhotoScoreError.quota { check(false, "temporary rate limiting must not be labelled as an exhausted budget") }
catch { check(true, "rate limit ends this request without automatic retry") }
// Recorder teardown after playback activation must not close the newer audio session.
let captureLease = AudioSessionOwnership.shared.claim(capturing: true)
check(AudioSessionOwnership.shared.hasCapture, "count-in can reuse a live recording session")
let previewLease = AudioSessionOwnership.shared.claim()
check(!AudioSessionOwnership.shared.hasCapture, "playback replaces capture ownership even if an old recorder still exists")
check(!AudioSessionOwnership.shared.release(captureLease), "a stale recorder cannot deactivate the current preview")
check(AudioSessionOwnership.shared.release(previewLease), "the active session owner can release its own audio")
check(!AudioSessionOwnership.shared.release(previewLease), "repeated idle stops do not deactivate audio")
let previewWAV = try! PianoPreviewAudio.wav(score: PianoScore.starters[0].excerpt(0), hands: .both, bpm: 60)
check(String(data: previewWAV.prefix(4), encoding: .ascii) == "RIFF" && previewWAV.count > 44, "preview generates a PCM WAV for the real player")
var previewEnergy = 0.0
for index in stride(from: 44, to: previewWAV.count - 1, by: 2) {
    let word = UInt16(previewWAV[index]) | UInt16(previewWAV[index + 1]) << 8
    let value = Double(Int16(bitPattern: word)) / 32768
    previewEnergy += value * value
}
check(sqrt(previewEnergy / Double((previewWAV.count - 44) / 2)) > 0.02, "preview contains audible non-silent samples")
check((try? PianoPreviewAudio.wav(score: repeatVoiceScore, hands: .left, bpm: 60)) == nil, "empty hand reports no notes instead of pretending to play silence")
// A sparse 48-beat song catches both the old two-bar selection and 40-second render cap.
let longPreview = PianoScore(id: "long-preview", title: "Full song", detail: "", beatsPerBar: 4, events: [
    ScoreEvent(beat: 0, duration: 1, right: [60], left: [48]),
    ScoreEvent(beat: 46, duration: 2, right: [67], left: [55])
])
let fullPreview = try! PianoPreviewAudio.wav(score: longPreview.excerpt(nil), hands: .right, bpm: 60)
let fullDuration = Double(fullPreview.count - 44) / 44100
check(abs(fullDuration - 48.4) < 0.001, "whole-song preview includes the full duration beyond 40 seconds")
let finalAttack = 44 + 46 * 44100
check(fullPreview[finalAttack..<min(finalAttack + 22050, fullPreview.count)].contains(where: { $0 != 0 }), "final note beyond the former cap is audible")
let selectedPreview = longPreview.excerpt(10)
check(selectedPreview.events.first?.beat == 6, "excerpt retains leading rests after rebasing the selected two-bar range")
let sectionWAV = try! PianoPreviewAudio.wav(score: selectedPreview, hands: .left, bpm: 60)
check(sectionWAV.count < fullPreview.count, "selected section auditions only the selected range")
let streamedPreview = try! PianoPreviewAudio.file(score: selectedPreview, hands: .left, bpm: 60)
check((try! Data(contentsOf: streamedPreview)) == sectionWAV, "bounded-memory file renderer produces the same audio as WAV rendering")
try! FileManager.default.removeItem(at: streamedPreview)
let innocence = PianoScore.innocenceRepeated
check(innocence.beatsPerBar == 3 && innocence.length == 96, "Innocence includes both repeats and first/second endings as 32 bars")
check(innocence.events.first?.right == [81] && innocence.events.first?.left == [53,57,60], "Innocence begins with source A5 and F-major left chord")
check(innocence.events.first?.duration(for: 53) == 3 && innocence.events.first?.duration(for: 81) == 0.25, "left accompaniment duration is independent of right sixteenths")
check(innocence.excerpt(0).events.first?.duration(for: 53) == 3, "section selection retains sustained note durations")
check(innocence.events.flatMap(\.right).max() == 96, "Innocence includes the original high C7 register")
check(PianoTextbook.examination.entries.first(where: { $0.title == "天真烂漫" })?.bundledScore?.id == PianoScore.innocence.id, "grade-two B-group entry links to the playable bundled score")
check(innocence.events.reduce(0) { $0 + $1.right.count + $1.left.count } == 414, "expanded Innocence preserves all source pitches across repeats")
let firstPass = innocence.events.filter { $0.beat < 21 }
let secondPass = innocence.events.filter { $0.beat >= 24 && $0.beat < 45 }
check(firstPass.count == secondPass.count && zip(firstPass, secondPass).allSatisfy { a,b in a.right == b.right && a.left == b.left && b.beat - a.beat == 24 }, "first seven bars repeat without repeating the first ending")
check(innocence.events.first?.notationDuration(lower: true) == 3 && innocence.events.first?.notationDuration(lower: false) == 0.25, "staff displays dotted half accompaniment with sixteenth-note melody")
let firstBarLeftRests = PianoScore.innocence.rests(hands: .left, bars: 0..<1)
check(firstBarLeftRests.isEmpty, "held left chord has no false rests under right-hand sixteenths")
let secondBarRightRests = PianoScore.innocence.rests(hands: .right, bars: 1..<2)
check(secondBarRightRests == [ScoreRest(beat: 5, duration: 1, wholeMeasure: false)], "Innocence bar two ends with the source quarter rest")
let silentLeftBar = repeatVoiceScore.rests(hands: .left, bars: 0..<1)
check(silentLeftBar.count == 1 && silentLeftBar[0].wholeMeasure, "a silent hand gets one full-measure rest instead of a rest per other-hand note")
check(PianoScore.innocenceRepeated.rests(hands: .left, bars: 20..<21).isEmpty, "sustained accompaniment remains sounding through the whole descending-scale bar")
// Real-time matching regressions: no audio accuracy claim is made by these symbolic events.
let alignScore = PianoScore(id: "align", title: "", detail: "", beatsPerBar: 4, events: (0..<8).map {
    ScoreEvent(beat: Double($0), duration: 1, right: [60 + $0], left: [])
})
var aligned = Performance(score: alignScore, hands: .right, style: .rhythm, bpm: 60, adaptiveFlow: true)
aligned.start(at: 0)
check(aligned.play([60], at: 4) == .perfect, "adaptive flow starts at the correct score position")
aligned.tick(at: 8)
check(aligned.play([61], at: 8) == .late && aligned.position == 2, "flow recovers the next played note after a pause instead of assigning it to the clock position")
check((aligned.judgments[1]?.error ?? 0) >= 3 && aligned.rhythmScore! < 100, "phase correction preserves the pause timing penalty")
check(aligned.play([63], at: 9) == nil && aligned.position == 2, "one possible skip cannot move the score cursor")
check(aligned.play([64], at: 10) != nil && aligned.position == 5, "two consecutive complete onsets confirm a bounded skip")
check(aligned.judgments[2]?.grade == .missed, "confirmed skipped notes are counted as missed")
var strict = Performance(score: alignScore, hands: .right, style: .follow, bpm: 60, waitForCorrect: true)
strict.start(at: 0)
check(strict.play([62], at: 4) == .wrong && strict.position == 0, "wrong pitch cannot advance correction mode")
strict.tick(at: 100)
check(strict.position == 0 && !strict.finished, "correction mode never times out past a wrong note")
var onsetGate = NoteGate()
func onsetFrame(_ note: Int, _ time: Double, _ onset: Double?) -> PitchFrame {
    PitchFrame(frequency: Music.frequency(note), rms: 0.1, time: time, onsetTime: onset)
}
_ = onsetGate.process(onsetFrame(60, 0.02, 0), reference: Music.standardC, threshold: 0.01)
check(onsetGate.process(onsetFrame(60, 0.10, 0), reference: Music.standardC, threshold: 0.01) == 60, "first stable attack is emitted")
_ = onsetGate.process(onsetFrame(72, 0.22, 0), reference: Music.standardC, threshold: 0.01)
check(onsetGate.process(onsetFrame(72, 0.30, 0), reference: Music.standardC, threshold: 0.01) == nil, "harmonic change inside the same attack cannot pass another note")
check(onsetGate.process(onsetFrame(72, 0.42, nil), reference: Music.standardC, threshold: 0.01) == nil, "stale ringing cannot become a new attack when metadata expires")
_ = onsetGate.process(onsetFrame(60, 0.52, 0.5), reference: Music.standardC, threshold: 0.01)
check(onsetGate.process(onsetFrame(60, 0.60, 0.5), reference: Music.standardC, threshold: 0.01) == 60, "a fresh repeated key attack can pass")
check(PianoScore.innocence.length == 48, "default Innocence takes the second ending in 16 played bars")
check(PianoScore.innocence.events.reduce(0) { $0 + $1.right.count + $1.left.count } == 207, "single pass includes all notes except the skipped first ending")
check(PianoScore.innocence.events.filter { Int($0.beat / 3) == 8 }.map(\.right) == PianoScore.innocenceRepeated.events.filter { Int($0.beat / 3) == 16 }.map(\.right), "written bar ten follows the ending instead of restarting the first section")
var rhythmTest = RhythmAttempt(lesson: RhythmLesson.all[0], bpm: 60)
for t in 0..<8 { _ = rhythmTest.hit(at: Double(t)) }
check(rhythmTest.score == 100 && rhythmTest.misses == 0, "standard quarter-note taps score 100")
var restTest = RhythmAttempt(lesson: RhythmLesson.all[3], bpm: 60)
_ = restTest.hit(at: 1)
check(restTest.extras == 1 && restTest.errors.isEmpty, "a tap in a rest is not assigned to another beat")
_ = restTest.hit(at: 2.20)
check(restTest.late == 1 && restTest.score < 100, "late tap is retained as a timing error")
let oldExtras = restTest.extras
_ = restTest.hit(at: 2.22)
check(restTest.extras == oldExtras, "contact bounce is not counted as a second tap")
check(SpokenNote.parse("咪") == 2 && SpokenNote.parse("Re") == 1 && SpokenNote.parse("Do Re") == nil, "one spoken note is accepted and ambiguous sequences rejected")
check(NoteClef.treble.pool.allSatisfy { $0 >= 60 && SpokenNote.index(for: $0) != nil }, "basic reading questions contain only natural notes in the selected register")
var continuousQuiz = ContinuousQuizProgress()
for i in 0..<25 { continuousQuiz.record(firstAttemptCorrect: i < 20) }
check(continuousQuiz.completed == 25 && !continuousQuiz.ended && continuousQuiz.score == 80, "continuous reading can exceed ten questions and grades the actual completed count")
continuousQuiz.end(); continuousQuiz.record(firstAttemptCorrect: true)
check(continuousQuiz.completed == 25 && continuousQuiz.ended, "ending a quiz blocks later answers from changing the saved result")
continuousQuiz.reset()
check(continuousQuiz.completed == 0 && !continuousQuiz.ended && continuousQuiz.score == 0, "restarting a continuous quiz clears its score safely")
var clapDetector = ClapOnsetDetector()
let quietClapFrame = [Float](repeating: 0, count: 480)
var clapPulse = quietClapFrame
for i in 100..<140 { clapPulse[i] = i % 2 == 0 ? 0.35 : -0.35 }
check(clapDetector.process(quietClapFrame, sampleRate: 48000, startTime: 0) == nil, "silence does not count as clapping")
let clapTime = clapDetector.process(clapPulse, sampleRate: 48000, startTime: 0.2)
check(clapTime != nil && clapTime! >= 0.2 && clapTime! < 0.21, "unpitched transient produces a sample-timed clap onset")
_ = clapDetector.process(quietClapFrame, sampleRate: 48000, startTime: 0.22)
check(clapDetector.process(clapPulse, sampleRate: 48000, startTime: 0.24) == nil, "short clap echoes are not counted twice")
_ = clapDetector.process(quietClapFrame, sampleRate: 48000, startTime: 0.40)
check(clapDetector.process(clapPulse, sampleRate: 48000, startTime: 0.45) != nil, "eighth-note claps at 120 BPM survive the echo lockout")
var steadyClapDetector = ClapOnsetDetector()
let steadyFrame = [Float](repeating: 0.02, count: 480)
_ = steadyClapDetector.process(steadyFrame, sampleRate: 48000, startTime: 0)
check(steadyClapDetector.process(steadyFrame, sampleRate: 48000, startTime: 0.3) == nil, "a sustained sound is not repeatedly counted as claps")
var loopTotals = RhythmTotals()
for _ in 0..<20 { loopTotals.add(rhythmTest) }
check(loopTotals.expected == 160 && loopTotals.hits == 160 && loopTotals.score == 100, "continuous piano rhythm accumulates more than one eight-beat phrase")
var partialRound = RhythmAttempt(lesson: RhythmLesson.all[0], bpm: 60)
_ = partialRound.hit(at: 0); _ = partialRound.hit(at: 1)
var partialTotals = RhythmTotals(); partialTotals.add(partialRound, through: 1.2)
check(partialTotals.expected == 2 && partialTotals.misses == 0 && partialTotals.score == 100, "ending mid-round does not count future beats as missed")
let restNotation = RhythmLesson.all.first { $0.id == "rest" }!.notation
check(restNotation.filter(\.isRest).map(\.beat) == [1,5,7], "rhythm staff puts quarter rests at the actual silent beats")
check(RhythmLesson.all.first { $0.id == "half" }!.notation.allSatisfy { $0.duration == 2 && !$0.isRest }, "half-note training displays held half notes rather than false rests")
check(RhythmLesson.all.first { $0.id == "dotted" }!.notation.first?.duration == 1.5, "dotted rhythm is represented by dotted quarter duration")
var idleRhythm = RhythmIdleStop(start: 4)
idleRhythm.record(at: 1)
check(!idleRhythm.expired(at: 3.9) && !idleRhythm.expired(at: 5.9) && idleRhythm.expired(at: 6), "four-count preparation is excluded and two idle seconds stop the session")
idleRhythm.record(at: 5.8)
check(!idleRhythm.expired(at: 7.7) && idleRhythm.expired(at: 7.8), "any new rhythm input resets the idle countdown")
var combinedGate = RhythmInputGate()
check(combinedGate.accept(at: 1) && !combinedGate.accept(at: 1.03), "screen tap and microphone transient from the same hit are not counted twice")
check(combinedGate.accept(at: 1.25), "mixed input gate preserves eighth notes at 120 BPM")
// Progressive reading: constrained pools, delayed review, genuine first-attempt mastery, phrases and persistence.
var study = NoteStudyProgress()
check(study.stage == .trebleThree && study.stage.pool.map(\.midi) == [60,62,64], "reading starts with three neighboring treble notes")
for stage in NoteStudyStage.allCases {
    study.select(stage)
    for seed in 0..<100 {
        let question = study.question(previous: nil, choice: seed)
        check(question.notes.count == stage.phraseLength && question.notes.allSatisfy { stage.pool.contains($0) }, "stage question stays within its note set")
        check(Set(question.notes.map(\.bass)).count == 1, "one phrase uses one explicit clef")
        if stage.phraseLength > 1 {
            check(zip(question.notes, question.notes.dropFirst()).allSatisfy { abs($0.0.midi - $0.1.midi) <= 2 && $0.0.midi != $0.1.midi }, "short phrases use adjacent notes")
        }
    }
}
study = NoteStudyProgress()
let difficult = StudyNote(midi: 60, bass: false)
study.markMistake(difficult); study.record(difficult, firstAttempt: false); study.finishQuestion()
for _ in 0..<2 {
    let q = study.question(previous: difficult, choice: 0)
    check(!q.review && q.notes[0] != difficult, "wrong note waits for intervening questions")
    study.record(q.notes[0], firstAttempt: true); study.finishQuestion()
}
let revisit = study.question(previous: nil, choice: 0)
check(revisit.review && revisit.notes[0] == difficult, "wrong position returns after spaced questions")
study = NoteStudyProgress()
for _ in 0..<12 {
    study.record(difficult, firstAttempt: true); study.finishQuestion()
}
check(!study.ready, "guessing one familiar note cannot promote the whole pool")
for _ in 0..<4 {
    for note in study.stage.pool { study.record(note, firstAttempt: true); study.finishQuestion() }
}
check(study.ready && study.stage == .trebleThree, "mastery never changes the selected difficulty automatically")
study.select(.trebleFive)
check(study.recent.isEmpty && !study.ready, "each new stage needs its own evidence")
study.markMistake(study.stage.pool[0])
let restoredStudy = try! JSONDecoder().decode(NoteStudyProgress.self, from: JSONEncoder().encode(study))
check(restoredStudy.stage == study.stage && restoredStudy.completed == study.completed && restoredStudy.skills.count == study.skills.count, "learning stage and weak positions survive Codable persistence")
var assisted = NoteStudyProgress()
for _ in 0..<20 {
    for note in assisted.stage.pool { assisted.markMistake(note); assisted.record(note, firstAttempt: false); assisted.finishQuestion() }
}
check(assisted.mastered == 0 && !assisted.ready, "corrections and revealed answers do not count as first-attempt mastery")
assisted.select(.phraseThree)
check(assisted.stage == .phraseThree, "stages remain manually selectable")

// Human voice: ASR homophones must map without using the expected answer.
for (word, index) in [("朵",0),("蕊",1),("蜜",2),("罚",3),("梭",4),("蜡",5),("溪",6),("这个音是米",2),("我说的是咪呀",2),("咪咪",2)] {
    check(SpokenNote.parse(word) == index, "spoken homophone maps to its own note independent of the target")
}
for text in ["多米", "拉西", "Do Re", "不知道", "Mi Fa", "我说的是"] {
    check(SpokenNote.parse(text) == nil, "multiple or unknown spoken notes remain ungraded")
}
var childRange = SingingVoiceRange()
for _ in 0..<5 { _ = childRange.normalize(Music.frequency(72), rms: 0.05, firstMidi: 60) }
check(childRange.semitones == 12, "a stable child voice can establish one octave above the written register")
let shiftedWrong = childRange.normalize(Music.frequency(75), rms: 0.05, firstMidi: 60)!
check(abs(Music.pitch(shiftedWrong, reference: Music.standardC) - 63) < 0.001, "locked octave mapping preserves a later wrong semitone instead of fitting it to the target")
var wrongRange = SingingVoiceRange()
for _ in 0..<20 { _ = wrongRange.normalize(Music.frequency(74), rms: 0.05, firstMidi: 60) }
check(wrongRange.semitones == nil, "wrong note class cannot establish the voice register")
var silentRange = SingingVoiceRange()
for _ in 0..<10 { _ = silentRange.normalize(Music.frequency(72), rms: 0.0001, firstMidi: 60) }
check(silentRange.semitones == nil, "quiet input cannot calibrate a voice range")
var vibratoFollow = SingingFollowAssessment(notes: [SingingNote(sourceIndex: 0, midi: 60, start: 0, duration: 1)])
for i in 0..<7 {
    let semitone = 60.0 + (i % 2 == 0 ? -0.55 : 0.55)
    vibratoFollow.accept(frequency: Music.standardC * pow(2, (semitone - 60) / 12), rms: 0.05, time: Double(i) * 0.02, onset: 0)
}
check(vibratoFollow.finished, "median singing stability tolerates small vibrato across rounded MIDI boundaries")

// Exercise the PCM path under deliberate analysis backpressure, including the shared range/follow gate.
for sampleRate in [44100.0, 48000.0] {
    for every in [4,12] {
        let buffer = VoicePCMBuffer(sampleRate: sampleRate)
        let expected = [60,62,64].enumerated().map { SingingNote(sourceIndex: $0.offset, midi: $0.element, start: Double($0.offset) * 0.5, duration: 0.5) }
        var follower = SingingFollowAssessment(notes: expected)
        var range = SingingVoiceRange()
        let count = Int(sampleRate * 1.5)
        var frames = 0
        for start in stride(from: 0, to: count, by: 512) {
            let end = min(count, start + 512)
            let pcm = (start..<end).map { i -> Float in
                let t = Double(i) / sampleRate
                let midi = [72,74,76][min(2, Int(t / 0.5))]
                let phase = 2 * Double.pi * Music.frequency(midi) * t
                return Float(0.008 * sin(phase) + 0.004 * sin(phase * 2) + 0.002 * sin(phase * 3))
            }
            buffer.append(pcm, endTime: Double(end) / sampleRate)
            if (start / 512 + 1) % every == 0, let window = buffer.takeLatest() {
                check(window.sampleRate >= 8000 && window.samples.count == 1024, "voice analysis receives bounded, contiguous windows at both device rates")
                let detected = PitchDetector.analyze(window.samples, sampleRate: window.sampleRate, time: window.time, voicingThreshold: 0.22)
                let f = range.normalize(detected.frequency, rms: detected.rms, firstMidi: 60)
                follower.accept(frequency: f, rms: detected.rms, time: detected.time, onset: nil, canAdvance: range.semitones != nil)
                frames += 1
            }
        }
        check(frames > 5 && follower.finished && range.semitones == 12, "quiet voiced PCM completes three sung notes despite delayed analysis without dropping capture packets")
    }
}
check(PitchDetector.analyze(Array(noise.prefix(1024)), sampleRate: 8000, time: 0, voicingThreshold: 0.22).frequency == nil, "voice profile still rejects unpitched noise")
check(SpokenAnswerResult(text: "蜜", expectedMidi: 64).correct == true, "recognized Mi produces an explicit correct result")
check(SpokenAnswerResult(text: "蜜", expectedMidi: 60).correct == false, "recognized wrong note produces an explicit wrong result")
check(SpokenAnswerResult(text: "没听清", expectedMidi: 60).correct == nil, "unrecognized speech remains distinct from a wrong musical answer")
var pendingRangeFollow = SingingFollowAssessment(notes: [SingingNote(sourceIndex: 0, midi: 60, start: 0, duration: 1)])
for i in 0..<5 { pendingRangeFollow.accept(frequency: Music.frequency(60), rms: 0.1, time: Double(i) * 0.04, onset: nil, canAdvance: false) }
check(pendingRangeFollow.position == 0, "unstable octave estimates cannot advance the singing cursor")
pendingRangeFollow.accept(frequency: Music.frequency(60), rms: 0.1, time: 0.2, onset: nil, canAdvance: true)
check(pendingRangeFollow.finished, "range confirmation reuses already stable pitch rather than requiring a second waiting window")

// Detected human frequencies must not be filtered again as if normalized score pitches were voices.
for pair in [(heard: 38, written: 74), (heard: 36, written: 60), (heard: 60, written: 96)] {
    var range = SingingVoiceRange()
    var follow = SingingFollowAssessment(notes: [SingingNote(sourceIndex: 0, midi: pair.written, start: 0, duration: 1)])
    for i in 0..<5 {
        let frequency = range.normalize(Music.frequency(pair.heard), rms: 0.02, firstMidi: pair.written)
        follow.accept(frequency: frequency, rms: 0.02, time: Double(i) * 0.04, onset: nil, canAdvance: range.semitones != nil)
    }
    check(follow.finished, "D2 to written D5, low C2 and high written C7 all use the same global octave mapping")
}
var wrongLowRange = SingingVoiceRange()
var wrongLowFollow = SingingFollowAssessment(notes: [SingingNote(sourceIndex: 0, midi: 72, start: 0, duration: 1)])
for i in 0..<6 {
    let frequency = wrongLowRange.normalize(Music.frequency(38), rms: 0.02, firstMidi: 72)
    wrongLowFollow.accept(frequency: frequency, rms: 0.02, time: Double(i) * 0.04, onset: nil, canAdvance: wrongLowRange.semitones != nil)
}
check(wrongLowFollow.position == 0 && wrongLowFollow.results[0]?.grade == .wrong, "hearing D2 does not pass written C: octave tolerance never changes the note class")
var voiceLevel = VoiceInputLevel()
for _ in 0..<12 { voiceLevel.observe(0.00001) }
let frozenVoiceThreshold = voiceLevel.threshold
for _ in 0..<30 { voiceLevel.observe(0.01) }
check(voiceLevel.threshold == frozenVoiceThreshold, "normal singing is not absorbed into the calibrated room noise")
let quietVowel = (0..<1024).map { Float(sin(2 * Double.pi * Music.standardC * Double($0) / 8000) * 0.0003) }
let quietFrame = PitchDetector.analyze(quietVowel, sampleRate: 8000, time: 1, voicingThreshold: 0.22, minimumRMS: voiceLevel.threshold)
check(quietFrame.frequency != nil && voiceLevel.assessmentLevel(quietFrame.rms) > 0.0015, "periodic quiet voice can reach the assessor without shouting above the former fixed RMS gate")
check(voiceLevel.assessmentLevel(0.000001) == 0, "below-noise input still cannot count as a sung note")
var readingClock = ReadingQuestionClock()
readingClock.begin(at: 10); readingClock.pause(at: 12); readingClock.resume(at: 100)
check(abs(readingClock.elapsed(at: 103) - 5) < 0.001, "reading time excludes intentional pauses")
readingClock.begin(at: 200)
check(readingClock.elapsed(at: 201) == 1, "each new displayed note starts its own clock")
var readingStats = NoteReadingMetrics()
check(readingStats.accuracy == nil && readingStats.averageSeconds == nil, "empty practice does not show a false perfect score")
readingStats.firstAttempt(correct: true); readingStats.complete(seconds: 4)
readingStats.firstAttempt(correct: false)
check(readingStats.accuracy == 50 && readingStats.averageSeconds == 4, "unresolved wrong answers already count in first-attempt accuracy")
readingStats.complete(seconds: 6)
check(readingStats.accuracy == 50 && readingStats.averageSeconds == 5, "correcting an error cannot inflate independent accuracy")
var slowAccurate = NoteReadingMetrics()
for _ in 0..<6 { slowAccurate.firstAttempt(correct: true); slowAccurate.complete(seconds: 10) }
check(slowAccurate.award.contains("细心") && slowAccurate.accuracy == 100, "accurate careful readers receive positive feedback without a speed penalty")

check(NoteStudyStage.trebleTwoOctaves.pool.map(\.midi) == [60,62,64,65,67,69,71,72,74,76,77,79,81,83,84], "treble two-octave pool covers C4 through C6 including the upper tonic")
check(NoteStudyStage.bassTwoOctaves.pool.count == 15 && NoteStudyStage.bassTwoOctaves.pool.first?.midi == 36 && NoteStudyStage.bassTwoOctaves.pool.last?.midi == 60, "bass two-octave pool covers C2 through C4")
check(NoteStudyStage.mixedTwoOctaves.pool.count == 30, "mixed two-octave questions preserve clef identity for shared middle C")
var fixedStudy = NoteStudyProgress(); fixedStudy.select(.trebleTwoOctaves)
for i in 0..<300 {
    let q = fixedStudy.question(previous: nil, choice: i)
    fixedStudy.record(q.notes[0], firstAttempt: true); fixedStudy.finishQuestion()
}
check(fixedStudy.stage == .trebleTwoOctaves, "long successful practice retains the manually selected difficulty")
check(NoteStudyStage(rawValue: 8) == .phraseThree, "existing saved stage identifiers remain compatible")
print("PASS: \(checks) production core checks")
