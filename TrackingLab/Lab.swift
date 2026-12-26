import AVFoundation
import AppKit
import SwiftUI

let switching = CommandLine.arguments.contains("--switch")
let comparison = CommandLine.arguments.contains("--compare")
let stereo = CommandLine.arguments.contains("--stereo")
let markerless =
  stereo || CommandLine.arguments.contains("--sensitivity")
  || CommandLine.arguments.contains("--markerless")
let gainTest =
  markerless && !comparison && (!stereo || CommandLine.arguments.contains("--sensitivity"))

struct Reading: Codable {
  var expansion: Double?
  var features: Int?
  var relocks: Int?
  var reset: UInt32?
  var frame: Int
  var stamp: Double
  var tags: Int
  var distance: Int?
  var error: Double?
  var pose: [Double]?
  var ms: Double
  var zeroed: Bool
  var missed: Int
}

let project = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
let statsURL = project.appendingPathComponent(".build-stack/tracking-status.json")

// Only the camera queue writes frames. Limit the pipe to one outstanding image.
final class Sensor: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
  let queue = DispatchQueue(label: "lab.beast.video", qos: .userInitiated)
  let capture = AVCaptureSession()
  let input = Pipe(), response = Pipe()
  let worker = Process()
  var buffer = Data()
  var waiting = false
  var stopped = false
  var reset: UInt32 = 0
  var side = 56.0
  var fov = 75.0
  var receive: ((Reading) -> Void)?
  var status: ((String) -> Void)?
  var count = 0
  var total = 0
  var skips = 0
  var ready = false
  var lastUpdate = 0.0
  var measurements = [Double]()
  var maxTags = 0
  var tracked = 0
  var firstFrame = 0.0
  var lastFrame = 0.0
  var widths = ""
  var invalidTime = 0

  func configure(sideMM: Double) {
    queue.async { [self] in
      guard !stopped else { return }
      side = sideMM
      let available = AVCaptureDevice.DiscoverySession(
        deviceTypes: [.external], mediaType: .video, position: .unspecified
      ).devices.filter {
        $0.modelID == "UVC Camera VendorID_3141 ProductID_25448"
      }
      guard available.count == 1, let device = available.first else {
        status?("Connect one Beast camera via USB-C, then reopen the lab.")
        return
      }
      do {
        let source = try AVCaptureDeviceInput(device: device)
        guard capture.canAddInput(source) else {
          status?("Camera input unavailable.")
          return
        }
        capture.addInput(source)
        guard capture.canSetSessionPreset(.hd1920x1080) else {
          status?("1080p unavailable.")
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
          status?("Video output unavailable.")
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
        worker.executableURL = project.appendingPathComponent(".build-stack/vision/bin/python")
        worker.arguments = [
          "-I",
          Bundle.main.url(forResource: markerless ? "markerless" : "pose", withExtension: "py")!
            .path,
        ]
        worker.standardInput = input
        worker.standardOutput = response
        worker.terminationHandler = { [weak self] p in
          self?.queue.async { [weak self] in
            guard let self, !self.stopped else { return }
            self.status?(
              "Tracker exited (\(p.terminationStatus)). Check the local Python environment.")
            self.close()
          }
        }
        response.fileHandleForReading.readabilityHandler = { [weak self] file in
          let bytes = file.availableData
          if bytes.isEmpty {
            file.readabilityHandler = nil
            return
          }
          self?.queue.async { [weak self] in self?.parse(bytes) }
        }
        try worker.run()
        capture.startRunning()
        status?(
          markerless
            ? "Face a detailed part of the room."
            : "Camera active · Aim the Beast at the four tags.")
        queue.asyncAfter(deadline: .now() + 6) { [weak self] in
          guard let self, !self.stopped else { return }
          if self.total == 0 {
            self.status?("No frames received. Close other camera apps and reopen.")
          } else if !self.ready {
            self.status?("Waiting for the local marker tracker.")
          }
        }
      } catch {
        status?(error.localizedDescription)
        close()
      }
    }
  }

  func parse(_ bytes: Data) {
    buffer.append(bytes)
    while let end = buffer.firstIndex(of: 10) {
      let line = Data(buffer[..<end])
      buffer.removeSubrange(...end)
      waiting = false
      guard let value = try? JSONDecoder().decode(Reading.self, from: line) else { continue }
      ready = true
      if markerless && value.reset != reset { continue }
      if value.pose != nil || value.expansion != nil { tracked += 1 }
      maxTags = max(maxTags, value.tags)
      if let z = value.pose?[2] { measurements.append(z) }
      if value.stamp - lastUpdate >= 1 {
        var record: [String: Any] = [
          "resolution": widths, "cameraFrames": total,
          "fps": Double(max(0, total - 1)) / max(0.001, lastFrame - firstFrame),
          "invalidTime": invalidTime, "analysisFrames": value.frame, "busyDrops": skips,
          "visibleTags": value.tags, "maxTags": maxTags, "trackedFrames": tracked,
          "distanceMM": value.distance ?? 0, "errorPX": value.error ?? -1, "analysisMS": value.ms,
          "relativeMM": value.pose.map { Array($0.prefix(3)) } ?? [],
          "minLeanMM": measurements.min() ?? 0, "maxLeanMM": measurements.max() ?? 0,
          "sideMM": side, "fov": fov,
        ]
        if markerless {
          record = [
            "fps": Double(max(0, total - 1)) / max(0.001, lastFrame - firstFrame),
            "analysisFrames": value.frame, "busyDrops": skips, "trackedFrames": tracked,
            "relocks": value.relocks ?? 0, "features": value.features ?? 0,
            "expansion": value.expansion ?? 0,
            "errorPX": value.error ?? -1, "analysisMS": value.ms,
          ]
        }
        if let json = try? JSONSerialization.data(withJSONObject: record) {
          try? json.write(to: statsURL, options: .atomic)
        }
        measurements.removeAll(keepingCapacity: true)
        lastUpdate = value.stamp
      }
      receive?(value)
    }
  }

  func captureOutput(
    _ output: AVCaptureOutput, didOutput sample: CMSampleBuffer,
    from connection: AVCaptureConnection
  ) {
    guard !stopped, let pixel = sample.imageBuffer else { return }
    let stamp = sample.presentationTimeStamp.seconds
    guard stamp.isFinite, stamp > lastFrame else {
      invalidTime += 1
      return
    }
    if total == 0 { firstFrame = stamp }
    total += 1
    lastFrame = stamp
    if waiting {
      skips += 1
      return
    }
    let width = CVPixelBufferGetWidth(pixel)
    let height = CVPixelBufferGetHeight(pixel)
    guard width == 1920, height == 1080, CVPixelBufferGetPlaneCount(pixel) == 2 else {
      status?("Unexpected camera format \(width) × \(height)")
      close()
      return
    }
    widths = "\(width) × \(height)"
    guard CVPixelBufferLockBaseAddress(pixel, .readOnly) == kCVReturnSuccess else { return }
    defer { CVPixelBufferUnlockBaseAddress(pixel, .readOnly) }
    guard let base = CVPixelBufferGetBaseAddressOfPlane(pixel, 0) else { return }
    let stride = CVPixelBufferGetBytesPerRowOfPlane(pixel, 0)
    var data = Data(capacity: width * height + 36)
    func push<T>(_ v: T) { withUnsafeBytes(of: v) { data.append(contentsOf: $0) } }
    push(UInt32(width))
    push(UInt32(height))
    push(stamp)
    push(side)
    push(fov)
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
    do { try input.fileHandleForWriting.write(contentsOf: data) } catch {
      status?("Marker tracker unavailable.")
      close()
    }
  }

  func resetReference(_ angle: Double) {
    queue.async { [self] in
      fov = angle
      reset &+= 1
    }
  }

  func close() {
    stopped = true
    capture.stopRunning()
    response.fileHandleForReading.readabilityHandler = nil
    try? input.fileHandleForWriting.close()
    if worker.isRunning { worker.terminate() }
  }
}

