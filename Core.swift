import CoreGraphics
import Foundation

extension CGPoint {
  static func + (a: Self, b: Self) -> Self { Self(x: a.x + b.x, y: a.y + b.y) }
  static func - (a: Self, b: Self) -> Self { Self(x: a.x - b.x, y: a.y - b.y) }
  static func * (a: Self, b: Double) -> Self { Self(x: a.x * b, y: a.y * b) }
  var length: Double { hypot(x, y) }
  func clipped(_ r: CGRect) -> Self {
    Self(x: min(r.maxX - 1, max(r.minX, x)), y: min(r.maxY - 1, max(r.minY, y)))
  }
}

struct Eye: Codable {
  let vector: [Double]
  let width: Double
}
struct Hand {
  let center: CGPoint
  let size: Double
  let pinch: Double
  let secondary: Double
  var middleVisible = true
}
struct Sample {
  var opening = 0.0
  var iris: Eye?
  var eye: Eye?
  var hand: Hand?
  var faceWidth = 0.0
  var palmWidth = 0.0
  var multiple = false  // more than one face, or ambiguous input in control mode
  var error: String?
  var multipleHands = false
  mutating func resolveHands(previewGaze: Bool) {
    guard multipleHands else { return }
    hand = nil
    palmWidth = 0
    if !previewGaze { multiple = true }
  }
}

func median(_ a: [Double]) -> Double { a.sorted()[a.count / 2] }
func typical(_ eyes: [Eye]) -> Eye {
  Eye(
    vector: eyes[0].vector.indices.map { i in median(eyes.map { $0.vector[i] }) },
    width: median(eyes.map { $0.width }))
}

// Standardize each feature, then fit two ridge regressions with a shared matrix.
struct Model: Codable {
  let width: Double
  let mean, scale: [Double]
  let weights: [[Double]]
  var error: Double?
  var worst: Double?
  var alignment: Alignment?
  var penalty: Double?
  var intercept: CGPoint?
  init(_ data: [(Eye, CGPoint)], regularization: Double = 0.65) {
    penalty = regularization
    let center = data.reduce(CGPoint.zero) { $0 + $1.1 } * (1 / Double(data.count))
    intercept = center
    width = median(data.map { $0.0.width })
    let n = data[0].0.vector.count
    let columns = (0..<n).map { i in data.map { $0.0.vector[i] } }
    let m = columns.map { $0.reduce(0, +) / Double(data.count) }
    mean = m
    let s = columns.enumerated().map { i, c in
      max(
        n == 8 ? [0.006, 0.006, 0.018, 0.018, 0.024, 0.024, 0.016, 0.08][i] : 0.002,
        sqrt(c.map { pow($0 - m[i], 2) }.reduce(0, +) / Double(c.count)))
    }
    scale = s
    var a = Array(repeating: Array(repeating: 0.0, count: n + 2), count: n)
    for (eye, p) in data {
      let x = (0..<n).map { (eye.vector[$0] - m[$0]) / s[$0] }
      let row = x + [p.x - center.x, p.y - center.y]
      for i in 0..<n { for j in row.indices { a[i][j] += x[i] * row[j] } }
    }
    for i in 0..<n { a[i][i] += regularization * (n == 8 && i >= 4 ? 3 : 1) }
    for i in 0..<n {
      let pivot = a[i][i]
      for j in i..<n + 2 { a[i][j] /= pivot }
      for k in 0..<n where k != i {
        let f = a[k][i]
        for j in i..<n + 2 { a[k][j] -= f * a[i][j] }
      }
    }
    weights = a.map { Array($0.suffix(2)) }
  }
  func predict(
    _ eye: Eye, preserveEdges: Bool = false, widthRange: ClosedRange<Double> = 0.78...1.25
  ) -> CGPoint? {
    guard widthRange.contains(eye.width / width), eye.vector.count == mean.count else {
      return nil
    }
    var p = intercept ?? CGPoint(x: 0.5, y: 0.5)
    for i in mean.indices {
      // A constant feature can change later without affecting the fitted estimate.
      if weights[i][0] == 0 && weights[i][1] == 0 { continue }
      let z = (eye.vector[i] - mean[i]) / scale[i]
      guard abs(z) < 6 else { return nil }
      p = p + CGPoint(x: weights[i][0], y: weights[i][1]) * z
    }
    guard (-0.35...1.35).contains(p.x), (-0.35...1.35).contains(p.y) else { return nil }
    if let alignment { return alignment.apply(p, clip: !preserveEdges) }
    if preserveEdges { return p }
    return CGPoint(x: min(1, max(0, p.x)), y: min(1, max(0, p.y)))
  }
}

