import Foundation

@main struct Replay {
  static func main() throws {
    let prefs = UserDefaults.standard.persistentDomain(forName: "local.reachpointer.mac") ?? [:]
    guard
      let k = prefs.keys.first(where: {
        $0.hasPrefix("fusion1-") && $0.contains("3440") && $0.hasSuffix("-steady2")
      }), let bytes = prefs[k] as? Data,
      let data = prefs[k + (CommandLine.arguments.contains("--quick") ? "-quick" : "-clicks")]
        as? Data
    else {
      print("No finished run")
      return
    }
    let s = try JSONDecoder().decode(Stability.self, from: bytes)
    let results = try JSONDecoder().decode([ClickResult].self, from: data)
    let size = CGSize(width: 3440, height: 1440)
    var rendered = [Double]()
    var errors = [Double]()
    var traceErrors = [Double]()
    var f = Fixation()
    var time = 0.0
    for (i, r) in results.enumerated() {
      var estimates = [CGPoint]()
      for frame in r.trace {
        let x = GazeReading(t: frame.t + time, point: frame.point, opening: frame.opening)
        if let point = f.sample(x, s, size), !f.suspended && x.t - time > 0.6 {
          estimates.append(pixels(s.corrected(unit(point, size), size), size))
        }
      }
      time += r.trace.last?.t ?? 0
      let e = r.click.map { ($0 - r.goal) }
      if let last = r.points.last { rendered.append((last - r.goal).length) }
      let p = estimates.last.map { $0 - r.goal }
      if let pinch = r.pinch {
        let hand = pinch.filter { $0 >= 0 }
        print("Hand frames", hand.count, "pinch range", hand.min() ?? -1, hand.max() ?? -1)
      }
      let raw = r.trace.compactMap { $0.point }.count
      if let e { errors.append(e.length) }
      if let p { traceErrors.append(p.length) }
      print(
        i + 1, "goal", Int(r.goal.x), Int(r.goal.y), "frames", raw, "/", r.trace.count,
        "click dx dy", e.map { "\(Int($0.x)),\(Int($0.y))" } ?? "none", "final gaze dx dy",
        p.map { "\(Int($0.x)),\(Int($0.y))" } ?? "none")
    }
    func middle(_ values: [Double]) -> Double {
      let sorted = values.sorted()
      return (sorted[sorted.count / 2] + sorted[(sorted.count - 1) / 2]) / 2
    }
    if !rendered.isEmpty {
      print("Last displayed positions", rendered.count, "within ring", rendered.filter { $0 <= 42 }.count,
            "median", middle(rendered))
    }
    if !errors.isEmpty {
      print(
        "Clicks", errors.count, "hits", errors.filter { $0 <= 42 }.count, "median", middle(errors),
        "worst", errors.max()!)
    }
    if !traceErrors.isEmpty {
      print(
        "Last filtered positions", traceErrors.count, "median",
        middle(traceErrors))
    }
  }
}
