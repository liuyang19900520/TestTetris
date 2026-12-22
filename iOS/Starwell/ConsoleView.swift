import StarAI
import StarCore
import SwiftUI
import UIKit

struct ConsoleView: View {
    @Bindable var store: GameStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        GeometryReader { geo in
            let metrics = ConsoleLayout.measure(
                width: geo.size.width,
                height: geo.size.height,
                safeTop: 0,
                safeBottom: 0,
                scale: displayScale == 0 ? 3 : displayScale
            )
            ZStack(alignment: .topLeading) {
                shell(metrics)
                screen(metrics)
                controls(metrics)
                if store.showPause && !store.ended { pauseMenu }
                if store.ended { resultMenu }
                if store.showObserve { observeMenu }
                if store.learning.showGrowth { GrowthCenterView(store: store) }
                if store.learning.showLab { LabCenterView(store: store) }
                if store.learning.showDuel { DuelCenterView(store: store) }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .onAppear { store.reduceMotion = reduceMotion }
            .onChange(of: reduceMotion) { _, value in store.reduceMotion = value }
        }
        .background(Color(red: 0.09, green: 0.10, blue: 0.19))
        .ignoresSafeArea()
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
    }

    private func shell(_ metrics: ConsoleMetrics) -> some View {
        let shell = metrics.shell
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 36, style: .continuous)
                .fill(LinearGradient(
                    colors: [Palette.shell0, Palette.shell1, Palette.shell2, Palette.shell3],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ))
                .overlay(alignment: .topLeading) {
                    HStack(spacing: 8) {
                        Text("✦ STARWELL")
                            .font(.system(size: 16, weight: .heavy, design: .rounded))
                            .italic()
                        Spacer()
                        Text("POWER")
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                        Circle().fill(Palette.mint).frame(width: 7, height: 7)
                    }
                    .foregroundStyle(.white)
                    .shadow(color: Palette.shell3.opacity(0.8), radius: 0, y: 1)
                    .padding(.horizontal, 22)
                    .padding(.top, 14)
                }
                .overlay(alignment: .bottomTrailing) {
                    HStack(spacing: 6) {
                        ForEach(0..<5, id: \.self) { _ in
                            Capsule().fill(Color(red: 0.19, green: 0.15, blue: 0.50))
                                .frame(width: 5, height: 32)
                        }
                    }
                    .rotationEffect(.degrees(28))
                    .padding(.trailing, 28)
                    .padding(.bottom, 36)
                }
        }
        .frame(width: shell.width, height: shell.height)
        .position(x: shell.x + shell.width / 2, y: shell.y + shell.height / 2)
        .allowsHitTesting(false)
    }

    private func screen(_ metrics: ConsoleMetrics) -> some View {
        let screen = metrics.screen
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(LinearGradient(colors: [Palette.bezel0, Palette.bezel1], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(RoundedRectangle(cornerRadius: 22).stroke(Color(red: 0.08, green: 0.09, blue: 0.20), lineWidth: 4))
            board(metrics)
            sidebar(metrics)
            Text(store.message)
                .font(.system(size: typeSize.isAccessibilitySize ? 11 : 12, weight: .semibold, design: .monospaced))
                .foregroundStyle(Palette.caption)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(width: metrics.message.width, height: metrics.message.height, alignment: .leading)
                .position(x: metrics.message.x + metrics.message.width / 2 - screen.x, y: metrics.message.y + metrics.message.height / 2 - screen.y)
                .accessibilityIdentifier("hud.message")
        }
        .frame(width: screen.width, height: screen.height)
        .position(x: screen.x + screen.width / 2, y: screen.y + screen.height / 2)
    }

    private func board(_ metrics: ConsoleMetrics) -> some View {
        let board = metrics.board
        let cell = metrics.cell
        return Canvas { context, _ in
            for y in 0..<Spec.height {
                for x in 0..<Spec.width {
                    let rect = CGRect(x: Double(x) * cell, y: Double(y) * cell, width: cell - 0.6, height: cell - 0.6)
                    context.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(Palette.cell))
                }
            }
            let ghost = ghostCells()
            let starred = store.suggestion != nil
            for spot in ghost where !store.game.board.occupied(spot.x, spot.y) {
                if starred {
                    star(context, x: spot.x, y: spot.y, cell: cell)
                } else {
                    let rect = CGRect(x: Double(spot.x) * cell + 1, y: Double(spot.y) * cell + 1, width: cell - 2.6, height: cell - 2.6)
                    context.stroke(Path(roundedRect: rect, cornerRadius: 2), with: .color(Palette.mint.opacity(0.85)), style: StrokeStyle(lineWidth: 1.2, dash: [3, 2]))
                }
            }
            if !reduceMotion {
                for row in store.burstRows {
                    for x in 0..<Spec.width {
                        let rect = CGRect(x: Double(x) * cell + 2, y: Double(row) * cell + 2, width: max(2, cell * 0.28), height: max(2, cell * 0.28))
                        context.fill(Path(ellipseIn: rect), with: .color(Palette.gold.opacity(0.9)))
                    }
                }
            }
            for y in 0..<Spec.height {
                for x in 0..<Spec.width where store.game.board.occupied(x, y) {
                    let colorIndex = Int(store.game.colors[y * Spec.width + x])
                    block(context, x: x, y: y, cell: cell, color: Palette.piece(colorIndex))
                }
            }
            if store.game.alive {
                let active = Kinematics.cells(piece: store.game.shape, orientation: store.game.orientation, x: store.game.x, y: store.game.y)
                for spot in active where (0..<Spec.width).contains(spot.x) && (0..<Spec.height).contains(spot.y) {
                    block(context, x: spot.x, y: spot.y, cell: cell, color: Palette.piece(store.game.shape + 1))
                }
            }
        }
        .frame(width: board.width, height: board.height)
        .background(Palette.well)
        .overlay(RoundedRectangle(cornerRadius: 2).stroke(Color(red: 0.32, green: 0.35, blue: 0.50), lineWidth: 2))
        .position(x: board.x + board.width / 2 - metrics.screen.x, y: board.y + board.height / 2 - metrics.screen.y)
        .offset(x: store.burstRows.isEmpty || reduceMotion ? 0 : 2)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.07).repeatCount(2, autoreverses: true), value: store.burstRows)
        .accessibilityElement()
        .accessibilityIdentifier("board")
        .accessibilityLabel("棋盘")
        .accessibilityValue(store.game.spokenSummary)
    }

    private func star(_ context: GraphicsContext, x: Int, y: Int, cell: Double) {
        let cx = Double(x) * cell + cell / 2
        let cy = Double(y) * cell + cell / 2
        let outer = cell * 0.38
        let inner = cell * 0.16
        var path = Path()
        for point in 0..<10 {
            let radius = point.isMultiple(of: 2) ? outer : inner
            let angle = Double(point) * .pi / 5 - .pi / 2
            let px = cx + cos(angle) * radius
            let py = cy + sin(angle) * radius
            if point == 0 { path.move(to: CGPoint(x: px, y: py)) }
            else { path.addLine(to: CGPoint(x: px, y: py)) }
        }
        path.closeSubpath()
        context.stroke(path, with: .color(Palette.gold), style: StrokeStyle(lineWidth: 1.2, dash: [2, 2]))
    }

    private func block(_ context: GraphicsContext, x: Int, y: Int, cell: Double, color: Color) {
        let rect = CGRect(x: Double(x) * cell + 0.4, y: Double(y) * cell + 0.4, width: cell - 1.2, height: cell - 1.2)
        context.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(color))
        let shine = CGRect(x: rect.minX + 1, y: rect.minY + 1, width: rect.width - 2, height: max(2, rect.height * 0.28))
        context.fill(Path(roundedRect: shine, cornerRadius: 1), with: .color(.white.opacity(0.35)))
    }

    private func ghostCells() -> [Cell] {
        if let suggestion = store.suggestion {
            return Kinematics.cells(piece: suggestion.shape, orientation: suggestion.orientation, x: suggestion.x, y: suggestion.y)
        }
        guard store.game.alive else { return [] }
        let y = Kinematics.dropY(piece: store.game.shape, orientation: store.game.orientation, x: store.game.x, y: store.game.y, board: store.game.board)
        return Kinematics.cells(piece: store.game.shape, orientation: store.game.orientation, x: store.game.x, y: y)
    }

    private func sidebar(_ metrics: ConsoleMetrics) -> some View {
        let box = metrics.sidebar
        let compact = typeSize.isAccessibilitySize
        return VStack(alignment: .leading, spacing: compact ? 2 : 4) {
            label("SCORE")
            Text(ScoreText.sidebar(store.game.score))
                .font(.system(size: compact ? 14 : 18, weight: .bold, design: .monospaced))
                .foregroundStyle(Palette.gold)
                .minimumScaleFactor(0.5)
                .lineLimit(1)
                .accessibilityIdentifier("hud.score")
            divider
            label("LINES")
            Text(String(format: "%03d", store.game.lines))
                .font(.system(size: compact ? 16 : 20, weight: .bold, design: .monospaced))
                .minimumScaleFactor(0.5)
                .accessibilityIdentifier("hud.lines")
            label("LEVEL")
            Text(String(format: "%02d", store.level))
                .font(.system(size: compact ? 16 : 20, weight: .bold, design: .monospaced))
            divider
            label("NEXT")
            preview
                .accessibilityIdentifier("hud.next")
                .accessibilityLabel("下一块 \(Catalog.shared.pieces[store.game.preview].name)")
            label("CONTROL")
            Text(store.modeText)
                .font(.system(size: compact ? 12 : 14, weight: .heavy, design: .rounded))
                .foregroundStyle(Palette.mint)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .accessibilityIdentifier("hud.mode")
            Text(store.policyName)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.86))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .accessibilityIdentifier("hud.policy")
        }
        .foregroundStyle(.white)
        .frame(width: box.width, height: box.height, alignment: .topLeading)
        .position(x: box.x + box.width / 2 - metrics.screen.x, y: box.y + box.height / 2 - metrics.screen.y)
    }

    private func label(_ text: String) -> Text {
        Text(text).font(.system(size: 10, weight: .semibold, design: .monospaced)).foregroundStyle(Palette.caption)
    }

    private var divider: some View {
        Rectangle().fill(Color.white.opacity(0.25)).frame(height: 1)
    }

    private var preview: some View {
        let cells = Catalog.shared.pieces[store.game.preview].orientations[0]
        return Canvas { context, size in
            let unit = min(size.width, size.height) / 4
            for spot in cells {
                let rect = CGRect(x: size.width / 2 + (Double(spot.x) - 1) * unit, y: size.height / 2 + (Double(spot.y) - 0.5) * unit, width: unit - 2, height: unit - 2)
                context.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(Palette.piece(store.game.preview + 1)))
            }
        }
        .frame(height: 52)
        .background(RoundedRectangle(cornerRadius: 7).fill(Palette.cell))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color(red: 0.27, green: 0.32, blue: 0.46), lineWidth: 1))
    }

    private func controls(_ metrics: ConsoleMetrics) -> some View {
        ZStack(alignment: .topLeading) {
            padWell(metrics)
            capsule(metrics.autoKey, title: store.autoOn ? "● 自动玩" : "▶ 自动玩", id: "action.auto", wish: false) {
                store.toggleAuto()
            }
            capsule(metrics.wishKey, title: store.game.wishAvailable ? "✦ 心想事成" : "✧ 下一块可用", id: "action.wish", wish: true) {
                store.wish()
            }
            pad(metrics)
            face(metrics.turnCW, title: "A", id: "turn.cw", label: "旋转", fill: Palette.a0, deep: Palette.a1) {
                store.press(.cw)
            }
            face(metrics.turnCCW, title: "B", id: "turn.ccw", label: "快速下降", fill: Palette.b0, deep: Palette.b1) {
                store.press(.hardDrop)
            }
            start(metrics.start)
            if !store.showPause && !store.ended && !store.showObserve &&
                !store.learning.showGrowth && !store.learning.showLab && !store.learning.showDuel {
                growthEntry(metrics)
            }
        }
    }

    private func capsule(_ box: Box, title: String, id: String, wish: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(wish ? Palette.gold : (store.autoOn ? Palette.mint : .white))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(width: box.width, height: box.height)
                .background(
                    Capsule().fill(LinearGradient(
                        colors: wish ? [Palette.wish0, Palette.wish1] : [Palette.key0, Palette.key1],
                        startPoint: .top,
                        endPoint: .bottom
                    ))
                )
                .overlay(Capsule().stroke(Color.white.opacity(0.35), lineWidth: 1))
        }
        .buttonStyle(PressStyle(reduceMotion: reduceMotion))
        .accessibilityIdentifier(id)
        .accessibilityLabel(wish ? "心想事成" : "自动玩")
        .accessibilityValue(wish ? (store.game.wishAvailable ? "可用" : "下一块可用") : (store.autoOn ? "已开启" : "已关闭"))
        .position(x: box.x + box.width / 2, y: box.y + box.height / 2)
    }

    private func directionLabel(_ command: Command) -> String {
        switch command {
        case .left: return "向左"
        case .right: return "向右"
        case .down: return "向下"
        case .cw: return "旋转"
        case .hardDrop: return "快速下降"
        default: return command.rawValue
        }
    }

    private func padWell(_ metrics: ConsoleMetrics) -> some View {
        let width = metrics.padRight.maxX - metrics.padLeft.x
        let height = metrics.padSoft.maxY - metrics.padDrop.y
        let side = max(width, height) + 22
        return Circle()
            .fill(LinearGradient(colors: [Color(red: 0.27, green: 0.20, blue: 0.65), Color(red: 0.47, green: 0.39, blue: 0.87)], startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: side, height: side)
            .position(x: metrics.padLeft.x + width / 2, y: metrics.padDrop.y + height / 2)
            .allowsHitTesting(false)
    }

    private func pad(_ metrics: ConsoleMetrics) -> some View {
            let buttons: [(Box, String, String, Command)] = [
            (metrics.padDrop, "▲", "pad.drop", .cw),
            (metrics.padLeft, "◀", "pad.left", .left),
            (metrics.padRight, "▶", "pad.right", .right),
            (metrics.padSoft, "▼", "pad.soft", .down),
        ]
        let centerX = (metrics.padLeft.x + metrics.padRight.maxX) / 2
        let centerY = (metrics.padDrop.y + metrics.padSoft.maxY) / 2
        return ZStack {
            ForEach(Array(buttons.enumerated()), id: \.offset) { _, item in
                hold(item.0, title: item.1, id: item.2, command: item.3, centerX: centerX, centerY: centerY)
            }
        }
    }

    private func hold(_ box: Box, title: String, id: String, command: Command, centerX: Double, centerY: Double) -> some View {
        HoldButton(identifier: id, label: directionLabel(command), command: command, store: store, onDrag: { localX, localY in
            store.steer(dx: box.x + Double(localX) - centerX, dy: box.y + Double(localY) - centerY)
        }) {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Palette.padKey)
                .overlay(Text(title).font(.system(size: 16, weight: .bold)).foregroundStyle(Palette.caption))
                .frame(width: box.width, height: box.height)
        }
        .position(x: box.x + box.width / 2, y: box.y + box.height / 2)
    }

    private func face(_ box: Box, title: String, id: String, label: String, fill: Color, deep: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 28, weight: .black, design: .rounded))
                .italic()
                .foregroundStyle(title == "B" ? Color(red: 0.50, green: 0.26, blue: 0.13) : .white)
                .frame(width: box.width, height: box.height)
                .background(Circle().fill(LinearGradient(colors: [fill, deep], startPoint: .topLeading, endPoint: .bottomTrailing)))
                .overlay(Circle().stroke(Color.white.opacity(0.45), lineWidth: 2))
        }
        .buttonStyle(PressStyle(reduceMotion: reduceMotion))
        .accessibilityIdentifier(id)
        .accessibilityLabel(label)
        .position(x: box.x + box.width / 2, y: box.y + box.height / 2)
    }

    private func growthEntry(_ metrics: ConsoleMetrics) -> some View {
        let left = metrics.shell.x + 12
        let width = min(100, metrics.start.x - left - 8)
        return Button {
            // Leave a fresh board untouched, but stop an active game before opening training screens.
            if store.game.phase == .playing { store.pressStart() }
            store.learning.showGrowth = true
        } label: {
            Text("AI 成长中心")
                .font(.system(size: 13, weight: .bold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(.white)
                .frame(width: width, height: 44)
                .background(Capsule().fill(Palette.key1))
                .overlay(Capsule().stroke(Color.white.opacity(0.35), lineWidth: 1))
        }
        .buttonStyle(PressStyle(reduceMotion: reduceMotion))
        .accessibilityIdentifier("action.growth")
        .accessibilityHint("查看离线学习、从零培养和同题对战")
        .position(x: left + width / 2, y: metrics.start.y + 22)
    }

    private func start(_ box: Box) -> some View {
        ZStack {
            VStack(spacing: 4) {
                Capsule().fill(Palette.padKey).frame(width: 70, height: 16)
                Text("START")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .tracking(2)
                    .foregroundStyle(.white)
            }
            .allowsHitTesting(false)
            HoldControl(identifier: "action.start", label: "开始或暂停", down: { store.pressStart() }, up: {}, drag: { _, _ in })
        }
        .frame(width: box.width, height: max(box.height, 44))
        .position(x: box.x + box.width / 2, y: box.y + box.height / 2)
    }

    private var pauseMenu: some View {
        menuCard(title: "已暂停") {
            Text(store.message).font(.subheadline)
            Text("分数 \(ScoreText.full(store.game.score))").font(.caption.monospaced())
            speedRow
            Toggle("声音", isOn: $store.soundOn).onChange(of: store.soundOn) { _, _ in store.saveSettings() }
            Toggle("震动", isOn: $store.hapticsOn).onChange(of: store.hapticsOn) { _, _ in store.saveSettings() }
            Toggle("连续自动", isOn: $store.continuous).onChange(of: store.continuous) { _, _ in store.saveSettings() }
            HStack {
                Button("继续") { store.resume() }
                    .accessibilityIdentifier("menu.resume")
                Button(store.confirmRestart ? "确认重开" : "重开") { store.askRestart() }
                    .accessibilityIdentifier("menu.restart")
            }
            .buttonStyle(.borderedProminent)
            Button("查看 AI") { store.showObserve = true }
            #if DEBUG
            HStack {
                Button("随机") { store.selectPolicy(.random) }
                Button("规则") { store.selectPolicy(.heuristic) }
                Button("网络") { store.selectPolicy(.network) }
            }
            .font(.caption.bold())
            #endif
        }
    }

    private var speedRow: some View {
        HStack {
            Text("速度")
            ForEach([0.5, 1, 2, 4], id: \.self) { value in
                Button(value == 0.5 ? "0.5×" : "\(Int(value))×") { store.setSpeed(value) }
                    .buttonStyle(.bordered)
                    .tint(store.speed == value ? Palette.mint : .white)
            }
        }
        .font(.caption.bold())
    }

    private var resultMenu: some View {
        menuCard(title: "本局结束") {
            if let result = store.result {
                Text("分数 \(ScoreText.full(result.score)) · 行数 \(result.lines)")
                Text("块 \(result.pieces) · 愿望 \(result.wishes) · 自动 \(result.autoLocks)")
                Text(result.policy)
                Text(categoryName(result.category)).foregroundStyle(Palette.mint)
            }
            HStack {
                Button("再来一局") { store.restart(sameSeed: false) }
                    .accessibilityIdentifier("result.retry")
                Button("同种子") { store.restart(sameSeed: true) }
            }
            .buttonStyle(.borderedProminent)
            Button("查看 AI") { store.showObserve = true }
        }
    }

    private var observeMenu: some View {
        menuCard(title: "本地 AI") {
            Text("策略 \(store.policyName)")
            Text("模型 \(store.modelID)").font(.caption.monospaced()).lineLimit(2)
            if let reason = store.fallbackReason {
                Text(reason).foregroundStyle(Palette.gold)
            }
            Button("成长中心") {
                store.showObserve = false
                store.learning.showGrowth = true
            }
            if let observation = store.observation {
                Text("候选 \(observation.candidates) · 可消 \(observation.lines) 行")
                Text("即时 \(String(format: "%.2f", observation.reward)) · 估值 \(String(format: "%.2f", observation.value)) · Q \(String(format: "%.2f", observation.q))")
                    .font(.caption.monospaced())
                ForEach(Array(observation.top.enumerated()), id: \.offset) { index, spot in
                    Text("\(index + 1). \(spot.name) 消 \(spot.lines) 行")
                        .font(.caption)
                }
                Text(observation.reason).font(.caption)
                Text(observation.summary).font(.caption2)
            }
            Button("关闭") { store.showObserve = false }
        }
    }

    private func menuCard<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        ZStack {
            Color.black.opacity(0.45).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 12) {
                Text(title).font(.title3.bold())
                content()
            }
            .padding(20)
            .frame(maxWidth: 320, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 18).fill(Color(red: 0.12, green: 0.13, blue: 0.24)))
            .foregroundStyle(.white)
        }
    }

    private func categoryName(_ category: RunCategory) -> String {
        switch category {
        case .manual: return "纯手动"
        case .auto: return "纯自动"
        case .wish: return "愿望"
        case .mixed: return "混合"
        }
    }
}