enum Gesture { case left, right, down, up }
struct Pinch {
  var ready = false, dragging = false, right = false
  var start: Double?
  var opened: Double?
  // Freeze movement while the fingertips converge, before the click commits.
  var settling = false
  var seenAt: Double?
  var freeze: Bool { (settling || start != nil) && !dragging }
  mutating func update(_ hand: Hand?, _ t: Double, scale: Double = 1) -> Gesture? {
    guard let h = hand else {
      if !dragging, let seenAt, t - seenAt <= 0.095 { return nil }
      let release = dragging
      self = Pinch()
      return release ? .up : nil
    }
    if right && !h.middleVisible {
      self = Pinch()
      return nil
    }
    seenAt = t
    let index = h.pinch * scale
    settling = ready && (index < 0.44 || (h.pinch > 0.42 && h.secondary < 0.44))
    let open = index > 0.53 && (scale > 1 || h.secondary > 0.53)
    if let s = start {
      if (right ? h.secondary : index) > 0.49 {
        let action: Gesture? =
          dragging ? .up : (t - s >= 0.09 && t - s < 0.65 ? (right ? .right : .left) : nil)
        self = Pinch()
        return action
      }
      if !right && !dragging && t - s >= 0.5 {
        dragging = true
        return .down
      }
    } else if open {
      if opened == nil { opened = t }
      ready = t - (opened ?? t) >= 0.16
    } else {
      opened = nil
      if ready && min(index, h.secondary) < 0.29 {
        right = h.secondary < h.pinch && h.pinch > 0.42
        if right || index < 0.29 {
          start = t
          ready = false
        }
      }
    }
    return nil
  }
}

struct Motion {
  var anchor: CGPoint?
  var history = [CGPoint]()
  var size = 0.0
  mutating func delta(_ h: Hand, gain: Double) -> CGPoint {
    defer { size = h.size }
    guard let a = anchor, (0.67...1.5).contains(h.size / size), (h.center - a).length < h.size * 0.8
    else {
      history = [h.center]
      anchor = h.center
      return .zero
    }
    history.append(h.center)
    if history.count > 3 { history.removeFirst() }
    let center =
      history.count < 3
      ? h.center : CGPoint(x: median(history.map { $0.x }), y: median(history.map { $0.y }))
    let d = center - a
    let amount = d.length / h.size
    guard amount > 0.024 else { return .zero }
    let step = d * (min(0.88, 0.18 + amount * 3.5) * (1 - 0.024 / amount))
    anchor = a + step
    return step * (gain / h.size * min(1.4, 0.25 + amount * 3.6))
  }
}

func desktopPoint(_ point: CGPoint, bounds: [CGRect]) -> CGPoint {
  if bounds.contains(where: { $0.contains(point) }) { return point }
  return bounds.map { point.clipped($0) }.min { ($0 - point).length < ($1 - point).length } ?? point
}

struct Metrics {
  var start = 0.0, frames = 0, eyes = 0, hands = 0
  var delays = [Double]()
  mutating func add(_ t: Double, _ s: Sample, _ delay: Double) -> String? {
    if frames == 0 { start = t }
    frames += 1
    if !s.multiple && s.eye != nil { eyes += 1 }
    if !s.multiple && s.hand != nil { hands += 1 }
    delays.append(delay * 1000)
    guard t - start >= 3 else { return nil }
    defer { self = Metrics() }
    return
      "\(Int((Double(frames-1)/(t-start)).rounded())) fps · \(Int(median(delays))) ms processing · eyes \(eyes*100/frames)% · hand \(hands*100/frames)%"
  }
}

// Replay the same landmark stream at several gains without posting system events.
struct Trial {
  var origin: CGPoint
  var goal: CGPoint
  var trace = [Hand?]()
  func miss(_ gain: Double, _ bounds: CGRect) -> Double {
    var p = origin
    var m = Motion()
    for h in trace {
      if let h {
        p = (p + m.delta(h, gain: gain * bounds.width)).clipped(bounds)
      } else {
        m = Motion()
      }
    }
    return (p - goal).length
  }
}

