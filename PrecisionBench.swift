import Foundation

@main struct Bench {
  static func main() throws {
    let prefs = UserDefaults.standard.persistentDomain(forName: "local.reachpointer.mac")!
    guard
      let k = prefs.keys.first(where: {
        $0.hasPrefix("fusion1-") && $0.contains("3440") && $0.hasSuffix("-steady2")
      }), let bytes = prefs[k] as? Data, let data = prefs[k + "-replay"] as? Data
    else { return }
    let s = try JSONDecoder().decode(Stability.self, from: bytes)
    let trace = try JSONDecoder().decode(Trace.self, from: data)
    let size = trace.size
    let valid = trace.frames.filter { $0.opening >= s.eyelid }.compactMap { $0.point }
    let c = midpoint(valid)
    let noise = valid.map { pixels($0 - c, size) }
    for step in [0, 48, 80, 100, 140, 300] {
      var misses = [Double]()
      var travel = [Double]()
      var base = [Double]()
      var clicks = 0
      for seed in 0..<240 {
        let correction = s.corrections[seed % s.corrections.count]
        let dir = Double(seed / 24) * Double.pi / 5
        let delta = CGPoint(x: cos(dir), y: sin(dir)) * Double(step)
        let start = pixels(correction.estimate, size)
        let goal = (pixels(correction.intended, size) + delta).clipped(
          CGRect(origin: .zero, size: size))
        var f = Fixation()
        var pinch = Pinch()
        var first = CGPoint.zero
        var prev = CGPoint.zero
        var maxMove = 0.0
        for frame in 0..<65 {
          let position =
            start + noise[(seed * 17 + frame) % noise.count] + (frame < 30 ? .zero : delta)
          let t = Double(frame) / 24
          let h = Hand(
            center: .zero, size: 180, pinch: (56..<62).contains(frame) ? 0.1 : 1, secondary: 1)
          let action = pinch.update(h, t)
          guard
            let a = f.sample(GazeReading(t: t, point: unit(position, size), opening: 0.28), s, size)
          else { continue }
          let q = pixels(s.corrected(unit(a, size), size), size)
          if !pinch.freeze && action == nil { prev = q }
          if frame == 29 {
            first = prev
            base.append((first - goal).length)
          }
          if frame >= 30 { maxMove = max(maxMove, (prev - first).length) }
          if action == .left {
            misses.append((prev - goal).length)
            clicks += 1
          }
        }
        travel.append(maxMove)
      }
      print(
        "step", step, "clicks", clicks, "hold miss", Int(median(base)), "click miss",
        Int(median(misses)), "in 42pt", misses.filter { $0 <= 42 }.count, "travel p95",
        Int(travel.sorted()[227]))
    }
  }
}
