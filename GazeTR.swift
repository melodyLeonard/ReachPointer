import CoreImage
import CoreML
import Vision

// One inference in flight. Camera and pointer cadence never wait on the transformer.
final class FaceGaze {
  private let worker = DispatchQueue(label: "reach.transformer", qos: .userInitiated)
  private let slot = DispatchSemaphore(value: 1)
  private let context = CIContext(options: [.cacheIntermediates: false])
  private lazy var network: MLModel? = {
    guard let url = Bundle.main.url(forResource: "GazeTR", withExtension: "mlmodelc") else {
      return nil
    }
    return try? MLModel(contentsOf: url)
  }()
  private var last = 0.0
  func submit(
    _ b: CVPixelBuffer, _ face: VNFaceObservation, _ t: Double,
    completion: @escaping ([Double]?) -> Void
  ) {
    guard t - last >= 0.065, let l = face.landmarks, let a = l.leftEye, let z = l.rightEye,
      a.pointCount > 0, z.pointCount > 0
    else { return }
    let r = face.boundingBox
    let w = Double(CVPixelBufferGetWidth(b))
    let h = Double(CVPixelBufferGetHeight(b))
    func center(_ eye: VNFaceLandmarkRegion2D) -> CGPoint {
      let p = eye.normalizedPoints.reduce(.zero, +) * (1 / Double(eye.pointCount))
      return CGPoint(x: (r.minX + r.width * p.x) * w, y: (r.minY + r.height * p.y) * h)
    }
    let eyes = [center(a), center(z)].sorted { $0.x < $1.x }
    let axis = eyes[1] - eyes[0]
    let mid = (eyes[0] + eyes[1]) * 0.5
    guard axis.length >= 52, slot.wait(timeout: .now()) == .success else { return }
    last = t
    let scale = 100 / axis.length
    // Core Image uses an upward y axis. Align the eye line and normalize face scale.
    let transform = CGAffineTransform(translationX: 112, y: 152)
      .scaledBy(x: scale, y: scale).rotated(by: -atan2(axis.y, axis.x))
      .translatedBy(x: -mid.x, y: -mid.y)
    worker.async { [self] in
      defer { slot.signal() }
      autoreleasepool {
        guard let network else {
          completion(nil)
          return
        }
        let image = CIImage(cvPixelBuffer: b).clampedToExtent().transformed(by: transform)
        var out: CVPixelBuffer?
        guard
          CVPixelBufferCreate(
            nil, 224, 224, kCVPixelFormatType_32BGRA,
            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &out) == kCVReturnSuccess,
          let out
        else {
          completion(nil)
          return
        }
        context.render(
          image, to: out, bounds: CGRect(x: 0, y: 0, width: 224, height: 224),
          colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        completion(Self.predict(network, out))
      }
    }
  }
  static func predict(_ model: MLModel, _ b: CVPixelBuffer) -> [Double]? {
    guard
      let input = try? MLDictionaryFeatureProvider(dictionary: [
        "face": MLFeatureValue(pixelBuffer: b)
      ]),
      let out = try? model.prediction(from: input).featureValue(for: "features")?.multiArrayValue,
      out.count == 34
    else { return nil }
    let values = (0..<34).map { out[$0].doubleValue }
    return values.allSatisfy(\.isFinite) ? values : nil
  }
}
