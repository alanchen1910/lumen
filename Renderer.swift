import AppKit
import MetalKit
import ScreenCaptureKit
import simd

struct StackError: LocalizedError {
  let errorDescription: String?
  init(_ text: String) { errorDescription = text }
}

final class Feed: NSObject, SCStreamOutput, SCStreamDelegate {
  private let lock = NSLock()
  private var latest: CVPixelBuffer?
  var failed: ((Error) -> Void)?
  func stream(_ stream: SCStream, didStopWithError error: Error) {
    failed?(error)
  }
  func stream(
    _ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
    of type: SCStreamOutputType
  ) {
    guard let image = sampleBuffer.imageBuffer, sampleBuffer.isValid else { return }
    lock.withLock { latest = image }
  }
  var buffer: CVPixelBuffer? { lock.withLock { latest } }
}

final class Motion {
  private let lock = NSLock()
  private var last: SIMD3<Float>?
  private var origin: SIMD3<Float>?
  private var timestamp: TimeInterval = 0
  private var pending = Data()
  private var resets = 0
  private var listening = false
  private var aligned = false
  var hasRecenter: Bool { lock.withLock { aligned } }
  var hardwareResets: Int { lock.withLock { resets } }
  var hasListener: Bool { lock.withLock { listening } }
  func receive(_ bytes: Data) {
    lock.withLock {
      pending.append(bytes)
      while let end = pending.firstIndex(of: 10) {
        let line = String(decoding: pending[..<end], as: UTF8.self)
        pending.removeSubrange(...end)
        if line == "listening" {
          listening = true
          continue
        }
        if line == "unavailable" {
          listening = false
          continue
        }
        let recentered = line.hasPrefix("center ")
        let switched = line.hasPrefix("exit ")
        let fields = line.dropFirst(recentered ? 7 : switched ? 5 : 0).split(separator: " ")
        guard fields.count == 3 else { continue }
        let parts = fields.compactMap { Float($0) }
        guard parts.count == 3, parts.allSatisfy({ $0.isFinite }) else { continue }
        last = SIMD3(parts[0], parts[1], parts[2]) * (.pi / 180)
        if origin == nil || recentered { origin = last }
        if switched { aligned = false }
        if recentered {
          resets += 1
          aligned = true
        }
        timestamp = ProcessInfo.processInfo.systemUptime
      }
    }
  }
  func center() { lock.withLock { origin = last } }
  var age: TimeInterval { lock.withLock { ProcessInfo.processInfo.systemUptime - timestamp } }
  var angles: SIMD3<Float> {
    lock.withLock {
      guard let origin, let last else { return .zero }
      // The SDK reports roll, downward pitch and leftward yaw in degrees.
      let delta = last - origin
      let yaw = atan2(-sin(delta.z), cos(delta.z))
      return SIMD3(yaw, -delta.y, delta.x)
    }
  }
}

