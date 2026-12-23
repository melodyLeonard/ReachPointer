import CoreML
import CoreVideo
import Vision

// The network expects a roll-normalized 64x64 RGB patch, flipped for the image-right eye.
final class IrisTracker {
  let network: MLModel
  let input: MLMultiArray
  let provider: MLDictionaryFeatureProvider
  init?(url: URL? = Bundle.main.url(forResource: "Iris", withExtension: "mlmodelc")) {
    guard let url else { return nil }
    let config = MLModelConfiguration()
    config.computeUnits = .cpuOnly
    do {
      network = try MLModel(contentsOf: url, configuration: config)
      input = try MLMultiArray(shape: [3, 64, 64], dataType: .double)
      provider = try MLDictionaryFeatureProvider(dictionary: [
        "image": MLFeatureValue(multiArray: input)
      ])
    } catch { return nil }
  }
  func infer(_ buffer: CVPixelBuffer, _ f: VNFaceObservation) -> Eye? {
    guard let l = f.landmarks, let le = l.leftEye, let re = l.rightEye,
      let nose = l.noseCrest?.normalizedPoints.last
    else { return nil }
    let w = CVPixelBufferGetWidth(buffer)
    let h = CVPixelBufferGetHeight(buffer)
    let r = f.boundingBox
    guard r.width * Double(w) >= 135,
      CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA,
      CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess
    else { return nil }
    defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
    guard let base = CVPixelBufferGetBaseAddress(buffer)?.assumingMemoryBound(to: UInt8.self) else {
      return nil
    }
    let row = CVPixelBufferGetBytesPerRow(buffer)
    func pixel(_ p: CGPoint) -> CGPoint {
      CGPoint(x: (r.minX + p.x * r.width) * Double(w), y: (1 - r.minY - p.y * r.height) * Double(h))
    }
    let eyes = [le, re].map { $0.normalizedPoints.map(pixel).sorted { $0.x < $1.x } }.sorted {
      ($0.first?.x ?? 0) < ($1.first?.x ?? 0)
    }
    func detect(_ pts: [CGPoint], _ sign: Double) -> (CGPoint, CGPoint)? {
      guard let left = pts.first, let right = pts.last else { return nil }
      let axis = right - left
      let span = axis.length
      let center = (left + right) * 0.5
      guard span >= 20, (pts.map { $0.y }.max()! - pts.map { $0.y }.min()!) > 0.1 * span else {
        return nil
      }
      let dx = axis * (sign * 2.3 / 64)
      let dy = CGPoint(x: -axis.y, y: axis.x) * (2.3 / 64)
      let rgb = input.dataPointer.assumingMemoryBound(to: Double.self)
      for y in 0..<64 {
        var p = center + dy * (Double(y) - 31.5) - dx * 31.5
        for x in 0..<64 {
          let u = Int(p.x)
          let v = Int(p.y)
          guard u >= 0, v >= 0, u + 1 < w, v + 1 < h else { return nil }
          let fx = p.x - Double(u)
          let fy = p.y - Double(v)
          let addr = v * row + u * 4
          for c in 0..<3 {
            let a = addr + 2 - c
            let top = Double(base[a]) * (1 - fx) + Double(base[a + 4]) * fx
            let bottom = Double(base[a + row]) * (1 - fx) + Double(base[a + row + 4]) * fx
            rgb[c * 4096 + y * 64 + x] = (top * (1 - fy) + bottom * fy) / 255
          }
          p = p + dx
        }
      }
      guard let out = try? network.prediction(from: provider),
        let iris = out.featureValue(for: "iris")?.multiArrayValue,
        let contour = out.featureValue(for: "contour")?.multiArrayValue
      else { return nil }
      func point(_ a: MLMultiArray, _ i: Int) -> CGPoint {
        CGPoint(x: a[3 * i].doubleValue, y: a[3 * i + 1].doubleValue)
      }
      let pupil = point(iris, 0)
      let a = point(contour, 0)
      let b = point(contour, 8)
      let mid = (a + b) * 0.5
      let width = (b - a).length
      let diameter = (point(iris, 1) - point(iris, 3)).length
      guard (14...46).contains(width), (0.15...0.7).contains(diameter / width),
        (pupil - mid).length < width * 0.42
      else { return nil }
      let q = pupil - mid
      return (
        CGPoint(x: sign * q.x / width, y: q.y / width),
        center + dx * (mid.x - 32) + dy * (mid.y - 32)
      )
    }
    guard let a = detect(eyes[0], 1), let b = detect(eyes[1], -1), (a.0 - b.0).length < 0.32 else {
      return nil
    }
    let iris = (a.0 + b.0) * 0.5
    let head = (a.1 + b.1) * 0.5
    let baseline = b.1 - a.1
    let depth = baseline.length
    guard depth > 40 else { return nil }
    let offset = pixel(nose) - head
    let yaw = (offset.x * baseline.x + offset.y * baseline.y) / (depth * depth)
    let pitch = (offset.y * baseline.x - offset.x * baseline.y) / (depth * depth)
    return Eye(
      vector: [
        iris.x, iris.y, yaw, pitch, head.x / Double(w), head.y / Double(h), depth / Double(w),
        atan2(baseline.y, baseline.x),
      ], width: r.width * Double(w))
  }
}