@MainActor final class Lab: NSObject, ObservableObject, NSWindowDelegate {
  let sensor = Sensor()
  @Published var gainIndex = 2
  var gain: Int { gainTest ? [2, 4, 6][gainIndex] : 1 }
  @Published var depthOn = !comparison
  @Published var showingSBS = stereo
  @Published var changing = false
  var switchMode: (() -> Void)?
  var modeLabel: String {
    changing ? "Switching…" : showingSBS ? (depthOn ? "SBS · Depth" : "SBS · Flat") : "Ultrawide"
  }
  func toggleDepth() {
    depthOn.toggle()
  }
  @Published var status = "Waiting for camera access…"
  @Published var current: Reading?
  @Published var fps = 0.0
  @Published var lean = Lean()
  @Published var fov = 75.0
  var started: Double?
  var side: Double = 260
  func start(_ screen: NSScreen) {
    guard
      let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")]
        as? CGDirectDisplayID
    else { return }
    let mm = CGDisplayScreenSize(id).width * side / screen.frame.width
    sensor.receive = { [weak self] report in
      Task { @MainActor in
        guard let self else { return }
        if self.started == nil { self.started = report.stamp }
        self.fps = Double(report.frame - 1) / max(0.001, report.stamp - self.started!)
        self.status =
          report.pose != nil
          ? "Tracking · lean slowly toward the screen"
          : report.tags < 3
            ? "Aim at the MacBook · show at least three tags"
            : report.distance == nil
              ? "Move back and face the screen" : "Hold still to set the origin"
        self.current = report
        if markerless {
          self.status =
            report.expansion != nil
            ? "Tracking the room"
            : report.zeroed
              ? "View held · finding scene details"
              : "Look toward textured, still objects."
          self.lean.updateExpansion(
            report.expansion, time: report.stamp, sensitivity: Double(self.gain))
        } else {
          self.lean.update(report.pose?[2], time: report.stamp)
        }
        if report.frame % 12 == 0 {
          let summary = String(
            format: "%d %d %d %.3f", report.frame, report.features ?? report.tags,
            self.lean.locked ? 1 : 0,
            self.lean.scale)
          let line =
            comparison
            ? summary + (self.depthOn ? " B" : " A") + " manual"
            : gainTest ? summary + " " + String(self.gain) + "x" : summary
          let labeled = switching ? line + " " + self.modeLabel : line
          try? labeled.write(
            to: project.appendingPathComponent(".build-stack/lean-status.txt"), atomically: true,
            encoding: .utf8)
        }
      }
    }
    sensor.status = { [weak self] text in Task { @MainActor in self?.status = text } }
    AVCaptureDevice.requestAccess(for: .video) { [weak self] allowed in
      Task { @MainActor in
        guard let self else { return }
        if allowed {
          self.sensor.configure(sideMM: mm)
        } else {
          self.status = "Allow Camera access for Lumen Tracking Lab in System Settings and reopen."
        }
      }
    }
  }
  func reset() {
    sensor.resetReference(fov)
    lean = Lean()
    current = nil
  }
}