private let shader = """
  #include <metal_stdlib>
  using namespace metal;
  struct Raster { float4 position [[position]]; float2 point; };
  vertex Raster stackVertex(uint i [[vertex_id]]) {
      float2 p=float2(i==1 ? 3 : -1, i==2 ? 3 : -1);
      return {float4(p,0,1),p};
  }
  fragment float4 stackFragment(Raster in [[stage_in]], constant float4* data [[buffer(0)]],
                               texture2d<float> lower [[texture(0)]], texture2d<float> upper [[texture(1)]]) {
      constexpr sampler s(filter::linear, address::clamp_to_edge);
      float4 pose=data[0], config=data[1];
      bool top;
      float2 uv;
      if (config.w > 0.5) {
          // Native tracking moves the entire image. Screen placement stays in display coordinates.
          bool both = config.w < 1.5;
          float2 zoom = data[2].xy;
          // Apply the same alignment to the viewport throughout the transition.
          float offset = data[3].x;
          float c = data[3].y, s = data[3].z, fit = data[3].w;
          float dy = in.point.y - offset;
          float alignedY = (s*(in.point.x-data[2].z)*config.x + c*dy)/fit;
          alignedY = alignedY * data[4].x + data[4].z;
          if (abs(alignedY) > 1.0) return float4(0.012,0.019,0.030,1);
          float y = alignedY + (both ? zoom.y : 0);
          top = both ? y > 0 : config.w > 2.5;
          float h = min(config.x * 1080.0/2560.0, both ? 0.495 * zoom.x : 1.0);
          float gap = data[2].w < 0 ? 0.0 : 0.005;
          float center = both ? (top ? 1.0 : -1.0)*(h+gap) : 0;
          // Keep the upper edge fixed while creating clearance below the upper desktop.
          if (both && top && data[2].w > 0) {
              h -= data[2].w;
              center += data[2].w;
          }
          float w = fit * h * 2560.0/1080.0 / config.x;
          float shift = clamp(data[2].z, w-1.0, 1.0-w);
          float alignedX = c*(in.point.x-shift) - s*dy/config.x;
          uv = float2(alignedX/w * data[4].x + data[4].y, (center-y)/h)*0.5+0.5;
      } else {
          float3 ray=normalize(float3(in.point.x*0.48,in.point.y*0.48/config.x,1));
          float cr=cos(config.z), sr=sin(config.z);
          ray.xy=float2(cr*ray.x+sr*ray.y,cr*ray.y-sr*ray.x);
          float c=cos(pose.y), b=sin(pose.y);
          ray.yz=float2(c*ray.y+b*ray.z,c*ray.z-b*ray.y);
          float yaw=atan2(ray.x,ray.z)+pose.x;
          float pitch=atan2(ray.y,length(ray.xz));
          float halfH=pose.z*1080.0/2560.0;
          float spacing=halfH*2+pose.w;
          top=pitch>spacing*0.5;
          uv=float2(yaw/pose.z,((top ? spacing : 0)-pitch)/halfH)*0.5+0.5;
      }
      float4 bg=float4(0.012,0.019,0.030,1);
      if (any(uv<0) || any(uv>1)) return bg;
      if (config.y>0.5) {
          float2 grid=fract(uv*float2(16,7));
          float3 accent=top ? float3(.42,.71,1) : float3(.19,.88,.73);
          float3 base=accent*(.12+.13*uv.y);
          if (grid.x<.014 || grid.y<.014) base+=accent*.18;
          if (abs(uv.x-.5)<.001 || abs(uv.y-.5)<.002 || any(uv<.004) || any(uv>.996)) base=accent;
          return float4(base,1);
      }
      return top ? upper.sample(s,uv) : lower.sample(s,uv);
  }
  """

struct TiltSwitch {
  private var candidate: StackRenderer.Layout?
  private var since: TimeInterval = 0
  private var armed = false

  mutating func observe(
    pitch: Float, upper: Float, lower: Float, now: TimeInterval, continueHeld: Bool = false
  )
    -> StackRenderer.Layout?
  {
    if abs(pitch) <= min(upper, lower) * 0.5 {
      armed = true
      candidate = nil
      return nil
    }
    let target: StackRenderer.Layout? = pitch >= upper ? .upper : (pitch <= -lower ? .lower : nil)
    guard let target else {
      candidate = nil
      return nil
    }
    // A three-stop stack has at most one further step after the first gesture.
    if !armed {
      guard continueHeld, candidate == target else {
        candidate = nil
        return nil
      }
      guard now - since >= 0.55 else { return nil }
      candidate = nil
      return target
    }
    if candidate != target {
      candidate = target
      since = now
      return nil
    }
    guard now - since >= 0.15 else { return nil }
    armed = false
    since = now
    candidate = continueHeld ? target : nil
    return target
  }
}

final class StackRenderer: NSObject, MTKViewDelegate {
  let motion = Motion()
  private(set) var feeds = [Feed(), Feed()]
  func renewFeeds() { feeds = [Feed(), Feed()] }
  let view: MTKView
  private let queue: MTLCommandQueue
  private let pipeline: MTLRenderPipelineState
  private var cache: CVMetalTextureCache?
  private let blank: MTLTexture
  enum Layout: Int { case tracked, both, lower, upper }
  var slide = false {
    didSet { if !slide { transition = nil } }
  }
  private var transition: (start: TimeInterval, from: Float, to: Float)?
  var layout = Layout.tracked {
    didSet {
      guard oldValue != layout else { return }
      guard slide, fullHeight, oldValue != .both, layout != .both, oldValue != .tracked,
        layout != .tracked
      else {
        transition = nil
        return
      }
      let now = ProcessInfo.processInfo.systemUptime
      let from = slidePosition(at: now) ?? (oldValue == .upper ? 1 : -1)
      transition = (now, from, layout == .upper ? 1 : -1)
    }
  }

