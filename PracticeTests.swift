import SwiftUI

@main struct PracticeChecks {
  static func main() {
    let d = Driver()
    d.tracker = 2
    d.mode = .hand
    d.testPoint = d.location(CGPoint(x: 0.5, y: 0.5))
    d.setTarget()
    var time = 10.0
    func frame(_ ratio: Double, _ dt: Double) {
      time += dt
      d.practiceFrame(
        Sample(hand: Hand(center: CGPoint(x: 10, y: 10), size: 200, pinch: ratio, secondary: 1)),
        time)
    }
    func grab() {
      frame(1, 0.2)
      frame(1, 0.2)
      frame(0.2, 0.1)
    }
    for i in 0..<4 {
      d.testPoint = d.goal
      d.trial.origin = d.goal
      grab()
      frame(1, 0.2)
      precondition(d.stage == i + 1 && !d.active)
    }
    d.testPoint = d.box
    grab()
    frame(0.2, 0.55)
    precondition(d.stage == 5 && d.holding)
    d.testPoint = d.goal
    frame(0.2, 0.05)
    frame(1, 0.1)
    precondition(
      !d.active && d.testPoint == nil && d.message.contains("drag passed") && d.trials.isEmpty)
    func eye(_ p: CGPoint) -> Eye { Eye(vector: [p.x, p.y], width: 300) }
    d.model = Model(targets.prefix(9).map { (eye($0), $0) })
    d.mode = .eye
    d.stage = 0
    d.testPoint = d.location(targets[0])
    d.setTarget()
    d.running = true
    d.display = d.screen()
    d.last = CACurrentMediaTime()
    d.aimPixel = pixels(targets[1], d.display.size)
    d.drawGaze()
    d.gaze = targets[1]
    d.practiceFrame(Sample(), time)
    let first = d.testPoint!
    d.aimPixel = pixels(targets[3], d.display.size)
    d.smooth.time -= 0.05
    d.drawGaze()
    d.gaze = targets[3]
    d.practiceFrame(Sample(), time + 2)
    precondition(
      first != d.testPoint && d.testPoint!.x > first.x && d.testPoint!.x < d.location(targets[3]).x)
    d.running = false
    d.pause()
    d.correcting = true
    d.key = "test-" + UUID().uuidString
    defer { UserDefaults.standard.removeObject(forKey: d.key) }
    for i in d.dots.indices {
      let p = d.dots[i]
      let e = eye(i < 5 ? p + CGPoint(x: 0.08, y: 0) : p)
      d.index = i
      d.next()
      d.samples = Array(repeating: e, count: 10)
      d.collect(e, d.started + 2.1, i)
    }
    precondition(d.model?.alignment == nil && d.message.contains("Kept prior"))
    d.lesson = .choose
    let target = CGPoint(x: 0.62, y: 0.43)
    d.place(target)
    precondition(d.lesson == .measure && d.mark == target)
    d.display = CGRect(x: -3440, y: -405, width: 3440, height: 1440)
    let wrong = CGPoint(x: 0.72, y: 0.46)
    for frame in 0...70 {
      d.lessonFrame(
        GazeReading(t: d.lessonStart + Double(frame) / 24, point: wrong, opening: 0.25), Sample())
    }
    precondition(d.lesson == .adjust && d.estimate == wrong)
    d.place(target)
    d.commitPoint()
    precondition(d.stability.corrected(wrong, d.display.size) == target && !d.active)
    d.undoPoint()
    precondition(d.stability.corrected(wrong, d.display.size) == wrong)
    UserDefaults.standard.removeObject(forKey: d.stableKey)
    let original = d.stability.corrections.count
    d.testing = true
    d.testBegin = 0
    d.testStep = 0
    d.gaze = target
    d.goal = d.testLocations[0]
    for i in 0..<12 {
      d.testPoint = d.goal + CGPoint(x: i == 3 ? 95 : 0, y: 0)
      let start = d.testBegin
      for n in 0...100 {
        let t = start + Double(n) / 24
        let h = Hand(center: .zero, size: 180, pinch: (19...23).contains(n) ? 0.1 : 1, secondary: 1)
        d.observeTest(GazeReading(t: t, point: target, opening: 0.28), i == 10 ? nil : h)
        if !d.testing || d.testStep != i { break }
      }
    }
    precondition(
      !d.testing && !d.active && d.outcomes.count == 12 && d.summary.contains("10/12 hits")
        && d.stability.corrections.count == original)
    UserDefaults.standard.removeObject(forKey: d.stableKey + "-clicks")
    print("12-target test passed with one deliberate miss and one timeout.")
    print("Pretraining correction, frozen estimate, save and undo passed.")
    print("Continuous gaze and rejection of a harmful offset passed.")
    print("Simulated practice state transitions, release, cleanup and no live control passed.")
  }
}
