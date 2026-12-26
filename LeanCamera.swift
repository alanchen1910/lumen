import AVFoundation
import AppKit

struct VisionReading: Decodable {
  let stamp: Double
  let expansion: Double?
  let reset: UInt32
}

// Only one frame can be outstanding. A stalled worker cannot build up a camera backlog.
final class VisionFeed: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable
{
  private let queue = DispatchQueue(label: "Lumen.vision", qos: .userInitiated)
  private let capture = AVCaptureSession()
  private let worker = Process()
  private let input = Pipe()
  private let output = Pipe()
  private var buffer = Data()
  private var waiting = false
  private var stopped = false
  private var reset: UInt32 = 0
  private let reply: @Sendable (Result<VisionReading, StackError>) -> Void

  init(reply: @escaping @Sendable (Result<VisionReading, StackError>) -> Void) {
    self.reply = reply
  }

  func start() {
    queue.async { [self] in
      guard !stopped else { return }
      let available = AVCaptureDevice.DiscoverySession(
        deviceTypes: [.external], mediaType: .video, position: .unspecified
      ).devices.filter {
        $0.modelID == "UVC Camera VendorID_3141 ProductID_25448"
      }
      guard available.count == 1, let device = available.first else {
        fail("Connect one Beast camera via USB-C.")
        return
      }
      do {
        let source = try AVCaptureDeviceInput(device: device)
        guard capture.canAddInput(source) else {
          fail("Camera input unavailable.")
          return
        }
        capture.addInput(source)
        guard capture.canSetSessionPreset(.hd1920x1080) else {
          fail("1080p unavailable.")
          return
        }
        capture.sessionPreset = .hd1920x1080
        let video = AVCaptureVideoDataOutput()
        video.alwaysDiscardsLateVideoFrames = true
        video.videoSettings = [
          kCVPixelBufferPixelFormatTypeKey as String:
            kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        ]
        guard capture.canAddOutput(video) else {
          fail("Video output unavailable.")
          return
        }
        capture.addOutput(video)
        video.setSampleBufferDelegate(self, queue: queue)
        try device.lockForConfiguration()
        if let format = device.formats.first(where: {
          $0.formatDescription.dimensions.width == 1920
            && $0.formatDescription.dimensions.height == 1080
            && $0.videoSupportedFrameRateRanges.contains {
              $0.maxFrameRate >= 30 && $0.minFrameRate <= 30
            }
        }) {
          device.activeFormat = format
          device.activeVideoMinFrameDuration = CMTime(value: 1, timescale: 30)
          device.activeVideoMaxFrameDuration = CMTime(value: 1, timescale: 30)
        }
        device.unlockForConfiguration()

        guard let url = Bundle.main.url(forAuxiliaryExecutable: "LumenVision") else {
          fail("LumenVision is missing. Reinstall Lumen.")
          return
        }
        worker.executableURL = url
        worker.standardInput = input
        worker.standardOutput = output
        worker.standardError = FileHandle.nullDevice
        worker.terminationHandler = { [weak self] _ in
          self?.queue.async { [weak self] in
            self?.fail("Tracker stopped. Toggle lean-to-zoom to retry.")
          }
        }
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
          let bytes = handle.availableData
          guard !bytes.isEmpty else {
            handle.readabilityHandler = nil
            return
          }
          self?.queue.async { [weak self] in self?.parse(bytes) }
        }
        try worker.run()
        capture.startRunning()
      } catch { fail(error.localizedDescription) }
    }
  }

  func zero() { queue.async { [self] in reset &+= 1 } }
  func stop() { queue.async { [self] in close() } }
  private func fail(_ message: String) {
    guard !stopped else { return }
    reply(.failure(StackError(message)))
    close()
  }
  private func close() {
    guard !stopped else { return }
    stopped = true
    if capture.isRunning { capture.stopRunning() }
    output.fileHandleForReading.readabilityHandler = nil
    try? input.fileHandleForWriting.close()
    if worker.isRunning { worker.terminate() }
  }
  private func parse(_ bytes: Data) {
    guard !stopped else { return }
    buffer.append(bytes)
    while let end = buffer.firstIndex(of: 10) {
      let line = Data(buffer[..<end])
      buffer.removeSubrange(...end)
      waiting = false
      guard let reading = try? JSONDecoder().decode(VisionReading.self, from: line) else {
        fail("Invalid tracker response.")
        return
      }
      if reading.reset == reset { reply(.success(reading)) }
    }
  }

  func captureOutput(
    _ output: AVCaptureOutput, didOutput sample: CMSampleBuffer,
    from connection: AVCaptureConnection
  ) {
    guard !stopped, !waiting, let pixel = sample.imageBuffer else { return }
    let stamp = sample.presentationTimeStamp.seconds
    guard stamp.isFinite else { return }
    let width = CVPixelBufferGetWidth(pixel)
    let height = CVPixelBufferGetHeight(pixel)
    guard width == 1920, height == 1080, CVPixelBufferGetPlaneCount(pixel) == 2 else {
      fail("Unexpected camera format \(width) × \(height)")
      return
    }
    guard CVPixelBufferLockBaseAddress(pixel, .readOnly) == kCVReturnSuccess else { return }
    defer { CVPixelBufferUnlockBaseAddress(pixel, .readOnly) }
    guard let base = CVPixelBufferGetBaseAddressOfPlane(pixel, 0) else { return }
    let stride = CVPixelBufferGetBytesPerRowOfPlane(pixel, 0)
    var data = Data(capacity: width * height + 36)
    func push<T>(_ v: T) { withUnsafeBytes(of: v) { data.append(contentsOf: $0) } }
    push(UInt32(width))
    push(UInt32(height))
    push(stamp)
    push(Double(0))
    push(Double(75))
    push(reset)
    if stride == width {
      data.append(base.assumingMemoryBound(to: UInt8.self), count: width * height)
    } else {
      for row in 0..<height {
        data.append(
          base.advanced(by: stride * row).assumingMemoryBound(to: UInt8.self), count: width)
      }
    }

    waiting = true
    let frame = data
    let writer = input.fileHandleForWriting
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      do { try writer.write(contentsOf: frame) } catch {
        self?.queue.async { [weak self] in self?.fail("Camera worker unavailable.") }
      }
    }
  }
}