  func slidePosition(at now: TimeInterval) -> Float? {
    guard let transition else { return nil }
    let elapsed = max(0, now - transition.start)
    guard elapsed < 0.32 else {
      self.transition = nil
      return nil
    }
    let t = Float(elapsed / 0.32)
    return transition.from + (transition.to - transition.from) * t * t * (3 - 2 * t)
  }
  var preview = true
  var restOnLower = true {
    didSet { if oldValue != restOnLower { clearScroll() } }
  }
  var threeStops = false {
    didSet { if oldValue != threeStops { clearScroll() } }
  }
  private var stopIndex = 0
  private var stepGesture = TiltSwitch()
  var gestureUp: Float = 10
  var gestureDown: Float = 10
  var fullHeight = false
  var continuous = false {
    didSet { if oldValue != continuous { clearScroll() } }
  }
  var horizontalPixels: Float = 0
  var verticalPixels: Float = 0
  var rollDegrees: Float = 0
  var leanScale: Float = 1
  func zoomPivot(_ pointer: CGPoint?) -> SIMD2<Float> {
    guard let pointer, displayFrames.count == 2, layout == .lower || layout == .upper else {
      return .zero
    }
    let frame = displayFrames[layout == .upper ? 1 : 0]
    guard frame.contains(pointer) else { return .zero }
    return SIMD2(
      Float(2 * (pointer.x - frame.midX) / frame.width),
      Float(2 * (pointer.y - frame.midY) / frame.height))
  }
  var zoom: Float = 1
  var pan: Float = 0
  var displayFrames: [CGRect] = []
  var pointerRouter: StackPointer?
  var chinScroll = false {
    didSet { if chinScroll != oldValue { resetChin() } }
  }
  private var lastScroll: TimeInterval?

  private var appliedResets = 0
  func resetChin() {
    motion.center()
    clearScroll()
  }

  private func clearScroll() {
    stopIndex = 0
    stepGesture = TiltSwitch()
    pan = 0
    lastScroll = nil
    heldTarget = 0
  }

  var upperMargin: Float = 0.10
  var upperTilt: Float = 6.5
  var lowerTilt: Float = 8
  var centering: Float = 0.35

  var stickiness: Float = 2.5
  private var heldTarget: Float = 0

  // Bound the last target between the outward and return curves. Small
  // reversals hold position, including partway through a scroll.
  func chinTarget(_ degrees: Float) -> Float {
    let fullTilt = degrees > 0 ? upperTilt : lowerTilt
    let scrolling = fullHeight && continuous
    let neutral = min(4, fullTilt * 0.375)
    let hold = min(stickiness, 1.5 * neutral)
    // Ease into the stacked view's hold curve as stickiness increases.
    // Zero preserves the fine control of the 0.65° full-height dead zone.
    let blend: Float = scrolling ? min(1, stickiness / 2.5) : 1
    let start = 0.65 + blend * (neutral - 0.65) + hold / 2
    if scrolling && restOnLower {
      // Independent return limits preserve the top hold without compressing the upward sweep.
      let onset = min(start, fullTilt * 0.23)
      let finish = max(0.25, onset - hold)
      let outward = curve(degrees, from: onset, to: fullTilt)
      let returning = curve(degrees, from: finish, to: fullTilt - hold)
      heldTarget = min(returning, max(heldTarget, outward))
      return heldTarget
    }
    func curve(_ angle: Float, from low: Float, to high: Float) -> Float {
      let fraction = min(1, max(0, (angle - low) / (high - low)))
      return fraction * fraction * (3 - 2 * fraction)
    }
    let direction: Float = degrees < 0 ? -1 : 1
    let angle = abs(degrees)
    let previous = heldTarget * direction
    heldTarget =
      direction
      * min(
        curve(angle + hold, from: start, to: fullTilt),
        max(previous, curve(angle, from: start, to: fullTilt)))
    return heldTarget
  }

