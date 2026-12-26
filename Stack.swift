import AppKit
import Carbon
import MetalKit
import ScreenCaptureKit
import SwiftUI

private func helper(_ command: String) throws -> Process {
  let process = Process()
  process.executableURL = Bundle.main.executableURL!.deletingLastPathComponent()
    .appendingPathComponent("BeastBridge")
  process.arguments = [command]
  process.standardError = FileHandle.nullDevice
  return process
}

private func request(_ command: String) async throws -> String {
  let process = try helper(command)
  let output = Pipe()
  process.standardOutput = output
  try process.run()
  for _ in 0..<100 {
    if !process.isRunning {
      let reply = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        .trimmingCharacters(in: .whitespacesAndNewlines)
      guard process.terminationStatus == 0 else {
        throw StackError(reply.isEmpty ? "USB command failed" : reply)
      }
      return reply
    }
    try await Task.sleep(for: .milliseconds(50))
  }
  process.terminate()
  throw StackError("USB timeout. Reconnect the Beast.")
}

extension NSScreen {
  var displayID: CGDirectDisplayID {
    deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? 0
  }
  static var beast: NSScreen? {
    let candidates = screens.filter {
      $0.localizedName.localizedCaseInsensitiveContains("VITURE Beast")
    }
    return candidates.count == 1 ? candidates.first : nil
  }
}

@MainActor final class Stack: NSObject, ObservableObject, NSWindowDelegate {
  @Published var status = "Choose a layout, then start the desktops or preview the grids."
  @Published var autoStart = UserDefaults.standard.object(forKey: "startOnOpen") as? Bool ?? true {
    didSet { UserDefaults.standard.set(autoStart, forKey: "startOnOpen") }
  }
  @Published private(set) var isolate =
    UserDefaults.standard.object(forKey: "isolateBeast") as? Bool ?? true
  private var originalOutput: CGRect?
  private var parkedOutput: CGRect?
  let lean = LeanController()
  var canLean: Bool { active && live && useWide && movement == .slide && usingGlasses && !busy }
  func setLean(_ enabled: Bool) {
    if !enabled { lean.stop() } else if canLean, let renderer { lean.start(renderer) }
  }
  @Published var active = false
  @Published var busy = false
  @Published var live = false
  @Published var native = UserDefaults.standard.object(forKey: "nativeTracking") as? Bool ?? true {
    didSet { UserDefaults.standard.set(native, forKey: "nativeTracking") }
  }
  @Published var usingGlasses = false
  @Published var hybrid = UserDefaults.standard.object(forKey: "hybridTracking") as? Bool ?? true {
    didSet { UserDefaults.standard.set(hybrid, forKey: "hybridTracking") }
  }
  @Published var fullHeight =
    UserDefaults.standard.object(forKey: "fullHeightLayout") as? Bool ?? true
  {
    didSet { UserDefaults.standard.set(fullHeight, forKey: "fullHeightLayout") }
  }
  @Published var restOnLower = UserDefaults.standard.object(forKey: "restOnLower") as? Bool ?? true
  {
    didSet {
      renderer?.restOnLower = restOnLower
      UserDefaults.standard.set(restOnLower, forKey: "restOnLower")
    }
  }
  var useWide: Bool { native && hybrid && fullHeight }
  enum Movement: String { case scroll, snap, stops, slide }
  var continuous: Bool { movement == .scroll || movement == .stops }
  @Published var movement =
    Movement(rawValue: UserDefaults.standard.string(forKey: "stackMovement") ?? "") ?? .slide
  {
    didSet {
      if movement != .slide { lean.stop() }
      UserDefaults.standard.set(movement.rawValue, forKey: "stackMovement")
      guard usingGlasses && useWide else { return }
      renderer?.slide = movement == .slide
      renderer?.threeStops = movement == .stops
      renderer?.continuous = continuous
      renderer?.chinScroll = continuous && chinScroll
      layout = continuous ? .both : .lower
    }
  }
  private var tiltTask: Task<Void, Never>?
  private func watchTilt(_ scene: StackRenderer) {
    tiltTask = Task { [weak self] in
      var gesture = TiltSwitch()
      var resets = scene.motion.hardwareResets
      while let self, !Task.isCancelled {
        try? await Task.sleep(for: .milliseconds(25))
        guard !Task.isCancelled else { return }
        if self.continuous || !self.chinScroll || scene.motion.age > 0.25
          || scene.motion.hardwareResets != resets
        {
          resets = scene.motion.hardwareResets
          gesture = TiltSwitch()
          continue
        }
        let pitch = scene.motion.angles.y * (self.reversePitch ? -1 : 1) * 180 / Float.pi
        if let next = gesture.observe(
          pitch: pitch, upper: scene.upperTilt, lower: scene.lowerTilt,
          now: ProcessInfo.processInfo.systemUptime), next != self.layout
        {
          self.layout = next
        }
      }
    }
  }
  @Published var chinScroll = UserDefaults.standard.object(forKey: "chinScroll") as? Bool ?? true {
    didSet {
      UserDefaults.standard.set(chinScroll, forKey: "chinScroll")
      if usingGlasses && hybrid { renderer?.chinScroll = (!useWide || continuous) && chinScroll }
    }
  }
  @Published var upperMargin =
    UserDefaults.standard.object(forKey: "upperMarginPercent") as? Double ?? 10
  {
    didSet {
      renderer?.upperMargin = Float(upperMargin / 100)
      UserDefaults.standard.set(upperMargin, forKey: "upperMarginPercent")
    }
  }
  @Published var gestureUp = UserDefaults.standard.object(forKey: "stepGestureUp") as? Double ?? 10
  {
    didSet {
      renderer?.gestureUp = Float(gestureUp)
      UserDefaults.standard.set(gestureUp, forKey: "stepGestureUp")
    }
  }
  @Published var gestureDown =
    UserDefaults.standard.object(forKey: "stepGestureDown") as? Double ?? 10
  {
    didSet {
      renderer?.gestureDown = Float(gestureDown)
      UserDefaults.standard.set(gestureDown, forKey: "stepGestureDown")
    }
  }
  @Published var upperTilt =
    UserDefaults.standard.object(forKey: "upperTiltDegrees") as? Double ?? 10
  {
    didSet {
      renderer?.upperTilt = Float(upperTilt)
      UserDefaults.standard.set(upperTilt, forKey: "upperTiltDegrees")
    }
  }
  @Published var tilt = UserDefaults.standard.object(forKey: "fullTiltDegrees") as? Double ?? 10 {
    didSet {
      renderer?.lowerTilt = Float(tilt)
      UserDefaults.standard.set(tilt, forKey: "fullTiltDegrees")
    }
  }
  @Published var assist = UserDefaults.standard.object(forKey: "centerPercent") as? Double ?? 35 {
    didSet {
      renderer?.centering = Float(assist / 100)
      UserDefaults.standard.set(assist, forKey: "centerPercent")
    }
  }
  @Published var stickiness =
    UserDefaults.standard.object(forKey: "chinHoldDegrees") as? Double ?? 2.5
  {
    didSet {
      renderer?.stickiness = Float(stickiness)
      UserDefaults.standard.set(stickiness, forKey: "chinHoldDegrees")
    }
  }
  @Published var horizontal =
    UserDefaults.standard.object(forKey: "r1HorizontalPixels") as? Double ?? 0
  {
    didSet {
      renderer?.horizontalPixels = Float(horizontal)
      UserDefaults.standard.set(horizontal, forKey: "r1HorizontalPixels")
    }
  }
  @Published var vertical =
    UserDefaults.standard.object(forKey: "r1VerticalPixels") as? Double ?? 0
  {
    didSet {
      renderer?.verticalPixels = Float(vertical)
      UserDefaults.standard.set(vertical, forKey: "r1VerticalPixels")
    }
  }
  @Published var rollCorrection = UserDefaults.standard.double(forKey: "r1RollDegrees") {
    didSet {
      renderer?.rollDegrees = Float(rollCorrection)
      UserDefaults.standard.set(rollCorrection, forKey: "r1RollDegrees")
    }
  }
  var slideHeight: Int {
    Int(
      (1200 * SlideAlignment(vertical: Float(vertical / 600), degrees: Float(rollCorrection)).fit)
        .rounded())
  }
  func centerChin() {
    renderer?.resetChin()
    lean.zero()
  }
  @Published var layout = StackRenderer.Layout.both {
    didSet {
      if usingGlasses {
        renderer?.layout = layout
        // Follow a switch only when the pointer is already on the previous desktop.
        if useWide, live, layout != oldValue, layout != .both, oldValue != .both,
          ids.count == 2, NSEvent.pressedMouseButtons == 0
        {
          let source = CGDisplayBounds(ids[oldValue == .lower ? 0 : 1])
          let destination = CGDisplayBounds(ids[layout == .lower ? 0 : 1])
          if let cursor = CGEvent(source: nil)?.location, source.contains(cursor) {
            CGWarpMouseCursorPosition(
              CGPoint(
                x: cursor.x - source.minX + destination.minX,
                y: cursor.y - source.minY + destination.minY))
          }
        }
      }
    }
  }
  @Published var zoom = UserDefaults.standard.object(forKey: "stackZoom") as? Double ?? 115 {
    didSet {
      UserDefaults.standard.set(zoom, forKey: "stackZoom")
      renderer?.zoom = Float(zoom / 100)
    }
  }
  @Published var width = UserDefaults.standard.object(forKey: "width") as? Double ?? 52.0 {
    didSet {
      UserDefaults.standard.set(width, forKey: "width")
      update()
    }
  }
  @Published var gap = UserDefaults.standard.object(forKey: "gap") as? Double ?? 1.0 {
    didSet {
      UserDefaults.standard.set(gap, forKey: "gap")
      update()
    }
  }
  @Published var reversePitch =
    UserDefaults.standard.object(forKey: "reversePitch") as? Bool ?? false
  {
    didSet {
      UserDefaults.standard.set(reversePitch, forKey: "reversePitch")
      update()
    }
  }
  @Published var reverseYaw = UserDefaults.standard.object(forKey: "reverseYaw") as? Bool ?? false {
    didSet {
      UserDefaults.standard.set(reverseYaw, forKey: "reverseYaw")
      update()
    }
  }
  @Published var permitted = CGPreflightScreenCaptureAccess()
  private var streams: [SCStream] = []
  private var captureID = UUID()
  private var wakePolicy = WakePolicy()
  private var lostReason = "Lost a display or tracking signal."
  private var recovering = false
  var sleeping: Bool { wakePolicy.sleeping }
  var recoveryPending: Bool { recovering || (live && wakePolicy.pending) }