private struct HoldButton<Content: View>: View {
    var identifier: String
    var label: String
    var command: Command
    var store: GameStore
    var onDrag: (CGFloat, CGFloat) -> Void
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .overlay {
                HoldControl(
                    identifier: identifier,
                    label: label,
                    down: { store.beginRepeat(command) },
                    up: { store.endRepeat() },
                    drag: onDrag
                )
            }
    }
}

private struct HoldControl: UIViewRepresentable {
    var identifier: String
    var label: String
    var down: () -> Void
    var up: () -> Void
    var drag: (CGFloat, CGFloat) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(down: down, up: up, drag: drag) }

    func makeUIView(context: Context) -> UIButton {
        let button = UIButton(type: .custom)
        button.accessibilityIdentifier = identifier
        button.accessibilityLabel = label
        button.addTarget(context.coordinator, action: #selector(Coordinator.pressed), for: .touchDown)
        button.addTarget(context.coordinator, action: #selector(Coordinator.released), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.dragged(_:)))
        pan.cancelsTouchesInView = false
        button.addGestureRecognizer(pan)
        return button
    }

    func updateUIView(_ button: UIButton, context: Context) {
        button.accessibilityIdentifier = identifier
        button.accessibilityLabel = label
        context.coordinator.down = down
        context.coordinator.up = up
        context.coordinator.drag = drag
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIButton, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 44, height: proposal.height ?? 44)
    }

    final class Coordinator: NSObject {
        var down: () -> Void
        var up: () -> Void
        var drag: (CGFloat, CGFloat) -> Void
        init(down: @escaping () -> Void, up: @escaping () -> Void, drag: @escaping (CGFloat, CGFloat) -> Void) {
            self.down = down
            self.up = up
            self.drag = drag
        }
        @objc func pressed() { down() }
        @objc func released() { up() }
        @objc func dragged(_ gesture: UIPanGestureRecognizer) {
            guard let view = gesture.view else { return }
            let point = gesture.location(in: view)
            drag(point.x, point.y)
        }
    }
}

