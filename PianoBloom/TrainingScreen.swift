import SwiftUI

struct TrainingHome: View {
    @StateObject private var model = TrainingModel()
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text("小兔训练营").font(.largeTitle.bold()).foregroundStyle(Bloom.ink)
                Text("每天一点点，让眼睛、耳朵和小手一起进步。").foregroundStyle(Bloom.lilac)
                NavigationLink { RhythmTrainingScreen(model: model) } label: {
                    trainingCard("节拍训练", detail: "点一点打拍，也可以弹琴 · 六种基础节奏", icon: "hand.tap.fill")
                }
                NavigationLink { NoteTrainingScreen(model: model) } label: {
                    trainingCard("识谱训练", detail: "看五线谱 · 弹出来或说出 Do Re Mi", icon: "music.note.list")
                }
                Text("最近训练").font(.title2.bold()).foregroundStyle(Bloom.ink)
                if model.records.isEmpty { Text("完成练习后，这里会留下你的小进步。🌷").foregroundStyle(.secondary) }
                ForEach(model.records.prefix(10)) { record in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack { Text(record.title).font(.headline); Spacer(); Text("\(record.score) 分").foregroundStyle(Bloom.pink) }
                        Text(record.detail).font(.caption)
                        Text(record.date, style: .date).font(.caption).foregroundStyle(.secondary)
                    }.padding().background(.white, in: RoundedRectangle(cornerRadius: 20))
                }
            }.padding(24).frame(maxWidth: 850).frame(maxWidth: .infinity)
        }.background(Bloom.blush).navigationTitle("训练营").tint(Bloom.pink)
    }
    private func trainingCard(_ title: String, detail: String, icon: String) -> some View {
        HStack(spacing: 18) {
            Image(systemName: icon).font(.system(size: 36)).foregroundStyle(Bloom.pink)
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.title2.bold()).foregroundStyle(Bloom.ink)
                Text(detail).font(.subheadline).foregroundStyle(Bloom.lilac)
            }
            Spacer(); Image(systemName: "chevron.right").foregroundStyle(Bloom.pink)
        }.padding(24).frame(maxWidth: .infinity).background(.white, in: RoundedRectangle(cornerRadius: 26))
    }
}

