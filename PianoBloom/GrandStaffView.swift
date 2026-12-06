import SwiftUI

struct GrandStaffView: View {
    @ObservedObject var model: PracticeModel
    let wide: Bool
    @State private var pops: [PlayedNotePop] = []
    private var displayScale: Double { model.notationScale * 1.16 }
    private var layout: ScoreRowLayout { ScoreRowLayout(score: model.score) }
    private var focusRow: Int { layout.row(forEvent: model.notationFocus) }
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: true) {
                LazyVStack(spacing: 12) {
                    ForEach(layout.rows.indices, id: \.self) { row in
                        let line = layout.rows[row]
                        StaffSystem(score: model.score, start: line.events.lowerBound, count: line.events.count, measureRange: line.bars,
                                    judgments: model.displayMap.judgments(model.performance.judgments),
                                    mistakePositions: model.displayMap.positions(model.performance.mistakePositions),
                                    style: model.style, flowMode: model.practiceMode == .flow,
                                    grayPositions: model.displayMap.positions(model.practiceMode == .flow ? model.flowReview.grayPositions : []),
                                    position: model.notationPosition,
                                    notationScale: displayScale, hands: model.hands,
                                    beat: model.notationBeat, running: model.running || model.demonstrating,
                                    pops: pops.filter { line.events.contains($0.index) },
                                    popCompleted: { id in pops.removeAll { $0.id == id } })
                            .frame(height: 236 * displayScale)
                            .id(row)
                            .accessibilityLabel("第 \(row + 1) 行双手琴谱，可上下滑动查看整曲")
                    }
                }.padding(.horizontal, wide ? 16 : 6).padding(.vertical, 12)
            }
            .onAppear { proxy.scrollTo(focusRow, anchor: .top) }
            .onChange(of: focusRow) { row in
                guard model.running || model.demonstrating else { return }
                withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(row, anchor: .top) }
            }
            .onChange(of: model.demonstrating) { active in
                if active { proxy.scrollTo(focusRow, anchor: .top) }
            }
            .onChange(of: model.performance.epoch) { _ in
                if model.performance.position == 0 {
                    pops = []
                    proxy.scrollTo(focusRow, anchor: .top)
                }
            }
            .onChange(of: model.sectionBar) { _ in
                pops = []
                proxy.scrollTo(focusRow, anchor: .top)
            }
        }
        .onChange(of: model.performance.position) { position in
            guard !model.demonstrating, position > 0,
                  let played = model.performance.judgments.keys.filter({ $0 < position }).max(),
                  let judgment = model.performance.judgments[played], judgment.grade != .missed,
                  let index = model.displayMap.globalIndex(played) else { return }
            let pop = PlayedNotePop(index: index, wrong: judgment.grade == .wrong)
            pops.append(pop)
            // Keep quick passages bounded without cancelling other notes' animations.
            pops = Array(pops.suffix(12))
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 650_000_000)
                pops.removeAll { $0.id == pop.id }
            }
        }
        .onDisappear { pops = [] }
    }
}

struct PlayedNotePop: Identifiable {
    let id = UUID()
    let index: Int
    let wrong: Bool
}

private struct NotePopView: View {
    let wrong: Bool
    let completed: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expanded = false
    @State private var faded = false
    var body: some View {
        ZStack {
            Image(systemName: "sparkles").font(.system(size: 34)).rotationEffect(.degrees(-12))
                .foregroundStyle((wrong ? Color.pink : Bloom.mint).opacity(0.5))
            Text(wrong ? "✿" : "🌸").font(.system(size: 27))
        }
        .scaleEffect(reduceMotion ? 1 : (expanded ? 1.25 : 0.25))
        .offset(y: reduceMotion ? 0 : (faded ? -36 : expanded ? -12 : 4))
        .opacity(faded ? 0 : 1)
        .accessibilityHidden(true).allowsHitTesting(false)
        .onDisappear(perform: completed)
        .task {
            withAnimation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.48)) { expanded = true }
            try? await Task.sleep(nanoseconds: 220_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.32)) { faded = true }
            try? await Task.sleep(nanoseconds: 330_000_000)
            guard !Task.isCancelled else { return }
            completed()
        }
    }
}