// A separate axis scale and offset correct repeatable drift without refitting the eye model.
struct Alignment: Codable {
  var sx = 1.0, sy = 1.0, dx = 0.0, dy = 0.0
  init(_ pairs: [(CGPoint, CGPoint)]) {
    func fit(_ axis: KeyPath<CGPoint, CGFloat>) -> (Double, Double) {
      let x = pairs.map { $0.0[keyPath: axis] }
      let y = pairs.map { $0.1[keyPath: axis] }
      let mx = x.reduce(0, +) / Double(x.count)
      let my = y.reduce(0, +) / Double(y.count)
      var cross = 0.04
      var variance = 0.04
      for i in x.indices {
        cross += (x[i] - mx) * (y[i] - my)
        variance += pow(x[i] - mx, 2)
      }
      let slope = min(1.35, max(0.75, cross / variance))
      let shift = median(x.indices.map { y[$0] - 0.5 - slope * (x[$0] - 0.5) })
      return (slope, min(0.16, max(-0.16, shift)))
    }
    (sx, dx) = fit(\.x)
    (sy, dy) = fit(\.y)
  }
  func apply(_ p: CGPoint, clip: Bool = true) -> CGPoint {
    if !clip { return CGPoint(x: 0.5 + (p.x - 0.5) * sx + dx, y: 0.5 + (p.y - 0.5) * sy + dy) }
    return CGPoint(
      x: min(1, max(0, 0.5 + (p.x - 0.5) * sx + dx)), y: min(1, max(0, 0.5 + (p.y - 0.5) * sy + dy))
    )
  }
}

struct GazeFilter {
  var recent = [Eye]()
  var last = 0.0
  var value: CGPoint?
  mutating func update(_ eye: Eye?, _ model: Model?, _ t: Double) -> CGPoint? {
    if t - last > 0.18 { self = GazeFilter() }
    guard let eye, let model else { return nil }
    last = t
    recent.append(eye)
    if recent.count > 5 { recent.removeFirst() }
    guard recent.count >= 3, let p = model.predict(typical(recent)) else {
      value = nil
      return nil
    }
    if let old = value {
      let d = p - old
      let alpha = min(0.85, 0.13 + d.length * 4)
      value = old + d * alpha
    } else {
      value = p
    }
    return value
  }
}

extension Model {
  // Refit leaving out one fixation at a time. Never use validation targets for tuning.
  static func tuned(_ data: [(Eye, CGPoint)], size: CGSize) -> Model {
    var best = Double.infinity
    var chosen = 0.65
    for penalty in [0.08, 0.25, 0.65, 1.5, 3.0] {
      var distances = [Double]()
      for i in data.indices {
        var fold = data
        let (eye, expected) = fold.remove(at: i)
        let model = Model(fold, regularization: penalty)
        guard let predicted = model.predict(eye) else {
          distances.append(size.width)
          continue
        }
        let d = predicted - expected
        distances.append(hypot(d.x * size.width, d.y * size.height))
      }
      let score = median(distances) + distances.reduce(0, +) / Double(distances.count)
      if score < best {
        best = score
        chosen = penalty
      }
    }
    return Model(data, regularization: chosen)
  }
}
func shiftGaze(_ p: CGPoint, cm: Double, mm: Double) -> CGPoint {
  guard mm > 0 else { return p }
  return CGPoint(x: min(1, max(0, p.x + 10 * cm / mm)), y: p.y)
}

struct PairedFixation: Codable {
  let vision, iris, target: CGPoint
  let faceWidth: Double
}

