import SwiftUI

struct TrainingHome: View {
    @StateObject private var model = TrainingModel()
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text("小兔训练营").font(.largeTitle.bold()).foregroundStyle(Bloom.ink)
                Text("每天一点点，让眼睛、耳朵和小手一起进步。").foregroundStyle(Bloom.lilac)
                NavigationLink { RhythmTrainingScreen(model: model) } label: {
                    trainingCard("节拍训练", detail: "拍手收音，也可以弹琴 · 六种基础节奏", icon: "hand.tap.fill")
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
                Text("点选一种节奏").font(.headline).frame(maxWidth: .infinity, alignment: .leading)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150))], spacing: 12) {
                    ForEach(RhythmLesson.all) { option in
                        Button { selectLesson(option) } label: {
                            VStack(spacing: 10) {
                                Text(symbol(for: option)).font(.system(size: 30)).frame(width: 66, height: 66)
                                    .background(lessonID == option.id ? Bloom.pink.opacity(0.16) : Bloom.blush, in: Circle())
                                Text(option.title).font(.subheadline.bold()).multilineTextAlignment(.center)
                                if lessonID == option.id { Label("已选中", systemImage: "checkmark.circle.fill").font(.caption.bold()) }
                            }.foregroundStyle(lessonID == option.id ? Bloom.pink : Bloom.ink)
                                .frame(maxWidth: .infinity).frame(minHeight: 138).padding(10)
                                .background(.white, in: RoundedRectangle(cornerRadius: 22))
                                .overlay(RoundedRectangle(cornerRadius: 22).stroke(lessonID == option.id ? Bloom.pink : .clear, lineWidth: 2))
                        }.buttonStyle(.plain).accessibilityAddTraits(lessonID == option.id ? [.isSelected] : [])
                    }
                }
                Picker("打拍方式", selection: $piano) { Text("拍手打拍").tag(false); Text("弹琴打拍").tag(true) }.pickerStyle(.segmented).disabled(model.running || microphone.requesting)
                HStack { Text("\(Int(bpm)) BPM").font(.headline); Slider(value: $bpm, in: 40...120, step: 1).accessibilityLabel("训练速度") }.disabled(model.running || microphone.requesting)
                RhythmFlowStaff(lesson: lesson, attempt: model.attempt, showResult: model.rhythmDone, elapsed: model.elapsed, running: model.running || model.rhythmDemo, bpm: bpm, continuous: model.endlessRhythm && model.running, cycle: model.rhythmCycle, errorAt: { cycle, index in model.rhythmError(cycle: cycle, index: index) })
                if model.running && model.endlessRhythm { Text("第 \(model.rhythmCycle + 1) 轮 · 可以一直弹，点结束练习停止").font(.headline).foregroundStyle(Bloom.lilac) }
                if model.rhythmDemo { Label("正在示范 · 跟着亮点看节奏", systemImage: "play.circle.fill").font(.headline).foregroundStyle(Bloom.pink) }
                if (model.running || model.rhythmDemo) && model.elapsed >= 0 {
                    let beat = model.elapsed * bpm / 60
                    let due = lesson.beats.contains { abs($0 - beat) < 0.20 }
                    Text(due ? "现在拍！ 👏" : "继续数拍…").font(.title.bold()).foregroundStyle(Bloom.pink)
                }
                Text(model.running && model.elapsed < 0 ? "预备 · \(max(1, Int(ceil(-model.elapsed / (60 / bpm)))))" : model.running ? "跟着亮起的拍点" : model.rhythmDone ? "小练习完成啦 🌷" : "先听示范，再来跟拍")
                    .font(.title2.bold()).foregroundStyle(Bloom.pink)
                VStack(spacing: 12) {
                    Text(piano ? "🎹" : "👏").font(.system(size: 66))
                    Text(model.rhythmDemo ? "看示范" : piano ? "弹琴打拍" : "请拍手").font(.title2.bold())
                    Text("已收到 \(model.tapCount) 下").font(.headline)
                }.foregroundStyle(Bloom.pink).frame(width: 210, height: 210)
                    .background(model.tapFlash ? Bloom.pink.opacity(0.16) : .white, in: Circle())
                    .accessibilityElement(children: .combine)
                Label(piano ? "任意琴键都可以，只评起音节奏" : "对着 iPad 拍手，听到清晰的掌声后计拍", systemImage: piano ? "pianokeys" : "hands.clap.fill").font(.headline)
                ProgressView(value: min(1, microphone.level * 16)).tint(Bloom.pink).accessibilityLabel("麦克风声音强度")
                Text(model.feedback).font(.headline).foregroundStyle(Bloom.ink).frame(minHeight: 48).accessibilityAddTraits(.updatesFrequently)
                MicrophoneStatus(microphone: microphone)
                HStack(spacing: 20) {
                    Button(model.rhythmDemo ? "停止示范" : "听示范 ▶") { if model.rhythmDemo { model.stop() } else { model.demoRhythm(lesson, bpm: bpm) } }.buttonStyle(.bordered).disabled(model.running || microphone.requesting)
                    Button(model.running ? "结束练习" : microphone.requesting ? "取消" : "开始练习") {
                        if model.running { model.finishRhythm() } else if microphone.requesting { model.stop() } else { model.startRhythm(lesson, bpm: bpm, piano: piano) }
                    }.buttonStyle(.borderedProminent).controlSize(.large)
                }
                Text("每轮先数四拍。音符移动到粉色指示线时弹奏；休止符表示不拍，长音按时值继续数拍。拍手和弹琴都通过麦克风收音；正式开始后只保留视觉拍点，减少提示声被误识；请在安静环境练习，会汇总漏拍、多拍及早晚。弹琴模式连续循环，直到点结束练习；拍点上的颜色和文字会提示是否跟上。").font(.caption).foregroundStyle(.secondary)
            }.padding(24).frame(maxWidth: 850).frame(maxWidth: .infinity)
        }.background(Bloom.blush).navigationTitle("节拍训练").tint(Bloom.pink)
            .onAppear { model.stop(); model.attempt = nil; model.rhythmDone = false; model.feedback = "准备好了吗？" }
            .onChange(of: piano) { _ in model.stop(); model.attempt = nil; model.rhythmDone = false }
            .onChange(of: bpm) { _ in if !model.running { model.stop(); model.attempt = nil; model.rhythmDone = false } }
            .onChange(of: scenePhase) { if $0 == .background { if model.running { model.finishRhythm() } else { model.stop() } } }
            .onDisappear { if model.running { model.finishRhythm() } else { model.stop() } }
    }
    private func symbol(for lesson: RhythmLesson) -> String {
        switch lesson.id {
        case "quarter": return "🐰"
        case "half": return "🐘"
        case "eighth": return "🐎"
        case "rest": return "🤫"
        case "mixed": return "🍬"
        default: return "⛵️"
        }
    }
    private func selectLesson(_ next: RhythmLesson) {
        guard next.id != lessonID else { return }
        let resume = model.running || microphone.requesting, wasDemo = model.rhythmDemo
        if model.running { model.finishRhythm() } else { model.stop() }
        lessonID = next.id; model.attempt = nil; model.rhythmDone = false
        if resume { model.startRhythm(next, bpm: bpm, piano: piano) }
        else if wasDemo { model.demoRhythm(next, bpm: bpm) }
        else { model.feedback = "已选择" + next.title }
    }
}
private struct RhythmFlowStaff: View {
    let lesson: RhythmLesson
    let attempt: RhythmAttempt?
    let showResult: Bool
    let elapsed: Double
    let running: Bool
    let bpm: Double
    let continuous: Bool
    let cycle: Int
    let errorAt: (Int, Int) -> Double?
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("节奏五线谱 · 音符到粉线时弹奏或拍手").font(.caption.bold()).foregroundStyle(Bloom.lilac)
            Canvas { context, size in
                let middle: CGFloat = 88, gap: CGFloat = 16
                let cursor = max(CGFloat(130), size.width * 0.28)
                let beatWidth = max(CGFloat(52), (size.width - cursor - 25) / 3.5)
                let localBeat = (running || showResult) ? max(0, elapsed * bpm / 60) : 0
                let position = (continuous ? Double(cycle) * lesson.length : 0) + localBeat
                func x(_ beat: Double) -> CGFloat { cursor + CGFloat(beat - position) * beatWidth }
                func text(_ value: String, x: CGFloat, y: CGFloat, color: Color, size: CGFloat = 12) {
                    context.draw(Text(value).font(.system(size: size, weight: .bold)).foregroundColor(color), at: CGPoint(x: x, y: y))
                }
                for line in -2...2 {
                    var path = Path(); path.move(to: CGPoint(x: 18, y: middle + CGFloat(line) * gap)); path.addLine(to: CGPoint(x: size.width - 10, y: middle + CGFloat(line) * gap))
                    context.stroke(path, with: .color(Bloom.ink.opacity(0.85)), lineWidth: 1.7)
                }
                let firstBar = max(0, Int(floor((position - 3) / 4)))
                let lastBar = max(firstBar, Int(ceil((position + 5) / 4)))
                for bar in firstBar...lastBar {
                    let px = x(Double(bar * 4)) - 15
                    if px >= 82 && px < size.width {
                        var path = Path(); path.move(to: CGPoint(x: px, y: middle - 2 * gap)); path.addLine(to: CGPoint(x: px, y: middle + 2 * gap))
                        context.stroke(path, with: .color(Bloom.ink.opacity(0.4)), lineWidth: 1.2)
                        text("\(bar + 1)", x: px, y: 25, color: Bloom.lilac, size: 10)
                    }
                }
                let firstCycle = continuous ? max(0, cycle - 1) : 0
                let lastCycle = continuous ? cycle + 1 : 0
                for round in firstCycle...lastCycle {
                    for symbol in lesson.notation {
                        let beat = Double(round) * lesson.length + symbol.beat
                        let px = x(beat)
                        guard px >= 90 && px < size.width - 8 else { continue }
                        let error = symbol.attackIndex.flatMap { continuous ? errorAt(round, $0) : attempt?.errors[$0] }
                        let missed = !symbol.isRest && error == nil && (running || showResult) && position > beat + 0.25 * bpm / 60
                        let color: Color = error.map { abs($0) <= (attempt?.tolerance ?? 0.14) ? .green : .orange } ?? (missed ? .gray : Bloom.ink)
                        if symbol.isRest {
                            var rest = Path(); rest.move(to: CGPoint(x: px - 3, y: middle - 18)); rest.addLine(to: CGPoint(x: px + 4, y: middle - 7)); rest.addLine(to: CGPoint(x: px - 3, y: middle + 2)); rest.addLine(to: CGPoint(x: px + 4, y: middle + 9))
                            rest.addCurve(to: CGPoint(x: px - 2, y: middle + 20), control1: CGPoint(x: px - 8, y: middle + 5), control2: CGPoint(x: px - 9, y: middle + 15))
                            context.stroke(rest, with: .color(color), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                            text("休止", x: px, y: 158, color: Bloom.lilac)
                        } else {
                            let head = Path(ellipseIn: CGRect(x: px - 8, y: middle - 5, width: 16, height: 10))
                            if symbol.duration >= 2 { context.stroke(head, with: .color(color), lineWidth: 2) } else { context.fill(head, with: .color(color)) }
                            var stem = Path(); stem.move(to: CGPoint(x: px + 7, y: middle)); stem.addLine(to: CGPoint(x: px + 7, y: middle - 44))
                            context.stroke(stem, with: .color(color), lineWidth: 2)
                            if symbol.duration <= 0.5 {
                                var flag = Path(); flag.move(to: CGPoint(x: px + 7, y: middle - 44))
                                flag.addCurve(to: CGPoint(x: px + 14, y: middle - 22), control1: CGPoint(x: px + 10, y: middle - 33), control2: CGPoint(x: px + 28, y: middle - 31))
                                flag.addCurve(to: CGPoint(x: px + 7, y: middle - 39), control1: CGPoint(x: px + 20, y: middle - 32), control2: CGPoint(x: px + 9, y: middle - 32)); flag.closeSubpath()
                                context.fill(flag, with: .color(color))
                            }
                            if abs(symbol.duration - 1.5) < 0.01 { context.fill(Path(ellipseIn: CGRect(x: px + 13, y: middle - 3, width: 4, height: 4)), with: .color(color)) }
                            let status = error.map { abs($0) <= (attempt?.tolerance ?? 0.14) ? "跟上" : $0 < 0 ? "早了" : "晚了" } ?? (missed ? "漏拍" : "")
                            text(status, x: px, y: 158, color: color)
                        }
                    }
                }
                // Neutral percussion clef, drawn as paths rather than a font glyph.
                context.fill(Path(CGRect(x: 0, y: 32, width: 78, height: 110)), with: .color(.white))
                for line in -2...2 {
                    var path = Path(); path.move(to: CGPoint(x: 18, y: middle + CGFloat(line) * gap)); path.addLine(to: CGPoint(x: 78, y: middle + CGFloat(line) * gap))
                    context.stroke(path, with: .color(Bloom.ink.opacity(0.85)), lineWidth: 1.7)
                }
                for offset in [CGFloat(28), CGFloat(38)] { context.fill(Path(CGRect(x: offset, y: middle - 13, width: 4, height: 26)), with: .color(Bloom.ink)) }
                text("4", x: 60, y: middle - 11, color: Bloom.ink, size: 20); text("4", x: 60, y: middle + 12, color: Bloom.ink, size: 20)
                context.fill(Path(CGRect(x: cursor - 8, y: 36, width: 16, height: 102)), with: .color(Bloom.pink.opacity(0.10)))
                var guide = Path(); guide.move(to: CGPoint(x: cursor, y: 35)); guide.addLine(to: CGPoint(x: cursor, y: 137))
                context.stroke(guide, with: .color(Bloom.pink), lineWidth: 2.5)
                text("在这里", x: cursor, y: 15, color: Bloom.pink)
            }.frame(height: 185).clipped()
            Text("绿色：跟上　橙色：偏早/偏晚　灰色：漏拍").font(.caption).foregroundStyle(.secondary)
        }.padding(14).background(.white, in: RoundedRectangle(cornerRadius: 22))
            .accessibilityLabel("流动的节奏五线谱，音符到粉色指示线时弹奏，已演奏音符显示跟拍结果")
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
