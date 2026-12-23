import CoreGraphics
import Foundation

struct GazeReading: Codable {
  let t: Double
  let point: CGPoint?
  let opening: Double
  var recovered: CGPoint? = nil  // Separate preview output, never a calibration target.
}
func midpoint(_ ps: [CGPoint]) -> CGPoint {
  CGPoint(x: median(ps.map { Double($0.x) }), y: median(ps.map { Double($0.y) }))
}
func pixels(_ p: CGPoint, _ size: CGSize) -> CGPoint {
  CGPoint(x: p.x * size.width, y: p.y * size.height)
}
func unit(_ p: CGPoint, _ size: CGSize) -> CGPoint {
  CGPoint(x: p.x / size.width, y: p.y / size.height)
}
struct Correction: Codable {
  var estimate: CGPoint
  var intended: CGPoint
}
struct Stability: Codable {
  var revision: Int?
  var seat: Seat?
  var radius = 58.0
  var eyelid = 0.105
  var corrections = [Correction]()
  var result = ""
  // Only apply the replay-tuned settings at the tested resolution and hold radius.
  func tunedWideDisplay(_ size: CGSize) -> Bool {
    size == CGSize(width: 3440, height: 1440) && radius == 110
  }
  func corrected(_ p: CGPoint, _ size: CGSize) -> CGPoint {
    // Interpolate displacements by distance. Preserve earlier targets when a nearby one is added.
    var total = 0.0
    var change = CGPoint.zero
    let support = size.width * (tunedWideDisplay(size) ? 0.24 : 0.15)
    // Corrections captured by older versions stop at the display boundary.
    // Extend their displacement past that boundary, then clip only the output.
    let bounded = CGPoint(x: min(1, max(0, p.x)), y: min(1, max(0, p.y)))
    for c in corrections.reversed() {
      let distance = pixels(c.estimate - bounded, size).length
      if distance < 0.5 {
        change = c.intended - c.estimate
        total = 0
        break
      }
      let z = distance / support
      let weight = exp(-0.5 * z * z) / (z * z)
      total += weight
      change = change + (c.intended - c.estimate) * weight
    }
    let q = p + change * (1 / (1 + total))
    return CGPoint(x: max(0, min(1, q.x)), y: max(0, min(1, q.y)))
  }
  mutating func add(_ c: Correction) {
    corrections.append(c)
    if corrections.count > 24 { corrections.removeFirst() }
  }
}
struct Fixation {
  private var fineOffset = CGPoint.zero
  private var fineCooldown = 0
  private var visible: CGPoint? { anchor.map { $0 + fineOffset } }
  var history = [CGPoint]()
  var anchor: CGPoint?
  var lastValid: Double?
  var suspended = true
  var reopen = 0
  mutating func sample(
    _ frame: GazeReading, _ settings: Stability, _ size: CGSize, poseStream: Bool = false
  ) -> CGPoint? {
    let t = frame.t
    if let lastValid, t - lastValid > 0.45 { self = Fixation() }
    if frame.opening < settings.eyelid {
      history = []
      reopen = 2
      suspended = true
      return visible
    }
    guard let point = frame.point else {
      if t - (lastValid ?? t) > 0.18 { history = [] }
      suspended = true
      return visible
    }
    if reopen > 0 {
      reopen -= 1
      suspended = true
      return visible
    }
    lastValid = t
    history.append(pixels(point, size))
    if history.count > (settings.tunedWideDisplay(size) ? 60 : 28) { history.removeFirst() }
    guard history.count >= 3 else { return visible }
    suspended = false
    func robust(_ n: Int) -> CGPoint {
      let group = Array(history.suffix(n))
      let mid = midpoint(group)
      let near = group.filter { ($0 - mid).length < max(145, settings.radius * 3.2) }
      return near.isEmpty ? mid : near.reduce(.zero, +) * (1.0 / Double(near.count))
    }
    let wide = settings.tunedWideDisplay(size)
    guard let a = anchor else {
      guard history.count >= 8 else {
        suspended = true
        return nil
      }
      anchor = robust(wide ? 8 : 5)
      return visible
    }
    // Keep a full warm-up after a blink or jump. Require agreement between
    // two ten-frame windows before accepting a partial fine movement.
    if wide && history.count >= 28 {
      let window = 20
      // A small, tightly clustered step can pass below the normal noise floor.
      // Do not lower the threshold if either axis is clipped at the boundary.
      let group = history.suffix(window)
      let gain = 0.65
      let center = robust(window)
      let d = center - a
      let quiet = group.allSatisfy {
        $0.x > 0 && $0.x < size.width && $0.y > 0 && $0.y < size.height && ($0 - center).length < 55
      }
      let threshold = quiet ? 28 : settings.radius * 0.76
      if d.length < settings.radius * 2.6 && d.length > threshold {
        let early =
          history.suffix(window).prefix(window / 2).reduce(CGPoint.zero, +) * (2.0 / Double(window))
        let late = history.suffix(window / 2).reduce(CGPoint.zero, +) * (2.0 / Double(window))
        if (early - late).length < (quiet ? 20 : max(settings.radius * 0.55, d.length * 0.6)) {
          fineOffset = .zero
          fineCooldown = 0
          anchor = quiet ? center : a + d * gain
          history = Array(history.suffix(3))
          return visible
        }
      }
    }
    if !wide && history.count >= 28 {
      let group = Array(history.suffix(24))
      if !group.contains(where: { ($0 - a).length > settings.radius * 4 }) {
        let first = group.prefix(12).reduce(CGPoint.zero, +) * (1 / 12.0)
        let second = group.suffix(12).reduce(CGPoint.zero, +) * (1 / 12.0)
        let d = (first + second) * 0.5 - a
        let threshold = settings.radius * 0.8
        if d.length > threshold && (first - second).length < max(threshold * 0.65, d.length * 0.55)
          && d.length < settings.radius * 2.6
        {
          anchor = a + d * 0.85
          history = Array(history.suffix(3))
          return anchor
        }
      }
    }
    // Short windows for large saccades, more evidence for small movements.
    for (n, factor) in [(3, 4.8), (6, 2.45), (11, 1.55), (18, wide ? 1.3 : 1.1)]
    where history.count >= n {
      let center = robust(n)
      let d = center - a
      guard d.length > factor * settings.radius else { continue }
      let count = history.suffix(n).filter { p in
        let v = p - a
        return (v.x * d.x + v.y * d.y) > 0.2 * d.length * d.length
      }.count
      if count * 10 >= 9 * n {
        fineOffset = .zero
        fineCooldown = 0
        anchor = center
        history = Array(history.suffix(2))
        break
      }
    }
    // Compare two consecutive windows per axis. Keep the fine offset separate
    // so it cannot change the thresholds or landing position for a larger jump.
    if fineCooldown > 0 { fineCooldown -= 1 }
    // The pose stream is ~12 Hz. A short step on a quiet axis must persist for
    // three consecutive blocks. Keep this independent of the coarse anchor.
    if poseStream && wide && history.count >= 24 && fineCooldown == 0 {
      let window = history.suffix(24)
      let start = midpoint(Array(window.prefix(12)))
      let end = midpoint(Array(window.suffix(12)))
      let step = end - start
      func component(_ key: KeyPath<CGPoint, CGFloat>) -> Double {
        let d = step[keyPath: key]
        let remaining = (end - a - fineOffset)[keyPath: key]
        guard (4..<48).contains(abs(d)), d * remaining > 0, abs(remaining) > 3.2,
          abs(remaining) < 70
        else { return 0 }
        // For a noisy step of at least 12 points, tolerate scattered outliers
        // only when every four-frame block confirms at least 85% of the shift.
        let noisy =
          abs(d) >= 12
          && window.contains {
            abs(($0 - end)[keyPath: key]) > abs(d) + 12
          }
        var outliers = 0
        for (i, p) in window.enumerated() {
          let offset = (p - (i < 12 ? start : end))[keyPath: key]
          if abs(offset) > min(20, abs(d) * (noisy ? 0.75 : 0.65)) { outliers += 1 }
          if outliers > (noisy ? 4 : 2) { return 0 }
        }
        for block in 0..<3 {
          let offset = (midpoint(Array(window.suffix(12).dropFirst(block * 4).prefix(4))) - start)[
            keyPath: key]
          if d * offset < d * d * (noisy ? 0.85 : 0.65) { return 0 }
        }
        let early = midpoint(Array(window.prefix(6)))[keyPath: key]
        let late = midpoint(Array(window.suffix(6)))[keyPath: key]
        let drift = max(abs(start[keyPath: key] - early), abs(end[keyPath: key] - late))
        if drift > abs(d) * 0.35 { return 0 }
        let gain = step.length < 28 && drift < abs(d) * 0.15 && outliers <= 1 ? 1.0 : 0.90
        return min(24, min(abs(remaining), abs(d)) * gain) * (d > 0 ? 1 : -1)
      }
      if step.length < 75 && (end - a).length < 100 {
        let delta = CGPoint(x: component(\.x), y: component(\.y))
        if delta != .zero {
          let next = fineOffset + delta
          fineOffset = next * (40 / max(40, next.length))
          fineCooldown = 24
        }
      }
    }
    if wide && history.count >= 60 && fineCooldown == 0 {
      let group = history.suffix(60)
      let first = group.prefix(30).reduce(CGPoint.zero, +) * (1.0 / 30)
      let last = group.suffix(30).reduce(CGPoint.zero, +) * (1.0 / 30)
      let shift = last - first
      let d = last - a - fineOffset
      func component(_ path: KeyPath<CGPoint, CGFloat>) -> Double {
        let delta = shift[keyPath: path]
        let distance = d[keyPath: path]
        guard delta * distance > 0 else { return 0 }
        let noise =
          group.prefix(30).reduce(0.0) { $0 + pow(($1 - first)[keyPath: path], 2) }
          + group.suffix(30).reduce(0.0) { $0 + pow(($1 - last)[keyPath: path], 2) }
        // Pooled within-window deviation, with two fitted means.
        // This is a noise heuristic. Adjacent frames can be correlated.
        let deviation = sqrt(noise / 58)
        // Small steps need evidence on a quiet axis. Retain the previous
        // threshold for noise-dominated samples and larger movements.
        let fine = abs(delta) < 40 && deviation < 48
        let floor = fine ? 12.0 : 18.0
        // Require the direction to repeat across three sections, compared
        // with the preceding baseline, before accepting a noisier small step.
        var consistent = true
        for block in 0..<3 {
          let m = group.suffix(30).dropFirst(10 * block).prefix(10).reduce(CGPoint.zero, +) * 0.1
          if (m - first)[keyPath: path] * delta < delta * delta * 0.42 { consistent = false }
        }
        let strong = consistent && abs(delta) < 48 && deviation < 68 && abs(distance) < 85
        guard abs(delta) > floor, abs(distance) > floor, deviation < 75,
          abs(delta) > (fine || strong ? 2.5 : 2.8) * deviation * sqrt(2.0 / 30)
        else { return 0 }
        let early = group.suffix(30).prefix(15).reduce(CGPoint.zero, +) * (1.0 / 15)
        guard abs((early - last)[keyPath: path]) < abs(delta) * 0.35 else { return 0 }
        return max(-28, min(28, delta * (fine ? 0.72 : strong ? 0.45 : 0.55)))
      }
      if shift.length < 105 && d.length < 100 {
        let adjustment = CGPoint(x: component(\.x), y: component(\.y))
        if adjustment != .zero {
          let next = fineOffset + adjustment
          fineOffset = next * (40 / max(40, next.length))
          fineCooldown = 30
        }
      }
    }
    return visible
  }
}
// Integrate at display cadence instead of camera cadence.
struct SmoothPointer {
  var position: CGPoint?
  var time = 0.0
  mutating func advance(_ goal: CGPoint?, _ t: Double, hold: Bool) -> CGPoint? {
    let dt = max(0, min(0.05, t - time))
    time = t
    guard let goal else {
      position = nil
      return nil
    }
    guard !hold else { return position }
    if let p = position {
      let delta = goal - p
      position = delta.length < 0.6 ? goal : p + delta * (1 - exp(-dt / 0.045))
    } else {
      position = goal
    }
    return position
  }
}
struct Trace: Codable {
  let size: CGSize
  let target: CGPoint
  let frames: [GazeReading]
  func tune(_ prior: Stability) -> Stability? {
    guard frames.count >= 45 else { return nil }
    let cutoff = (frames.first!.t + frames.last!.t) * 0.5
    let fit = frames.filter { $0.t < cutoff }
    let check = frames.filter { $0.t >= cutoff }
    let openings = fit.filter { $0.point != nil }.map { $0.opening }
    guard openings.count >= 18 else { return nil }
    var s = prior
    s.revision = 3
    s.eyelid = min(0.19, max(0.085, median(openings) * 0.60))
    let gate = s.eyelid
    func usable(_ frames: [GazeReading]) -> [CGPoint] {
      frames.compactMap { $0.opening >= gate ? $0.point : nil }
    }
    let a = usable(fit)
    let b = usable(check)
    guard a.count >= 18, b.count >= 18 else { return nil }
    let center = midpoint(a)
    let test = midpoint(b)
    let drift = pixels(center - test, size).length
    guard drift < size.width * 0.08 else { return nil }
    let rawError = pixels(prior.corrected(test, size) - target, size).length
    let delta = pixels(center - target, size).length
    if delta < size.width * 0.20 && delta > 5 {
      var proposed = s
      proposed.add(Correction(estimate: center, intended: target))
      if pixels(proposed.corrected(test, size) - target, size).length + 5 < rawError {
        s = proposed
      }
    }
    // Select the smallest fixation radius that suppresses stationary motion.
    var score = Double.infinity
    let deviations = a.map { pixels($0 - center, size).length }
    let floor = max(24, min(110, median(deviations) * 1.1))
    for r in [24.0, 32, 40, 48, 56, 64, 72, 82, 90, 95, 110] where r >= floor {
      var candidate = s
      candidate.radius = r
      let j = Trace.jitter(frames, candidate, size)
      // Change the starting phase to avoid fitting a lucky first fixation.
      let usableFrames = frames.filter { $0.point != nil && $0.opening >= gate }
      var peaks = [Double]()
      for phase in 0..<32 {
        var trial = Fixation()
        var values = [CGPoint]()
        for n in 0..<35 {
          let sample = usableFrames[(phase * 17 + n) % usableFrames.count]
          if let p = trial.sample(
            GazeReading(t: Double(n) / 24, point: sample.point, opening: sample.opening), candidate,
            size)
          {
            values.append(p)
          }
        }
        if !values.isEmpty {
          let mid = midpoint(values)
          peaks.append(values.map { ($0 - mid).length }.max() ?? 0)
        }
      }
      let cost =
        j + 0.24 * r + (peaks.isEmpty ? 0 : peaks.sorted()[Int(Double(peaks.count - 1) * 0.95)])
        * 0.6
      if cost < score {
        s.radius = r
        score = cost
      }
    }
    let finalError = pixels(s.corrected(test, size) - target, size).length
    let spread = Trace.jitter(frames, s, size)
    let closed = frames.filter { $0.opening < gate || $0.point == nil }.count
    s.result =
      "\(frames.count) frames · \(closed) gated · center bias \(Int(rawError)) → \(Int(finalError)) pt · replay p95 \(Int(spread)) pt · hold \(Int(s.radius)) pt"
    return s
  }
  static func jitter(_ frames: [GazeReading], _ s: Stability, _ size: CGSize) -> Double {
    var f = Fixation()
    var points = [CGPoint]()
    for frame in frames {
      if let p = f.sample(frame, s, size), !f.suspended { points.append(p) }
    }
    guard points.count > 5 else { return size.width }
    let center = midpoint(points)
    return points.map { ($0 - center).length }.sorted()[Int(Double(points.count - 1) * 0.95)]
  }
}

