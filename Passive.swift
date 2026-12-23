import Foundation

struct GazeExample: Codable {
  let features: Eye
  let baseline: CGPoint  // display-local pixels
  let target: CGPoint
  var referenceOnly: Bool? = nil
  // Same-session accepted click nearby, without retaining a mouse path.
  var shortApproach: Bool? = nil
}

// A motion without a click is only a weak relative cue. Never store its endpoints.
struct RelativeMove: Codable {
  let change: [Double]
  let shift: CGPoint
}

struct DifferentialFit {
  let absolute: Model
  let differential: Model
  let references: [GazeExample]
  let size: CGSize

  init(
    _ rows: [GazeExample], _ size: CGSize, moves: [RelativeMove] = [],
    ridge: Double = 12, motionScale: Double = 1.0 / 3
  ) {
    self.size = size
    references = rows
    absolute = Model(
      rows.map {
        (
          Eye(vector: Array($0.features.vector.prefix(34)), width: $0.features.width),
          unit($0.target, size)
        )
      }, regularization: ridge)
    var pairs = [(Eye, CGPoint)]()
    for i in rows.indices {
      let a = rows[i]
      let neighbors = rows.indices.filter { $0 != i }.sorted {
        (rows[$0].target - a.target).length < (rows[$1].target - a.target).length
      }
      for j in neighbors.prefix(5) {
        let b = rows[j]
        let delta = zip(a.features.vector, b.features.vector).map(-)
        let shift = unit(a.target - b.target, size) * 0.5
        let center = CGPoint(x: 0.5, y: 0.5)
        pairs.append((Eye(vector: delta, width: 1), center + shift))
        pairs.append((Eye(vector: delta.map { -$0 }, width: 1), center - shift))
      }
    }
    let penalty = Double(pairs.count) * 0.15
    // Scale both sides so a motion contributes about 1/9 of a click pair.
    for move in moves where move.change.count == 42 && (4..<48).contains(move.shift.length) {
      let c = CGPoint(x: 0.5, y: 0.5)
      for sign in [-1.0, 1.0] {
        let vector = move.change.map { $0 * sign * motionScale }
        pairs.append(
          (Eye(vector: vector, width: 1), c + unit(move.shift, size) * (sign * motionScale / 2)))
      }
    }
    differential = Model(pairs, regularization: penalty)
  }

  func offset(_ eye: Eye, _ base: CGPoint) -> CGPoint? {
    guard
      let absolutePoint = absolute.predict(
        Eye(vector: Array(eye.vector.prefix(34)), width: eye.width))
    else { return nil }
    var estimates = [CGPoint]()
    let candidates = references.sorted { ($0.target - base).length < ($1.target - base).length }
    for row in candidates.prefix(5) where (row.target - base).length < size.width * 0.33 {
      let diff = zip(eye.vector, row.features.vector).map(-)
      if let p = differential.predict(Eye(vector: diff, width: 1), preserveEdges: true) {
        estimates.append(row.target + pixels(p - CGPoint(x: 0.5, y: 0.5), size) * 2)
      }
    }
    guard estimates.count >= 3 else { return nil }
    let relative = midpoint(estimates)
    let direct = pixels(absolutePoint, size)
    guard (relative - direct).length < 300, (relative - base).length < 420,
      median(estimates.map { ($0 - relative).length }) < 180
    else { return nil }
    let delta = (relative * 0.7 + direct * 0.3 - base) * 0.22
    return delta * (32 / max(32, delta.length))
  }
}