struct StaffSystem: View {
    let score: PianoScore
    let start: Int
    let count: Int
    let measureRange: Range<Int>
    let judgments: [Int: EventJudgment]
    let mistakePositions: Set<Int>
    let style: PlayStyle
    let flowMode: Bool
    let grayPositions: Set<Int>
    let position: Int
    let notationScale: Double
    let hands: PracticeHands
    let beat: Double
    let running: Bool
    let pops: [PlayedNotePop]
    let popCompleted: (UUID) -> Void
    var showsNoteNames = true
    private let ink = Color(red: 0.15, green: 0.11, blue: 0.17)
    private let pink = Color(red: 0.88, green: 0.31, blue: 0.53)
    private var end: Int { min(start + count, score.events.count) }
    var body: some View {
        Canvas { context, canvasSize in
            let scale = CGFloat(notationScale)
            context.scaleBy(x: scale, y: scale)
            let size = CGSize(width: canvasSize.width / scale, height: canvasSize.height / scale)
            let left: CGFloat = 78, right: CGFloat = size.width - 16
            let topBottom: CGFloat = 88, lowBottom: CGFloat = 188, gap: CGFloat = 10
            let firstBeat = Double(measureRange.lowerBound * score.beatsPerBar)
            let endBeat = Double(measureRange.upperBound * score.beatsPerBar)
            let beatWidth = (right - left) / CGFloat(max(1, endBeat - firstBeat))
            func x(_ value: Double) -> CGFloat { left + CGFloat(value - firstBeat) * beatWidth + min(12, beatWidth * 0.08) }
            let leftPitches = score.events[start..<end].flatMap(\.left).sorted()
            let lowTreble = !leftPitches.isEmpty && leftPitches[leftPitches.count / 2] >= 60
            func y(_ note: Int, lower: Bool) -> CGFloat {
                let flat = score.id.hasPrefix("exam-innocence-op100-5") && [8,10].contains(note % 12)
                let step = Music.staffStep(note) + (flat ? 1 : 0)
                if lower && !lowTreble { return lowBottom - CGFloat(step + 10) * 5 }
                return (lower ? lowBottom : topBottom) + 10 - CGFloat(step) * 5
            }
            func stemGeometry(_ index: Int, lower: Bool) -> (x: CGFloat, head: CGFloat, end: CGFloat, up: Bool) {
                let event = score.events[index]
                let pitches = lower ? event.left : event.right
                let group = (start..<end).filter { event.notationDuration(lower: lower) <= 0.5 && score.events[$0].notationDuration(lower: lower) <= 0.5 && floor(score.events[$0].beat) == floor(event.beat) }
                let groupYs = (group.isEmpty ? [index] : group).flatMap { lower ? score.events[$0].left : score.events[$0].right }.map { y($0, lower: lower) }
                let bottom = lower ? lowBottom : topBottom
                let average = groupYs.reduce(0, +) / CGFloat(max(1, groupYs.count))
                let up = average >= bottom - 20
                let ownYs = pitches.map { y($0, lower: lower) }
                return (x(event.beat) + (up ? 5 : -5),
                        up ? (ownYs.max() ?? bottom) : (ownYs.min() ?? bottom),
                        up ? (groupYs.min() ?? bottom) - 25 : (groupYs.max() ?? bottom) + 25, up)
            }
            func text(_ string: String, _ point: CGPoint, _ font: Font, _ color: Color, anchor: UnitPoint = .center) {
                context.draw(Text(string).font(font).foregroundColor(color), at: point, anchor: anchor)
            }
            func drawRest(_ rest: ScoreRest, bottom: CGFloat, color: Color) {
                let centerX = rest.wholeMeasure ? x(rest.beat + rest.duration / 2) : x(rest.beat)
                let centerY = bottom - 20
                if rest.wholeMeasure || rest.duration >= 4 {
                    context.fill(Path(CGRect(x: centerX - 6, y: bottom - 30, width: 12, height: 5)), with: .color(color))
                } else if rest.duration >= 2 {
                    context.fill(Path(CGRect(x: centerX - 6, y: bottom - 25, width: 12, height: 5)), with: .color(color))
                } else if rest.duration >= 1 {
                    var restPath = Path()
                    restPath.move(to: CGPoint(x: centerX - 3, y: centerY - 16))
                    restPath.addLine(to: CGPoint(x: centerX + 4, y: centerY - 7))
                    restPath.addLine(to: CGPoint(x: centerX - 3, y: centerY + 1))
                    restPath.addLine(to: CGPoint(x: centerX + 4, y: centerY + 8))
                    restPath.addCurve(to: CGPoint(x: centerX - 2, y: centerY + 17), control1: CGPoint(x: centerX - 8, y: centerY + 4), control2: CGPoint(x: centerX - 8, y: centerY + 13))
                    context.stroke(restPath, with: .color(color), style: StrokeStyle(lineWidth: 2.8, lineCap: .round, lineJoin: .round))
                } else {
                    let flags = rest.duration <= 0.0625 ? 4 : rest.duration <= 0.125 ? 3 : rest.duration <= 0.25 ? 2 : 1
                    let top = centerY - 9
                    var tail = Path()
                    tail.move(to: CGPoint(x: centerX + 5, y: top - 2))
                    tail.addLine(to: CGPoint(x: centerX - 2, y: top + 16 + CGFloat(flags - 1) * 6))
                    context.stroke(tail, with: .color(color), style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
                    for flag in 0..<flags {
                        let y = top + CGFloat(flag) * 6
                        context.fill(Path(ellipseIn: CGRect(x: centerX - 4, y: y - 3, width: 5, height: 5)), with: .color(color))
                        var hook = Path(); hook.move(to: CGPoint(x: centerX - 2, y: y + 1))
                        hook.addQuadCurve(to: CGPoint(x: centerX + 4 - CGFloat(flag), y: y - 2), control: CGPoint(x: centerX + 3, y: y + 4))
                        context.stroke(hook, with: .color(color), lineWidth: 1.5)
                    }
                }
            }
            func drawFlags(x: CGFloat, end: CGFloat, up: Bool, duration: Double, color: Color) {
                let count = duration <= 0.0625 ? 4 : duration <= 0.125 ? 3 : duration <= 0.25 ? 2 : 1
                let direction: CGFloat = up ? 1 : -1
                for flag in 0..<count {
                    let y = end + direction * CGFloat(flag) * 5
                    var path = Path(); path.move(to: CGPoint(x: x, y: y))
                    path.addCurve(to: CGPoint(x: x + 5, y: y + direction * 17), control1: CGPoint(x: x + 1, y: y + direction * 8), control2: CGPoint(x: x + 14, y: y + direction * 7))
                    path.addCurve(to: CGPoint(x: x, y: y + direction * 4), control1: CGPoint(x: x + 10, y: y + direction * 8), control2: CGPoint(x: x + 2, y: y + direction * 9))
                    path.closeSubpath()
                    context.fill(path, with: .color(color))
                }
            }
            let weakIndices = mistakePositions.union(judgments.filter { $0.value.grade != .perfect }.map(\.key))
            let weakBars = Set(weakIndices.filter { $0 < score.events.count }.map { Int(score.events[$0].beat) / score.beatsPerBar })
            for bar in weakBars {
                let from = max(firstBeat, Double(bar * score.beatsPerBar))
                let to = min(endBeat, Double((bar + 1) * score.beatsPerBar))
                if to > from {
                    let leftX = x(from) - 12, rightX = x(to)
                    var brackets = Path()
                    for (edge, inset) in [(leftX, CGFloat(7)), (rightX, CGFloat(-7))] {
                        brackets.move(to: CGPoint(x: edge + inset, y: 30))
                        brackets.addLine(to: CGPoint(x: edge, y: 30))
                        brackets.addLine(to: CGPoint(x: edge, y: 224))
                        brackets.addLine(to: CGPoint(x: edge + inset, y: 224))
                    }
                    context.fill(Path(CGRect(x: leftX, y: 30, width: max(0, rightX - leftX), height: 194)), with: .color(pink.opacity(0.025)))
                    context.stroke(brackets, with: .color(pink.opacity(0.65)), lineWidth: 1.6)
                }
            }
            // The cursor covers both staves so children can locate both hands at once.
            if position >= start && position < end {
                let currentX = x(score.events[position].beat)
                context.fill(Path(roundedRect: CGRect(x: currentX - 13, y: 8, width: 26, height: 216), cornerRadius: 12), with: .color(pink.opacity(0.10)))
            }
            for (lower, bottom) in [(false, topBottom), (true, lowBottom)] {
                let enabled = lower ? hands != .right : hands != .left
                let opacity = enabled ? 1.0 : 0.35
                if enabled {
                    context.fill(Path(CGRect(x: 28, y: bottom - 45, width: max(0, right - 28), height: 55)), with: .color(pink.opacity(0.035)))
                }
                var staff = Path()
                for line in 0..<5 {
                    staff.move(to: CGPoint(x: 28, y: bottom - CGFloat(line) * gap))
                    staff.addLine(to: CGPoint(x: right, y: bottom - CGFloat(line) * gap))
                }
                context.stroke(staff, with: .color(ink.opacity(0.88 * opacity)), lineWidth: 1.35)
                text(lower && !lowTreble ? "𝄢" : "𝄞", CGPoint(x: 40, y: bottom - 20), .system(size: lower && !lowTreble ? 32 : 46), ink.opacity(opacity))
                text(lower ? "左手" : "右手", CGPoint(x: 4, y: bottom - 20), .system(size: 9, weight: .medium), pink.opacity(opacity), anchor: .leading)
                if start == 0 {
                    text("\(score.beatsPerBar)", CGPoint(x: 61, y: bottom - 29), .system(size: 17, weight: .bold, design: .serif), ink.opacity(opacity))
                    text("4", CGPoint(x: 61, y: bottom - 12), .system(size: 17, weight: .bold, design: .serif), ink.opacity(opacity))
                }
                // A brace joins the grand staff. Original cross-staff notes retain their hand identity.
                if !lower {
                    var join = Path(); join.move(to: CGPoint(x: 24, y: topBottom - 40)); join.addLine(to: CGPoint(x: 24, y: lowBottom))
                    context.stroke(join, with: .color(ink.opacity(0.5)), lineWidth: 2)
                }
                for index in start..<end {
                    let event = score.events[index]
                    let notes = lower ? event.left : event.right
                    let duration = event.notationDuration(lower: lower)
                    let centerX = x(event.beat)
                    let judgment = enabled ? judgments[index] : nil
                    let current = index == position
                    let color: Color
                    switch judgment?.grade {
                    case _ where enabled && flowMode && grayPositions.contains(index): color = .gray
                    case .perfect?: color = Color(red: 0.19, green: 0.64, blue: 0.50)
                    case .early?, .late?: color = Color(red: 0.19, green: 0.64, blue: 0.50)
                    case .missed?: color = .red
                    case .wrong?: color = .red
                    case nil: color = current && enabled ? pink : (flowMode ? .gray : ink)
                    }
                    let paint = color.opacity(opacity)
                    if Int((event.beat * 100).rounded()) % (score.beatsPerBar * 100) == 0 {
                        var bar = Path(); bar.move(to: CGPoint(x: centerX - 12, y: bottom - 40)); bar.addLine(to: CGPoint(x: centerX - 12, y: bottom))
                        context.stroke(bar, with: .color(ink.opacity(0.25)), lineWidth: 1.1)
                        if !lower {
                            text("\(Int(event.beat) / score.beatsPerBar + 1)", CGPoint(x: centerX - 12, y: 5), .system(size: 9), .secondary)
                        }
                    }
                    if notes.isEmpty { continue }
                    for note in notes {
                        let centerY = y(note, lower: lower)
                        if (score.id.hasPrefix("photo-") || score.id.hasPrefix("exam-innocence-op100-5")), [1,3,6,8,10].contains(note % 12) {
                            let accidental = score.id.hasPrefix("exam-innocence-op100-5") && [8,10].contains(note % 12) ? "♭" : "♯"
                            text(accidental, CGPoint(x: centerX - 13, y: centerY), .system(size: 14), paint)
                        }
                        let staffTop = bottom - 40
                        if centerY >= bottom + gap || centerY <= staffTop - gap {
                            let first = centerY >= bottom + gap ? bottom + gap : staffTop - gap
                            let step: CGFloat = centerY >= bottom + gap ? gap : -gap
                            var ledger = Path()
                            for line in stride(from: first, through: centerY, by: step) {
                                ledger.move(to: CGPoint(x: centerX - 9, y: line)); ledger.addLine(to: CGPoint(x: centerX + 9, y: line))
                            }
                            context.stroke(ledger, with: .color(paint), lineWidth: 1.3)
                        }
                        let head = Path(ellipseIn: CGRect(x: centerX - 5.5, y: centerY - 3.6, width: 11, height: 7.2))
                        if event.duration(for: note) >= 2 { context.stroke(head, with: .color(paint), lineWidth: 1.8) }
                        else { context.fill(head, with: .color(paint)) }
                        if [0.75,1.5,3.0].contains(event.duration(for: note)) {
                            context.fill(Path(ellipseIn: CGRect(x: centerX + 9, y: centerY - 2, width: 3, height: 3)), with: .color(paint))
                        }
                        if judgment?.grade == .early || judgment?.grade == .late {
                            let offset: CGFloat = judgment?.grade == .early ? -8 : 8
                            let shadow = Path(ellipseIn: CGRect(x: centerX - 5.5 + offset, y: centerY - 3.6, width: 11, height: 7.2))
                            context.fill(shadow, with: .color(.red.opacity(0.65)))
                            let echoStem = stemGeometry(index, lower: lower)
                            var echo = Path()
                            echo.move(to: CGPoint(x: echoStem.x + offset, y: echoStem.head))
                            echo.addLine(to: CGPoint(x: echoStem.x + offset, y: echoStem.end))
                            context.stroke(echo, with: .color(.red.opacity(0.6)), lineWidth: 1.3)
                        }
                    }
                    if let judgment, judgment.grade != .missed {
                        let noteYs = event.right.map { y($0, lower: false) } + event.left.map { y($0, lower: true) }
                        let flowerY = min(CGFloat(28), (noteYs.min() ?? 48) - 14)
                        // One blossom per onset column, shared by both staves.
                        if !lower || hands == .left || event.right.isEmpty {
                            let blossom = flowMode && grayPositions.contains(index) ? .gray : (judgment.grade == .wrong ? Color.red : Color(red: 0.19, green: 0.64, blue: 0.50))
                            for petal in 0..<5 {
                                let angle = Double(petal) * 2 * Double.pi / 5
                                let petalX = centerX + CGFloat(cos(angle)) * 3.2
                                let petalY = flowerY + CGFloat(sin(angle)) * 3.2
                                context.fill(Path(ellipseIn: CGRect(x: petalX - 2.4, y: petalY - 2.4, width: 4.8, height: 4.8)), with: .color(blossom))
                            }
                            context.fill(Path(ellipseIn: CGRect(x: centerX - 1.8, y: flowerY - 1.8, width: 3.6, height: 3.6)), with: .color(.yellow))
                        }
                    }
                    // Beams are grouped by beat (never across barlines); half and quarter notes retain their stems.
                    let stem = stemGeometry(index, lower: lower)
                    let stemY = stem.head, up = stem.up, stemX = stem.x, stemEnd = stem.end
                    if duration < 4 {
                        var stem = Path(); stem.move(to: CGPoint(x: stemX, y: stemY)); stem.addLine(to: CGPoint(x: stemX, y: stemEnd))
                        context.stroke(stem, with: .color(paint), lineWidth: 1.75)
                    }
                    if duration <= 0.5 {
                        let nextIndex = index + 1
                        let link = nextIndex < end && !(lower ? score.events[nextIndex].left : score.events[nextIndex].right).isEmpty && score.events[nextIndex].notationDuration(lower: lower) <= 0.5 && event.beat + duration >= score.events[nextIndex].beat - 0.0001 && floor(event.beat) == floor(score.events[nextIndex].beat)
                        let previousLink = index > start && !(lower ? score.events[index - 1].left : score.events[index - 1].right).isEmpty && score.events[index - 1].notationDuration(lower: lower) <= 0.5 && score.events[index - 1].beat + score.events[index - 1].notationDuration(lower: lower) >= event.beat - 0.0001 && floor(event.beat) == floor(score.events[index - 1].beat)
                        if link {
                            let next = score.events[nextIndex]
                            let nextNotes = lower ? next.left : next.right
                            if let nextNote = nextNotes.first {
                                _ = nextNote
                                let nextStem = stemGeometry(nextIndex, lower: lower)
                                let nextX = nextStem.x, nextEnd = nextStem.end
                                for beam in 0..<(duration <= 0.25 ? 2 : 1) {
                                    let shift = CGFloat(beam) * (up ? 5 : -5)
                                    var path = Path(); path.move(to: CGPoint(x: stemX, y: stemEnd + shift)); path.addLine(to: CGPoint(x: nextX, y: nextEnd + shift))
                                    context.stroke(path, with: .color(paint), lineWidth: 2.5)
                                }
                            }
                        } else if !previousLink {
                            drawFlags(x: stemX, end: stemEnd, up: up, duration: duration, color: paint)
                        }
                    }
                }
                for rest in score.rests(hands: lower ? .left : .right, bars: measureRange) {
                    drawRest(rest, bottom: bottom, color: ink.opacity(opacity))
                }
                var final = Path(); final.move(to: CGPoint(x: right, y: bottom - 40)); final.addLine(to: CGPoint(x: right, y: bottom))
                context.stroke(final, with: .color(ink.opacity(0.4)), lineWidth: end == score.events.count ? 2 : 1)
            }
            // The current note's fixed-do label sits between the staves, away from noteheads.
            if showsNoteNames && position >= start && position < end {
                let current = score.events[position]
                let notes = current.pitches(hands).sorted()
                let names = notes.map(Music.solfege).reduce(into: [String]()) { result, name in
                    if !result.contains(name) { result.append(name) }
                }
                let label = names.prefix(3).joined(separator: " · ")
                if !label.isEmpty {
                    let width = max(CGFloat(30), CGFloat(label.count) * 5.5 + 12)
                    let labelX = min(right - width / 2, max(left, x(current.beat)))
                    context.fill(Path(roundedRect: CGRect(x: labelX - width / 2, y: 120, width: width, height: 18), cornerRadius: 5), with: .color(pink))
                    text(label, CGPoint(x: labelX, y: 129), .system(size: 10, weight: .bold, design: .rounded), .white)
                }
            }
            if running && style == .rhythm && beat >= firstBeat && beat < endBeat {
                let cursor = x(beat)
                var line = Path(); line.move(to: CGPoint(x: cursor, y: 12)); line.addLine(to: CGPoint(x: cursor, y: 218))
                context.stroke(line, with: .color(pink.opacity(0.65)), lineWidth: 1.5)
                text("✦", CGPoint(x: cursor, y: 14), .system(size: 18), pink)
            }
        }
        .overlay {
            GeometryReader { geometry in
                ForEach(pops) { pop in
                    let point = popPoint(pop.index, width: geometry.size.width)
                    NotePopView(wrong: pop.wrong) { popCompleted(pop.id) }
                        .position(point)
                }
            }.allowsHitTesting(false)
        }
        .background(.white, in: RoundedRectangle(cornerRadius: 20))
    }
    private func popPoint(_ index: Int, width: CGFloat) -> CGPoint {
        let scale = CGFloat(notationScale)
        let left: CGFloat = 78, right = width / scale - 16
        let first = Double(measureRange.lowerBound * score.beatsPerBar)
        let endBeat = Double(measureRange.upperBound * score.beatsPerBar)
        let beatWidth = (right - left) / CGFloat(max(1, endBeat - first))
        let event = score.events[index]
        let x = left + CGFloat(event.beat - first) * beatWidth + min(12, beatWidth * 0.08)
        // Same anchor as the permanent blossom; the popup rises into the row's top margin.
        return CGPoint(x: x * scale, y: 28 * scale)
    }

}
