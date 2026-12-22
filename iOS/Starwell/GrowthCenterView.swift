import StarCore
import StarLearning
import SwiftUI

struct GrowthCenterView: View {
    @Bindable var store: GameStore

    var body: some View {
        let learning = store.learning
        ZStack {
            Color(red: 0.07, green: 0.08, blue: 0.16).ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("AI 成长中心").font(.title3.bold())
                        Spacer()
                        Button("关闭") { store.learning.showGrowth = false }
                    }
                    Text("自动玩、从零培养和同题对战都在这台设备上运行，无需联网或登录。自动玩时可继续学习，内置模型保持不变。")
                        .font(.footnote)
                    Toggle("自动玩时学习", isOn: Binding(
                        get: { store.learning.learningEnabled },
                        set: { store.learning.learningEnabled = $0 }
                    ))
                    stat("当前出战", learning.campaign.activeID)
                    stat("正在训练", learning.studyID)
                    stat("累计训练方块", "\(learning.campaign.qualifiedSteps)")
                    stat("累计训练局数", "\(learning.campaign.episodes)")
                    stat("有效经验样本", "\(learning.campaign.samples)")
                    stat("模型更新次数", "\(learning.campaign.study.updates)")
                    stat("当前批次", "\(learning.campaign.batchProgress) / \(StudyMath.batchSize)")
                    stat("当前阶段", learning.phaseText)
                    stat("最近20局平均消行", String(format: "%.2f", learning.campaign.recentMean))
                    stat("固定考试平均消行", learning.latestStandard.map { String(format: "%.2f", $0.meanLines) } ?? "尚未考试")
                    stat("历史最佳", bestText(learning))
                    stat("距快速考试", "\(learning.campaign.untilQuick) 块")
                    stat("距标准考试", "\(learning.campaign.untilStandard) 块")
                    if learning.examRunning { Text(learning.examLabel + "进行中").foregroundStyle(Palette.gold) }
                    if let notice = learning.notice ?? learning.campaign.notice {
                        Text(notice).font(.caption).foregroundStyle(Palette.gold)
                    }
                    Text("能力曲线用固定考试平均消行，不用训练次数当百分比。曲线可以下降。")
                        .font(.caption)
                    AbilityChart(
                        samples: learning.curve.samples,
                        baseline: learning.curve.baseline,
                        title: "本机学习"
                    )
                    AbilityChart(
                        samples: learning.manifestPoints.map { CurvePoint(step: $0.step, current: $0.mean, best: $0.mean) },
                        baseline: learning.manifestMean,
                        title: "内置模型训练历史"
                    )
                    HStack {
                        Button("标准考试") { store.learning.runStandardExam() }
                        Button("独立验收") { store.learning.runAcceptance() }
                    }
                    .buttonStyle(.borderedProminent)
                    Button("从零培养") {
                        store.learning.showGrowth = false
                        store.learning.showLab = true
                    }
                    Button("同题对战") {
                        store.learning.showGrowth = false
                        store.learning.showDuel = true
                    }
                    if let acceptance = learning.campaign.acceptance {
                        Text(acceptanceText(acceptance)).font(.caption)
                    }
                    Text("测评点").font(.headline)
                    ForEach(learning.campaign.points) { point in
                        Button {
                            store.learning.selectedPoint = point
                        } label: {
                            Text("\(kindName(point.kind)) · \(point.step) 块 · 平均 \(String(format: "%.2f", point.meanLines)) 行")
                                .font(.caption.monospaced())
                        }
                    }
                    if let point = learning.selectedPoint {
                        detail(point)
                    }
                }
                .padding(20)
                .foregroundStyle(.white)
            }
        }
    }

    private func stat(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(.white.opacity(0.7))
            Spacer()
            Text(value).font(.caption.monospaced())
        }
    }

    private func bestText(_ learning: LearningBridge) -> String {
        if let mean = learning.campaign.bestMean {
            return "\(learning.campaign.bestID) · \(String(format: "%.2f", mean))"
        }
        return learning.campaign.bestID
    }

    private func kindName(_ kind: String) -> String {
        switch kind {
        case "quick": return "快速考试"
        case "standard": return "标准考试"
        case "acceptance": return "独立验收"
        default: return kind
        }
    }

    private func acceptanceText(_ point: ExamPoint) -> String {
        if let low = point.intervalLow, let high = point.intervalHigh {
            let proven = low > 0 ? "区间高于 0" : "尚未证明提升"
            return String(format: "验收配对差 %.2f，95%% 区间 %.2f 到 %.2f。%@", point.pairedDelta, low, high, proven)
        }
        return "独立验收尚未证明提升"
    }

    private func detail(_ point: ExamPoint) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(kindName(point.kind)).font(.headline)
            Text(String(format: "平均 %.2f · 中位 %.2f · 得分 %.1f · 存活 %.1f", point.meanLines, point.medianLines, point.meanScore, point.meanPieces))
            Text("胜 \(point.wins) 平 \(point.ties) 负 \(point.losses) · 配对差 \(String(format: "%.2f", point.pairedDelta))")
            Text("非法 \(point.illegal) · 回退 \(point.fallbacks)")
            if let low = point.intervalLow, let high = point.intervalHigh {
                Text(String(format: "95%% 区间 %.2f 到 %.2f", low, high))
            }
            Text("各局消行 \(point.lines.map(String.init).joined(separator: ", "))")
                .font(.caption2.monospaced())
        }
        .font(.caption)
    }
}

