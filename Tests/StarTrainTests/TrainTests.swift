import XCTest
import StarAI
import StarCore
@testable import StarTrain

final class TrainTests: XCTestCase {
    func testTerminalTargetAndPeriodicCopy() throws {
        XCTAssertEqual(TD.target(reward: 3, dead: true, bootstrap: 8), 3)
        var session = Session(codeVersion: "test")
        session.online.b1 = [Float](repeating: 0.4, count: Spec.hidden)
        session.target = session.online
        let input = [Float](repeating: 0.1, count: Spec.features)
        session.batch = [Sample(features: input, target: 2)]
        let beforeTarget = session.target
        try session.learn()
        XCTAssertEqual(session.target.w1, beforeTarget.w1)
        session.updates = 249
        session.batch = [Sample(features: input, target: 2)]
        try session.learn()
        XCTAssertEqual(session.target.w1, session.online.w1)
        XCTAssertNotEqual(session.target.w1, beforeTarget.w1)
    }

    func testLossMovesTowardTarget() throws {
        var session = Session(codeVersion: "test")
        session.online = ValueNet.zeros
        session.online.b1 = [Float](repeating: 0.5, count: Spec.hidden)
        session.target = session.online
        let input = [Float](repeating: 0.2, count: Spec.features)
        session.batch = [Sample(features: input, target: 1.5)]
        let before = session.loss(session.batch)
        try session.learn()
        let after = session.online.forward(input)
        XCTAssertLessThan(session.loss([Sample(features: input, target: 1.5)]), before)
        XCTAssertGreaterThan(after, 0)
    }

    func testFiniteDifference() {
        var net = ValueNet.zeros
        net.b1 = [Float](repeating: 0.3, count: Spec.hidden)
        for index in net.w1.indices { net.w1[index] = 0.01 }
        for index in net.w2.indices { net.w2[index] = 0.02 }
        let input = (0..<Spec.features).map { Float($0 + 1) / 40 }
        let target: Float = 0.7
        let base = prediction(net, input)
        let epsilon: Float = 1e-3
        net.w1[0] += epsilon
        let shifted = prediction(net, input)
        net.w1[0] -= epsilon
        let slope = (shifted - base) / epsilon
        var pre: Float = net.b1[0]
        for column in 0..<Spec.features { pre += net.w1[column] * input[column] }
        let expectedSlope: Float = pre > 0 ? net.w2[0] * input[0] : 0
        XCTAssertEqual(slope, expectedSlope, accuracy: 2e-3)
        let lossSlope = (huber(shifted, target) - huber(base, target)) / epsilon
        XCTAssertEqual(lossSlope, gradientW1(net, input, target: target), accuracy: 5e-3)
    }

    func testShortResumeMatches() throws {
        var session = Session(codeVersion: "test")
        session.validationInterval = 0
        session.pieceCap = 30
        try session.train(until: 80)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("starwell-test-\(UUID().uuidString)")
        try Store.save(session, to: directory)
        var resumed = try Store.load(from: directory, expectedCode: "test")
        XCTAssertEqual(resumed.online, session.online)
        XCTAssertEqual(resumed.steps, session.steps)
        XCTAssertEqual(resumed.prev, session.prev)
        XCTAssertEqual(resumed.explore.state, session.explore.state)
        XCTAssertEqual(resumed.batch.map(\.target), session.batch.map(\.target))
        var twin = session
        try resumed.train(until: 96)
        try twin.train(until: 96)
        XCTAssertEqual(resumed.steps, twin.steps)
        XCTAssertEqual(resumed.online, twin.online)
        XCTAssertEqual(resumed.explore.state, twin.explore.state)
        XCTAssertThrowsError(try Store.load(from: directory, expectedCode: "other"))
    }
}

private func prediction(_ net: ValueNet, _ input: [Float]) -> Float {
    var hidden = [Float](repeating: 0, count: Spec.hidden)
    for neuron in 0..<Spec.hidden {
        var sum = net.b1[neuron]
        let row = neuron * Spec.features
        for column in 0..<Spec.features { sum += net.w1[row + column] * input[column] }
        hidden[neuron] = sum > 0 ? sum : 0
    }
    var output = net.b2[0]
    for neuron in 0..<Spec.hidden { output += net.w2[neuron] * hidden[neuron] }
    return output
}

private func huber(_ prediction: Float, _ target: Float) -> Float {
    let gap = abs(prediction - target)
    return gap <= 1 ? 0.5 * gap * gap : gap - 0.5
}

private func gradientW1(_ net: ValueNet, _ input: [Float], target: Float) -> Float {
    var pre = [Float](repeating: 0, count: Spec.hidden)
    var hidden = [Float](repeating: 0, count: Spec.hidden)
    for neuron in 0..<Spec.hidden {
        var sum = net.b1[neuron]
        let row = neuron * Spec.features
        for column in 0..<Spec.features { sum += net.w1[row + column] * input[column] }
        pre[neuron] = sum
        hidden[neuron] = sum > 0 ? sum : 0
    }
    var output = net.b2[0]
    for neuron in 0..<Spec.hidden { output += net.w2[neuron] * hidden[neuron] }
    let error = output - target
    let dy: Float = abs(error) <= 1 ? error : (error > 0 ? 1 : -1)
    let neuron = 0
    let downstream = dy * net.w2[neuron]
    let dz: Float = pre[neuron] > 0 ? downstream : 0
    return dz * input[0]
}