struct PassiveProfile: Codable {
  var rows = [GazeExample]()
  var fittedCount = 0
  var checks = [GazeExample]()
  var approved = false
  var moves: [RelativeMove]?
  var fittedMoves: [RelativeMove]?
  var counts: [String: Int]?
  var moveCount: Int { moves?.count ?? 0 }
  mutating func count(_ reason: String) {
    if counts == nil { counts = [:] }
    counts?[reason, default: 0] += 1
  }
  mutating func refit(_ size: CGSize, _ fit: inout DifferentialFit?) {
    // Old checks enter the next training set only after the candidate is retired.
    rows = Array((rows + checks).suffix(72))
    checks = []
    approved = false
    fittedMoves = moves
    fit = DifferentialFit(rows, size, moves: fittedMoves ?? [])
    fittedCount = rows.count
  }
  static func coverage(_ rows: [GazeExample], _ size: CGSize) -> Int {
    Set(rows.map { Int($0.target.x * 4 / size.width) + 4 * Int($0.target.y * 3 / size.height) })
      .count
  }
  static func preservesFineChecks(_ checks: [GazeExample], _ errors: [(Double, Double)]) -> Bool {
    let short = checks.indices.filter { checks[$0].shortApproach == true }
    return short.reduce(0.0) { $0 + errors[$1].1 - errors[$1].0 } <= 0
  }
  var shortCount: Int { (rows + checks).filter { $0.shortApproach == true }.count }
  mutating func add(_ example: GazeExample, size: CGSize, fit: inout DifferentialFit?) {
    // When the baseline abstains, never score a fabricated prediction.
    if example.referenceOnly == true && fit != nil {
      // Preserve the frozen fit and its held-out checks even if many
      // clicks arrive with no usable baseline.
      if rows.count - fittedCount >= 12 {
        // Reserve up to half the rolling buffer for rare short approaches.
        // Never evict a row that belongs to the frozen candidate.
        let pending = rows.indices.dropFirst(fittedCount)
        let shorts = pending.filter { rows[$0].shortApproach == true }
        let evict =
          shorts.count > 6 ? shorts.first : pending.first { rows[$0].shortApproach != true }
        rows.remove(at: evict ?? fittedCount)
      }
      rows.append(example)
      return
    }
    if let candidate = fit {
      checks.append(example)
      if checks.count > 24 { checks.removeFirst() }
      // Test only on clicks that were never used to fit these weights.
      if checks.count >= 12 {
        let errors = checks.map { row -> (Double, Double) in
          let delta = candidate.offset(row.features, row.baseline) ?? .zero
          return ((row.baseline - row.target).length, (row.baseline + delta - row.target).length)
        }
        let old = errors.map { $0.0 }
        let new = errors.map { $0.1 }
        let tail = Int(Double(errors.count - 1) * 0.9)
        approved =
          Self.coverage(checks, size) >= 4
          && ((fittedMoves ?? []).isEmpty || checks.filter { $0.shortApproach == true }.count >= 3)
          && median(new) + 4 < median(old)
          && new.reduce(0, +) + Double(new.count) * 2 < old.reduce(0, +)
          && new.sorted()[tail] <= old.sorted()[tail]
          && Self.preservesFineChecks(checks, errors)
          && errors.allSatisfy { $0.0 > 42 || $0.1 <= 42 }
      }
      if approved || checks.count < 24 { return }
      refit(size, &fit)
      return
    } else {
      rows.append(example)
      rows = Array(rows.suffix(72))
    }
    if rows.count >= 24 && Self.coverage(rows, size) >= 6 {
      refit(size, &fit)
    }
  }
}