struct AbilityChart: View {
    var samples: [CurvePoint]
    var baseline: Double
    var title: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            Canvas { context, size in
                let maxStep = max(samples.map(\.step).max() ?? 1, 1)
                let maxLine = max(samples.map { max($0.current, $0.best) }.max() ?? baseline, baseline, 1)
                func point(_ step: Int, _ value: Double) -> CGPoint {
                    CGPoint(
                        x: 8 + (size.width - 16) * CGFloat(step) / CGFloat(maxStep),
                        y: size.height - 8 - (size.height - 16) * CGFloat(value / maxLine)
                    )
                }
                var base = Path()
                base.move(to: point(0, baseline))
                base.addLine(to: point(maxStep, baseline))
                context.stroke(base, with: .color(.white.opacity(0.45)), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                stroke(samples.map { ($0.step, $0.current) }, color: Palette.mint, context: context, point: point)
                stroke(samples.map { ($0.step, $0.best) }, color: Palette.gold, context: context, point: point)
            }
            .frame(height: 140)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.06)))
            Text("横轴是训练放置次数，纵轴是固定考试平均消行。虚线是初始水平。")
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.7))
        }
    }

    private func stroke(_ rows: [(Int, Double)], color: Color, context: GraphicsContext, point: (Int, Double) -> CGPoint) {
        guard let first = rows.first else { return }
        var path = Path()
        path.move(to: point(first.0, first.1))
        for row in rows.dropFirst() { path.addLine(to: point(row.0, row.1)) }
        context.stroke(path, with: .color(color), lineWidth: 2)
    }
}

struct LabCenterView: View {
    @Bindable var store: GameStore