  func prepareForSleep() {
    wakePolicy.sleep()
    guard live else { return }
    lean.stop()
    status = "Waiting for displays to wake…"
    renderer?.view.isPaused = true
    window?.orderOut(nil)
    NSLog("Lumen paused live displays for sleep")
  }

  func didWake() {
    wakePolicy.wake(at: ProcessInfo.processInfo.systemUptime, live: live)
    if live && wakePolicy.pending { status = "Waiting for the Beast to reconnect…" }
  }

  private func recoverAfterWake(_ scene: StackRenderer) async {
    guard live, !busy, !recovering, renderer === scene else { return }
    guard CGPreflightScreenCaptureAccess() else {
      await stop("Screen Recording access is required to restore desktops.")
      return
    }
    recovering = true
    busy = true
    defer {
      recovering = false
      busy = false
    }
    status = "Restoring desktops…"
    let savedLayout = layout
    let outputMode = NSScreen.beast.flatMap { CGDisplayCopyDisplayMode($0.displayID) }
    let modeReady =
      !usingGlasses
      || (outputMode?.pixelWidth == (useWide ? 3840 : 1920) && outputMode?.pixelHeight == 1200)
    let poseReady = process == nil || (process?.isRunning == true && scene.motion.age < 2)
    if ids.count == 2 && ids.allSatisfy({ CGDisplayIsActive($0) == 1 }) && modeReady && poseReady {
      for attempt in 1...2 {
        guard live, renderer === scene, !sleeping else { return }
        endCaptures()
        scene.renewFeeds()
        do {
          try await startCaptures(scene)
          guard live, renderer === scene, !sleeping, let output = NSScreen.beast else { return }
          updateRouting(scene, output: output)
          window?.setFrame(output.frame, display: true)
          scene.view.isPaused = false
          window?.orderFrontRegardless()
          status = "Desktops restored. Hold R1 to recenter."
          NSLog("Lumen resumed both captures on existing displays")
          return
        } catch {
          NSLog("Lumen capture restore attempt %d failed: %@", attempt, error.localizedDescription)
          if attempt == 1 { try? await Task.sleep(for: .seconds(2)) }
        }
      }
    }
    guard live, renderer === scene, !sleeping else { return }
    NSLog("Lumen rebuilding desktop session after wake")
    // This task is the old watchdog. Leave it running until the new session
    // owns a replacement, so cleanup cannot cancel its own restart.
    watchdog = nil
    let savedMode = originalMode
    await stop("Restoring the workspace…")
    guard !sleeping, NSScreen.beast != nil, CGPreflightScreenCaptureAccess() else { return }
    await start(true)
    if live {
      if let savedMode { originalMode = savedMode }
      if usingGlasses { layout = savedLayout }
    }
  }
  private var renderer: StackRenderer?
  private var window: NSWindow?
  private var process: Process?
  private var pipe: Pipe?
  private var originalMode: String?
  var recenterStatus: String {
    guard let motion = renderer?.motion, motion.hasListener else { return "Use ⌃⌥C to zero pitch." }
    return !motion.hasRecenter
      ? "Hold R1 to recenter and zero pitch." : "R1 pitch resets · \(motion.hardwareResets)"
  }
  var telemetry: String {
    guard let renderer else { return "" }
    let a = renderer.motion.angles * (180 / Float.pi)
    let up = reversePitch ? -a.y : a.y
    return String(
      format: "Pitch %+.1f°    Yaw %+.1f°    Roll %+.1f°", up, reverseYaw ? -a.x : a.x, a.z)
  }
  private var ids: [CGDirectDisplayID] = []
  private var watchdog: Task<Void, Never>?
  private var shortcuts: [EventHotKeyRef] = []
  private var handler: EventHandlerRef?
  private var focusedUpper = false
  private var stopping = false