struct LabView: View {
  @ObservedObject var lab: Lab
  func metric(_ name: String, _ value: String) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(name).font(.caption).foregroundStyle(.secondary)
      Text(value).monospacedDigit().font(.title2.weight(.medium))
    }.frame(maxWidth: .infinity, alignment: .leading)
  }
  var body: some View {
    HStack(spacing: 0) {
      ZStack {
        Color.white
        ForEach(0..<4, id: \.self) { i in
          Image(
            nsImage: NSImage(
              contentsOf: Bundle.main.url(forResource: "tag\(i)", withExtension: "png")!)!
          )
          .resizable().interpolation(.none).frame(width: lab.side, height: lab.side)
          .offset(x: (i % 2 == 0 ? -0.9 : 0.9) * lab.side, y: (i < 2 ? -0.64 : 0.64) * lab.side)
        }
      }.frame(width: lab.side * 3.12, height: lab.side * 2.6)
      VStack(alignment: .leading, spacing: 18) {
        Label("Lumen Tracking Lab", systemImage: "viewfinder").font(.title2.bold())
        Text(lab.status).foregroundStyle(lab.current?.pose != nil ? Color.mint : .primary).frame(
          height: 45, alignment: .leading)
        let data = lab.current
        let pose = data?.pose
        HStack {
          metric("Tags", "\(data?.tags ?? 0) / 4")
          metric("Tracking fps", String(format: "%.1f", lab.fps))
        }
        HStack {
          metric("Distance", data?.distance.map { "\($0) mm" } ?? "—")
          metric("Fit error", data?.error.map { String(format: "%.1f px", $0) } ?? "—")
        }
        Divider()
        ForEach(0..<3, id: \.self) { i in
          HStack {
            metric(
              ["Right", "Up", "Forward"][i], pose.map { String(format: "%+.0f mm", $0[i]) } ?? "—")
            metric(
              ["Pitch", "Yaw", "Roll"][i], pose.map { String(format: "%+.1f°", $0[i + 3]) } ?? "—")
          }
        }
        Text("Estimates · horizontal field of view").foregroundStyle(.secondary)
        HStack {
          Slider(
            value: $lab.fov, in: 45...110, step: 1, onEditingChanged: { if !$0 { lab.reset() } })
          Text("\(Int(lab.fov))°").monospacedDigit()
        }
        HStack {
          Button("Zero position") { lab.reset() }.keyboardShortcut("r", modifiers: .command)
          Spacer()
          Button("Stop camera") { NSApp.terminate(nil) }.keyboardShortcut(.escape, modifiers: [])
        }
      }.padding(24).frame(width: 355)
    }.preferredColorScheme(.dark)
  }
}

