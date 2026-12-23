import Foundation

@main struct Replay {
  static func main() throws {
    let prefs = UserDefaults.standard.persistentDomain(forName: "local.reachpointer.mac") ?? [:]
    guard
      let key = prefs.keys.first(where: {
        $0.hasPrefix("fusion1-") && $0.contains("3440") && $0.hasSuffix("-steady2")
      }), let data = prefs[key + "-quick"] as? Data, let bytes = prefs[key] as? Data
    else { return }
    let rows = try JSONDecoder().decode([ClickResult].self, from: data)
    let profile = try JSONDecoder().decode(Stability.self, from: bytes)
    let scale = prefs[key + "-pinchScale"] as? Double ?? PinchScale.estimate(rows)
    print("Custom scale", scale)
    for factor in [1, scale] {
      var fix = Fixation()
      var start = 0.0
      for row in rows {
        var gesture = Pinch()
        var actions = [String]()
        for (frame, gap) in zip(row.trace, row.pinch ?? []) {
          let t = start + frame.t
          let reading = GazeReading(t: t, point: frame.point, opening: frame.opening)
          let p = fix.sample(reading, profile, CGSize(width: 3440, height: 1440))
          if fix.suspended || p == nil {
            gesture = Pinch()
            continue
          }
          let hand =
            gap < 0
            ? nil : Hand(center: .zero, size: 1, pinch: gap, secondary: 1, middleVisible: false)
          if let action = gesture.update(hand, t, scale: factor) {
            actions.append("\(action) at \(String(format:"%.2f",frame.t))")
          }
        }
        start += row.trace.last?.t ?? 0
        print(factor, actions)
      }
    }
  }
}
