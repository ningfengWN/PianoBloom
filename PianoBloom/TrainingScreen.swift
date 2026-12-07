import SwiftUI

struct TrainingHome: View {
    @StateObject private var model = TrainingModel()
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text("小兔训练营").font(.largeTitle.bold()).foregroundStyle(Bloom.ink)
                Text("每天一点点，让眼睛、耳朵和小手一起进步。").foregroundStyle(Bloom.lilac)
                NavigationLink { RhythmTrainingScreen(model: model) } label: {
                    trainingCard("节拍训练", detail: "拍手 · 点拍 · 弹琴，三种同时接收", icon: "hand.tap.fill")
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
    private var lesson: RhythmLesson { RhythmLesson.all.first { $0.id == lessonID } ?? RhythmLesson.all[0] }
    init(model: TrainingModel) { self.model = model; self.microphone = model.microphone }
    var body: some View {
        GeometryReader { geometry in
            let compact = geometry.size.height < 900
            let tiny = geometry.size.height < 400
            let railWidth: CGFloat = tiny ? 110 : compact ? 140 : 170
            let staffHeight = min(CGFloat(250), max(70, geometry.size.height - (tiny ? 230 : compact ? 430 : 650)))
            VStack(spacing: tiny ? 4 : compact ? 8 : 14) {
                HStack(spacing: tiny ? 4 : compact ? 5 : 10) {
                    ForEach(RhythmLesson.all) { option in
                        Button { selectLesson(option) } label: {
                            VStack(spacing: 4) {
                                Text(symbol(for: option)).font(.system(size: tiny ? 16 : compact ? 22 : 29))
                                    .frame(width: tiny ? 22 : compact ? 30 : 40, height: tiny ? 22 : compact ? 30 : 40)
                                    .background(lessonID == option.id ? Bloom.pink.opacity(0.15) : Bloom.blush, in: Circle())
                                Text(shortName(option)).font(.system(size: tiny ? 10 : compact ? 11 : 14, weight: .bold))
                            }.foregroundStyle(lessonID == option.id ? Bloom.pink : Bloom.ink)
                                .frame(maxWidth: .infinity).padding(.vertical, compact ? 5 : 9)
                                .background(.white, in: RoundedRectangle(cornerRadius: 16))
                                .overlay(RoundedRectangle(cornerRadius: 16).stroke(lessonID == option.id ? Bloom.pink : .clear, lineWidth: 2))
                        }.buttonStyle(.plain).disabled(model.savingRecording)
                            .accessibilityLabel(option.title).accessibilityAddTraits(lessonID == option.id ? [.isSelected] : [])
                    }
                }
                HStack(alignment: .top, spacing: compact ? 8 : 16) {
                    VStack(spacing: compact ? 6 : 12) {
                        HStack(spacing: 8) {
                            Text("\(Int(bpm)) BPM").font(.system(size: compact ? 12 : 17, weight: .bold)).foregroundStyle(Bloom.pink)
                            Slider(value: $bpm, in: 40...120, step: 1).accessibilityLabel("训练速度")
                                .disabled(model.running || microphone.requesting || model.savingRecording)
                        }
                        RhythmFlowStaff(lesson: lesson, attempt: model.attempt, showResult: model.rhythmDone, elapsed: model.elapsed, running: model.running || model.rhythmDemo, bpm: bpm, continuous: model.endlessRhythm && model.running, cycle: model.rhythmCycle, errorAt: { cycle, index in model.rhythmError(cycle: cycle, index: index) }, staffHeight: staffHeight, compact: compact)
                        Text(model.feedback).font(.system(size: compact ? 12 : 16, weight: .semibold)).foregroundStyle(Bloom.ink)
                            .frame(maxWidth: .infinity, minHeight: compact ? 28 : 42, alignment: .leading).lineLimit(2).minimumScaleFactor(0.8)
                        HStack(spacing: 10) {
                            Label("最近一轮声音录音", systemImage: "waveform").font(.system(size: compact ? 10 : 13))
                            Spacer(minLength: 0)
                            if model.savingRecording { ProgressView().controlSize(.small) }
                            Button(model.playingRecording ? "停止试听" : "试听录音") { model.playLatestRecording() }
                                .buttonStyle(.bordered).font(.system(size: compact ? 11 : 14, weight: .semibold))
                                .disabled(model.latestRecording == nil || model.running || model.rhythmDemo || model.savingRecording || microphone.requesting)
                        }
                        if !model.recordingMessage.isEmpty { Text(model.recordingMessage).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading) }
                    }.frame(maxWidth: .infinity)
                    VStack(spacing: tiny ? 4 : compact ? 7 : 13) {
                        Text(model.running && model.elapsed < 0 ? "预备 \(max(1, Int(ceil(-model.elapsed / (60 / bpm)))))" : model.running ? "第 \(model.rhythmCycle + 1) 轮" : model.rhythmDemo ? "正在示范" : "三种都能打拍")
                            .font(.system(size: compact ? 12 : 16, weight: .bold)).foregroundStyle(Bloom.pink)
                        Button { model.touchRhythm(lesson, bpm: bpm) } label: {
                            VStack(spacing: 3) {
                                Text(model.running ? "拍" : "开始").font(.system(size: tiny ? 22 : compact ? 29 : 42, weight: .bold, design: .rounded))
                                Text("点拍 · \(model.tapCount) 下").font(.system(size: compact ? 10 : 13, weight: .bold))
                            }.foregroundStyle(.white).frame(width: tiny ? 64 : compact ? 110 : 132, height: tiny ? 64 : compact ? 110 : 132)
                                .background(model.tapFlash ? Bloom.lilac : Bloom.pink, in: Circle())
                        }.buttonStyle(RhythmTouchDownStyle()).disabled(model.savingRecording)
                            .accessibilityLabel("点拍，按下即可打拍，已收到\(model.tapCount)下")
                        Button(model.running ? "结束练习" : microphone.requesting ? "取消" : "开始练习") {
                            if model.running { model.finishRhythm() } else if microphone.requesting { model.stop() } else { model.startRhythm(lesson, bpm: bpm) }
                        }.buttonStyle(.borderedProminent).controlSize(tiny ? .small : .regular).frame(maxWidth: .infinity).disabled(model.savingRecording)
                        Button(model.rhythmDemo ? "停止示范" : "听示范 ▶") {
                            if model.rhythmDemo { model.stop() } else { model.demoRhythm(lesson, bpm: bpm) }
                        }.buttonStyle(.bordered).controlSize(tiny ? .small : .regular).disabled(model.running || microphone.requesting || model.savingRecording)
                        ProgressView(value: min(1, microphone.level * 16)).tint(Bloom.pink).accessibilityLabel("麦克风输入强度")
                        Text("拍手 · 点拍 · 弹琴").font(.system(size: compact ? 10 : 12, weight: .medium)).foregroundStyle(Bloom.lilac)
                        MicrophoneStatus(microphone: microphone).font(.system(size: compact ? 10 : 12)).lineLimit(3)
                    }.frame(width: railWidth)
                }
                Text("4→3→2→1 预备 · 收到任一种就计拍 · 停拍约2秒自动结束").font(.system(size: compact ? 10 : 13)).foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }.padding(tiny ? 6 : compact ? 10 : 20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }.background(Bloom.blush).navigationTitle("节拍训练").navigationBarTitleDisplayMode(.inline).tint(Bloom.pink)
            .onAppear { model.stop(); model.attempt = nil; model.rhythmDone = false; model.feedback = "拍手、点拍、弹琴都可以。准备好后开始。" }
            .onChange(of: bpm) { _ in if !model.running { model.stop(); model.attempt = nil; model.rhythmDone = false } }
            .onChange(of: scenePhase) { if $0 == .background { if model.running { model.finishRhythm() } else { model.stop() } } }
            .onDisappear { if model.running { model.finishRhythm() } else { model.stop() } }
    }
    private func symbol(for lesson: RhythmLesson) -> String {
        switch lesson.id { case "quarter": return "🐰"; case "half": return "🐘"; case "eighth": return "🐎"; case "rest": return "🤫"; case "mixed": return "🍬"; default: return "⛵️" }
    }
    private func shortName(_ lesson: RhythmLesson) -> String {
        switch lesson.id { case "quarter": return "四分"; case "half": return "二分"; case "eighth": return "八分"; case "rest": return "休止"; case "mixed": return "混合"; default: return "附点" }
    }
    private func selectLesson(_ next: RhythmLesson) {
        guard next.id != lessonID, !model.savingRecording else { return }
        let resume = model.running || microphone.requesting, wasDemo = model.rhythmDemo
        if model.running { model.finishRhythm() } else { model.stop() }
        lessonID = next.id; model.attempt = nil; model.rhythmDone = false
        if resume { model.startRhythm(next, bpm: bpm) }
        else if wasDemo { model.demoRhythm(next, bpm: bpm) }
        else { model.feedback = "已选择" + next.title }
    }
}
private struct RhythmTouchDownStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View { RhythmPressSurface(configuration: configuration) }
}
private struct RhythmPressSurface: View {
    let configuration: PrimitiveButtonStyleConfiguration
    @State private var pressed = false
    @Environment(\.scenePhase) private var scenePhase
    var body: some View {
        configuration.label.scaleEffect(pressed ? 0.96 : 1).contentShape(Circle())
            .highPriorityGesture(DragGesture(minimumDistance: 0).onChanged { _ in
                if !pressed { pressed = true; configuration.trigger() }
            }.onEnded { _ in pressed = false })
            .accessibilityAddTraits(.isButton).accessibilityAction { configuration.trigger() }
            .onChange(of: scenePhase) { if $0 != .active { pressed = false } }
            .onDisappear { pressed = false }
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
    var staffHeight: CGFloat = 185
    var compact = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !compact { Text("节奏五线谱 · 音符到粉线时打拍").font(.caption.bold()).foregroundStyle(Bloom.lilac) }
            Canvas { context, size in
                let scale = min(CGFloat(1.4), max(0.45, size.height / 185))
                context.scaleBy(x: scale, y: scale)
                let width = size.width / scale
                let middle: CGFloat = 88, gap: CGFloat = 16
                let cursor = max(CGFloat(130), width * 0.28)
                let beatWidth = max(CGFloat(52), (width - cursor - 25) / 3.5)
                let localBeat = (running || showResult) ? max(0, elapsed * bpm / 60) : 0
                let position = (continuous ? Double(cycle) * lesson.length : 0) + localBeat
                func x(_ beat: Double) -> CGFloat { cursor + CGFloat(beat - position) * beatWidth }
                func text(_ value: String, x: CGFloat, y: CGFloat, color: Color, size: CGFloat = 12) {
                    context.draw(Text(value).font(.system(size: size, weight: .bold)).foregroundColor(color), at: CGPoint(x: x, y: y))
                }
                for line in -2...2 {
                    var path = Path(); path.move(to: CGPoint(x: 18, y: middle + CGFloat(line) * gap)); path.addLine(to: CGPoint(x: width - 10, y: middle + CGFloat(line) * gap))
                    context.stroke(path, with: .color(Bloom.ink.opacity(0.85)), lineWidth: 1.7)
                }
                let firstBar = max(0, Int(floor((position - 3) / 4)))
                let lastBar = max(firstBar, Int(ceil((position + 5) / 4)))
                for bar in firstBar...lastBar {
                    let px = x(Double(bar * 4)) - 15
                    if px >= 82 && px < width {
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
                        guard px >= 90 && px < width - 8 else { continue }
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
            }.frame(height: staffHeight).clipped()
            if !compact { Text("绿色：跟上　橙色：偏早/偏晚　灰色：漏拍").font(.caption).foregroundStyle(.secondary) }
        }.padding(compact ? 8 : 14).background(.white, in: RoundedRectangle(cornerRadius: 22))
            .accessibilityLabel("流动的节奏五线谱，音符到粉色指示线时弹奏，已演奏音符显示跟拍结果")
    }
}
private struct NoteTrainingScreen: View {
    @ObservedObject var model: TrainingModel
    @ObservedObject private var microphone: Microphone
    @ObservedObject private var speech: NoteSpeech
    @Environment(\.scenePhase) private var scenePhase
    @State private var chooseStage = false
    @State private var showChoices = false
    init(model: TrainingModel) { self.model = model; self.microphone = model.microphone; self.speech = model.speech }
    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                DisclosureGroup(isExpanded: $chooseStage) {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                        ForEach(NoteStudyStage.allCases) { stage in
                            Button(stage.title) { model.resetQuiz(stage: stage); chooseStage = false }
                                .font(.caption.bold()).buttonStyle(.bordered)
                                .tint(stage == model.study.stage ? Bloom.pink : Bloom.lilac)
                        }
                    }.padding(.top, 8)
                } label: {
                    Text("第 \(model.study.stage.rawValue + 1) 阶段 · " + model.study.stage.title).font(.headline).foregroundStyle(Bloom.ink)
                }
                VStack(spacing: 6) {
                    ProgressView(value: Double(model.study.mastered), total: Double(model.study.stage.pool.count)).tint(Bloom.pink)
                    Text("熟悉的位置 \(model.study.mastered)/\(model.study.stage.pool.count) · 熟练后自动进阶，也可自行选阶段")
                        .font(.caption).foregroundStyle(Bloom.lilac)
                }
                VStack(spacing: 8) {
                    HStack {
                        metric("首答正确率", model.readingMetrics.accuracy.map { "\($0)%" } ?? "—")
                        Spacer()
                        metric("已答音符", "\(model.readingMetrics.notes) 个")
                        Spacer()
                        metric("每音平均用时", model.readingMetrics.averageSeconds.map { String(format: "%.1f 秒", $0) } ?? "—")
                    }
                    Text(model.readingMetrics.award).font(.headline).foregroundStyle(Bloom.pink)
                    Text(model.readingMetrics.accuracyComment + " " + model.readingMetrics.paceComment).font(.caption).foregroundStyle(Bloom.ink)
                    Text("提示后答对不算首答正确；用时含作答响应，仅作练习参考，不影响进阶。").font(.caption2).foregroundStyle(.secondary)
                }.padding(14).background(.white, in: RoundedRectangle(cornerRadius: 20))
                Text(model.quizDone ? "完成啦！🌸" : "第 \(model.question) 题 · 已完成 \(model.answered) 题").font(.title2.bold()).foregroundStyle(Bloom.pink)
                if !model.quizDone {
                    NoteFlashCard(note: model.note, lower: model.lower, correct: model.correct, notes: model.studyNotes.map(\.midi), activeIndex: model.studyIndex, wrong: model.noteWrong)
                        .frame(height: 250).background(.white, in: RoundedRectangle(cornerRadius: 28))
                        .accessibilityLabel("\(model.lower ? "低音" : "高音")谱号的待识别音符")
                    Text(model.studyReview ? "🌷 易错位置复习" : model.studyNotes.count > 1 ? "从左往右 · 正在认第 \(model.studyIndex + 1)/\(model.studyNotes.count) 个音" : "先看谱号，再认线和间")
                        .font(.subheadline.bold()).foregroundStyle(Bloom.pink)
                    Text("弹琴需弹对音区；说音名一次说一个。短乐句逐音回答，不考速度。").font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Button(microphone.listening || microphone.requesting ? "停止听琴" : "弹琴回答") {
                            if microphone.listening || microphone.requesting { model.pauseQuiz() } else { model.listenPiano() }
                        }.buttonStyle(.borderedProminent).disabled(model.correct)
                        Button(speech.active ? "暂停说音名" : "说音名（连续）") { model.speak() }.buttonStyle(.bordered).disabled(model.correct)
                    }.controlSize(.large)
                    if let result = model.spokenResult {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("上次语音：" + result.text).font(.caption)
                            Text(result.message).font(.title3.bold())
                        }.foregroundStyle(result.correct == true ? Color.green : result.correct == false ? Color.red : Color.orange)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                            .background(.white, in: RoundedRectangle(cornerRadius: 16))
                            .accessibilityElement(children: .combine)
                    }
                    if speech.active || !speech.message.isEmpty { Text(speech.message).font(.caption).foregroundStyle(Bloom.lilac) }
                    MicrophoneStatus(microphone: microphone)
                    DisclosureGroup("点选音名", isExpanded: $showChoices) {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 75))], spacing: 12) {
                            ForEach(SpokenNote.names.indices, id: \.self) { index in
                                Button(SpokenNote.names[index]) { model.stop(); model.submit(index) }.font(.title3.bold()).buttonStyle(.bordered).disabled(model.correct)
                            }
                        }.padding(.top, 8)
                    }
                    Text(model.feedback).font(.headline).foregroundStyle(Bloom.ink).frame(minHeight: 44)
                    HStack(spacing: 24) {
                        Button("位置提示") { model.positionHint() }.disabled(model.correct)
                        Button("看答案") { model.reveal() }.disabled(model.correct)
                        Button("结束练习") { model.endQuiz() }.buttonStyle(.borderedProminent)
                    }
                } else {
                    Text(model.feedback).font(.title3)
                    Button("再开始一轮") { model.resetQuiz() }.buttonStyle(.borderedProminent)
                }
                Text("说音名使用本机语音识别，首次使用需允许麦克风和语音权限。不支持时可弹琴或点选；答对后自动换题并继续聆听，点击结束练习才停止出题；这里不评唱歌音准。").font(.caption).foregroundStyle(.secondary)
            }.padding(24).frame(maxWidth: 850).frame(maxWidth: .infinity)
        }.background(Bloom.blush).navigationTitle("识谱训练").tint(Bloom.pink)
            .onAppear { model.resetQuiz() }
            .onChange(of: scenePhase) { if $0 == .background { model.endQuiz() } }
            .onDisappear { if !model.quizDone { model.endQuiz() } else { model.stop() } }
    }
    private func metric(_ title: String, _ value: String) -> some View {
        VStack(spacing: 4) {
            Text(value).font(.title3.bold()).foregroundStyle(Bloom.pink)
            Text(title).font(.caption2).foregroundStyle(Bloom.lilac)
        }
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
    var notes: [Int] = []
    var activeIndex = 0
    var wrong = false
    var body: some View {
        Canvas { context, size in
            let gap: CGFloat = 22, bottom = size.height / 2 + 44
            let left: CGFloat = 32, right = size.width - 32
            for line in 0..<5 {
                var path = Path(); path.move(to: CGPoint(x: left, y: bottom - CGFloat(line) * gap)); path.addLine(to: CGPoint(x: right, y: bottom - CGFloat(line) * gap))
                context.stroke(path, with: .color(Bloom.ink), lineWidth: 2)
            }
            context.draw(Text(lower ? "𝄢" : "𝄞").font(.system(size: 80)).foregroundColor(Bloom.ink), at: CGPoint(x: left + 30, y: bottom - 44))
            let sequence = notes.isEmpty ? [note] : notes
            for (index, pitch) in sequence.enumerated() {
                let center = sequence.count == 1 ? size.width * 0.57 : left + 105 + CGFloat(index) * max(30, right - left - 140) / CGFloat(sequence.count - 1)
                let active = index == activeIndex
                let color: Color = index < activeIndex || (active && correct) ? Bloom.mint : active && wrong ? .red : Bloom.ink
                let step = Music.staffStep(pitch) + (lower ? 10 : -2)
                let y = bottom - CGFloat(step) * gap / 2
                if active {
                    context.fill(Path(roundedRect: CGRect(x: center - 21, y: 34, width: 42, height: 190), cornerRadius: 15), with: .color((wrong ? Color.red : Bloom.pink).opacity(0.10)))
                }
                if sequence.count > 1 {
                    context.draw(Text("\(index + 1)").font(.caption.bold()).foregroundColor(active ? Bloom.pink : Bloom.lilac), at: CGPoint(x: center, y: 20))
                }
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
}
