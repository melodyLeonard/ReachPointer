import CoreML
import CoreVideo
import Foundation

@main struct PassiveTests {
  static func main() throws {
    let size = CGSize(width: 3440, height: 1440)
    let point = CGPoint(x: 810, y: 450)
    func example(_ i: Int, bias: Double = 110) -> GazeExample {
      let target = CGPoint(x: 320 + (i % 4) * 850, y: 230 + ((i / 4) % 3) * 470)
      let u = unit(target, size)
      let f: [Double] = (0..<42).map { i in
        Double(i.isMultiple(of: 2) ? u.x : u.y) * (1.0 + Double(i) * 0.01)
      }
      return GazeExample(
        features: Eye(vector: f, width: 300), baseline: target + CGPoint(x: bias, y: 0),
        target: target)
    }
    var session = PassiveSession()
    func record(_ t: Double) {
      for i in 0..<5 { session.observe(t - 0.35 + Double(i) * 0.075, example(0).features, point) }
    }
    func mouse(_ t: Double, _ x: Double, _ press: Bool) -> Bool {
      session.mouse(t, CGPoint(x: x, y: 450), pressed: press, size: size)
    }
    record(1)
    _ = mouse(0.7, 650, false)
    _ = mouse(0.85, 808, false)
    _ = mouse(1, 810, true)
    precondition(mouse(1.09, 810, false))
    record(2)
    _ = mouse(2, 810, true)
    precondition(!mouse(2.1, 810, false))
    record(3)
    _ = mouse(2.95, 900, false)
    _ = mouse(3, 900, true)
    precondition(!mouse(3.1, 930, false))
    _ = mouse(4, 770, false)
    _ = mouse(4.1, 770, true)
    precondition(!mouse(4.2, 770, false))
    record(5)
    _ = mouse(4.95, 802, false)
    _ = mouse(5, -10, true)
    precondition(!mouse(5.1, -10, false))
    precondition(session.profile.rows.count == 1)
    for i in 0..<5 { session.observe(6.65 + Double(i) * 0.075, example(1).features, nil) }
    _ = mouse(6.8, 800, false)
    _ = mouse(6.95, 900, false)
    _ = mouse(7, 900, true)
    precondition(mouse(7.1, 900, false))
    precondition(session.profile.rows.last?.referenceOnly == true && session.profile.checks.isEmpty)
    record(7.8)
    _ = mouse(7.7, 909, false)
    _ = mouse(7.8, 909, true)
    precondition(mouse(7.9, 909, false))
    precondition(session.profile.shortCount == 1)
    let short = session.profile.rows.last!
    precondition(!PassiveProfile.preservesFineChecks([short], [(12, 14)]))
    precondition(PassiveProfile.preservesFineChecks([short], [(12, 10)]))
    record(8.5)
    _ = mouse(8.4, 912, false)
    _ = mouse(8.5, 912, true)
    precondition(!mouse(8.6, 912, false))
    // A short motion from rest can be a first click, even with one-point increments.
    for distance in [3, 4, 7, 12, 32, 47, 48, 60] {
      session = PassiveSession()
      record(1)
      _ = mouse(0.5, 810, false)
      for i in 1...distance { _ = mouse(0.7 + Double(i) * 0.004, 810 + Double(i), false) }
      _ = mouse(1, 810 + Double(distance), true)
      let accepted = mouse(1.06, 810 + Double(distance), false)
      precondition(accepted == (distance >= 4))
      precondition(session.profile.shortCount == ((4..<48).contains(distance) ? 1 : 0))
    }
    session = PassiveSession()
    record(1)
    _ = mouse(0.7, 810, false)
    _ = mouse(1, 820, true)
    session.loseEyes()
    precondition(!mouse(1.06, 820, false))
    precondition(session.profile.counts?["eyes lost before release"] == 1)
    precondition(session.profile.counts?["short rejected · eyes lost before release"] == 1)
    session = PassiveSession()
    record(1)
    _ = mouse(0.7, 810, false)
    _ = mouse(1, 822, false)
    var vector = example(0).features.vector
    vector[0] += 0.012
    for i in 0..<5 {
      session.observe(1.13 + Double(i) * 0.08, Eye(vector: vector, width: 300), point)
    }
    _ = mouse(1.48, 822, false)
    _ = mouse(1.6, 822, false)
    precondition(session.profile.moveCount == 1 && session.profile.rows.isEmpty)
    precondition(session.profile.moves?.first?.shift == CGPoint(x: 12, y: 0))
    precondition(session.adjusted(point, anchor: point, time: 1.6) == point)
    var delayed = PassiveSession()
    delayed.origin = point
    delayed.originEye = example(0).features
    delayed.movedAt = 1
    delayed.learnMove(1.46, point + CGPoint(x: 12, y: 0))
    precondition(!delayed.settled)
    for i in 0..<4 {
      delayed.observe(1.30 + Double(i) * 0.08, Eye(vector: vector, width: 300), point)
    }
    delayed.learnMove(1.56, point + CGPoint(x: 12, y: 0))
    precondition(delayed.profile.moveCount == 1)
    for i in 0..<36 { session.accept(example(i), size) }
    precondition(session.profile.fittedMoves?.count == 1 && !session.profile.approved)
    var ref = example(1)
    ref.referenceOnly = true
    var rare = ref
    rare.shortApproach = true
    session.accept(rare, size)
    for _ in 0..<25 { session.accept(ref, size) }
    precondition(session.profile.shortCount == 1)
    precondition(
      session.profile.checks.count == 12 && session.profile.rows.count == 36
        && session.profile.fittedCount == 24)
    print(
      "Short first clicks, one-point steps, 48-point boundary, blink cancellation, relative motion and retained checks passed."
    )
    session = PassiveSession()
    for i in 0..<35 { session.accept(example(i), size) }
    precondition(!session.profile.approved)
    var harmful = session
    harmful.profile.checks = []
    for i in 0..<12 { harmful.accept(example(i, bias: 0), size) }
    precondition(!harmful.profile.approved)
    session.accept(example(35), size)
    precondition(session.profile.approved)
    let row = example(0)
    for n in 0..<5 { session.observe(Double(n) * 0.075, row.features, row.baseline) }
    let p = session.adjusted(row.baseline, anchor: point, time: 0.32)
    precondition((p - row.baseline).length <= 32.01 && (p - row.target).length < 110)
    precondition(session.adjusted(row.baseline, anchor: point, time: 3) == p)
    let encoded = try JSONEncoder().encode(session.profile)
    let saved = try JSONDecoder().decode(PassiveProfile.self, from: encoded)
    precondition(saved.rows.count == 24 && saved.approved && saved.checks.count == 12)
    print(
      "Mouse approach, drag, stale sample, off-screen, validation, bounded correction, hold and persistence passed."
    )
    var hands = Sample(multipleHands: true)
    hands.resolveHands(previewGaze: true)
    precondition(!hands.multiple && hands.hand == nil)
    hands.resolveHands(previewGaze: false)
    precondition(hands.multiple)
    var faces = Sample(multiple: true, multipleHands: true)
    faces.resolveHands(previewGaze: true)
    precondition(faces.multiple)
    var recovery = PoseRecovery()
    let fitRows = (0..<36).map { example($0) }
    recovery.fit = PoseFit(fitRows, size)
    let eye = fitRows[5].features
    precondition(recovery.fit?.predict(eye) != nil)
    precondition(recovery.fit?.predict(Eye(vector: eye.vector, width: 100)) == nil)
    precondition(PoseFit(Array(fitRows.prefix(10)), size) == nil)
    let framing = fitRows.map { r -> GazeExample in
      var v = r.features.vector
      v[38] = 0.5
      v[39] = 0.4
      v[40] = 0.07
      return GazeExample(
        features: Eye(vector: v, width: 300), baseline: r.baseline, target: r.target)
    }
    let translatedFit = PoseFit(framing, size)!
    var offCenter = framing[5].features.vector
    offCenter[39] = 0.78
    let shiftedEye = Eye(vector: offCenter, width: 300)
    precondition(translatedFit.outsidePosition(shiftedEye))
    precondition(translatedFit.predict(shiftedEye) != nil)
    offCenter[40] = 0.16
    precondition(translatedFit.predict(Eye(vector: offCenter, width: 300)) == nil)
    var stable = Stability()
    stable.radius = 110
    for n in 0..<12 {
      let t = Double(n) / 12
      recovery.observe(eye, t, stable)
      precondition(recovery.select(t, primary: point, clipped: false, valid: true) == nil)
    }
    precondition(recovery.select(1, primary: nil, clipped: false, valid: true) == nil)
    for n in 13...18 {
      let now = Double(n) / 12
      recovery.observe(eye, now, stable)
      if n < 18 { _ = recovery.select(now, primary: nil, clipped: false, valid: true) }
    }
    let recovered = recovery.select(1.5, primary: nil, clipped: false, valid: true)
    precondition(recovered != nil && recovery.usingPose)
    precondition(recovery.select(1.54, primary: point, clipped: false, valid: true) == recovered)
    precondition(recovery.select(1.71, primary: nil, clipped: false, valid: true) == nil)
    precondition(recovery.select(1.72, primary: nil, clipped: false, valid: false) == nil)
    precondition(!recovery.usingPose)
    for n in 0...24 {
      let t = 2 + Double(n) / 12
      recovery.observe(eye, t, stable)
      _ = recovery.select(t, primary: .zero, clipped: true, valid: true)
    }
    precondition(recovery.usingPose)
    for n in 1...9 {
      let t = 4 + Double(n) / 12
      recovery.observe(eye, t, stable)
      _ = recovery.select(t, primary: point, clipped: false, valid: true)
    }
    precondition(!recovery.usingPose)
    recovery.interrupt()
    let prior = recovery.handoffs
    for n in 0..<24 {
      let t = 6 + Double(n) / 24
      if n % 2 == 0 { recovery.observe(eye, t, stable) }
      let gap = n >= 12 && n % 2 == 0
      let out = recovery.select(t, primary: gap ? nil : point, clipped: false, valid: true)
      if n == 12 { precondition(out == point && recovery.bridged > 0) }
    }
    precondition(recovery.handoffs == prior + 1 && recovery.usingPose)
    precondition(
      recovery.recoveredFrames + recovery.waiting + recovery.stale + recovery.warming
        + recovery.declined == recovery.missingFrames)
    recovery.interrupt()
    for n in 0..<8 {
      let t = 8 + Double(n) / 24
      if n % 2 == 0 { recovery.observe(eye, t, stable) }
      _ = recovery.select(t, primary: point, clipped: false, valid: true)
    }
    precondition(recovery.select(8.31, primary: nil, clipped: false, valid: true) == nil)
    precondition(recovery.select(8.32, primary: nil, clipped: false, valid: false) == nil)
    precondition(recovery.select(8.33, primary: nil, clipped: false, valid: true) == nil)
    // An early result requires three real observations and a sustained gap.
    var warm = PoseRecovery()
    warm.fit = recovery.fit
    for n in 0...4 {
      let t = Double(n) / 24
      if n % 2 == 0 { warm.observe(eye, t, stable) }
      let output = warm.select(t, primary: nil, clipped: false, valid: true)
      precondition((output != nil) == (n == 4))
    }
    precondition(warm.earlyFrames == 1)
    // Change compact features while cancelling their effect on the full model.
    // A single disagreement after a steady window may pass a fresh recheck.
    var noisy = eye.vector
    for j in stride(from: 0, to: 42, by: 2) {
      let compact = j == 0 || j >= 34
      noisy[j] += (compact ? 0.13 : -0.13 * 5 / 16) * (1 + Double(j) * 0.01)
    }
    let candidate = Eye(vector: noisy, width: eye.width)
    guard case .failure(.disagreement) = warm.fit!.checked(candidate) else {
      fatalError("Expected isolated disagreement")
    }
    warm.observe(candidate, 0.25, stable)
    precondition(warm.retries == 1)
    warm.observe(candidate, 0.33, stable)
    precondition(warm.select(0.33, primary: nil, clipped: false, valid: true) == nil)
    precondition(warm.reasons["disagreement"] == 1)
    warm.observe(Eye(vector: eye.vector, width: 100), 0.41, stable)
    precondition(warm.select(0.41, primary: nil, clipped: false, valid: true) == nil)
    precondition(warm.reasons["scale"] == 1 && warm.retries == 1)
    warm.interrupt()
    warm.observe(candidate, 0.45, stable)
    precondition(
      warm.retries == 1 && warm.select(0.45, primary: nil, clipped: false, valid: true) == nil)
    print(
      "Three-sample warm-up, isolated disagreement retry, repeat rejection and scale protections passed."
    )
    for distance in [0, 8, 16, 24, 32, 47, 300] {
      var f = Fixation()
      var last = point
      for n in 0..<48 {
        let q = point + CGPoint(x: n < 24 ? 0 : distance, y: 0)
        let frame = GazeReading(t: Double(n) / 12, point: unit(q, size), opening: 0.25)
        last = f.sample(frame, stable, size, poseStream: true) ?? last
      }
      let travelled = (last - point).length
      precondition(
        distance == 0
          ? travelled < 0.01
          : travelled > Double(distance) * 0.5 && travelled < Double(distance) + 1)
    }
    print(
      "Pose dropout, edge recovery, blink, stale samples, return hysteresis, distance and fine steps passed."
    )
    let url = URL(fileURLWithPath: CommandLine.arguments[1])
    let net = try MLModel(contentsOf: url)
    var out: CVPixelBuffer?
    CVPixelBufferCreate(nil, 224, 224, kCVPixelFormatType_32BGRA, nil, &out)
    let b = out!
    func predict(_ value: Int32) -> [Double] {
      CVPixelBufferLockBaseAddress(b, [])
      memset(CVPixelBufferGetBaseAddress(b), value, CVPixelBufferGetBytesPerRow(b) * 224)
      CVPixelBufferUnlockBaseAddress(b, [])
      return FaceGaze.predict(net, b)!
    }
    let a = predict(60)
    let z = predict(180)
    precondition(a.count == 34 && a != z)
    print("Native GazeTR inference returned two angles and 32 features for each synthetic frame.")
  }
}
