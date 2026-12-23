import Foundation

@main struct PoseBench {
  static func main() throws {
    let prefs = UserDefaults.standard.persistentDomain(forName: "local.reachpointer.mac") ?? [:]
    let keys = prefs.keys.filter {
      $0.hasPrefix("fusion1-") && $0.contains("3440") && $0.hasSuffix("-steady2")
    }
    guard keys.count == 1, let key = keys.first else { return }
    func read<T: Decodable>(_ suffix: String) throws -> T {
      try JSONDecoder().decode(T.self, from: prefs[key + suffix] as? Data ?? Data())
    }
    let s: Stability = try read("")
    let size = CGSize(width: 3440, height: 1440)
    let runs: [[ClickResult]] = try ["-clicks", "-quick", "-previousQuick"].map { try read($0) }
    let noise = runs.flatMap { $0 }.compactMap { r -> [CGPoint]? in
      let a = r.trace.filter { $0.t > 1.5 && $0.opening >= s.eyelid }.compactMap { $0.point }
      guard a.count >= 32 else { return nil }
      let mid = midpoint(a)
      return a.map { pixels($0 - mid, size) }
    }
    guard !noise.isEmpty else { return }
    var phase = 0
    if let index = CommandLine.arguments.firstIndex(of: "--phase") {
      guard index + 1 < CommandLine.arguments.count,
        let value = Int(CommandLine.arguments[index + 1]), (0...1000).contains(value)
      else {
        print("Expected --phase 0...1000")
        return
      }
      phase = value
    }
    let profile: PassiveProfile = try read("-passive-v1")
    // Replay real failure timings with a fixed, valid pose sample per ring.
    // This tests switching and stale-frame logic only. No original pose video exists.
    if let fit = PoseFit(Array(profile.rows.prefix(profile.fittedCount)), size) {
      let probes = profile.rows.dropFirst(profile.fittedCount).map { $0.features }.filter {
        fit.predict($0) != nil
      }
      if !probes.isEmpty {
        var recovered = 0
        var missing = 0
        var invalid = 0
        for (i, r) in runs[0].enumerated() {
          var stream = PoseRecovery()
          stream.fit = fit
          var primary = Fixation()
          var last = -1.0
          for f in r.trace {
            let open = f.opening >= s.eyelid
            if open && f.t - last >= 0.065 {
              stream.observe(probes[i % probes.count], f.t, s)
              last = f.t
            }
            let p = primary.sample(f, s, size)
            let backup = stream.select(
              f.t, primary: primary.suspended ? nil : p, clipped: false, valid: open)
            if !open && backup != nil { invalid += 1 }
          }
          recovered += stream.recoveredFrames
          missing += stream.missingFrames
        }
        print(
          "Fixed pose simulation on recorded gaps", recovered, "of", missing, "closed-eye outputs",
          invalid)
        precondition(invalid == 0)
      }
    }
    for scale in [0.02, 0.05, 0.10, 0.25, 0.5, 1.0] {
      var peaks = [Double]()
      for a in noise {
        for k in 0..<16 {
          var f = Fixation()
          var start = CGPoint.zero
          var peak = 0.0
          for n in 0..<144 {
            let raw = CGPoint(x: 1700, y: 700) + a[(n * 2 + k * 7 + phase) % a.count] * scale
            let frame = GazeReading(t: Double(n) / 12, point: unit(raw, size), opening: 0.3)
            guard let p = f.sample(frame, s, size, poseStream: true) else { continue }
            if n == 15 { start = p }
            if n > 15 { peak = max(peak, (p - start).length) }
          }
          peaks.append(peak)
        }
      }
      print("Hold", scale, peaks.filter { $0 > 1 }.count, "of", peaks.count, "peak", peaks.max()!)
    }
    if CommandLine.arguments.contains("--hold") { return }
    let moves = profile.moves ?? []
    print("Noise traces", noise.count, "saved steps", moves.count)
    // Replay the identical shifts and phases through both filters. The rings
    // contain combined gaze, so their noise is a stress test, not pose footage.
    for quiet in [false, true] {
      for distance in [0, -1, 16, 24, 32, 47, 80, 300, 700] {
        var error = [[Double](), [Double]()]
        var peak = [[Double](), [Double]()]
        for i in 0..<240 {
          let pos = CGPoint(x: Double(i % 6) * 540 + 260, y: Double((i / 6) % 4) * 340 + 210)
          let angle = Double(i / 24) * Double.pi / 5 + Double(phase) * 0.03
          let step: CGPoint
          if distance < 0 {
            guard !moves.isEmpty else { continue }
            step = moves[(i / 24 + i % 24) % moves.count].shift
          } else {
            step = CGPoint(x: cos(angle), y: sin(angle)) * Double(distance)
          }
          // Place both targets inside the LG even for the 700-point jumps.
          let origin = CGPoint(
            x: max(0, min(size.width - 1, pos.x + step.x)) - step.x,
            y: max(0, min(size.height - 1, pos.y + step.y)) - step.y)
          let source = noise[(i + i / 24) % noise.count]
          for j in 0...1 {
            var f = Fixation()
            var start = CGPoint.zero
            var travel = 0.0
            for n in 0..<48 {
              let perturb = source[(2 * n + i * 13 + phase) % source.count] * (quiet ? 0.02 : 1)
              let p = (origin + perturb + (n < 24 ? .zero : step)).clipped(
                CGRect(origin: .zero, size: size))
              let frame = GazeReading(t: Double(n) / 12, point: unit(p, size), opening: 0.3)
              guard let q = f.sample(frame, s, size, poseStream: j == 1) else { continue }
              if n == 23 { start = q }
              if n >= 24 { travel = max(travel, (q - start).length) }
              if n == 47 { error[j].append((q - start - step).length) }
            }
            peak[j].append(travel)
          }
        }
        if error[0].isEmpty { continue }
        print(
          quiet ? "quiet" : "stress", distance, "mean miss",
          error.map { ($0.reduce(0, +) / Double($0.count) * 100).rounded() / 100 }, "peak95",
          peak.map { Int($0.sorted()[227]) }, "changed", peak.map { $0.filter { $0 > 1 }.count })
      }
    }
  }
}