@MainActor final class LeanController: ObservableObject {
  @Published var sensitivity = UserDefaults.standard.object(forKey: "leanGain") as? Double ?? 6 {
    didSet { UserDefaults.standard.set(sensitivity, forKey: "leanGain") }
  }
  @Published var cap = UserDefaults.standard.object(forKey: "leanCap") as? Double ?? 142 {
    didSet {
      UserDefaults.standard.set(cap, forKey: "leanCap")
      apply()
    }
  }
  @Published var smoothing = UserDefaults.standard.object(forKey: "leanSmoothing") as? Double ?? 1 {
    didSet { UserDefaults.standard.set(smoothing, forKey: "leanSmoothing") }
  }
  @Published private(set) var enabled = false
  @Published private(set) var status = ""
  @Published private(set) var percent = 100
  private weak var renderer: StackRenderer?
  private var feed: VisionFeed?
  private var generation = UUID()
  private var filter = Lean()
  private var reference: UInt32 = 0
  private var lastResponse = 0.0
  private var resets = 0
  private var watchdog: Task<Void, Never>?

  func start(_ scene: StackRenderer) {
    guard !enabled else { return }
    enabled = true
    renderer = scene
    resets = scene.motion.hardwareResets
    reference = 0
    let token = UUID()
    generation = token
    status = "Waiting for Camera access…"
    Task { [self] in
      let allowed = await AVCaptureDevice.requestAccess(for: .video)
      guard generation == token else { return }
      guard allowed else {
        stop("Enable Camera for Lumen in System Settings → Privacy & Security.")
        return
      }
      status = "Starting the Beast camera…"
      let device = VisionFeed { [weak self] result in
        Task { @MainActor in
          guard let self, self.generation == token else { return }
          switch result {
          case .failure(let error): self.stop(error.localizedDescription)
          case .success(let reading): self.accept(reading)
          }
        }
      }
      feed = device
      lastResponse = ProcessInfo.processInfo.systemUptime
      device.start()
      watchdog = Task { [weak self] in
        while !Task.isCancelled {
          try? await Task.sleep(for: .seconds(1))
          guard let self, self.generation == token else { return }
          if ProcessInfo.processInfo.systemUptime - self.lastResponse > 10 {
            self.stop("Camera timed out. Toggle lean-to-zoom to retry.")
            return
          }
        }
      }
    }
  }

  private func accept(_ reading: VisionReading) {
    lastResponse = ProcessInfo.processInfo.systemUptime
    if renderer?.motion.hardwareResets != resets {
      zero()
      return
    }
    guard reference == reading.reset else { return }
    filter.updateExpansion(
      reading.expansion, time: reading.stamp, sensitivity: sensitivity, smoothing: smoothing)
    let label = filter.locked ? "Tracking" : "Zoom held · aim at a detailed area"
    if status != label { status = label }
    apply()
  }
  private func apply() {
    let scale = min(filter.scale, cap / 100)
    renderer?.leanScale = Float(scale)
    let value = Int((100 * scale).rounded())
    if percent != value { percent = value }
  }
  func zero() {
    guard let feed else { return }
    resets = renderer?.motion.hardwareResets ?? 0
    reference &+= 1
    feed.zero()
    filter = Lean()
    apply()
    status = "Setting reference…"
  }
  func stop(_ message: String = "") {
    generation = UUID()
    watchdog?.cancel()
    watchdog = nil
    feed?.stop()
    feed = nil
    filter = Lean()
    apply()
    renderer = nil
    enabled = false
    status = message
  }
}