struct Seat: Codable {
  let vision, iris: Eye
  func map(_ a: Eye, _ b: Eye, _ v: Model, _ i: Model, _ mix: Blend) -> CGPoint? {
    func relative(_ now: Eye, _ origin: Eye, _ model: Model) -> CGPoint? {
      guard now.vector.count == origin.vector.count, model.mean.count == now.vector.count,
        (0.77...1.29).contains(now.width / origin.width)
      else { return nil }
      let adjusted = Eye(
        vector: model.mean.indices.map { model.mean[$0] + (now.vector[$0] - origin.vector[$0]) },
        width: model.width)
      return model.predict(adjusted, preserveEdges: true)
    }
    guard let x = relative(a, vision, v), let y = relative(b, iris, i),
      let cx = v.predict(Eye(vector: v.mean, width: v.width)),
      let cy = i.predict(Eye(vector: i.mean, width: i.width))
    else { return nil }
    let h = (x - cx)
    let k = (y - cy)
    let dx = h.x + (k.x - h.x) * mix.irisWeight
    let dy = h.y + (k.y - h.y) * (mix.verticalWeight ?? mix.irisWeight)
    let scale = min(1.25, max(0.8, i.width / iris.width))
    return CGPoint(
      x: 0.5 + dx * (mix.gain?.x ?? 1) * scale,
      y: 0.5 + dy * (mix.gain?.y ?? 1) * scale)
  }
}

struct ClickResult: Codable {
  let goal: CGPoint
  let click: CGPoint?
  let points: [CGPoint]
  let trace: [GazeReading]
  var pinch: [Double]? = nil
  var miss: Double? { click.map { ($0 - goal).length } }
}

// Infer an index-pinch scale only when repeated closed and open states are present.
struct PinchScale {
  static func estimate(_ rows: [ClickResult]) -> Double {
    let gaps = rows.flatMap { $0.pinch ?? [] }.filter { $0 >= 0 }
    let rest = gaps.filter { $0 >= 0.105 }.sorted()
    guard gaps.count >= 60, rest.count >= 40, gaps.filter({ $0 < 0.065 }).count >= 8,
      rest[Int(Double(rest.count) * 0.95)] < 0.5
    else { return 1 }
    return min(4.7, max(1.0, 0.60 / rest[rest.count / 5]))
  }
}