    var body: some View {
        let lab = store.learning.lab
        ZStack {
            Color(red: 0.07, green: 0.08, blue: 0.16).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("从零培养").font(.title3.bold())
                    Spacer()
                    Button("关闭") {
                        store.learning.pauseLab()
                        store.learning.showLab = false
                    }
                }
                Text(lab.phase).foregroundStyle(Palette.gold)
                Text("步数 \(lab.steps) · 样本 \(lab.samples) · 更新 \(lab.study.updates)")
                    .font(.caption.monospaced())
                Text("实验档案与正常游戏分开，不会改出战模型或成绩。")
                    .font(.caption)
                MiniBoard(board: lab.game?.board ?? Board())
                    .frame(height: 220)
                HStack {
                    Button("从零开始") {
                        store.learning.resetLab()
                        store.learning.startLab(fast: false)
                    }
                    Button("观看训练") { store.learning.startLab(fast: false) }
                    Button("高速训练") { store.learning.startLab(fast: true) }
                }
                HStack {
                    Button("暂停训练") { store.learning.pauseLab() }
                    Button("保存并继续训练") {
                        store.learning.saveLab()
                        store.learning.startLab(fast: store.learning.labFast)
                    }
                }
                HStack {
                    Button("独立考试") { store.learning.runLabExam() }
                    Button("重置学习") { store.learning.resetLab() }
                }
                if store.learning.examRunning { Text(store.learning.examLabel).foregroundStyle(Palette.gold) }
                if let point = lab.points.last {
                    Text(String(format: "最近考试平均 %.2f 行，中位 %.2f", point.meanLines, point.medianLines))
                        .font(.caption)
                }
                Spacer()
            }
            .padding(20)
            .foregroundStyle(.white)
            .buttonStyle(.bordered)
        }
    }
}

struct DuelCenterView: View {
    @Bindable var store: GameStore

    var body: some View {
        ZStack {
            Color(red: 0.07, green: 0.08, blue: 0.16).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("同题对战").font(.title3.bold())
                    Spacer()
                    Button("关闭") {
                        store.learning.pauseDuel()
                        store.learning.showDuel = false
                    }
                }
                Picker("左", selection: $store.learning.duelLeft) {
                    ForEach(ModelSlot.allCases) { Text($0.rawValue).tag($0) }
                }
                Picker("右", selection: $store.learning.duelRight) {
                    ForEach(ModelSlot.allCases) { Text($0.rawValue).tag($0) }
                }
                Button("开始同题") { store.learning.prepareDuel() }
                if let match = store.learning.duel, let frame = store.learning.duelFrame {
                    HStack(alignment: .top) {
                        side(store.learning.duelLeft.rawValue, board: match.left.board, lines: frame.leftLines, score: frame.leftScore, holes: frame.leftHoles, height: frame.leftHeight, pieces: frame.leftPieces)
                        side(store.learning.duelRight.rawValue, board: match.right.board, lines: frame.rightLines, score: frame.rightScore, holes: frame.rightHoles, height: frame.rightHeight, pieces: frame.rightPieces)
                    }
                    Text(frame.firstDifference.map { "首次决策差异在第 \($0) 块" } ?? "到目前为止决策相同")
                        .font(.caption)
                }
                HStack {
                    Button("暂停") { store.learning.pauseDuel() }
                    Button("逐块") { store.learning.stepDuel() }
                    Button("快进") { store.learning.playDuel(fast: true) }
                    Button("重播") { store.learning.replayDuel() }
                }
                Text("对战使用相同种子，不写入训练样本，也不记正式成绩。")
                    .font(.caption)
                Spacer()
            }
            .padding(16)
            .foregroundStyle(.white)
            .buttonStyle(.bordered)
        }
    }

    private func side(_ title: String, board: Board, lines: Int, score: Int, holes: Int, height: Int, pieces: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption.bold())
            MiniBoard(board: board).frame(height: 180)
            Text("消行 \(lines) · 分 \(score)").font(.caption2)
            Text("空洞 \(holes) · 最高 \(height) · 块 \(pieces)").font(.caption2)
        }
    }
}

struct MiniBoard: View {
    var board: Board

    var body: some View {
        Canvas { context, size in
            let cell = min(size.width / CGFloat(Spec.width), size.height / CGFloat(Spec.height))
            for y in 0..<Spec.height {
                for x in 0..<Spec.width {
                    let rect = CGRect(x: CGFloat(x) * cell, y: CGFloat(y) * cell, width: cell - 0.5, height: cell - 0.5)
                    let filled = board.occupied(x, y)
                    context.fill(Path(rect), with: .color(filled ? Palette.mint.opacity(0.85) : Color.white.opacity(0.08)))
                }
            }
        }
    }
}