  func installKeys() {
    var event = EventTypeSpec(
      eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    InstallEventHandler(
      GetApplicationEventTarget(),
      { _, ev, ptr in
        guard let ptr, let ev else { return OSStatus(eventNotHandledErr) }
        var key = EventHotKeyID()
        GetEventParameter(
          ev, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
          MemoryLayout<EventHotKeyID>.size, nil, &key)
        let model = Unmanaged<Stack>.fromOpaque(ptr).takeUnretainedValue()
        let id = key.id
        Task { @MainActor in
          switch id {
          case 1: model.focus(false)
          case 2: model.focus(true)
          case 3: await model.stop()
          case 4: if model.movement != .slide || !model.useWide { model.layout = .both }
          case 5: model.centerChin()
          default: break
          }
        }
        return noErr
      }, 1, &event, Unmanaged.passUnretained(self).toOpaque(), &handler)
    var keys = [kVK_DownArrow, kVK_UpArrow, kVK_Escape]
    if usingGlasses { keys.append(kVK_ANSI_0) }
    if usingGlasses && hybrid { keys.append(kVK_ANSI_C) }
    for (i, code) in keys.enumerated() {
      var token: EventHotKeyRef?
      let key = EventHotKeyID(signature: 0x4C55_4D53, id: UInt32(i + 1))
      if RegisterEventHotKey(
        UInt32(code), UInt32(controlKey | optionKey), key, GetApplicationEventTarget(), 0, &token)
        == noErr,
        let token
      {
        shortcuts.append(token)
      }
    }
  }

  func update() {
    guard let renderer else { return }
    renderer.halfWidth = Float(width * .pi / 360)
    renderer.gap = Float(gap * .pi / 180)
    renderer.offset = focusedUpper ? renderer.halfWidth * 2 * 1080 / 2560 + renderer.gap : 0
    renderer.invertPitch = reversePitch
    renderer.invertYaw = reverseYaw
  }

  func focus(_ upper: Bool) {
    if usingGlasses {
      layout = upper ? .upper : .lower
      return
    }
    focusedUpper = upper
    renderer?.motion.center()
    update()
  }

  func allow() {
    if CGPreflightScreenCaptureAccess() {
      permitted = true
      return
    }
    permitted = CGRequestScreenCaptureAccess()
    if !permitted {
      NSWorkspace.shared.open(
        URL(
          string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
      status = "Enable Lumen in Screen Recording, then quit and reopen it."
    }
  }

  func start(_ desktop: Bool, glassesPreview: Bool = false) async {
    let onGlasses = desktop || glassesPreview
    guard !busy && !active && !sleeping else { return }
    busy = true
    defer { busy = false }
    do {
      if desktop && !CGPreflightScreenCaptureAccess() {
        allow()
        return
      }
      guard NSScreen.beast != nil, let gpu = MTLCreateSystemDefaultDevice() else {
        throw StackError("Connect one VITURE Beast.")
      }
      guard
        !NSWorkspace.shared.runningApplications.contains(where: {
          ["SpaceWalker", "Immersive3D", "Immersive 3D"].contains($0.localizedName ?? "")
        })
      else { throw StackError("Quit SpaceWalker and Immersive 3D first.") }
      let scene = try StackRenderer(device: gpu)
      renderer = scene
      update()
      usingGlasses = onGlasses && native
      if onGlasses {
        status = "Checking the glasses…"
        let mode = try await request("read")
        let tracking = try await request("tracking")
        guard ["52", "64"].contains(mode), ["0", "1", "2"].contains(tracking) else {
          throw StackError("Start from Single or Ultrawide 1200p at 60 Hz.")
        }
        if usingGlasses {
          let target = useWide ? "64" : "52"
          if mode != target {
            originalMode = mode
            _ = try await request(useWide ? "wide" : "single")
          }
          try await waitForScreen(useWide ? 3840 : 1920)
          // The USB status may still report the old mode after macOS sees the new signal.
          var reported = try await request("read")
          for _ in 0..<5 {
            if reported == target { break }
            try await Task.sleep(for: .milliseconds(600))
            reported = try await request("read")
          }
          guard reported == target else {
            throw StackError("Expected mode \(target), received \(reported).")
          }
          if try await request("tracking") != "1" {
            _ = try await request("anchor")
          }
          guard try await request("tracking") == "1" else {
            throw StackError("Select Anchor with R1, then retry.")
          }
          scene.zoom = useWide ? 1 : Float(zoom / 100)
          scene.restOnLower = restOnLower
          scene.fullHeight = useWide
          scene.slide = useWide && movement == .slide
          scene.threeStops = useWide && movement == .stops
          scene.continuous = useWide && continuous
          layout = useWide && !continuous ? .lower : .both
        } else {
          originalMode = mode
        }
      }
      if !usingGlasses || hybrid {
        status = "Checking head tracking…"
        let tracker = try helper(onGlasses && !usingGlasses ? "host" : "pose")
        let channel = Pipe()
        pipe = channel
        channel.fileHandleForReading.readabilityHandler = { [weak scene] handle in
          let bytes = handle.availableData
          if bytes.isEmpty {
            handle.readabilityHandler = nil
            return
          }
          scene?.motion.receive(bytes)
        }
        tracker.standardOutput = channel
        try tracker.run()
        process = tracker
        for _ in 0..<40 {
          if scene.motion.age < 0.5 { break }
          try await Task.sleep(for: .milliseconds(100))
        }
        guard scene.motion.age < 0.5 else {
          throw StackError("No pose samples. Reconnect the glasses.")
        }
        if onGlasses && !usingGlasses { try await waitForScreen(1920) }
      }
      if desktop {
        try await desktops(scene)
        scene.displayFrames = try ids.map { id in
          guard let screen = NSScreen.screens.first(where: { $0.displayID == id }) else {
            throw StackError("A desktop disappeared during setup.")
          }
          return screen.frame
        }
        scene.preview = false
      }
      guard usingGlasses || scene.motion.age < 1 else {
        throw StackError("Tracking stopped during setup.")
      }
      guard
        let output = onGlasses
          ? NSScreen.beast
          : NSScreen.screens.first(where: { CGDisplayIsBuiltin($0.displayID) != 0 })
            ?? NSScreen.main
      else { throw StackError("Display disappeared.") }
      let rect =
        onGlasses
        ? output.frame
        : NSRect(
          x: output.visibleFrame.minX + 20, y: output.visibleFrame.minY + 35,
          width: min(880, output.visibleFrame.width * 0.54),
          height: min(550, output.visibleFrame.width * 0.54 / 1.6))
      let panel = NSWindow(
        contentRect: rect, styleMask: onGlasses ? [.borderless] : [.titled, .closable, .resizable],
        backing: .buffered, defer: false)
      window = panel
      panel.isReleasedWhenClosed = false
      panel.title = "Lumen · Upper blue / Lower mint"
      panel.contentView = scene.view
      panel.delegate = self
      if onGlasses {
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.level = .init(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 2)
        panel.ignoresMouseEvents = !desktop
        if desktop { updateRouting(scene, output: output) }
        panel.setFrame(output.frame, display: true)
      }
      panel.orderFrontRegardless()
      if usingGlasses && hybrid {
        scene.invertPitch = reversePitch
        scene.horizontalPixels = Float(horizontal)
        scene.verticalPixels = Float(vertical)
        scene.rollDegrees = Float(rollCorrection)
        scene.gestureUp = Float(gestureUp)
        scene.gestureDown = Float(gestureDown)
        scene.upperTilt = Float(upperTilt)
        scene.upperMargin = Float(upperMargin / 100)
        scene.lowerTilt = Float(tilt)
        scene.stickiness = Float(stickiness)
        scene.centering = Float(assist / 100)
        scene.chinScroll = (!useWide || continuous) && chinScroll
        scene.resetChin()
      }
      if !usingGlasses { focus(false) }
      active = true
      live = desktop
      installKeys()
      status =
        desktop
        ? "Center lower while looking ahead. Raise your chin to see Lumen Upper. Pitch should increase."
        : "Look up toward the blue grid. Use the direction toggles if motion is reversed."
      if usingGlasses {
        status =
          "Hold R1 to recenter in Anchor. Tap R1 to cycle tracking modes. Use ⌃⌥0 for both screens."
      }
      if usingGlasses && hybrid {
        status =
          "Face forward to set your center. Lower the tilt angle to reach each screen sooner."
      }
      if usingGlasses && useWide {
        status =
          "Hold R1 facing forward to set your resting angle."
        watchTilt(scene)
      }
      if shortcuts.count < (usingGlasses ? (hybrid ? 5 : 4) : 3) {
        status += " Some shortcuts are in use. Use the buttons here."
      }
      watchdog = Task { [weak self] in
        while let self, !Task.isCancelled {
          try? await Task.sleep(for: .seconds(1))
          if Task.isCancelled { return }
          if self.busy || self.sleeping || self.recovering { continue }
          let now = ProcessInfo.processInfo.systemUptime
          if self.live && self.wakePolicy.pending {
            switch self.wakePolicy.action(at: now, connected: NSScreen.beast != nil) {
            case .wait: continue
            case .restore:
              await self.recoverAfterWake(scene)
              if self.renderer !== scene { return }
              continue
            case .close:
              await self.stop(self.lostReason)
              return
            }
          }
          if self.usingGlasses && self.hybrid && self.chinScroll && scene.motion.age > 2 {
            scene.chinScroll = false
            self.status =
              "Pitch feed lost. Native anchoring is still active. Stop and restart to reconnect."
          }
          let online = NSScreen.screens.map(\.displayID)
          if NSScreen.beast == nil || (!self.usingGlasses && scene.motion.age > 2)
            || !self.ids.allSatisfy(online.contains)
          {
            if self.live {
              self.lostReason = "Lost a display or tracking signal."
              self.wakePolicy.interrupted(at: now)
              continue
            }
            await self.stop("Lost a display or tracking signal.")
            return
          }
        }
      }
    } catch { await stop(error.localizedDescription, force: true) }
  }

  func waitForScreen(_ width: Int) async throws {
    var stable = 0
    for _ in 0..<60 {
      try await Task.sleep(for: .milliseconds(250))
      if let screen = NSScreen.beast, let mode = CGDisplayCopyDisplayMode(screen.displayID),
        mode.pixelWidth == width, mode.pixelHeight == 1200
      {
        stable += 1
        if stable == 4 { return }
      } else {
        stable = 0
      }
    }
    throw StackError("The Beast did not settle at \(width) × 1200.")
  }

  private func updateRouting(_ scene: StackRenderer, output: NSScreen) {
    guard ids.count == 2, ids.allSatisfy({ CGDisplayIsActive($0) == 1 }) else {
      scene.pointerRouter = nil
      return
    }
    let physical = NSScreen.screens.filter {
      !ids.contains($0.displayID) && $0.displayID != output.displayID
    }
    let laptop = physical.first { CGDisplayIsBuiltin($0.displayID) != 0 } ?? physical.first
    let frames = ids.compactMap { id in NSScreen.screens.first { $0.displayID == id }?.frame }
    if frames.count == 2 { scene.displayFrames = frames }
    scene.pointerRouter = StackPointer(
      output: CGDisplayBounds(output.displayID),
      lower: CGDisplayBounds(ids[0]), upper: CGDisplayBounds(ids[1]),
      laptop: laptop.map { CGDisplayBounds($0.displayID) },
      isolate: isolate && !physical.isEmpty && CGDisplayIsMain(output.displayID) == 0,
      physical: physical.map { CGDisplayBounds($0.displayID) })
  }

  func refreshGeometry() {
    guard live, !busy, let scene = renderer, let output = NSScreen.beast else { return }
    if window?.frame != output.frame { window?.setFrame(output.frame, display: true) }
    updateRouting(scene, output: output)
  }

  private func position(_ changes: [(CGDirectDisplayID, CGPoint)]) throws {
    var config: CGDisplayConfigRef?
    guard CGBeginDisplayConfiguration(&config) == .success, let config else {
      throw StackError("Cannot arrange displays.")
    }
    for (id, point) in changes {
      guard CGConfigureDisplayOrigin(config, id, Int32(point.x), Int32(point.y)) == .success else {
        CGCancelDisplayConfiguration(config)
        throw StackError("Could not place the displays.")
      }
    }
    guard CGCompleteDisplayConfiguration(config, .forSession) == .success else {
      throw StackError("Display arrangement failed.")
    }
  }

  private func arrange(isolating: Bool) throws {
    guard let output = NSScreen.beast, ids.count == 2 else {
      throw StackError("Check the Beast connection.")
    }
    let id = output.displayID
    let current = CGDisplayBounds(id)
    let others = NSScreen.screens.filter { $0.displayID != id && !ids.contains($0.displayID) }.map {
      CGDisplayBounds($0.displayID)
    }
    let park = isolating && CGDisplayIsMain(id) == 0 && !others.isEmpty
    let restore =
      !park && StackPlacement.matchesParking(current, parkedOutput) ? originalOutput : nil
    let placement = StackPlacement(
      screens: others, beast: restore ?? current, park: park,
      desktopHeight: CGDisplayBounds(ids[1]).height)
    var changes = [(ids[0], placement.lower), (ids[1], placement.upper)]
    if let point = placement.output ?? restore?.origin { changes.append((id, point)) }
    try position(changes)
    parkedOutput = placement.output.map { CGRect(origin: $0, size: current.size) }
  }

  func setIsolation(_ enabled: Bool) async {
    guard !busy, enabled != isolate else { return }
    if live {
      busy = true
      do {
        if enabled, let output = NSScreen.beast {
          originalOutput = CGDisplayBounds(output.displayID)
        }
        try arrange(isolating: enabled)
        try await Task.sleep(for: .milliseconds(450))
      } catch {
        status = error.localizedDescription
        busy = false
        return
      }
      busy = false
    }
    isolate = enabled
    UserDefaults.standard.set(enabled, forKey: "isolateBeast")
    refreshGeometry()
  }

  func desktops(_ scene: StackRenderer) async throws {
    status = "Creating the two desktops…"
    originalOutput = NSScreen.beast.map { CGDisplayBounds($0.displayID) }
    for i in 0...1 {
      let id = createStackDisplay(Int32(i))
      guard id != 0 else { throw StackError("macOS refused virtual display creation.") }
      ids.append(id)
      try await Task.sleep(for: .milliseconds(600))
    }
    guard ids[0] != ids[1],
      ids.allSatisfy({ CGDisplayIsActive($0) == 1 && CGDisplayIsInMirrorSet($0) == 0 })
    else {
      throw StackError("Virtual displays were unavailable or mirrored.")
    }
    try arrange(isolating: isolate)
    try await Task.sleep(for: .milliseconds(600))
    try await startCaptures(scene)
  }

  private func startCaptures(_ scene: StackRenderer) async throws {
    let generation = UUID()
    captureID = generation
    let content = try await SCShareableContent.excludingDesktopWindows(
      false, onScreenWindowsOnly: true)
    for (i, id) in ids.enumerated() {
      guard let screen = content.displays.first(where: { $0.displayID == id }) else {
        throw StackError("Virtual display missing from ScreenCaptureKit.")
      }
      let settings = SCStreamConfiguration()
      settings.width = 2560
      settings.height = 1080
      settings.pixelFormat = kCVPixelFormatType_32BGRA
      settings.minimumFrameInterval = CMTime(value: 1, timescale: 60)
      settings.queueDepth = 3
      settings.showsCursor = true
      let feed = scene.feeds[i]
      feed.failed = { [weak self] error in
        Task { @MainActor in
          guard let self, self.captureID == generation else { return }
          self.lostReason = error.localizedDescription
          self.wakePolicy.interrupted(at: ProcessInfo.processInfo.systemUptime)
        }
      }
      let stream = SCStream(
        filter: SCContentFilter(display: screen, excludingWindows: []), configuration: settings,
        delegate: feed)
      try stream.addStreamOutput(
        feed, type: .screen, sampleHandlerQueue: DispatchQueue(label: "lumen.capture.\(i)"))
      streams.append(stream)
      try await stream.startCapture()
    }
    for _ in 0..<40 {
      if scene.feeds.allSatisfy({ $0.buffer != nil }) { return }
      try await Task.sleep(for: .milliseconds(100))
    }
    throw StackError("Desktop frames did not arrive.")
  }

  func windowWillClose(_ notification: Notification) { Task { await stop() } }

  // App termination must not wait on a capture callback that needs the run loop.
  private func endCaptures() {
    captureID = UUID()
    for stream in streams { stream.stopCapture(completionHandler: nil) }
    streams = []
  }

  func stop(_ reason: String = "Stopped.", force: Bool = false) async {
    guard !stopping && (active || force) else { return }
    stopping = true
    wakePolicy.clear()
    lean.stop()
    busy = true
    status = "Closing the stack…"
    active = false
    live = false
    tiltTask?.cancel()
    tiltTask = nil
    watchdog?.cancel()
    watchdog = nil
    for key in shortcuts { UnregisterEventHotKey(key) }
    shortcuts = []
    if let handler {
      RemoveEventHandler(handler)
      self.handler = nil
    }
    window?.delegate = nil
    window?.close()
    window = nil
    if process?.isRunning == true { process?.terminate() }
    renderer?.pointerRouter = nil
    endCaptures()
    renderer = nil
    if !ids.isEmpty {
      releaseStackDisplays()
      ids = []
      try? await Task.sleep(for: .milliseconds(600))
    }
    for _ in 0..<80 where process?.isRunning == true {
      try? await Task.sleep(for: .milliseconds(100))
    }
    let restored = process?.isRunning == false && process?.terminationStatus == 0
    process = nil
    pipe?.fileHandleForReading.readabilityHandler = nil
    pipe = nil
    var final = reason
    if let parkedOutput, let originalOutput, let output = NSScreen.beast,
      StackPlacement.matchesParking(CGDisplayBounds(output.displayID), parkedOutput),
      CGDisplayIsMain(output.displayID) == 0
    {
      do { try position([(output.displayID, originalOutput.origin)]) } catch {
        final += " Check the Beast position in Displays."
      }
    }
    parkedOutput = nil
    originalOutput = nil
    if let originalMode, !recovering {
      if usingGlasses && NSScreen.beast != nil {
        do {
          _ = try await request(originalMode == "64" ? "wide" : "single")
          try await waitForScreen(originalMode == "64" ? 3840 : 1920)
        } catch { final += " Restore your previous display mode on the glasses." }
      } else if restored {
        do { try await waitForScreen(originalMode == "64" ? 3840 : 1920) } catch {
          final += " Check your display mode on the glasses."
        }
      } else {
        final += " Reconnect the Beast to restore native tracking."
      }
    }
    usingGlasses = false
    originalMode = nil
    status = final
    busy = false
    stopping = false
  }
}

@MainActor final class StackDelegate: NSObject, NSApplicationDelegate {
  let stack = Stack()
  private var launchLean = CommandLine.arguments.contains("--test-lean")
  let session = Session()
  let login = LoginItem()
  private var trigger = ConnectionTrigger()
  private var pendingConnection: Task<Void, Never>?
  private var controls: NSWindow?

  func showControls() {
    login.refresh()
    session.refresh()
    if controls == nil {
      let content = LumenWindow(stack: stack, device: session)
      let window = NSWindow(contentViewController: NSHostingController(rootView: content))
      window.title = "Lumen"
      window.styleMask = [.titled, .closable, .resizable, .miniaturizable]
      window.setContentSize(NSSize(width: 610, height: 735))
      window.isReleasedWhenClosed = false
      window.center()
      window.setFrameAutosaveName("LumenControls")
      controls = window
    }
    NSApp.activate(ignoringOtherApps: true)
    controls?.makeKeyAndOrderFront(nil)
  }

  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
    showControls()
    return true
  }

  func applicationDidChangeScreenParameters(_ notification: Notification) {
    scheduleConnectionCheck()
  }

  private func scheduleConnectionCheck() {
    pendingConnection?.cancel()
    guard !stack.sleeping else { return }
    pendingConnection = Task { [weak self] in
      do { try await Task.sleep(for: .milliseconds(1200)) } catch { return }
      guard let self, !self.stack.sleeping else { return }
      self.session.refresh()
      self.stack.refreshGeometry()
      let connected = NSScreen.beast != nil
      let busy = self.stack.busy || self.session.busy
      if busy || self.stack.recoveryPending {
        self.scheduleConnectionCheck()
        return
      }
      guard
        self.trigger.observe(
          connected: connected, enabled: self.stack.autoStart, busy: busy,
          active: self.stack.active)
      else { return }
      self.stack.permitted = CGPreflightScreenCaptureAccess()
      guard self.stack.permitted else {
        self.stack.status = "Allow screen recording to start the desktops."
        return
      }
      self.pendingConnection = nil
      await self.stack.start(true)
      if self.launchLean && self.stack.canLean {
        self.launchLean = false
        self.showControls()
        self.stack.setLean(true)
      }
    }
  }

  @objc private func willSleep(_ notification: Notification) {
    pendingConnection?.cancel()
    stack.prepareForSleep()
  }
  @objc private func didWake(_ notification: Notification) {
    stack.didWake()
    scheduleConnectionCheck()
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    let center = NSWorkspace.shared.notificationCenter
    for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification] {
      center.addObserver(self, selector: #selector(willSleep(_:)), name: name, object: nil)
    }
    for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
      center.addObserver(self, selector: #selector(didWake(_:)), name: name, object: nil)
    }
    let controlsOnly =
      CommandLine.arguments.contains("--controls") || NSEvent.modifierFlags.contains(.shift)
    signal(SIGPIPE, SIG_IGN)
    session.refresh()
    if CommandLine.arguments.contains("--enable-login") { login.setEnabled(true) }
    if controlsOnly {
      _ = trigger.observe(
        connected: NSScreen.beast != nil, enabled: false, busy: false, active: false)
      showControls()
      return
    }
    if CommandLine.arguments.contains("--live-stops")
      || CommandLine.arguments.contains("--live-slide")
    {
      stack.hybrid = true
      stack.fullHeight = true
      stack.movement = CommandLine.arguments.contains("--live-slide") ? .slide : .stops
      Task { await stack.start(true) }
    } else if CommandLine.arguments.contains("--preview-native") {
      if CommandLine.arguments.contains("--zoom-115") { stack.zoom = 115 }
      stack.hybrid = CommandLine.arguments.contains("--hybrid")
      stack.fullHeight = CommandLine.arguments.contains("--full-height")
      Task { await stack.start(false, glassesPreview: true) }
    } else {
      scheduleConnectionCheck()
    }
  }
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    if stack.busy || session.busy { return .terminateCancel }
    pendingConnection?.cancel()
    guard stack.active else { return .terminateNow }
    Task {
      await stack.stop()
      sender.reply(toApplicationShouldTerminate: true)
    }
    return .terminateLater
  }
}

struct LeanPanel: View {
  @ObservedObject var stack: Stack
  @ObservedObject var controller: LeanController
  var body: some View {
    GroupBox {
      VStack(alignment: .leading, spacing: 10) {
        HStack {
          Toggle("Lean to zoom", isOn: Binding(get: { controller.enabled }, set: stack.setLean))
            .toggleStyle(.switch).controlSize(.small)
          Spacer()
          if controller.enabled {
            Text("\(controller.percent)%").monospacedDigit()
            Button("Zero lean") { controller.zero() }
          }
        }
        Text(
          controller.status.isEmpty
            ? "Uses the Beast camera locally while enabled. Hold R1 to reset." : controller.status
        )
        .font(.callout).foregroundStyle(.secondary)
        if controller.enabled {
          Grid(alignment: .leading, horizontalSpacing: 12) {
            GridRow {
              Text("Sensitivity")
              Picker("Sensitivity", selection: $controller.sensitivity) {
                ForEach([2.0, 4.0, 6.0], id: \.self) { value in Text("\(Int(value))×").tag(value) }
              }.pickerStyle(.segmented).labelsHidden()
            }
            GridRow {
              Text("Maximum zoom")
              Slider(value: $controller.cap, in: 105...142, step: 1).accessibilityLabel(
                "Maximum zoom")
              Text("\(Int(controller.cap))%").monospacedDigit()
            }
            GridRow {
              Text("Smoothing")
              Slider(value: $controller.smoothing, in: 0.5...2, step: 0.1).accessibilityLabel(
                "Smoothing")
              Text(String(format: "%.1f×", controller.smoothing)).monospacedDigit()
            }
          }
        }
      }.padding(6)
    }
  }
}

struct Controls: View {
  @ObservedObject var model: Stack
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack {
        Label(
          model.active ? (model.live ? "Live desktops" : "Grid preview") : "Stacked desktops",
          systemImage: "rectangle.on.rectangle"
        )
        .font(.headline)
        Spacer()
        if model.busy { ProgressView().controlSize(.small) }
        Toggle("Start on connect", isOn: $model.autoStart).toggleStyle(.switch).controlSize(.small)
      }
      Toggle(
        "Keep cursor off Beast",
        isOn: Binding(
          get: { model.isolate },
          set: { enabled in
            Task { await model.setIsolation(enabled) }
          })
      ).disabled(model.busy)
      Text(model.status).fixedSize(horizontal: false, vertical: true).frame(
        minHeight: 38, alignment: .topLeading)
      if model.useWide {
        Picker("Movement", selection: $model.movement) {
          Text("Three stops").tag(Stack.Movement.stops)
          Text("Scroll").tag(Stack.Movement.scroll)
          Text("Slide").tag(Stack.Movement.slide)
          Text("Snap").tag(Stack.Movement.snap)
        }.pickerStyle(.segmented).disabled(model.busy)
      }
      if model.canLean { LeanPanel(stack: model, controller: model.lean) }
      if model.active {
        if model.usingGlasses {
          Picker("View", selection: $model.layout) {
            if !model.useWide || model.movement != .slide {
              Text(model.useWide && model.continuous ? "Auto  ⌃⌥0" : "Both  ⌃⌥0").tag(
                StackRenderer.Layout.both)
            }
            Text("Upper  ⌃⌥↑").tag(StackRenderer.Layout.upper)
            Text("Lower  ⌃⌥↓").tag(StackRenderer.Layout.lower)
          }.pickerStyle(.segmented)
          if model.hybrid {
            HStack {
              Toggle(
                model.useWide && model.movement != .scroll ? "Tilt gestures" : "Chin scroll",
                isOn: $model.chinScroll)
              Toggle("Reverse pitch", isOn: $model.reversePitch)
              Spacer()
              Button("Zero pitch  ⌃⌥C") { model.centerChin() }
            }
            if model.layout == .both || model.useWide {
              Grid(alignment: .leading, horizontalSpacing: 12) {
                GridRow {
                  Text("R1 horizontal offset")
                  Slider(value: $model.horizontal, in: -60...60, step: 1)
                    .accessibilityLabel("R1 horizontal offset")
                    .help("Positive moves right. Available side margins limit the shift.")
                  Text(String(format: "%+.0f px", model.horizontal)).monospacedDigit()
                  Button("Reset") { model.horizontal = 0 }
                }
                if !model.useWide || model.movement == .slide {
                  GridRow {
                    Text("R1 vertical offset")
                    Slider(value: $model.vertical, in: -60...60, step: 1)
                      .accessibilityLabel("R1 vertical offset")
                      .help("Positive moves up. Fit limits the shift to the available margin.")
                    Text(String(format: "%+.0f px", model.vertical)).monospacedDigit()
                    Button("Reset") { model.vertical = 0 }
                  }
                }
                if model.useWide && model.movement == .slide {
                  GridRow {
                    Text("R1 rotation")
                    Slider(value: $model.rollCorrection, in: -3...3, step: 0.1)
                      .accessibilityLabel("R1 rotation")
                      .help("Positive raises the left edge. Negative raises the right edge.")
                    Text(String(format: "%+.1f°", model.rollCorrection)).monospacedDigit()
                    Button("Reset") { model.rollCorrection = 0 }
                  }
                }
              }
            }
            if model.useWide && model.movement == .slide {
              HStack {
                Text("Alignment presets").foregroundStyle(.secondary)
                Button("Neutral") {
                  model.horizontal = 0
                  model.vertical = 0
                }
                Button("Up and right (+60 px)") {
                  model.horizontal = 60
                  model.vertical = 60
                }
              }
            }
            TimelineView(.periodic(from: .now, by: 0.15)) { _ in
              Text(model.recenterStatus).font(.callout)
              if model.useWide && model.movement == .slide
                && (model.vertical != 0 || abs(model.rollCorrection) > 0.001)
              {
                Text(
                  "After R1 · \(model.slideHeight) px high. Reset vertical and rotation for full height."
                )
                .font(.caption).foregroundStyle(.secondary)
              }
              Text(model.telemetry).font(.system(.caption, design: .monospaced))
            }
          }
          Button("Stop  ⌃⌥⎋") { Task { await model.stop() } }
        } else {
          TimelineView(.periodic(from: .now, by: 0.1)) { _ in
            Text(model.telemetry).font(.system(.caption, design: .monospaced))
          }
          HStack {
            Button("Center upper  ⌃⌥↑") { model.focus(true) }
            Button("Center lower  ⌃⌥↓") { model.focus(false) }
            Spacer()
            Button("Stop  ⌃⌥⎋") { Task { await model.stop() } }.tint(.red)
          }
        }
      } else {
        Picker("Tracking", selection: $model.native) {
          Text("Beast · native").tag(true)
          Text("Mac · experimental").tag(false)
        }.pickerStyle(.segmented).disabled(model.busy)
        if model.native {
          Toggle("Hybrid head gestures", isOn: $model.hybrid)
            .disabled(model.busy)
            .onChange(of: model.hybrid) { _, enabled in
              if enabled { model.chinScroll = true }
            }
        }
        if model.native && model.hybrid {
          Toggle("Full height · Ultrawide", isOn: $model.fullHeight).disabled(
            model.busy)
        }
        HStack {
          if !model.native { Button("Mac preview") { Task { await model.start(false) } } }
          Spacer()
          Button("Test in glasses") { Task { await model.start(false, glassesPreview: true) } }
          if model.permitted {
            Button("Start desktops") { Task { await model.start(true) } }.buttonStyle(
              .borderedProminent)
          } else {
            Button("Allow screen recording…") { model.allow() }.buttonStyle(.borderedProminent)
          }
        }.disabled(model.busy)
      }
      if model.native {
        Grid(alignment: .leading, horizontalSpacing: 12) {
          if model.useWide && model.movement == .stops {
            GridRow {
              Text("Tilt up")
              Slider(value: $model.gestureUp, in: 6...25, step: 0.5).accessibilityLabel("Tilt up")
              Text(String(format: "%.1f°", model.gestureUp)).monospacedDigit()
            }
            GridRow {
              Text("Tilt down")
              Slider(value: $model.gestureDown, in: 6...25, step: 0.5).accessibilityLabel(
                "Tilt down")
              Text(String(format: "%.1f°", model.gestureDown)).monospacedDigit()
            }
          } else {
            if !model.useWide || model.continuous {
              GridRow {
                Text("Stickiness")
                Slider(value: $model.stickiness, in: 0...4, step: 0.5)
                  .accessibilityLabel("Stickiness")
                  .help("How far you can relax your chin before scrolling reverses.")
                Text(String(format: "%.1f°", model.stickiness)).monospacedDigit()
              }
            }
            GridRow {
              Text("Upper tilt")
              Slider(value: $model.upperTilt, in: 5...15, step: 0.5).accessibilityLabel(
                "Upper tilt")
              Text(String(format: "%.1f°", model.upperTilt)).monospacedDigit()
            }
            if model.useWide && model.movement == .scroll {
              GridRow {
                Text("At rest")
                Picker("At rest", selection: $model.restOnLower) {
                  Text("Lower screen").tag(true)
                  Text("Middle").tag(false)
                }.labelsHidden().pickerStyle(.segmented)
              }
            }
            if model.useWide && model.movement == .scroll && model.restOnLower {
              GridRow {
                Text("Upper bottom margin")
                Slider(value: $model.upperMargin, in: 0...25, step: 1)
                  .accessibilityLabel("Upper bottom margin")
                  .help(
                    "Increase to raise the bottom edge of the upper desktop. Zero restores full height."
                  )
                Text("\(Int(model.upperMargin))%").monospacedDigit()
              }
            }
            if !model.useWide || !model.continuous
              || (model.movement == .scroll && !model.restOnLower)
            {
              GridRow {
                Text("Lower tilt")
                Slider(value: $model.tilt, in: 5...15, step: 0.5).accessibilityLabel("Lower tilt")
                Text(String(format: "%.1f°", model.tilt)).monospacedDigit()
              }
            }
            if !model.useWide {
              GridRow {
                Text("Centering")
                Slider(value: $model.assist, in: 0...100, step: 5).accessibilityLabel("Centering")
                Text("\(Int(model.assist))%").monospacedDigit()
              }
            }
          }
        }
        if model.useWide && model.movement == .stops {
          Text(
            "Tilt for 0.15 seconds to move one stop. Hold for another 0.55 seconds to continue, or relax to stay here. ⌃⌥0 resumes Auto."
          ).font(.callout)
        } else if model.useWide && model.movement == .slide {
          Text("Tilt briefly to slide to the other desktop. Relax to keep it in view.").font(
            .callout)
        } else if model.useWide {
          Text(
            model.continuous
              ? (model.restOnLower
                ? "Look up for Upper and relax for Lower. Press ⌃⌥0 to resume scrolling."
                : "Upper and Lower pin one screen. Press ⌃⌥0 to resume scrolling.")
              : "Hold a tilt briefly to switch, then relax. Both shows an overview."
          ).font(
            .callout)
        } else if !model.hybrid || !model.chinScroll || model.zoom <= 100
          || (model.active && model.layout != .both)
        {
          Text("These settings apply in Hybrid with Chin scroll, Both screens and zoom above 100%.")
            .font(.callout).foregroundStyle(.secondary)
        }
      }
      if model.native && !model.useWide && (!model.active || model.layout == .both) {
        HStack {
          Text("Stack zoom")
          Slider(value: $model.zoom, in: 100...136, step: 1)
          Text("\(Int(model.zoom))%").monospacedDigit()
          Button("Fit") { model.zoom = 100 }
        }
        if model.zoom > 100 {
          Text(
            model.hybrid && model.chinScroll
              ? "Keep your head level for a steady view. Look up for the top of blue or down for the bottom of mint."
              : "Top and bottom edges are cropped. In live mode, move the pointer toward an outer edge to reveal it."
          ).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
      }
      if !model.native {
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 12) {
          GridRow {
            Text("Screen width")
            Slider(value: $model.width, in: 40...86, step: 1)
            Text("\(Int(model.width))°").monospacedDigit()
          }
          GridRow {
            Text("Vertical gap")
            Slider(value: $model.gap, in: 0...10, step: 0.5)
            Text(String(format: "%.1f°", model.gap)).monospacedDigit()
          }
        }
        HStack {
          Toggle("Reverse pitch", isOn: $model.reversePitch)
          Toggle("Reverse yaw", isOn: $model.reverseYaw)
        }
      }
      Divider()
      Text(
        model.useWide
          ? "Native Ultrawide · 3840 × 1200. Hold R1 to center. Stop closes the temporary desktops."
          : model.native
            ? "The Beast anchors both screens within one 1920 × 1200 image. Enlarge either screen for reading. Stop restores Ultrawide if it was active."
            : "Live mode uses Single 1200p with tracking on the Mac. Stop closes the two desktops and requests your previous glasses mode. Move any open windows back first."
      ).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
    .onReceive(
      NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
    ) { _ in model.permitted = CGPreflightScreenCaptureAccess() }
  }
}