@main @MainActor final class LabDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
  let lab = Lab()
  var window: NSWindow?
  var overlay: NSWindow?
  static func main() {
    signal(SIGPIPE, SIG_IGN)
    let app = NSApplication.shared
    let delegate = LabDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    withExtendedLifetime(delegate) { app.run() }
  }
  func applicationDidFinishLaunching(_ notification: Notification) {
    guard
      let screen = NSScreen.screens.first(where: {
        CGDisplayIsBuiltin(
          $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 ?? 0) == 1
      })
    else {
      NSApp.terminate(nil)
      return
    }
    let area = screen.visibleFrame
    lab.side = floor(min(300, (area.width - 370) / 3.12, (area.height - 55) / 2.6))
    let rect = NSRect(
      x: area.midX - (lab.side * 3.12 + 355) / 2, y: area.midY - lab.side * 1.3,
      width: lab.side * 3.12 + 355, height: lab.side * 2.6)
    let panel = NSWindow(
      contentRect: rect, styleMask: [.titled, .closable], backing: .buffered, defer: false)
    panel.title = "Lumen Tracking Lab"
    panel.isReleasedWhenClosed = false
    if markerless {
      panel.contentView = NSHostingView(rootView: RoomView(lab: lab))
      panel.setContentSize(NSSize(width: 410, height: 290))
      panel.setFrameOrigin(NSPoint(x: area.midX - 205, y: area.midY - 145))
    } else {
      panel.contentView = NSHostingView(rootView: LabView(lab: lab))
    }
    panel.makeKeyAndOrderFront(nil)
    panel.delegate = self
    window = panel
    NSApp.activate(ignoringOtherApps: true)
    if markerless || CommandLine.arguments.contains("--lean") {
      guard
        let output = NSScreen.screens.first(where: {
          $0.localizedName.localizedCaseInsensitiveContains("VITURE Beast")
        })
      else {
        lab.status = "Connect the Beast and reopen the demo."
        return
      }
      if stereo && abs(output.frame.width / output.frame.height - 3.2) > 0.03 {
        lab.status = "Stereo preview requires the 3840 × 1200 SBS display."
        return
      }
      let demo = NSWindow(
        contentRect: output.frame, styleMask: [.borderless], backing: .buffered, defer: false)
      demo.isReleasedWhenClosed = false
      demo.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
      demo.level = .init(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 4)
      demo.ignoresMouseEvents = true
      demo.backgroundColor = .black
      demo.contentView = NSHostingView(rootView: TestOutput(lab: lab))
      lab.switchMode = { [weak self] in self?.toggleOutput() }
      demo.setFrame(output.frame, display: true)
      demo.orderFrontRegardless()
      overlay = demo
      DispatchQueue.main.asyncAfter(deadline: .now() + 120) { NSApp.terminate(nil) }
    }
    if comparison || gainTest {
      NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
        if switching && event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
          let key = event.charactersIgnoringModifiers?.lowercased(), ["s", "d"].contains(key)
        {
          if !event.isARepeat, let lab = self?.lab, !lab.changing {
            if key == "s" { lab.switchMode?() } else if lab.showingSBS { lab.toggleDepth() }
          }
          return nil
        }
        if gainTest && event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
          let lab = self?.lab, let key = event.charactersIgnoringModifiers,
          ["1", "2", "3", " "].contains(key)
        {
          if !event.isARepeat {
            lab.gainIndex = key == " " ? (lab.gainIndex + 1) % 3 : (Int(key) ?? 1) - 1
          }
          return nil
        }
        if event.keyCode == 49
          && event.modifierFlags.intersection([.command, .control, .option]).isEmpty
        {
          if !event.isARepeat { self?.lab.toggleDepth() }
          return nil
        }
        if event.keyCode == 53 {
          NSApp.terminate(nil)
          return nil
        }
        return event
      }
    }
    lab.start(screen)
  }
  private func command(_ name: String) async throws -> String {
    let child = Process()
    let pipe = Pipe()
    child.executableURL = project.appendingPathComponent(".build-stack/BeastBridge")
    child.arguments = [name]
    child.standardOutput = pipe
    child.standardError = FileHandle.nullDevice
    try child.run()
    for _ in 0..<50 {
      if !child.isRunning {
        guard child.terminationStatus == 0 else { throw CocoaError(.fileReadUnknown) }
        return String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
          .trimmingCharacters(in: .whitespacesAndNewlines)
      }
      try await Task.sleep(for: .milliseconds(100))
    }
    child.terminate()
    throw CocoaError(.fileReadUnknown)
  }

  private func toggleOutput() {
    guard switching, !lab.changing, let overlay else { return }
    let next = !lab.showingSBS
    lab.changing = true
    Task {
      do {
        try await Task.sleep(for: .milliseconds(350))
        _ = try await command(next ? "sbs1200" : "wide")
        var confirmed = 0
        for _ in 0..<9 {
          try await Task.sleep(for: .milliseconds(400))
          guard
            let output = NSScreen.screens.first(where: {
              $0.localizedName.localizedCaseInsensitiveContains("VITURE Beast")
            }),
            let id = output.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")]
              as? CGDirectDisplayID,
            let mode = CGDisplayCopyDisplayMode(id), mode.pixelWidth == 3840,
            mode.pixelHeight == 1200,
            (try? await command("read")) == (next ? "58" : "64")
          else {
            confirmed = 0
            continue
          }
          confirmed += 1
          if confirmed < 2 { continue }
          overlay.setFrame(output.frame, display: true)
          overlay.orderFrontRegardless()
          lab.showingSBS = next
          lab.depthOn = true
          lab.changing = false
          return
        }
      } catch { NSLog("Display switch failed. Returning control to the recovery supervisor.") }
      NSApp.terminate(nil)
    }
  }
  func windowWillClose(_ notification: Notification) {
    overlay?.orderOut(nil)
    NSApp.terminate(nil)
  }
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
  func applicationWillTerminate(_ notification: Notification) {
    if lab.sensor.worker.isRunning { lab.sensor.worker.terminate() }
  }
}