private struct RhythmTrainingScreen: View {
    @ObservedObject var model: TrainingModel
    @ObservedObject private var microphone: Microphone
    @Environment(\.scenePhase) private var scenePhase
    @State private var lessonID = RhythmLesson.all[0].id
    @State private var bpm = 60.0
    @State private var piano = false
    private var lesson: RhythmLesson { RhythmLesson.all.first { $0.id == lessonID } ?? RhythmLesson.all[0] }
    init(model: TrainingModel) { self.model = model; self.microphone = model.microphone }
    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                Picker("练习", selection: $lessonID) { ForEach(RhythmLesson.all) { Text($0.title).tag($0.id) } }.pickerStyle(.menu).disabled(model.running || microphone.requesting)
                Picker("打拍方式", selection: $piano) { Text("点击打拍").tag(false); Text("弹琴打拍").tag(true) }.pickerStyle(.segmented).disabled(model.running || microphone.requesting)
                HStack { Text("\(Int(bpm)) BPM").font(.headline); Slider(value: $bpm, in: 40...120, step: 1).accessibilityLabel("训练速度") }.disabled(model.running || microphone.requesting)
                RhythmPatternView(lesson: lesson, attempt: model.attempt, showResult: model.rhythmDone, elapsed: model.elapsed, running: model.running || model.rhythmDemo, bpm: bpm)
                if model.rhythmDemo { Label("正在示范 · 跟着亮点看节奏", systemImage: "play.circle.fill").font(.headline).foregroundStyle(Bloom.pink) }
                if (model.running || model.rhythmDemo) && model.elapsed >= 0 {
                    let beat = model.elapsed * bpm / 60
                    let due = lesson.beats.contains { abs($0 - beat) < 0.20 }
                    Text(due ? "现在拍！ 👏" : "继续数拍…").font(.title.bold()).foregroundStyle(Bloom.pink)
                }
                Text(model.running && model.elapsed < 0 ? "预备 · \(max(1, Int(ceil(-model.elapsed / (60 / bpm)))))" : model.running ? "跟着亮起的拍点" : model.rhythmDone ? "小练习完成啦 🌷" : "先听示范，再来跟拍")
                    .font(.title2.bold()).foregroundStyle(Bloom.pink)
                if !piano {
                    Button { model.rhythmHit() } label: {
                        VStack(spacing: 8) {
                            Text(model.rhythmDemo ? "看示范" : "拍！").font(.system(size: 46, weight: .bold, design: .rounded))
                            Text("已收到 \(model.tapCount) 下").font(.caption.bold())
                        }.foregroundStyle(.white).frame(width: 210, height: 210)
                            .background(model.tapFlash ? Bloom.lilac.gradient : Bloom.pink.gradient, in: Circle())
                            .overlay(Circle().stroke(.white, lineWidth: 8).padding(10))
                    }.buttonStyle(.plain).accessibilityLabel("打拍鼓面，已收到\(model.tapCount)下")
                } else {
                    Label("任意琴键都可以，只评起音节奏", systemImage: "pianokeys").font(.headline)
                    ProgressView(value: min(1, microphone.level * 16)).tint(Bloom.pink)
                }
                Text(model.feedback).font(.headline).foregroundStyle(Bloom.ink).frame(minHeight: 48).accessibilityAddTraits(.updatesFrequently)
                MicrophoneStatus(microphone: microphone)
                HStack(spacing: 20) {
                    Button(model.rhythmDemo ? "停止示范" : "听示范 ▶") { if model.rhythmDemo { model.stop() } else { model.demoRhythm(lesson, bpm: bpm) } }.buttonStyle(.bordered).disabled(model.running || microphone.requesting)
                    Button(model.running || microphone.requesting ? "停止" : "开始练习") {
                        if model.running || microphone.requesting { model.stop() } else { model.startRhythm(lesson, bpm: bpm, piano: piano) }
                    }.buttonStyle(.borderedProminent).controlSize(.large)
                }
                Text("每轮先数四拍。圆点表示要拍的时刻；“休”表示休止，“延”表示延长上一音并继续数拍。弹琴模式正式开始后只保留视觉拍点，减少提示声被麦克风误识；会汇总漏拍、多拍及早晚。").font(.caption).foregroundStyle(.secondary)
            }.padding(24).frame(maxWidth: 850).frame(maxWidth: .infinity)
        }.background(Bloom.blush).navigationTitle("节拍训练").tint(Bloom.pink)
            .onAppear { model.stop(); model.attempt = nil; model.rhythmDone = false; model.feedback = "准备好了吗？" }
            .onChange(of: lessonID) { _ in model.stop(); model.attempt = nil; model.rhythmDone = false }
            .onChange(of: piano) { _ in model.stop(); model.attempt = nil; model.rhythmDone = false }
            .onChange(of: bpm) { _ in if !model.running { model.stop(); model.attempt = nil; model.rhythmDone = false } }
            .onChange(of: scenePhase) { if $0 == .background { model.stop() } }
            .onDisappear { model.stop() }
    }
}
private struct RhythmPatternView: View {
    let lesson: RhythmLesson
    let attempt: RhythmAttempt?
    let showResult: Bool
    let elapsed: Double
    let running: Bool
    let bpm: Double
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("八拍小乐句 · 拍点示意").font(.caption.bold()).foregroundStyle(Bloom.lilac)
            ForEach(0..<2) { row in
                HStack(spacing: 6) {
                    ForEach(0..<8) { column in
                        let beat = Double(row * 4) + Double(column) / 2
                        let index = lesson.beats.firstIndex(of: beat)
                        let current = running && elapsed >= 0 && abs(elapsed * bpm / 60 - beat) < 0.20
                        VStack(spacing: 6) {
                            Text(column % 2 == 0 ? "\(row * 4 + column / 2 + 1)" : "&").font(.caption)
                            Text(index != nil ? "●" : column % 2 == 0 ? (lesson.id == "rest" ? "休" : "延") : "·").font(.title2.bold())
                                .foregroundStyle(showResult && index != nil && attempt?.errors[index!] == nil ? Color.red : current ? Color.white : Bloom.pink)
                        }.frame(maxWidth: .infinity).frame(height: 68).background(current ? Bloom.pink : .white, in: RoundedRectangle(cornerRadius: 12))
                    }
                }
            }
        }.padding(14).background(Bloom.pink.opacity(0.07), in: RoundedRectangle(cornerRadius: 20))
    }
}
private struct NoteTrainingScreen: View {
    @ObservedObject var model: TrainingModel
    @ObservedObject private var microphone: Microphone
    @ObservedObject private var speech: NoteSpeech
    @Environment(\.scenePhase) private var scenePhase
    @State private var clef: NoteClef = .treble
    init(model: TrainingModel) { self.model = model; self.microphone = model.microphone; self.speech = model.speech }
    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                Picker("谱号", selection: $clef) { ForEach(NoteClef.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
                Text(model.quizDone ? "完成啦！🌸" : "第 \(model.question) 题 · 已完成 \(model.answered) 题").font(.title2.bold()).foregroundStyle(Bloom.pink)
                if !model.quizDone {
                    NoteFlashCard(note: model.note, lower: model.lower, correct: model.correct)
                        .frame(height: 250).background(.white, in: RoundedRectangle(cornerRadius: 28))
                        .accessibilityLabel("\(model.lower ? "低音" : "高音")谱号的待识别音符")
                    Text("固定唱名：Do Re Mi Fa Sol La Si。弹琴回答需弹对音区；说音名和点选只判断唱名。").font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Button(microphone.listening || microphone.requesting ? "停止听琴" : "弹琴回答") {
                            if microphone.listening || microphone.requesting { model.stop() } else { model.listenPiano() }
                        }.buttonStyle(.borderedProminent).disabled(model.correct)
                        Button(speech.active ? "暂停说音名" : "说音名（连续）") { model.speak() }.buttonStyle(.bordered).disabled(model.correct)
                    }.controlSize(.large)
                    if speech.active || !speech.message.isEmpty { Text(speech.message).font(.caption).foregroundStyle(Bloom.lilac) }
                    MicrophoneStatus(microphone: microphone)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 75))], spacing: 12) {
                        ForEach(SpokenNote.names.indices, id: \.self) { index in
                            Button(SpokenNote.names[index]) { model.stop(); model.submit(index) }.font(.title3.bold()).buttonStyle(.bordered).disabled(model.correct)
                        }
                    }
                    Text(model.feedback).font(.headline).foregroundStyle(Bloom.ink).frame(minHeight: 44)
                    HStack(spacing: 24) {
                        Button("看答案") { model.reveal() }.disabled(model.correct)
                        Button("结束练习") { model.endQuiz() }.buttonStyle(.borderedProminent)
                    }
                } else {
                    Text(model.feedback).font(.title3)
                    Button("再开始一轮") { model.resetQuiz(clef) }.buttonStyle(.borderedProminent)
                }
                Text("说音名使用本机语音识别，首次使用需允许麦克风和语音权限。不支持时可弹琴或点选；答对后自动换题并继续聆听，点击结束练习才停止出题；这里不评唱歌音准。").font(.caption).foregroundStyle(.secondary)
            }.padding(24).frame(maxWidth: 850).frame(maxWidth: .infinity)
        }.background(Bloom.blush).navigationTitle("识谱训练").tint(Bloom.pink)
            .onAppear { model.resetQuiz(clef) }
            .onChange(of: clef) { value in model.resetQuiz(value) }
            .onChange(of: scenePhase) { if $0 == .background { model.endQuiz() } }
            .onDisappear { if !model.quizDone { model.endQuiz() } else { model.stop() } }
    }
}
private struct MicrophoneStatus: View {
    @ObservedObject var microphone: Microphone
    @Environment(\.openURL) private var openURL
    var body: some View {
        if microphone.state != .stopped { Text(microphone.inputStatus).font(.caption).foregroundStyle(.secondary) }
        if microphone.state == .denied {
            Button("打开设置，允许麦克风") { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }
        } else if case let .failed(message) = microphone.state { Text(message).font(.caption).foregroundStyle(.red) }
    }
}
private struct NoteFlashCard: View {
    let note: Int
    let lower: Bool
    let correct: Bool
    var body: some View {
        Canvas { context, size in
            let gap: CGFloat = 22, bottom = size.height / 2 + 44
            let left: CGFloat = 32, right = size.width - 32, center = size.width * 0.57
            let color = correct ? Bloom.mint : Bloom.ink
            for line in 0..<5 {
                var path = Path(); path.move(to: CGPoint(x: left, y: bottom - CGFloat(line) * gap)); path.addLine(to: CGPoint(x: right, y: bottom - CGFloat(line) * gap))
                context.stroke(path, with: .color(Bloom.ink), lineWidth: 2)
            }
            context.draw(Text(lower ? "𝄢" : "𝄞").font(.system(size: 80)).foregroundColor(Bloom.ink), at: CGPoint(x: left + 30, y: bottom - 44))
            let step = Music.staffStep(note) + (lower ? 10 : -2)
            let y = bottom - CGFloat(step) * gap / 2
            if y >= bottom + gap || y <= bottom - 5 * gap {
                let first = y > bottom ? bottom + gap : bottom - 5 * gap
                let strideValue: CGFloat = y > bottom ? gap : -gap
                for line in stride(from: first, through: y, by: strideValue) {
                    var ledger = Path(); ledger.move(to: CGPoint(x: center - 20, y: line)); ledger.addLine(to: CGPoint(x: center + 20, y: line))
                    context.stroke(ledger, with: .color(color), lineWidth: 2)
                }
            }
            context.fill(Path(ellipseIn: CGRect(x: center - 12, y: y - 8, width: 24, height: 16)), with: .color(color))
            let up = y >= bottom - 2 * gap
            let stemX = center + (up ? 11 : -11)
            var stem = Path(); stem.move(to: CGPoint(x: stemX, y: y)); stem.addLine(to: CGPoint(x: stemX, y: y + (up ? -60 : 60)))
            context.stroke(stem, with: .color(color), lineWidth: 3)
        }
    }
}