struct PassiveSession {
  var profile = PassiveProfile()
  var fit: DifferentialFit?
  var frames = [(Double, Eye, CGPoint?)]()
  var previous: CGPoint?
  var movement = 0.0
  var origin: CGPoint?
  var originEye: Eye?
  var settled = false
  var dirty = false
  mutating func note(_ reason: String) {
    profile.count(reason)
    dirty = true
  }
  mutating func reject(_ reason: String, short: Bool) {
    note(reason)
    if short { note("short rejected · " + reason) }
  }
  mutating func interruptMouse(_ reason: String) {
    if let pending { reject(reason, short: pending.1.shortApproach == true) }
    pending = nil
    previous = nil
    origin = nil
    originEye = nil
    movement = 0
    down = false
  }
  mutating func loseEyes() {
    frames = []
    originEye = nil
    if let row = pending?.1 {
      reject("eyes lost before release", short: row.shortApproach == true)
      pending = nil
    }
  }
  var movedAt = -100.0
  var pending: (Double, GazeExample)?
  var down = false
  var lastClick = -100.0
  var held = CGPoint.zero
  var fixation: CGPoint?
  var applied = false
  mutating func clearTransient() {
    interruptMouse("interrupted")
    frames = []
    previous = nil
    movement = 0
    pending = nil
    down = false
    held = .zero
    fixation = nil
    applied = false
  }
  mutating func observe(_ t: Double, _ eye: Eye, _ base: CGPoint?) {
    guard eye.vector.count == 42, eye.vector.allSatisfy(\.isFinite) else { return }
    frames.removeAll { t - $0.0 > 0.65 }
    if let old = frames.last {
      if t - old.0 > 0.19 {
        frames = []
      } else if let a = old.2, let b = base, (a - b).length > 60 {
        frames = []
      }
    }
    frames.append((t, eye, base))
  }
  func snapshot(_ t: Double) -> (Eye, CGPoint?)? {
    let f = frames.filter { t - $0.0 >= 0 && t - $0.0 < 0.40 }
    guard f.count >= 4, let end = f.last, t - end.0 < 0.16 else { return nil }
    let valid = f.compactMap { $0.2 }
    let base: CGPoint? = valid.count == f.count ? midpoint(valid) : nil
    let eye = typical(f.map { $0.1 })
    guard
      f.allSatisfy({
        abs($0.1.width / eye.width - 1) < 0.09
          && abs($0.1.vector[0] - eye.vector[0]) < 0.15
          && abs($0.1.vector[1] - eye.vector[1]) < 0.15
      })
    else { return nil }
    if let base, valid.contains(where: { ($0 - base).length >= 40 }) { return nil }
    return (eye, base)
  }
  // A short final approach can start at any resting point on the LG.
  // A prior accepted click is not required.
  func shortMove(_ point: CGPoint) -> Bool {
    guard let origin else { return false }
    let distance = (point - origin).length
    return (4..<48).contains(distance) && movement <= distance * 2.5
  }
  mutating func learnMove(_ t: Double, _ point: CGPoint) {
    guard !settled, let origin, shortMove(point), t - movedAt >= 0.45 else { return }
    // Give the final fixation up to 200 ms extra to settle. A blink still
    // cancels the origin, and no eye-quality thresholds are relaxed.
    guard let before = originEye else {
      settled = true
      note("move missing start gaze")
      return
    }
    guard let (after, _) = snapshot(t) else {
      guard t - movedAt >= 0.65 else { return }
      settled = true
      note("move missing end gaze")
      return
    }
    settled = true
    let shift = point - origin
    let change = zip(after.vector, before.vector).map(-)
    // Reject changes in pose, scale, or very large gaze changes during the move.
    guard abs(after.width / before.width - 1) < 0.05, abs(change[36]) < 0.06,
      abs(change[37]) < 0.06,
      abs(change[0]) < 0.10, abs(change[1]) < 0.10, hypot(change[0], change[1]) > 0.001
    else {
      note("move without consistent gaze")
      return
    }
    var moves = profile.moves ?? []
    moves.append(RelativeMove(change: change, shift: shift))
    profile.moves = Array(moves.suffix(48))
    note("relative move")
  }
  mutating func mouse(_ t: Double, _ point: CGPoint, pressed: Bool, size: CGSize) -> Bool {
    guard CGRect(origin: .zero, size: size).contains(point) else {
      interruptMouse("left display")
      return false
    }
    defer {
      previous = point
      down = pressed
    }
    if !down, let previous {
      let step = (point - previous).length
      if step > 0 {
        if origin == nil || t - movedAt >= 0.20 {
          origin = previous
          originEye = snapshot(t)?.0
          movement = 0
          settled = false
        }
        movement += step
        movedAt = t
      } else if !pressed {
        learnMove(t, point)
      }
    }
    if pressed && !down {
      defer {
        movement = 0
        origin = nil
        originEye = nil
      }
      let short = shortMove(point)
      note(short ? "short press" : "other press")
      guard t - movedAt <= 2.5, short || movement >= 14 else {
        reject("no recent approach", short: short)
        return false
      }
      guard t - lastClick > (short ? 0.32 : 0.55) else {
        reject("repeat", short: short)
        return false
      }
      guard let (eye, base) = snapshot(t) else {
        if frames.filter({ t >= $0.0 && t - $0.0 < 0.40 }).count < 4 {
          reject("too few eye frames", short: short)
        } else if t - (frames.last?.0 ?? 0) >= 0.16 {
          reject("stale eyes", short: short)
        } else {
          reject("unstable eyes", short: short)
        }
        return false
      }
      // An outlying baseline may teach the independent model, never validate it.
      let usable = base.flatMap { ($0 - point).length < 520 ? $0 : nil }
      if base != nil && usable == nil { note("large disagreement") }
      pending = (
        t,
        GazeExample(
          features: eye, baseline: usable ?? point, target: point, referenceOnly: usable == nil,
          shortApproach: short)
      )
    }
    guard let (start, row) = pending else { return false }
    if (row.target - point).length > 6 || t - start > 0.55 {
      reject("drag or long press", short: row.shortApproach == true)
      pending = nil
      return false
    }
    guard !pressed && down else { return false }
    pending = nil
    lastClick = t
    note(row.shortApproach == true ? "short click" : "other click")
    if row.referenceOnly == true {
      note(row.shortApproach == true ? "short reference only" : "other reference only")
    }
    accept(row, size)
    return true
  }
  mutating func accept(_ row: GazeExample, _ size: CGSize) {
    profile.add(row, size: size, fit: &fit)
  }
  mutating func adjusted(_ base: CGPoint, anchor: CGPoint, time: Double) -> CGPoint {
    guard profile.approved, let fit else { return base }
    // One bounded adjustment per coarse fixation. Never follow frame noise.
    if fixation == nil || (fixation! - anchor).length > 90 {
      fixation = anchor
      held = .zero
      applied = false
    }
    if !applied, let (eye, p) = snapshot(time), let p, (p - base).length < 35 {
      held = fit.offset(eye, base) ?? .zero
      applied = true
    }
    return (base + held).clipped(CGRect(origin: .zero, size: fit.size))
  }
}

