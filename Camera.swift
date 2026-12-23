import AVFoundation
import AppKit
import Vision

final class Camera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
  let queue = DispatchQueue(label: "reach.video", qos: .userInitiated)
  private let session = AVCaptureSession()
  private let transformer = FaceGaze()
  private var useTransformer = false
  var deliverTransformer: ((Int, Double, Eye?) -> Void)?
  func transformerEnabled(_ enabled: Bool) {
    queue.async { self.useTransformer = enabled }
  }
  private lazy var iris = IrisTracker()
  private let faces = VNDetectFaceLandmarksRequest()
  private let hands = VNDetectHumanHandPoseRequest()
  private let context = CIContext()
  private var last = 0.0
  private var generation = 0
  var deliver: ((Int, Double, Sample, CGImage?) -> Void)?
  var preview = true
  private var handsOnly = false, eyesOnly = false
  static func devices() -> [AVCaptureDevice] {
    AVCaptureDevice.DiscoverySession(
      deviceTypes: [.external, .builtInWideAngleCamera], mediaType: .video, position: .unspecified
    ).devices.filter { !$0.isContinuityCamera }
  }
  func start(_ device: AVCaptureDevice?, _ id: Int, handsOnly: Bool = false, eyesOnly: Bool = false)
  {
    queue.async { [self] in
      session.stopRunning()
      session.inputs.forEach { session.removeInput($0) }
      session.outputs.forEach { session.removeOutput($0) }
      generation = id
      self.handsOnly = handsOnly
      self.eyesOnly = eyesOnly
      guard let device else { return }
      let out = AVCaptureVideoDataOutput()
      out.alwaysDiscardsLateVideoFrames = true
      out.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
      guard let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else {
        return fail()
      }
      session.addInput(input)
      if session.canSetSessionPreset(.hd1920x1080) {
        session.sessionPreset = .hd1920x1080
      } else if session.canSetSessionPreset(.hd1280x720) {
        session.sessionPreset = .hd1280x720
      } else {
        session.sessionPreset = .high
      }
      guard session.canAddOutput(out) else { return fail() }
      session.addOutput(out)
      if let c = out.connection(with: .video), c.isVideoMirroringSupported {
        c.automaticallyAdjustsVideoMirroring = false
        c.isVideoMirrored = false
      }
      out.setSampleBufferDelegate(self, queue: queue)
      hands.maximumHandCount = 2
      session.startRunning()
      if !session.isRunning { fail() }
    }
  }
  func fail() {
    deliver?(
      generation, CACurrentMediaTime(),
      Sample(error: "Camera unavailable. Check access and restart the camera."), nil)
  }
  func captureOutput(
    _ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer,
    from connection: AVCaptureConnection
  ) {
    let t = CACurrentMediaTime()
    guard let b = CMSampleBufferGetImageBuffer(buffer) else { return }
    let w = Double(CVPixelBufferGetWidth(b))
    let h = Double(CVPixelBufferGetHeight(b))
    var sample = Sample()
    do {
      try VNImageRequestHandler(cvPixelBuffer: b, orientation: .up).perform(
        handsOnly ? [hands] : eyesOnly ? [faces] : [faces, hands])
      let fs = handsOnly ? [] : faces.results ?? []
      let hs = eyesOnly ? [] : hands.results ?? []
      sample.multiple = fs.count > 1
      sample.multipleHands = hs.count > 1
      if let f = fs.first, let l = f.landmarks {
        let r = f.boundingBox
        sample.faceWidth = r.width * w
        // Eyelid aperture perpendicular to the corner-to-corner axis.
        func aperture(_ eye: VNFaceLandmarkRegion2D?) -> Double {
          guard let eye else { return 0 }
          let points = eye.normalizedPoints.map {
            CGPoint(x: $0.x * r.width * w, y: $0.y * r.height * h)
          }
          guard let a = points.min(by: { $0.x < $1.x }), let b = points.max(by: { $0.x < $1.x })
          else { return 0 }
          let axis = b - a
          guard axis.length >= 20 else { return 0 }
          let heights = points.map { p in (p.x - a.x) * axis.y - (p.y - a.y) * axis.x }
          return (heights.max()! - heights.min()!) / (axis.length * axis.length)
        }
        sample.opening = min(aperture(l.leftEye), aperture(l.rightEye))
        func eye(_ contour: VNFaceLandmarkRegion2D?, _ pupil: VNFaceLandmarkRegion2D?) -> CGPoint? {
          guard let pts = contour?.normalizedPoints, let p = pupil?.normalizedPoints.first,
            let left = pts.min(by: { $0.x < $1.x }), let right = pts.max(by: { $0.x < $1.x })
          else { return nil }
          let span = right.x - left.x
          guard span * r.width * w >= 20,
            (pts.map { $0.y }.max()! - pts.map { $0.y }.min()!) / span > 0.09
          else { return nil }
          return (p - (left + right) * 0.5) * (1 / span)
        }
        if sample.faceWidth >= 135, let a = eye(l.leftEye, l.leftPupil),
          let b = eye(l.rightEye, l.rightPupil), let nose = l.noseCrest?.normalizedPoints.last
        {
          sample.eye = Eye(
            vector: [
              (a.x + b.x) / 2, (a.y + b.y) / 2, nose.x, nose.y, f.yaw?.doubleValue ?? 0,
              f.pitch?.doubleValue ?? 0,
            ], width: sample.faceWidth)
        }
      }
      if let f = fs.first, fs.count == 1, !handsOnly {
        sample.iris = iris?.infer(b, f)
        if useTransformer, !sample.multiple, let eye = sample.iris, sample.opening > 0.1 {
          let id = generation
          transformer.submit(b, f, t) { [weak self] vector in
            self?.deliverTransformer?(
              id, t, vector.map { Eye(vector: $0 + eye.vector, width: eye.width) })
          }
        }
        if iris == nil { sample.error = "Iris model could not load." }
      }
      if hs.count == 1, let obs = hs.first, let pts = try? obs.recognizedPoints(.all) {
        func point(_ name: VNHumanHandPoseObservation.JointName) -> CGPoint? {
          guard let p = pts[name], p.confidence >= 0.45 else { return nil }
          return CGPoint(x: (1 - p.location.x) * w, y: (1 - p.location.y) * h)
        }
        if let i = point(.indexMCP), let p = point(.littleMCP), let wrist = point(.wrist) {
          let size = max((i - p).length, ((i + p) * 0.5 - wrist).length)
          sample.palmWidth = size
          if size >= 42, let thumb = point(.thumbTip), let index = point(.indexTip) {
            sample.hand = Hand(
              center: (i + p + wrist) * (1 / 3.0), size: size, pinch: (thumb - index).length / size,
              secondary: point(.middleTip).map { (thumb - $0).length / size } ?? 1,
              middleVisible: point(.middleTip) != nil)
          }
        }
      }
    } catch { sample.error = "Vision couldn’t read this frame." }
    var image: CGImage?
    if !handsOnly && preview && t - last > 0.09 {
      last = t
      let ci = CIImage(cvPixelBuffer: b).oriented(.upMirrored).transformed(
        by: CGAffineTransform(scaleX: 640 / w, y: 640 / w))
      image = context.createCGImage(ci, from: ci.extent)
    }
    deliver?(generation, t, sample, image)
  }
}
