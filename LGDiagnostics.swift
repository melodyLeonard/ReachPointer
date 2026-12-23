import Foundation

// Aggregate-only replay. No changes to either the calibration or pending checks.
@main struct LGDiagnostics {
  static let size = CGSize(width: 3440, height: 1440)
  static func main() throws {
    let prefs = UserDefaults.standard.persistentDomain(forName: "local.reachpointer.mac") ?? [:]
    let keys = prefs.keys.filter {
      $0.hasPrefix("fusion1-") && $0.contains("3440") && $0.hasSuffix("-steady2")
    }
    guard keys.count == 1, let key = keys.first else { return }
    func load<T: Decodable>(_ k: String) throws -> T {
      try JSONDecoder().decode(T.self, from: prefs[k] as? Data ?? Data())
    }
    let s: Stability = try load(key)
    let iris: Model = try load(
      "iris2-" + key.dropFirst("fusion1-".count).dropLast("-steady2".count))
    let profile: PassiveProfile = try load(key + "-passive-v1")
    let rings: [ClickResult] = try load(key + "-clicks")
    let late = rings.map { $0.trace.filter { $0.t > 1 && $0.opening >= s.eyelid } }
    let available = late.map { $0.compactMap { $0.point }.count }
    print(
      "After 1s, eyes open", late.flatMap { $0 }.count, "mapped", available.reduce(0, +),
      "per ring", available)
    let rows = profile.rows
    guard rows.count >= 24, profile.fittedCount <= rows.count, iris.mean.count == 8,
      rows.allSatisfy({ $0.features.vector.count == 42 })
    else { return }
    func cell(_ r: GazeExample) -> Int { Int(r.target.x / 860) + 4 * Int(r.target.y / 480) }
    func avg(_ values: [Double]) -> Double { values.reduce(0, +) / Double(values.count) }
    func features(_ row: GazeExample, _ mode: Int) -> Eye {
      let v = row.features.vector
      let x: [Double]
      switch mode {
      case 0: x = Array(v.prefix(34))
      case 1: x = Array(v.suffix(8))
      case 2: x = v
      case 3: x = Array(v.prefix(2)) + Array(v.suffix(8))
      default: x = Array(v.prefix(2))
      }
      return Eye(vector: x, width: row.features.width)
    }
    for group in [
      Array(rows.prefix(profile.fittedCount)), Array(rows.dropFirst(profile.fittedCount)),
    ] where !group.isEmpty {
      var dy = [Double]()
      var head = [Double]()
      var rejected = 0
      var beyond = 0
      for r in group {
        let eye = features(r, 1)
        let y = iris.mean.indices.map {
          (eye.vector[$0] - iris.mean[$0]) / iris.scale[$0] * iris.weights[$0][1] * size.height
        }
        let projected = y.reduce(0, +) + (iris.intercept?.y ?? 0.5) * size.height
        if iris.predict(eye) == nil { rejected += 1 }
        if projected < 0 { beyond += 1 }
        dy.append(projected - r.target.y)
        head.append(y[5])
      }
      print(
        "Rows", group.count, "iris rejected", rejected, "above top before gates", beyond,
        "median Y residual", Int(median(dy)), "head height contribution", Int(median(head)))
    }
    // Hold out entire target regions, and separately test transfer from the
    // frozen rows to the rolling buffer. Abstentions cost the screen diagonal.
    let regions = Set(rows.map(cell)).sorted()
    guard regions.count >= 4 else { return }
    let pending = Array(rows.dropFirst(profile.fittedCount))
    let training = Array(rows.prefix(profile.fittedCount))
    guard training.count >= 24 else { return }
    // Does a second estimate agree with the direction of a proposed offset?
    // A click with no baseline cannot establish whether an offset would help.
    if let pose = PoseFit(training, size) {
      func score(_ label: String, _ data: [GazeExample], _ fit: PoseFit) {
        let errors = data.compactMap { r in fit.predict(r.features).map { ($0 - r.target).length } }
        print(
          label, errors.count, "of", data.count, "mean", errors.isEmpty ? -1 : Int(avg(errors)),
          "max", Int(errors.max() ?? -1))
      }
      let sorted = rows.sorted { $0.features.width < $1.features.width }
      let cut = rows.count / 5
      if let nearFit = PoseFit(Array(sorted.dropFirst(cut)), size) {
        let distant = Array(sorted.prefix(cut))
        score("Farthest fifth", distant, nearFit)
        score(
          "Outside old scale gate",
          distant.filter { $0.features.width < 0.78 * nearFit.joint.width }, nearFit)
      }
      // Translate only camera coordinates. This isolates sensitivity to framing,
      // not changes in posture or gaze. Never enter these probes into the profile.
      let translated = pending.map { r -> GazeExample in
        var v = r.features.vector
        v[38] = 0.74
        v[39] = 0.78
        return GazeExample(
          features: Eye(vector: v, width: r.features.width), baseline: r.baseline, target: r.target)
      }
      score("Translated pending", translated, pose)
      score("Pose pending", pending, pose)
      score("Pose new checks", profile.checks, pose)
      var regional = [Double]()
      var count = 0
      for region in regions {
        let train = rows.filter { cell($0) != region }
        guard let fit = PoseFit(train, size) else { continue }
        count += 1
        for row in rows where cell(row) == region {
          if let p = fit.predict(row.features) { regional.append((p - row.target).length) }
        }
      }
      print(
        "Pose held out", count, "regions, accepted", regional.count, "of", rows.count, "mean",
        regional.isEmpty ? -1 : Int(avg(regional)))
    }
    for mode in [-1, 2, 3] {
      var means = [Double]()
      var wins = 0
      var losses = 0
      var abstain = 0
      var worst = 0.0
      for id in regions {
        let train = rows.filter { cell($0) != id }
        let fit = DifferentialFit(train, size, moves: profile.moves ?? [])
        let model = Model(
          train.map { (features($0, mode), unit($0.target, size)) },
          regularization: mode == 3 ? 3 : 12)
        var changes = [Double]()
        for r in rows where cell(r) == id && r.referenceOnly != true {
          var delta = fit.offset(r.features, r.baseline) ?? .zero
          if mode >= 0 {
            let other =
              model.predict(features(r, mode)).map { pixels($0, size) - r.baseline } ?? .zero
            let dot = delta.x * other.x + delta.y * other.y
            if dot <= 0.5 * delta.length * other.length { delta = .zero }
          }
          let change = (r.baseline + delta - r.target).length - (r.baseline - r.target).length
          if change < 0 { wins += 1 } else if change > 0 { losses += 1 } else { abstain += 1 }
          worst = max(worst, change)
          changes.append(change)
        }
        if !changes.isEmpty { means.append(avg(changes)) }
      }
      if !means.isEmpty {
        print(
          "Correction gate", mode, "mean change", avg(means), "wins", wins, "losses", losses,
          "unchanged", abstain, "worst increase", worst)
      }
    }
    for mode in 0...4 {
      for ridge in [3.0, 12, 36, 108] {
        func evaluate(_ train: [GazeExample], _ test: [GazeExample]) -> (Double, Int) {
          let model = Model(
            train.map { (features($0, mode), unit($0.target, size)) }, regularization: ridge)
          var errors = [Double]()
          var failed = 0
          for r in test {
            if let p = model.predict(features(r, mode)) {
              errors.append((pixels(p, size) - r.target).length)
            } else {
              failed += 1
              errors.append(hypot(size.width, size.height))
            }
          }
          return (avg(errors), failed)
        }
        let scores = regions.map { id in
          evaluate(rows.filter { cell($0) != id }, rows.filter { cell($0) == id })
        }
        var summary =
          "\(["GazeTR","iris","joint","angles+iris","angles"][mode]) ridge \(Int(ridge)) regional \(Int(avg(scores.map{$0.0}))) worst \(Int(scores.map{$0.0}.max()!)) abstain \(scores.map{$0.1}.reduce(0,+))"
        if !pending.isEmpty {
          let score = evaluate(training, pending)
          summary += " pending \(Int(score.0)) abstain \(score.1)"
        }
        print(summary)
      }
    }
  }
}