// Independent screen coordinates learned from clicks. Both regressions include
// head position, interocular distance, roll, pitch and yaw. Neither reuses the
// old iris calibration's head-height coefficient or the manual correction map.
struct PoseFit {
  let compact: Model
  let joint: Model
  let direction: Model
  let aligned: Model
  // Face-relative features exclude absolute X/Y and interocular pixel scale.
  static func alignedFeatures(_ eye: Eye) -> Eye {
    Eye(vector: Array(eye.vector.prefix(38)) + [eye.vector[41]], width: eye.width)
  }
  func outsidePosition(_ eye: Eye) -> Bool {
    eye.vector.count == 42
      && (38...39).contains { abs(eye.vector[$0] - joint.mean[$0]) > 4.5 * joint.scale[$0] }
  }
  let ratio: Double
  let minFace: Double
  static func directionFeatures(_ eye: Eye) -> Eye {
    Eye(vector: Array(eye.vector.prefix(2)) + Array(eye.vector[34...35]), width: eye.width)
  }
  let size: CGSize
  static func anglesAndPose(_ eye: Eye) -> Eye {
    Eye(vector: Array(eye.vector.prefix(2)) + Array(eye.vector.suffix(8)), width: eye.width)
  }
  init?(_ rows: [GazeExample], _ size: CGSize) {
    guard size == CGSize(width: 3440, height: 1440), rows.count >= 24,
      PassiveProfile.coverage(rows, size) >= 6,
      rows.allSatisfy({
        $0.features.width > 0 && $0.features.vector.count == 42
          && $0.features.vector.allSatisfy(\.isFinite)
      })
    else { return nil }
    self.size = size
    minFace = max(180, (rows.map { $0.features.width }.min() ?? 0) * 0.84)
    ratio = median(rows.map { $0.features.vector[40] / $0.features.width })
    aligned = Model(
      rows.map { (Self.alignedFeatures($0.features), unit($0.target, size)) }, regularization: 12)
    direction = Model(
      rows.map { (Self.directionFeatures($0.features), unit($0.target, size)) }, regularization: 3)
    compact = Model(
      rows.map { (Self.anglesAndPose($0.features), unit($0.target, size)) }, regularization: 3)
    joint = Model(rows.map { ($0.features, unit($0.target, size)) }, regularization: 24)
  }
  enum Refusal: String, Error {
    case invalid, scale, geometry, joint, direction, compact, disagreement, bounds
  }
  func predict(_ eye: Eye) -> CGPoint? { try? checked(eye).get() }
  func checked(_ eye: Eye) -> Result<CGPoint, Refusal> {
    guard eye.vector.count == 42, eye.vector.allSatisfy(\.isFinite), eye.width.isFinite,
      eye.width > 0
    else { return .failure(.invalid) }
    let scale = eye.width / joint.width
    let range = 0.62...1.25
    guard range.contains(scale), scale >= 0.78 || eye.width >= minFace else {
      return .failure(.scale)
    }
    // Avoid extrapolating the absolute head-position terms well beyond the
    // fitted seat range. Both face-relative predictions must agree.
    if outsidePosition(eye) {
      guard ratio > 0, (0.78...1.22).contains(eye.vector[40] / eye.width / ratio) else {
        return .failure(.geometry)
      }
      guard
        let face = aligned.predict(
          Self.alignedFeatures(eye), preserveEdges: true, widthRange: range)
      else { return .failure(.joint) }
      guard
        let gaze = direction.predict(
          Self.directionFeatures(eye), preserveEdges: true, widthRange: range)
      else { return .failure(.direction) }
      guard pixels(face - gaze, size).length < 200 else { return .failure(.disagreement) }
      let p = (face + gaze) * 0.5
      guard (0...1).contains(p.x), (0...1).contains(p.y) else { return .failure(.bounds) }
      return .success(pixels(p, size).clipped(CGRect(origin: .zero, size: size)))
    }
    guard let b = joint.predict(eye, preserveEdges: true, widthRange: range) else {
      return .failure(.joint)
    }
    let a: CGPoint
    if scale < 0.78 {
      guard ratio > 0, (0.78...1.22).contains(eye.vector[40] / eye.width / ratio) else {
        return .failure(.geometry)
      }
      guard
        let normalized = direction.predict(
          Self.directionFeatures(eye), preserveEdges: true, widthRange: range)
      else { return .failure(.direction) }
      guard pixels(normalized - b, size).length < 240 else { return .failure(.disagreement) }
      let weight = max(0, min(1, (scale - 0.68) / 0.10))
      if let regular = compact.predict(
        Self.anglesAndPose(eye), preserveEdges: true, widthRange: range),
        pixels(regular - b, size).length < 300
      {
        a = normalized + (regular - normalized) * weight
      } else {
        a = normalized
      }
    } else {
      guard let regular = compact.predict(Self.anglesAndPose(eye), preserveEdges: true) else {
        return .failure(.compact)
      }
      guard pixels(regular - b, size).length < 300 else { return .failure(.disagreement) }
      a = regular
    }
    let p = (a + b) * 0.5
    guard (-0.05...1.05).contains(p.x), (-0.08...1.08).contains(p.y) else {
      return .failure(.bounds)
    }
    return .success(pixels(p, size).clipped(CGRect(origin: .zero, size: size)))
  }

}