  // Only scroll when the pointer approaches a clipped edge. Hold the new position
  // when the pointer returns to the middle so the desktop stays anchored.
  func framing(
    aspect: Float, pointer: CGPoint?, now: TimeInterval = ProcessInfo.processInfo.systemUptime
  ) -> SIMD4<Float> {
    let resets = motion.hardwareResets
    if appliedResets != resets {
      appliedResets = resets
      clearScroll()
    }
    let scrolling = fullHeight && continuous && layout == .both
    if !scrolling { stepGesture = TiltSwitch() }
    let scale: Float = scrolling ? 1 / 0.495 : zoom
    let h = min(aspect * 1080 / 2560, 0.495 * scale)
    let edge = max(0, 2 * h + 0.005 - 1)
    let corrected = motion.hasRecenter && layout == .both
    let horizontal =
      motion.hasRecenter && fullHeight
      ? horizontalPixels / 1920 : (corrected ? horizontalPixels / 960 : 0)
    let hybrid = layout == .both && chinScroll && motion.age < 0.5
    if scrolling && threeStops {
      // Equal halves meet at the seam. Each stop advances exactly half a desktop.
      if hybrid {
        let pitch = motion.angles.y * (invertPitch ? -1 : 1) * 180 / .pi
        if let direction = stepGesture.observe(
          pitch: pitch, upper: gestureUp, lower: gestureDown, now: now, continueHeld: true)
        {
          stopIndex = min(2, max(0, stopIndex + (direction == .upper ? 1 : -1)))
        }
      } else {
        stepGesture = TiltSwitch()
      }
      let target = Float(stopIndex - 1)
      if let previous = lastScroll {
        let dt = Float(max(0, min(0.1, now - previous)))
        pan += (target - pan) * (1 - exp(-dt / 0.032))
        if abs(pan - target) < 0.0005 { pan = target }
      } else {
        pan = target
      }
      lastScroll = now
      return SIMD4(scale, pan, horizontal, -1)
    }
    let vertical = corrected && !fullHeight ? verticalPixels / 600 : 0
    // The bezel moves with the native anchor. Extra travel pulls the selected
    // desktop inward while keeping the entire selected desktop in the frame.
    let travel =
      scrolling ? edge : hybrid && edge > 0 ? edge + centering * (h + 0.005 - edge) : edge
    if !hybrid || travel == 0 {
      heldTarget = 0
      lastScroll = nil
    }
    if travel == 0 { pan = 0 }
    if hybrid, travel > 0 {
      let pitch = motion.angles.y * (invertPitch ? -1 : 1) * 180 / .pi
      let lowerAtRest = scrolling && restOnLower
      let fraction = lowerAtRest ? 2 * chinTarget(max(0, pitch)) - 1 : chinTarget(pitch)
      // Reserve enough travel to reveal the outer edge even with zero centering.
      let target = max(travel, edge + (fraction >= 0 ? vertical : -vertical)) * fraction
      // Start and recenter directly on the selected desktop without a sweep.
      if lowerAtRest && lastScroll == nil { pan = target }
      let dt = Float(min(0.1, max(0, now - (lastScroll ?? now))))
      lastScroll = now
      let smoothing: Float = scrolling ? 0.075 : (0.055 + 0.012 * stickiness)
      pan += (target - pan) * (1 - exp(-dt / smoothing))
      if abs(target - pan) < 0.0005 { pan = target }
    } else if layout == .both, travel > 0, let pointer {
      for (index, frame) in displayFrames.enumerated() where frame.contains(pointer) {
        let local = Float((pointer.y - frame.minY) / frame.height)
        let y = (index == 0 ? -1 : 1) * (h + 0.005) + (2 * local - 1) * h
        if y + vertical - pan > 0.92 { pan = y + vertical - 0.92 }
        if y + vertical - pan < -0.92 { pan = y + vertical + 0.92 }
      }
    }
    if travel > 0 {
      pan = max(min(-travel, -edge + vertical), min(max(travel, edge + vertical), pan))
    }
    let margin = max(0, 1 - (2 * h + 0.005))
    let shift = travel > 0 ? vertical : max(-margin, min(margin, vertical))
    return SIMD4(scale, pan - shift, horizontal, scrolling && restOnLower ? upperMargin : 0)
  }
  var halfWidth: Float = 0.54
  var gap: Float = 0.025
  var offset: Float = 0
  var invertPitch = false
  var invertYaw = false
  init(device: MTLDevice) throws {
    guard let commands = device.makeCommandQueue(),
      let fallback = device.makeTexture(
        descriptor:
          .texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1, height: 1, mipmapped: false))
    else { throw StackError("Metal unavailable") }
    queue = commands
    blank = fallback
    view = MTKView(frame: NSRect(x: 0, y: 0, width: 960, height: 600), device: device)
    let library = try device.makeLibrary(source: shader, options: nil)
    let descriptor = MTLRenderPipelineDescriptor()
    descriptor.vertexFunction = library.makeFunction(name: "stackVertex")
    descriptor.fragmentFunction = library.makeFunction(name: "stackFragment")
    descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
    pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
    super.init()
    guard CVMetalTextureCacheCreate(nil, nil, device, nil, &cache) == kCVReturnSuccess else {
      throw StackError("Texture cache unavailable")
    }
    view.preferredFramesPerSecond = 60
    view.delegate = self
  }
  func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
  func draw(in view: MTKView) {
    guard let pass = view.currentRenderPassDescriptor,
      let drawable = view.currentDrawable,
      let command = queue.makeCommandBuffer(),
      let encoder = command.makeRenderCommandEncoder(descriptor: pass)
    else { return }
    encode(encoder, command: command, size: view.drawableSize)
    command.present(drawable)
    command.commit()
  }

  func encode(_ encoder: MTLRenderCommandEncoder, command: MTLCommandBuffer, size: CGSize) {
    guard let cache else {
      encoder.endEncoding()
      return
    }
    var textures: [CVMetalTexture] = []
    let angles = motion.angles
    let aspect = Float(size.width / max(1, size.height))
    let pointer = displayFrames.isEmpty ? nil : NSEvent.mouseLocation
    var transform = framing(aspect: aspect, pointer: pointer)
    var renderedLayout = layout
    if let position = slidePosition(at: ProcessInfo.processInfo.systemUptime) {
      renderedLayout = .both
      transform = SIMD4(1 / 0.495, position, transform.z, -1)
    }
    let corrected = slide && fullHeight && motion.hasRecenter
    let alignment = SlideAlignment(
      vertical: corrected ? verticalPixels / 600 : 0,
      degrees: corrected ? rollDegrees : 0,
      zoom: slide && fullHeight && layout != .both ? leanScale : 1,
      pivot: zoomPivot(pointer))
    let params = [
      SIMD4<Float>(
        angles.x * (invertYaw ? -1 : 1), angles.y * (invertPitch ? -1 : 1) + offset, halfWidth, gap),
      SIMD4<Float>(
        aspect, preview ? 1 : 0, angles.z, Float(renderedLayout.rawValue)),
      transform, alignment.uniforms, alignment.zoomUniforms,
    ]
    if pointerRouter != nil, let cursor = CGEvent(source: nil)?.location,
      let destination = pointerRouter?.route(
        cursor, layout: layout, transform: params[2], alignment: alignment,
        dragging: NSEvent.pressedMouseButtons != 0)
    {
      CGWarpMouseCursorPosition(destination)
    }
    encoder.setRenderPipelineState(pipeline)
    params.withUnsafeBytes { bytes in
      encoder.setFragmentBytes(bytes.baseAddress!, length: bytes.count, index: 0)
    }
    for i in 0...1 {
      var wrapper: CVMetalTexture?
      if let buffer = feeds[i].buffer {
        CVMetalTextureCacheCreateTextureFromImage(
          nil, cache, buffer, nil, .bgra8Unorm, CVPixelBufferGetWidth(buffer),
          CVPixelBufferGetHeight(buffer), 0, &wrapper)
      }
      if let wrapper { textures.append(wrapper) }
      encoder.setFragmentTexture(
        wrapper.flatMap { CVMetalTextureGetTexture($0) } ?? blank, index: i)
    }
    encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    encoder.endEncoding()
    command.addCompletedHandler { [textures] _ in withExtendedLifetime(textures) {} }
  }
}
