import Foundation

@main struct ScreenBench {
  static func main() throws {
    let prefs = UserDefaults.standard.persistentDomain(forName: "local.reachpointer.mac") ?? [:]
    let keys = prefs.keys.filter {
      $0.hasPrefix("fusion1-") && $0.contains("3440") && $0.hasSuffix("-steady2-clicks")
    }
    guard keys.count == 1, let key = keys.first else { fatalError("Expected one LG recording") }
    let k = String(key.dropLast(7))
    func read<T: Decodable>(_ suffix: String) throws -> T {
      try JSONDecoder().decode(T.self, from: prefs[k + suffix] as? Data ?? Data())
    }
    var s: Stability = try read("")
    if let index = CommandLine.arguments.firstIndex(of: "--recovery") {
      let activeGate = s.eyelid
      let args = CommandLine.arguments
      guard args.count > index + 2, let weight = Double(args[index + 1]), (0...1).contains(weight),
        let radius = Double(args[index + 2]), (24...110).contains(radius)
      else {
        print("Usage: --recovery WEIGHT HOLD where weight is 0...1 and hold is 24...110")
        return
      }
      let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
        "Library/Application Support/Reach Pointer/Recovery/LG-24.json")
      s = try JSONDecoder().decode(Stability.self, from: Data(contentsOf: url))
      guard s.corrections.count == 24 else {
        print("Expected 24 recovered points")
        return
      }
      s.radius = radius
      if CommandLine.arguments.contains("--same-gate") { s.eyelid = activeGate }
      if weight == 0 {
        s.corrections = []
      } else {
        s.corrections = s.corrections.map {
          Correction(
            estimate: $0.estimate, intended: $0.estimate + ($0.intended - $0.estimate) * weight)
        }
      }
    }
    if CommandLine.arguments.contains("--unadjusted") { s.corrections = [] }
    let trace: Trace = try read("-replay")
    let size = trace.size
    let runs: [[ClickResult]] = try ["-clicks", "-previousQuick", "-quick"].map { try read($0) }
    // Test a gentler interpolation between anchors without changing the live map.
    let smooth = CommandLine.arguments.contains("--soft-edges")
    func replayPoint(_ p: CGPoint) -> CGPoint {
      let u = unit(p, size)
      guard smooth, s.tunedWideDisplay(size), s.corrections.count >= 2 else {
        return pixels(s.corrected(u, size), size)
      }
      func clamp(_ q: CGPoint) -> CGPoint {
        CGPoint(x: max(0, min(size.width, q.x)), y: max(0, min(size.height, q.y)))
      }
      let bounded = clamp(p)
      var strength = 0.0
      var total = 0.0
      var displacement = CGPoint.zero
      for c in s.corrections.reversed() {
        let d = (bounded - pixels(c.estimate, size)).length
        let shift = pixels(c.intended - c.estimate, size)
        if d < 0.5 { return clamp(p + shift) }
        let z = d / (0.24 * size.width)
        let weight = exp(-0.5 * z * z) / z
        strength += weight / z
        total += weight
        displacement = displacement + shift * weight
      }
      guard total > 0 else { return bounded }
      return clamp(p + displacement * (strength / (1 + strength) / total))
    }
    if s.corrections.count >= 2 {
      for step in [8.0, 32.0, 47.0] {
        var lengths = [Double]()
        var turned = 0
        for y in stride(from: 0.0, through: size.height - step, by: 16.0) {
          for x in stride(from: 0.0, through: size.width - step, by: 16.0) {
            let p = CGPoint(x: x, y: y)
            let start = replayPoint(p)
            for d in [CGPoint(x: step, y: 0), CGPoint(x: 0, y: step)] {
              let response = replayPoint(p + d) - start
              lengths.append(response.length)
              if response.x * d.x + response.y * d.y <= 0 { turned += 1 }
            }
          }
        }
        print(
          "Static mapping", step, "maximum movement", lengths.max() ?? 0, "stalled/reversed",
          turned, "of", lengths.count)
      }
    }
    func stats(_ a: [Double]) -> String {
      guard !a.isEmpty else { return "unavailable" }
      let b = a.sorted()
      return "\(Int((b[b.count/2]+b[(b.count-1)/2])/2))/\(Int(b[Int(Double(b.count-1)*0.95)]))"
    }
    for rows in runs {
      var f = Fixation()
      var start = 0.0
      var errors = [Double]()
      var spread = [Double]()
      var finals = [Double]()
      for row in rows {
        var tail = [CGPoint]()
        var visible: CGPoint?
        for frame in row.trace {
          let r = GazeReading(t: start + frame.t, point: frame.point, opening: frame.opening)
          if let p = f.sample(r, s, size), !f.suspended {
            visible = replayPoint(p)
            guard frame.t >= row.trace.last!.t * 0.5 else { continue }
            tail.append(visible!)
          }
        }
        start += row.trace.last!.t
        guard let end = visible else {
          print("missing")
          continue
        }
        guard !tail.isEmpty else {
          print("no late gaze, omitted")
          continue
        }
        let mid = midpoint(tail)
        errors.append((mid - row.goal).length)
        finals.append((end - row.goal).length)
        spread += tail.map { ($0 - mid).length }
      }
      print(
        "scored", errors.count, "of", rows.count, "late", stats(errors), "end", stats(finals),
        "spread", stats(spread), "per ring",
        finals.map(Int.init))
    }
    let valid = trace.frames.filter { $0.opening >= s.eyelid }.compactMap { $0.point }
    let c = midpoint(valid)
    let centerNoise = valid.map { pixels($0 - c, size) }
    let cutoff = CommandLine.arguments.contains("--stress") ? 1.25 : 2.0
    let source = CommandLine.arguments.contains("--quick-noise") ? runs[1] : runs[0]
    let localNoise = source.compactMap { row -> [CGPoint]? in
      let points = row.trace.filter { $0.t > cutoff && $0.opening >= s.eyelid }.compactMap {
        $0.point
      }
      guard points.count >= 32 else { return nil }
      if CommandLine.arguments.contains("--interior"),
        points.contains(where: { $0.x <= 0 || $0.x >= 1 || $0.y <= 0 || $0.y >= 1 })
      {
        return nil
      }
      let center = midpoint(points)
      return points.map { pixels($0 - center, size) }
    }
    let regional =
      CommandLine.arguments.contains("--regional")
      || CommandLine.arguments.contains("--quick-noise")
    precondition(!centerNoise.isEmpty && !localNoise.isEmpty)
    print("Noise sources", regional ? localNoise.count : 1, "median/p95 in points")
    var drifts = [Double]()
    for noise in (regional ? localNoise : [centerNoise]) {
      for phase in 0..<20 {
        var tracker = Fixation()
        var start: CGPoint?
        var peak = 0.0
        for frame in 0..<240 {
          let raw = pixels(c, size) + noise[(phase * 7 + frame) % noise.count]
          let sample = GazeReading(t: Double(frame) / 24, point: unit(raw, size), opening: 0.3)
          if let p = tracker.sample(sample, s, size), frame >= 29 {
            let q = replayPoint(p)
            if start == nil { start = q }
            peak = max(peak, (q - start!).length)
          }
        }
        drifts.append(peak)
      }
    }
    print(
      "Long hold peak", stats(drifts), "moved", drifts.filter { $0 > 1 }.count, "of", drifts.count)
    var origins = s.corrections.map { pixels($0.estimate, size) }
    if CommandLine.arguments.contains("--grid") {
      origins = (0..<24).map { i in
        CGPoint(
          x: (Double(i % 6) + 0.5) * size.width / 6, y: (Double(i / 6) + 0.5) * size.height / 4)
      }
    }
    if CommandLine.arguments.contains("--clicks") {
      let profile: PassiveProfile = try read("-passive-v1")
      origins = (profile.rows + profile.checks).filter { $0.referenceOnly != true }.map {
        $0.baseline
      }
    }
    guard !origins.isEmpty else {
      print("No origins available. Use --grid for 24 positions.")
      return
    }
    let count = origins.count * max(10, 240 / origins.count)
    print("Origins", origins.count, "trials per step", count)
    for step in [0, 5, 7, 9, 16, 24, 32, 40, 47, 48, 64, 80, 100, 140, 300, 700] {
      var misses = [Double]()
      var travel = [Double]()
      var response = [Double]()
      for seed in 0..<count {
        let noise = regional ? localNoise[seed % localNoise.count] : centerNoise
        let origin = origins[seed % origins.count]
        let angle =
          Double(seed / origins.count) * 2 * Double.pi / Double(count / origins.count)
          + (CommandLine.arguments.contains("--rotate") ? 0.314 : 0)
        let delta = CGPoint(x: cos(angle), y: sin(angle)) * Double(step)
        let base = origin
        var f = Fixation()
        var first = CGPoint.zero
        var peak = 0.0
        for n in 0..<72 {
          let raw =
            base
            + noise[
              (seed * 17 + n + (CommandLine.arguments.contains("--rotate") ? 11 : 0)) % noise.count]
            + (n < 30 ? .zero : delta)
          let frame = GazeReading(t: Double(n) / 24, point: unit(raw, size), opening: 0.3)
          guard let p = f.sample(frame, s, size) else { continue }
          let q = replayPoint(p)
          if n == 29 { first = q }
          if n >= 30 { peak = max(peak, (q - first).length) }
          if n == 55 || n == 71 {
            let d = q - first
            if n == 55 {
              response.append((d - delta).length)
            } else {
              misses.append((d - delta).length)
            }
          }
        }
        travel.append(peak)
      }
      print(
        step, "relative miss 1.08s", stats(response), "1.75s", stats(misses), "peak", stats(travel),
        "moved", travel.filter { $0 > 1 }.count, "closer by 20%",
        misses.filter { $0 < Double(step) * 0.8 }.count, "mean",
        Int(misses.reduce(0, +) / Double(misses.count)))
    }
  }
}
