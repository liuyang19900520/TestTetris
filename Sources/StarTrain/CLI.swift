import Darwin
import Foundation
import StarAI
import StarCore
import StarLearning

@main
struct StarTrainMain {
    static func main() {
        let code = StarTrainCLI.run(Array(CommandLine.arguments.dropFirst()))
        if code != 0 { Darwin.exit(Int32(code)) }
    }
}

enum StarTrainCLI {
    static func run(_ args: [String]) -> Int32 {
        do {
            guard let command = args.first else {
                throw TrainError.message("缺少参数 命令")
            }
            switch command {
            case "smoke":
                let steps = try requiredInt("--steps", args)
                let output = try required("--output", args)
                try smoke(steps: steps, output: URL(fileURLWithPath: output))
            case "train":
                let steps = try requiredInt("--steps", args)
                let output = try required("--output", args)
                let resume = optional("--resume", args).map { URL(fileURLWithPath: $0) }
                try train(steps: steps, output: URL(fileURLWithPath: output), resume: resume)
            case "export":
                let checkpoint = try required("--checkpoint", args)
                let output = try required("--output", args)
                try Evaluator.export(checkpoint: URL(fileURLWithPath: checkpoint), output: URL(fileURLWithPath: output), commit: try gitCommit())
            case "evaluate":
                let model = try required("--model", args)
                let output = try required("--output", args)
                return Int32(try Evaluator.evaluate(model: URL(fileURLWithPath: model), output: URL(fileURLWithPath: output)))
            case "learn-smoke":
                let steps = try requiredInt("--steps", args)
                let output = try required("--output", args)
                try learnSmoke(steps: steps, output: URL(fileURLWithPath: output))
            default:
                throw TrainError.message("无法识别的命令 \(command)")
            }
            return 0
        } catch {
            fputs("\(error)\n", stderr)
            return 1
        }
    }

    static func smoke(steps: Int, output: URL) throws {
        let probe = Features.encode(board: Board(), preview: 0)
        var session = Session(codeVersion: "smoke")
        session.validationInterval = 0
        session.pieceCap = 200
        let before = session.online.forward(probe)
        try session.train(until: steps)
        let after = session.online.forward(probe)
        if session.updates <= 0 { throw TrainError.message("smoke 没有发生更新") }
        if !session.online.isFiniteNet || !session.target.isFiniteNet { throw TrainError.message("smoke 出现非有限值") }
        if before == after { throw TrainError.message("smoke 预测没有变化") }
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        try Store.save(session, to: output.appendingPathComponent("checkpoint"))
        var resumed = try Store.load(from: output.appendingPathComponent("checkpoint"), expectedCode: "smoke")
        var twin = session
        try resumed.train(until: steps + 64)
        try twin.train(until: steps + 64)
        if resumed.online != twin.online || resumed.explore != twin.explore || resumed.steps != twin.steps {
            throw TrainError.message("smoke 续训状态不一致")
        }
        let summary: [String: Any] = [
            "steps": steps,
            "updates": session.updates,
            "predictionBefore": before,
            "predictionAfter": after,
            "finite": true,
            "resumedMatch": true,
        ]
        let data = try JSONSerialization.data(withJSONObject: summary, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: output.appendingPathComponent("summary.json"), options: Data.WritingOptions.atomic)
        print("smoke ok updates \(session.updates)")
    }

    static func learnSmoke(steps: Int, output: URL) throws {
        let probe = Features.encode(board: Board(), preview: 0)
        var lab = LabArchive()
        let beforeWeights = lab.study.online
        let before = lab.study.online.forward(probe)
        for _ in 0..<steps { try lab.step() }
        let after = lab.study.online.forward(probe)
        if lab.study.updates <= 0 { throw TrainError.message("从零训练没有发生更新") }
        if lab.study.online == beforeWeights || before == after { throw TrainError.message("从零训练没有改变预测") }
        if !lab.study.online.isFiniteNet { throw TrainError.message("从零训练出现非有限值") }
        let saved = try JSONEncoder().encode(lab)
        var resumed = try JSONDecoder().decode(LabArchive.self, from: saved)
        var twin = lab
        for _ in 0..<32 {
            try resumed.step()
            try twin.step()
        }
        if resumed.study.online != twin.study.online || resumed.steps != twin.steps || resumed.explore != twin.explore {
            throw TrainError.message("从零训练续跑不一致")
        }
        let exam = ExamPlay.run(kind: "quick", step: lab.steps, net: lab.study.online, seeds: Array(SeedBook.quick.prefix(2)), maxPieces: 40, baseline: nil)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let summary: [String: Any] = [
            "steps": lab.steps,
            "updates": lab.study.updates,
            "samples": lab.samples,
            "teaching": lab.teaching,
            "predictionBefore": before,
            "predictionAfter": after,
            "quickMeanLines": exam.meanLines,
            "quickMedianLines": exam.medianLines,
            "illegal": exam.illegal,
            "resumedMatch": true,
            "beatBundled": false,
            "note": "这是从随机权重出发的短跑，不能说明超过内置模型。",
        ]
        let data = try JSONSerialization.data(withJSONObject: summary, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: output.appendingPathComponent("summary.json"), options: Data.WritingOptions.atomic)
        print("learn-smoke ok updates \(lab.study.updates) mean \(exam.meanLines)")
    }

    static func train(steps: Int, output: URL, resume: URL?) throws {
        let commit = try gitCommit()
        var session: Session
        if let resume {
            session = try Store.load(from: resume, expectedCode: commit)
            if session.steps == 0 && session.updates == 0 {
                throw TrainError.message("续训文件是空训练，拒绝报告为续跑")
            }
        } else {
            session = Session(codeVersion: commit)
        }
        if session.steps >= steps {
            print("已达到 \(session.steps) 步")
        } else {
            try session.train(until: steps)
        }
        session.runSteps = session.steps
        try Store.rotateLatest(session, output: output)
        var best = session
        if session.bestStep >= 0 {
            best.online = session.bestOnline
            best.target = session.bestOnline
            best.steps = session.bestStep
            best.updates = session.bestUpdates
        }
        best.runSteps = session.steps
        try Store.save(best, to: output.appendingPathComponent("best"))
        let status = "steps \(session.steps) best \(session.bestStep) mean \(session.bestMean)\n"
        try status.write(to: output.appendingPathComponent("status.txt"), atomically: true, encoding: .utf8)
    }

    static func required(_ name: String, _ args: [String]) throws -> String {
        guard let index = args.firstIndex(of: name), args.index(after: index) < args.endIndex else {
            throw TrainError.message("缺少参数 \(name)")
        }
        return args[args.index(after: index)]
    }

    static func requiredInt(_ name: String, _ args: [String]) throws -> Int {
        let text = try required(name, args)
        guard let value = Int(text), value > 0 else { throw TrainError.message("参数 \(name) 无效") }
        return value
    }

    static func optional(_ name: String, _ args: [String]) -> String? {
        guard let index = args.firstIndex(of: name), args.index(after: index) < args.endIndex else { return nil }
        return args[args.index(after: index)]
    }

    static func gitCommit() throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["rev-parse", "HEAD"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        try process.run()
        process.waitUntilExit()
        let text = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard text.count == 40 else { throw TrainError.message("无法读取源码版本") }
        return text
    }
}