struct PoseRecovery {
  var fit: PoseFit?
  private var tracker = Fixation()
  private var last = -1.0
  private var latest: CGPoint?
  private var provisional: CGPoint?
  private var outages = [Double]()
  private var edgeSince: Double?
  private var pair: (time: Double, sample: Double, primary: CGPoint, pose: CGPoint)?
  private var ramp: (time: Double, offset: CGPoint)?
  private var lastOutput: CGPoint?
  private var lastSelection: Double?
  private var rejected: PoseFit.Refusal?
  private var trusted = [(time: Double, eye: Eye, point: CGPoint)]()
  private(set) var retries = 0
  private(set) var reasons = [String: Int]()
  private(set) var earlyFrames = 0
  var rejectionSummary: String {
    reasons.keys.sorted().map { "\($0) \(reasons[$0] ?? 0)" }.joined(separator: " · ")
  }
  // Re-evaluate one marginal disagreement, never two in a row. The current
  // sample has half the weight and must itself support the recent fixation.
  private func retry(_ eye: Eye, _ t: Double, _ fit: PoseFit) -> CGPoint? {
    guard trusted.count == 2, t - trusted[0].time <= 0.20,
      (trusted[0].point - trusted[1].point).length <= 42,
      trusted.allSatisfy({ abs($0.eye.width / eye.width - 1) < 0.04 }),
      let current = fit.joint.predict(eye, preserveEdges: true, widthRange: 0.62...1.25),
      (pixels(current, fit.size) - trusted[1].point).length <= 80
    else { return nil }
    let filtered = Eye(
      vector: eye.vector.indices.map { i in
        eye.vector[i] * 0.5 + (trusted[0].eye.vector[i] + trusted[1].eye.vector[i]) * 0.25
      }, width: eye.width)
    guard let consensus = fit.predict(filtered) else { return nil }
    // Keep the new joint estimate dominant. A passing filtered check alone
    // must never pull the estimate out of the current fixation.
    let p = pixels(current, fit.size) * 0.75 + consensus * 0.25
    guard (p - trusted[1].point).length <= 42, CGRect(origin: .zero, size: fit.size).contains(p)
    else { return nil }
    return p
  }
  private(set) var bridged = 0
  private(set) var shiftedSeen = 0
  private(set) var shiftedAccepted = 0
  private(set) var farSeen = 0
  private(set) var farAccepted = 0
  private(set) var waiting = 0
  private(set) var stale = 0
  private(set) var warming = 0
  private(set) var declined = 0
  private(set) var invalidFrames = 0
  private(set) var handoffs = 0
  private(set) var outputFromPose = false
  private var healthy: Double?
  private(set) var usingPose = false
  private(set) var missingFrames = 0
  private(set) var recoveredFrames = 0
  private(set) var clippedFrames = 0
  private(set) var poseFrames = 0
  private(set) var estimates = 0
  mutating func interrupt() {
    tracker = Fixation()
    provisional = nil
    latest = nil
    last = -1
    outages = []
    edgeSince = nil
    pair = nil
    ramp = nil
    lastOutput = nil
    lastSelection = nil
    trusted = []
    rejected = nil
    outputFromPose = false
    healthy = nil
    usingPose = false
  }
  // Consume each transformer sample once, never duplicate a frame at camera cadence.
  mutating func observe(_ eye: Eye, _ t: Double, _ settings: Stability) {
    guard let fit, t > last else { return }
    poseFrames += 1
    let far = eye.width < 0.78 * fit.joint.width
    if far { farSeen += 1 }
    let shifted = fit.outsidePosition(eye)
    if shifted { shiftedSeen += 1 }
    if t - (tracker.lastValid ?? t) > 0.19 {
      tracker = Fixation()
      trusted = []
      provisional = nil
    }
    last = t
    let point: CGPoint
    switch fit.checked(eye) {
    case .success(let p):
      point = p
      trusted.append((t, eye, p))
      if trusted.count > 2 { trusted.removeFirst() }
    case .failure(let reason):
      defer { trusted = [] }
      guard !shifted, reason == .disagreement, let p = retry(eye, t, fit) else {
        rejected = reason
        latest = nil
        return
      }
      retries += 1
      point = p
    }
    rejected = nil
    if far { farAccepted += 1 }
    if shifted { shiftedAccepted += 1 }
    estimates += 1
    let frame = GazeReading(t: t, point: unit(point, fit.size), opening: 1)
    let value = tracker.sample(frame, settings, fit.size, poseStream: true)
    latest = tracker.suspended ? nil : value
    // A tight three-sample cluster can start the preview. A bad early
    // reading no longer blocks the whole window. Keep the eight-sample anchor.
    if tracker.anchor == nil, tracker.history.count >= 3 {
      let group = Array(tracker.history.suffix(3))
      let center = midpoint(group)
      let tight = group.allSatisfy { ($0 - center).length <= 30 }
      let full = midpoint(tracker.history)
      let steady =
        tracker.history.count >= 4 && tracker.history.allSatisfy { ($0 - full).length < 42 }
      if tight || steady {
        let candidate = steady ? full : center
        if let prior = provisional, (candidate - prior).length > 42 { return }
        if provisional == nil { provisional = candidate }
        latest = provisional
      }
    }
  }
  // Never feed a recovery prediction into the primary stabilizer or its labels.
  mutating func select(_ t: Double, primary: CGPoint?, clipped: Bool, valid: Bool) -> CGPoint? {
    outputFromPose = false
    guard valid, let fit else {
      invalidFrames += 1
      interrupt()
      return nil
    }
    if let previous = lastSelection, t - previous > 0.25 {
      outages = []
      pair = nil
      ramp = nil
      lastOutput = nil
      edgeSince = nil
      healthy = nil
      usingPose = false
    }
    lastSelection = t
    let recent = t >= last && t - last < 0.16
    let fresh = recent ? latest : nil
    let pinned =
      clipped && primary.map { p in fresh.map { ($0 - p).length > 420 } ?? false } == true
    if pinned {
      clippedFrames += 1
      if edgeSince == nil { edgeSince = t }
    } else {
      edgeSince = nil
    }
    outages.removeAll { t - $0 > 0.29 }
    if primary == nil {
      missingFrames += 1
      outages.append(t)
    }
    // Four gaps in a short window can straddle one or two good frames.
    // Never promote a single held estimate just because time passed.
    if primary == nil || pinned {
      healthy = nil
      let repeated = primary == nil && outages.count >= 4 && t - outages[0] >= 0.105
      if !usingPose, let fresh, repeated || (edgeSince.map { t - $0 >= 0.60 } ?? false) {
        usingPose = true
        handoffs += 1
        if let lastOutput { ramp = (t - 0.016, lastOutput - fresh) }
      }
    } else {
      if healthy == nil { healthy = t }
      if usingPose, let healthy, t - healthy >= 0.45 {
        usingPose = false
        pair = nil
        ramp = nil
      }
    }
    guard let fresh else {
      if primary == nil {
        if !recent {
          stale += 1
        } else if let rejected {
          declined += 1
          reasons[rejected.rawValue, default: 0] += 1
        } else {
          warming += 1
        }
      }
      if !usingPose { lastOutput = primary ?? lastOutput }
      return nil
    }
    let result: CGPoint
    if usingPose {
      var q = fresh
      if let transition = ramp {
        let fraction = min(1, max(0, (t - transition.time) / 0.20))
        q = q + transition.offset * (1 - fraction)
        if fraction >= 1 { ramp = nil }
      }
      if let primary, let healthy {
        let fraction = min(1, max(0, (t - healthy - 0.25) / 0.20))
        q = q + (primary - q) * fraction
      }
      result = q
    } else if let primary {
      if !pinned { pair = (t, last, primary, fresh) }
      lastOutput = primary
      return nil
    } else {
      // Short gaps use only relative movement from a newly observed pose.
      // Anchor the change to the last simultaneous primary point to avoid
      // jumping between the two different coordinate estimates.
      guard let pair, t - pair.time <= 0.20, last > pair.sample,
        (fresh - pair.pose).length < 48
      else {
        waiting += 1
        return nil
      }
      result = pair.primary + (fresh - pair.pose)
      bridged += 1
    }
    outputFromPose = true
    if primary == nil {
      recoveredFrames += 1
      if tracker.anchor == nil { earlyFrames += 1 }
    }
    let point = result.clipped(CGRect(origin: .zero, size: fit.size))
    lastOutput = point
    return point
  }
}