private struct PressStyle: ButtonStyle {
    var reduceMotion: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(!reduceMotion && configuration.isPressed ? 0.96 : 1)
            .offset(y: configuration.isPressed ? 3 : 0)
            .shadow(color: .black.opacity(configuration.isPressed ? 0 : 0.28), radius: configuration.isPressed ? 0 : 2, y: configuration.isPressed ? 0 : 3)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.07), value: configuration.isPressed)
    }
}

enum Palette {
    static let shell0 = Color(red: 0x92 / 255, green: 0x86 / 255, blue: 0xFF / 255)
    static let shell1 = Color(red: 0x68 / 255, green: 0x56 / 255, blue: 0xDA / 255)
    static let shell2 = Color(red: 0x57 / 255, green: 0x42 / 255, blue: 0xBE / 255)
    static let shell3 = Color(red: 0x40 / 255, green: 0x32 / 255, blue: 0xAA / 255)
    static let bezel0 = Color(red: 0x33 / 255, green: 0x35 / 255, blue: 0x58 / 255)
    static let bezel1 = Color(red: 0x17 / 255, green: 0x18 / 255, blue: 0x2B / 255)
    static let well = Color(red: 0x11 / 255, green: 0x18 / 255, blue: 0x2D / 255)
    static let cell = Color(red: 0x20 / 255, green: 0x2A / 255, blue: 0x45 / 255)
    static let mint = Color(red: 0x55 / 255, green: 0xE2 / 255, blue: 0xC4 / 255)
    static let gold = Color(red: 1, green: 0xDF / 255, blue: 0x77 / 255)
    static let caption = Color(red: 0xB9 / 255, green: 0xC7 / 255, blue: 0xE5 / 255)
    static let key0 = Color(red: 0x43 / 255, green: 0x48 / 255, blue: 0x6D / 255)
    static let key1 = Color(red: 0x27 / 255, green: 0x29 / 255, blue: 0x48 / 255)
    static let wish0 = Color(red: 0x85 / 255, green: 0x43 / 255, blue: 0xAD / 255)
    static let wish1 = Color(red: 0x5E / 255, green: 0x24 / 255, blue: 0x8D / 255)
    static let padKey = Color(red: 0x29 / 255, green: 0x2A / 255, blue: 0x45 / 255)
    static let a0 = Color(red: 1, green: 0x84 / 255, blue: 0x6B / 255)
    static let a1 = Color(red: 0xED / 255, green: 0x31 / 255, blue: 0x5C / 255)
    static let b0 = Color(red: 1, green: 0xE4 / 255, blue: 0x8A / 255)
    static let b1 = Color(red: 1, green: 0xAD / 255, blue: 0x35 / 255)

    static func piece(_ color: Int) -> Color {
        switch color {
        case 1: return Color(red: 0x55 / 255, green: 0xE2 / 255, blue: 0xC4 / 255)
        case 2: return Color(red: 0xFC / 255, green: 0x68 / 255, blue: 0x87 / 255)
        case 3: return Color(red: 1, green: 0xCD / 255, blue: 0x56 / 255)
        case 4: return Color(red: 0x63 / 255, green: 0xAF / 255, blue: 1)
        case 5: return Color(red: 0xBA / 255, green: 0x91 / 255, blue: 0xFC / 255)
        case 6: return Color(red: 1, green: 0x95 / 255, blue: 0x63 / 255)
        case 7: return Color(red: 1, green: 0x7E / 255, blue: 0xB6 / 255)
        case 8: return Color(red: 0xB8 / 255, green: 1, blue: 0x6A / 255)
        default: return Color(red: 0x7E / 255, green: 0xFF / 255, blue: 0xDA / 255)
        }
    }
}

private extension Readout {
    var summary: String {
        let lead = top.first.map { "\($0.name) Q \(String(format: "%.2f", $0.q))" } ?? "无候选"
        return "\(policy) · \(lead) · \(fallback ?? "未回退")"
    }
}
