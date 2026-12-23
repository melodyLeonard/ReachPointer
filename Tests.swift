import CoreGraphics
import Foundation

@main struct Checks {
  static func main() throws {
    func hand(_ pinch: Double = 1, _ second: Double = 1, _ x: Double = 0, _ size: Double = 80)
      -> Hand
    {
      Hand(center: CGPoint(x: x, y: 0), size: size, pinch: pinch, secondary: second)
    }
    let lg = CGRect(x: -3440, y: -405, width: 3440, height: 1440)
    let mac = CGRect(x: 0, y: 0, width: 1512, height: 982)
    let left = CGPoint(x: -2200, y: -100)
    precondition(desktopPoint(left, bounds: [mac, lg]) == left)
    precondition(desktopPoint(CGPoint(x: 400, y: -200), bounds: [mac, lg]).y == 0)
    let trial = Trial(
      origin: left, goal: left, trace: [hand(), hand(1, 1, 10), nil, hand(1, 1, 200)])
    precondition(trial.miss(0.5, lg) < trial.miss(0.6, lg))
    var g = Pinch()
    func check(_ h: Hand?, _ t: Double, _ expected: Gesture? = nil) {
      let actual = g.update(h, t)
      precondition(actual == expected, "Unexpected action at \(t)")
    }
    check(hand(0), 0)
    check(hand(), 0.2)
    check(hand(), 0.4)
    check(hand(0.4), 0.45)
    precondition(g.freeze)
    check(hand(0), 0.5)
    check(hand(), 0.7, .left)
    check(hand(), 1)
    check(hand(), 1.2)
    check(hand(1, 0), 1.3)
    check(hand(), 1.5, .right)
    check(hand(), 2)
    check(hand(), 2.2)
    check(hand(0), 2.3)
    check(hand(0), 2.9, .down)
    check(nil, 3, .up)
    check(hand(), 4)
    check(hand(), 4.2)
    check(hand(0), 4.3)
    check(hand(), 4.33)
    check(hand(), 5)
    check(hand(), 5.18)
    check(hand(0.1), 5.23)
    check(nil, 5.27)
    check(hand(0.12), 5.31)
    check(hand(), 5.42, .left)
    check(hand(), 6)
    check(hand(), 6.2)
    check(hand(1, 0), 6.3)
    var lostMiddle = hand()
    lostMiddle.middleVisible = false
    check(lostMiddle, 6.5)
    var a = Motion()
    var b = Motion()
    precondition(a.delta(hand(), gain: 800) == .zero)
    precondition(b.delta(hand(1, 1, 0, 160), gain: 800) == .zero)
    precondition(a.delta(hand(1, 1, 12), gain: 800) == b.delta(hand(1, 1, 24, 160), gain: 800))
    precondition(a.delta(hand(1, 1, 400), gain: 800) == .zero)
    func eye(_ x: Double, _ y: Double, _ width: Double = 200) -> Eye {
      Eye(vector: [x, y, 0, 0, 0, 0], width: width)
    }
    var rows = [(Eye, CGPoint)]()
    for x in [0.1, 0.5, 0.9] {
      for y in [0.1, 0.5, 0.9] { rows.append((eye(x, y), CGPoint(x: x, y: y))) }
    }
    let model = try JSONDecoder().decode(Model.self, from: JSONEncoder().encode(Model(rows)))
    precondition((model.predict(eye(0.25, 0.7))! - CGPoint(x: 0.25, y: 0.7)).length < 0.03)
    precondition(model.predict(eye(0.25, 0.7, 130)) == nil)
    let pairs = rows.map { ($0.1 + CGPoint(x: 0.04, y: -0.02), $0.1) }
    let alignment = Alignment(pairs)
    precondition(
      (alignment.apply(CGPoint(x: 0.74, y: 0.38)) - CGPoint(x: 0.7, y: 0.4)).length < 0.001)
    var filter = GazeFilter()
    for i in 0..<6 { _ = filter.update(eye(0.2, 0.5), model, Double(i) / 24) }
    let stable = filter.value!
    let spike = filter.update(eye(0.95, 0.5), model, 0.25)!
    precondition((spike - stable).length < 0.001)
    for i in 7..<14 { _ = filter.update(eye(0.8, 0.5), model, Double(i) / 24) }
    precondition(filter.value!.x > 0.74)
    precondition(filter.update(nil, model, 1) == nil)
    let pitchChange = Eye(vector: [0.25, 0.7, 0, 0, 0, 0.1], width: 200)
    precondition(model.predict(pitchChange) == model.predict(eye(0.25, 0.7)))
    print(
      "Passed pinch, right click, drag loss, short pinch, scale invariance, jump rejection, calibration, persistence and distance checks."
    )
  }
}