struct Blend: Codable {
  var irisWeight: Double
  var verticalWeight: Double?
  var gain: CGPoint?
  var offset = CGPoint.zero
  init(vision: Model, iris: Model, size: CGSize) {
    let v = max(1, vision.error ?? 150)
    let i = max(1, iris.error ?? 150)
    // Include the linear mapping's sensitivity to independent feature jitter.
    func variance(_ model: Model) -> Double {
      model.weights.reduce(0.0) { total, row in
        total + pow(0.15 * size.width * row[0], 2) + pow(0.15 * size.height * row[1], 2)
      }
    }
    let a = v * v + variance(vision)
    let b = i * i + variance(iris)
    irisWeight = min(0.85, max(0.15, a / (a + b)))
  }
  func predict(_ v: CGPoint?, _ i: CGPoint?) -> CGPoint? {
    guard let v else { return i }
    guard let i else { return v }
    let d = i - v
    let p = CGPoint(
      x: (v.x + d.x * irisWeight) * (gain?.x ?? 1) + offset.x,
      y: (v.y + d.y * (verticalWeight ?? irisWeight)) * (gain?.y ?? 1) + offset.y)
    return CGPoint(x: min(1, max(0, p.x)), y: min(1, max(0, p.y)))
  }
  func errors(_ rows: [PairedFixation], _ size: CGSize) -> [Double] {
    rows.map { r in
      let d = predict(r.vision, r.iris)! - r.target
      return hypot(d.x * size.width, d.y * size.height)
    }
  }
  // Estimate one bounded affine map per axis. Select weights by leave-one-out error.
  func tuned(_ train: [PairedFixation], _ size: CGSize) -> Blend {
    guard train.count >= 5 else { return self }
    func axis(_ key: KeyPath<CGPoint, CGFloat>) -> (Double, Double, Double) {
      func middle(_ a: [Double]) -> Double {
        let sorted = a.sorted()
        return (sorted[(a.count - 1) / 2] + sorted[a.count / 2]) / 2
      }
      func combined(_ r: PairedFixation, _ w: Double) -> Double {
        Double(r.vision[keyPath: key]) * (1 - w) + Double(r.iris[keyPath: key]) * w
      }
      func fit(_ rows: [PairedFixation], _ weight: Double) -> (Double, Double) {
        let xs = rows.map { combined($0, weight) }
        let ys = rows.map { Double($0.target[keyPath: key]) }
        let mx = xs.reduce(0, +) / Double(xs.count)
        let my = ys.reduce(0, +) / Double(ys.count)
        var covariance = 0.05
        var variance = 0.05
        for j in xs.indices {
          covariance += (xs[j] - mx) * (ys[j] - my)
          variance += pow(xs[j] - mx, 2)
        }
        let slope = min(1.4, max(0.7, covariance / variance))
        let offset = middle(xs.indices.map { ys[$0] - slope * xs[$0] })
        return (slope, min(0.22, max(-0.22, offset)))
      }
      var best = Double.infinity
      var chosen = 0.5
      for weight in [0.05, 0.15, 0.3, 0.45, 0.6, 0.75, 0.9] {
        let e = train.indices.map { j -> Double in
          var fold = train
          let held = fold.remove(at: j)
          let (s, b) = fit(fold, weight)
          return abs(combined(held, weight) * s + b - Double(held.target[keyPath: key]))
        }
        let score = middle(e) + e.reduce(0, +) / Double(e.count)
        if score < best {
          best = score
          chosen = weight
        }
      }
      let (s, b) = fit(train, chosen)
      return (chosen, s, b)
    }
    let (wx, sx, bx) = axis(\.x)
    let (wy, sy, by) = axis(\.y)
    var output = self
    output.irisWeight = wx
    output.verticalWeight = wy
    output.gain = CGPoint(x: sx, y: sy)
    output.offset = CGPoint(x: bx, y: by)
    return output
  }
}
struct BlendRun: Codable {
  let visionData, irisData: Data
  let rows: [PairedFixation]
  let mix: Blend
  let summary: String
  let detail: String
  init(visionData: Data, irisData: Data, rows: [PairedFixation], base: Blend, size: CGSize) {
    self.visionData = visionData
    self.irisData = irisData
    self.rows = rows
    precondition(rows.count == 10)
    let validation = Array(rows.suffix(5))
    let trial = base.tuned(Array(rows.prefix(5)), size)
    let before = base.errors(validation, size)
    let after = trial.errors(validation, size)
    let keep = median(after) + 2 < median(before) && after.max()! <= before.max()!
    mix = keep ? trial : base
    let errors = keep ? after : before
    var v = base
    v.gain = nil
    v.verticalWeight = nil
    v.offset = .zero
    v.irisWeight = 0
    var i = v
    i.irisWeight = 1
    let ve = median(v.errors(validation, size))
    let ie = median(i.errors(validation, size))
    summary =
      "Median error · Vision \(Int(ve)) pt · Iris \(Int(ie)) pt · Combined \(Int(median(errors))) pt"
    detail =
      "Worst combined \(Int(errors.max()!)) pt · " + (keep ? "Tuning saved" : "Prior mix kept")
      + " · trial median \(Int(median(after))) pt"
  }
}