struct LumenWindow: View {
  @ObservedObject var stack: Stack
  @ObservedObject var device: Session
  @State private var devicePage = false

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 12) {
        Image(nsImage: NSApplication.shared.applicationIconImage)
          .resizable().frame(width: 54, height: 54)
        VStack(alignment: .leading, spacing: 3) {
          Text("Lumen").font(.title2.bold())
          Text(device.outputs.first(where: \.isBeast)?.summary ?? "Connect VITURE Beast")
            .foregroundStyle(.secondary).font(.callout).monospacedDigit()
        }
        Spacer()
        Picker("Panel", selection: $devicePage) {
          Text("Desktops").tag(false)
          Text("Glasses").tag(true)
        }.labelsHidden().pickerStyle(.segmented).frame(width: 200)
      }.padding(.horizontal, 20).padding(.vertical, 12)
      Divider()
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          if devicePage {
            if stack.active || stack.busy {
              Label(
                "Stop the desktops or preview to use the glasses controls.",
                systemImage: "info.circle")
              Button("Return to desktops") { devicePage = false }
            }
            Dashboard(session: device).disabled(stack.active || stack.busy)
          } else {
            Controls(model: stack).disabled(device.busy)
            if device.busy {
              Button("Return to glasses controls") { devicePage = true }
            }
          }
        }.padding(22).frame(maxWidth: .infinity, alignment: .leading)
      }
    }
    .frame(
      minWidth: 570, idealWidth: 610, maxWidth: 780, minHeight: 460, idealHeight: 735,
      maxHeight: 960
    )
    .onAppear { device.refresh() }
    .onReceive(
      NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
    ) { _ in device.refresh() }
  }
}

#if !PREFERENCE_TEST
  @main struct LumenApp: App {
    @NSApplicationDelegateAdaptor(StackDelegate.self) var delegate
    var body: some Scene {
      MenuBarExtra("Lumen", systemImage: "eyeglasses") {
        LumenMenu(
          delegate: delegate, stack: delegate.stack, session: delegate.session,
          login: delegate.login, lean: delegate.stack.lean
        )
        .onAppear {
          delegate.login.refresh()
          delegate.session.refresh()
        }
      }
    }
  }
#endif
