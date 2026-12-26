import AppKit
import MetalKit

@main struct TestStack {
  @MainActor static func main() async throws {
    _ = NSApplication.shared
    var router = StackPointer(
      output: CGRect(x: -2112, y: -1200, width: 3840, height: 1200),
      lower: CGRect(x: 1728, y: 0, width: 2560, height: 1080),
      upper: CGRect(x: 1728, y: -1080, width: 2560, height: 1080),
      laptop: CGRect(x: 0, y: 0, width: 1728, height: 1117))
    func route(_ x: Double, _ y: Double, _ stop: Float, drag: Bool = false) -> CGPoint? {
      router.route(
        CGPoint(x: x, y: y), layout: .both,
        transform: SIMD4(1 / 0.495, stop, 60 / 1920, -1), dragging: drag)
    }
    precondition(route(500, 500, -1) == nil)
    let low = route(-132, -600, -1)!
    precondition(abs(low.x - 3008) < 1 && abs(low.y - 540) < 1)
    precondition(route(3008, 540, -1) == nil)
    let high = route(3008, 540, 1)!
    precondition(abs(high.y + 540) < 1)
    precondition(route(3008, -540, 1) == nil)
    precondition(router.laptop!.contains(route(1727, -540, 1)!))
    precondition(route(-132, -900, 0)!.y < 0)
    precondition(route(-132, -300, 0)!.y > 0)
    precondition(route(3008, 540, 1, drag: true) == nil)
    precondition((-540...(-1)).contains(route(3008, -900, 0)!.y))
    precondition((0...540).contains(route(3008, 900, 0)!.y))
    router.previous = nil
    let aligned = router.route(
      CGPoint(x: -132, y: -660), layout: .upper,
      transform: SIMD4(1, 0, 60 / 1920, 0), alignment: SlideAlignment(vertical: 0.1),
      dragging: false)!
    precondition(abs(aligned.x - 3008) < 1 && abs(aligned.y + 540) < 1)
    router.previous = nil
    let zoomed = router.route(
      CGPoint(x: -192, y: -600), layout: .lower, transform: SIMD4(1, 0, 0, 0),
      alignment: SlideAlignment(zoom: 1.4, pivot: SIMD2(0.7, 0.7)), dragging: false)!
    precondition(abs(zoomed.x - 3264) < 0.1 && abs(zoomed.y - 432) < 0.1)
    print("Zoomed pointer transform passed")
    print("Pointer mapping, offset, split, hidden display, laptop return and drag checks passed")
    let mac = CGRect(x: 0, y: 0, width: 1728, height: 1117)
    let beast = CGRect(x: -3840, y: 0, width: 3840, height: 1200)
    let parked = StackPlacement(screens: [mac], beast: beast, park: true, desktopHeight: 1080)
    precondition(parked.output == CGPoint(x: -3840, y: 1116))
    let requested = CGRect(origin: parked.output!, size: beast.size)
    precondition(StackPlacement.matchesParking(requested.offsetBy(dx: 0, dy: 1), requested))
    precondition(!StackPlacement.matchesParking(beast, requested))
    precondition(!StackPlacement.matchesParking(requested, nil))
    precondition(parked.lower == CGPoint(x: 1728, y: 559))
    precondition(parked.upper == CGPoint(x: 1728, y: -521))
    let left = CGRect(x: -1280, y: -300, width: 1280, height: 720)
    let multi = StackPlacement(screens: [mac, left], beast: beast, park: true, desktopHeight: 1080)
    precondition(multi.output == CGPoint(x: -5120, y: 419))
    precondition(
      StackPlacement(screens: [], beast: beast, park: true, desktopHeight: 1080).output == nil)
    precondition(
      StackPlacement(screens: [mac], beast: beast, park: false, desktopHeight: 1080).output == nil)
    router = StackPointer(
      output: CGRect(origin: parked.output!, size: beast.size), lower: router.lower,
      upper: router.upper, laptop: mac)
    router.isolate = true
    router.physical = [mac, left]
    router.previous = nil
    precondition(mac.contains(route(-10, 1200, 1)!))
    precondition(route(0, 1116, -1) == nil)
    precondition(route(-1, 1116, -1) == CGPoint(x: 12, y: 1105))
    precondition(mac.contains(route(-5, 1118, -1, drag: true)!))
    precondition(route(-100, 300, 0) == nil)
    precondition(left.contains(route(-10, 1200, 0)!))
    precondition(route(200, 200, 0) == nil)
    // The two virtual displays meet at y = 559 on the test Mac.
    var stacked = StackPointer(
      output: requested, lower: CGRect(origin: parked.lower, size: router.lower.size),
      upper: CGRect(origin: parked.upper, size: router.upper.size), laptop: mac)
    func move(_ y: CGFloat, _ layout: StackRenderer.Layout, dragging: Bool = false) -> CGPoint? {
      stacked.route(
        CGPoint(x: 2420, y: y), layout: layout, transform: SIMD4(1, 0, 0, 0), dragging: dragging)
    }
    precondition(move(580, .lower) == nil)
    precondition(move(558, .lower) == CGPoint(x: 2420, y: 559))
    precondition(move(530, .lower) == CGPoint(x: 2420, y: 559))
    precondition(move(563, .lower) == nil)
    precondition(move(563, .upper) == CGPoint(x: 2420, y: -517))
    precondition(move(550, .upper) == nil)
    precondition(move(559, .upper) == CGPoint(x: 2420, y: 558))
    precondition(move(590, .upper) == CGPoint(x: 2420, y: 558))
    precondition(move(560, .upper, dragging: true) == nil)
    precondition(move(558, .both) == nil && move(560, .both) == nil)
    stacked.previous = CGPoint(x: 1700, y: 160)
    precondition(move(160, .lower) == CGPoint(x: 2420, y: 1240))
    print("Shared edge clamp, repeated motion, gesture transfer, drag and laptop entry passed")
    print("Corner placement, multiple screens, isolation, stray cursor and drag recovery passed")
    let renderer = try StackRenderer(device: MTLCreateSystemDefaultDevice()!)
    let motion = renderer.motion
    let device = MTLCreateSystemDefaultDevice()!
    let desc = MTLTextureDescriptor.texture2DDescriptor(
      pixelFormat: .bgra8Unorm, width: 641, height: 401, mipmapped: false)
    desc.usage = .renderTarget
    desc.storageMode = .shared
    let texture = device.makeTexture(descriptor: desc)!
    let queue = device.makeCommandQueue()!
    var renderSize = CGSize(width: 641, height: 401)
    func centerPixel(_ y: Int = 100, x: Int = 160, rowOffset: Int = 0) -> [UInt8] {
      let pass = MTLRenderPassDescriptor()
      pass.colorAttachments[0].texture = texture
      pass.colorAttachments[0].storeAction = .store
      let command = queue.makeCommandBuffer()!
      let encoder = command.makeRenderCommandEncoder(descriptor: pass)!
      renderer.encode(encoder, command: command, size: renderSize)
      command.commit()
      command.waitUntilCompleted()
      precondition(command.status == .completed)
      var bgra = [UInt8](repeating: 0, count: 4)
      texture.getBytes(
        &bgra, bytesPerRow: 4, from: MTLRegionMake2D(x * 2, y * 2 + rowOffset, 1, 1), mipmapLevel: 0
      )
      return bgra
    }
    motion.receive(Data("2 7 179\n2 -".utf8))
    let lower = centerPixel()
    precondition(lower[1] > lower[0])
    motion.receive(Data("23 179\n".utf8))
    precondition(abs(motion.angles.y - .pi / 6) < 0.001)
    let upper = centerPixel()
    precondition(upper[0] > upper[1] && upper[0] > 20)
    motion.receive(Data("2 7 179\n".utf8))
    precondition(centerPixel() == lower)
    motion.receive(Data("5 7 -179\n".utf8))
    precondition(abs(motion.angles.x + .pi / 90) < 0.001)
    precondition(abs(motion.angles.z - .pi / 60) < 0.001)
    motion.center()
    precondition(centerPixel() == lower)
    print("Pitch, yaw wrap, roll, recenter and GPU view checks passed", lower, upper)
    renderer.layout = .both
    let above = centerPixel(50)
    let below = centerPixel(150)
    precondition(above[0] > above[1] && below[1] > below[0])
    motion.receive(Data("13 -42 77\n".utf8))
    precondition(centerPixel(50) == above && centerPixel(150) == below)
    renderer.horizontalPixels = 12
    func shift() -> Float { renderer.framing(aspect: 1.6, pointer: nil).z }
    precondition(shift() == 0)
    motion.receive(Data("center 13 -42 77\ncenter 13 -42 77\n".utf8))
    precondition(shift() == 12.0 / 960)
    precondition(centerPixel(40, x: 162)[0] > 230)
    precondition(centerPixel(160, x: 162)[1] > 200)
    precondition(centerPixel(40, x: 160)[0] < 200)
    renderer.zoom = 1.15
    renderer.horizontalPixels = 50
    renderer.verticalPixels = 60
    func verticalPan() -> Float { renderer.framing(aspect: 1.6, pointer: nil).y }
    precondition(shift() == 50.0 / 960 && verticalPan() == -0.1)
    precondition(centerPixel(33, x: 120, rowOffset: -1)[0] > 225)
    renderer.verticalPixels = -60
    precondition(verticalPan() == 0.1)
    precondition(centerPixel(167, x: 120, rowOffset: 1)[1] > 200)
    renderer.verticalPixels = 0
    precondition(shift() == 50.0 / 960 && verticalPan() == 0)
    renderer.verticalPixels = 60
    renderer.displayFrames = [
      CGRect(x: 0, y: 0, width: 2560, height: 1080),
      CGRect(x: 0, y: 1080, width: 2560, height: 1080),
    ]
    let reveal = renderer.framing(aspect: 1.6, pointer: CGPoint(x: 500, y: 2159))
    precondition(abs(reveal.y - 0.1435) < 0.001)
    renderer.verticalPixels = -60
    let bottom = renderer.framing(aspect: 1.6, pointer: CGPoint(x: 500, y: 1))
    precondition(abs(bottom.y + 0.1435) < 0.001)
    renderer.displayFrames = []
    renderer.resetChin()
    motion.receive(Data("exit 13 -42 77\n".utf8))
    precondition(shift() == 0)
    precondition(verticalPan() == 0)
    renderer.verticalPixels = 0
    renderer.zoom = 1
    renderer.horizontalPixels = 0
    print("Vertical direction, independent offset reset and mode change passed")
    print("R1 alignment, non-accumulation, tracking switch and both GPU centers passed")
    let edge = centerPixel(50, x: 12)
    renderer.zoom = 1.36
    let expanded = centerPixel(50, x: 12)
    precondition(edge[0] < 12 && expanded[0] > 20)
    renderer.displayFrames = [
      CGRect(x: 0, y: 0, width: 2560, height: 1080),
      CGRect(x: 0, y: 1080, width: 2560, height: 1080),
    ]
    let up = renderer.framing(aspect: 1.6, pointer: CGPoint(x: 200, y: 2159))
    let down = renderer.framing(aspect: 1.6, pointer: CGPoint(x: 200, y: 1))
    precondition(abs(up.y - 0.3514) < 0.001 && abs(down.y + 0.3514) < 0.001)
    renderer.chinScroll = true
    precondition(renderer.chinTarget(6.5) == 1)
    precondition(renderer.chinTarget(0) == 0)
    precondition(renderer.chinTarget(-6.5) > -1)
    precondition(renderer.chinTarget(-8) == -1)
    precondition(renderer.chinTarget(0) == 0)
    print("Independent upper 6.5° and lower 8° thresholds passed")
    renderer.zoom = 1.15
    motion.receive(Data("13 -77 77\n".utf8))
    for i in 0...10 { _ = scroll(Double(i) / 10) }
    precondition(renderer.pan > 0.29)
    motion.receive(Data("13 -33 77\n".utf8))
    for i in 11...20 { _ = scroll(Double(i) / 10) }
    precondition(renderer.pan < -0.29)
    precondition(centerPixel(128)[1] > centerPixel(128)[0])
    motion.receive(Data("13 -42 77\n".utf8))
    renderer.resetChin()
    print("Upper saturation to lower desktop at asymmetric tilt passed")
    renderer.upperTilt = 12
    renderer.lowerTilt = 12
    renderer.centering = 0
    renderer.zoom = 1.15
    func scroll(_ time: Double) -> Float {
      renderer.framing(aspect: 1.6, pointer: CGPoint(x: 200, y: 1), now: time).y
    }
    precondition(scroll(0) == 0)
    motion.receive(Data("20 -45 33\n".utf8))
    precondition(scroll(0.1) == 0)
    motion.receive(Data("13 -54 77\n".utf8))
    for i in 2...9 { _ = scroll(Double(i) / 10) }
    precondition(abs(renderer.pan - 0.1435) < 0.001)
    let topBorder = centerPixel(0, x: 120)
    motion.receive(Data("13 -30 77\n".utf8))
    for i in 10...17 { _ = scroll(Double(i) / 10) }
    precondition(abs(renderer.pan + 0.1435) < 0.001)
    let bottomBorder = centerPixel(200, x: 120)
    precondition(topBorder[0] > 200 && bottomBorder[1] > 200)
    renderer.upperTilt = 8
    renderer.lowerTilt = 8
    renderer.centering = 0.35
    precondition(renderer.chinTarget(3) == 0 && renderer.chinTarget(-3) == 0)
    precondition(renderer.chinTarget(8) == 1 && renderer.chinTarget(-8) == -1)
    for direction: Float in [-1, 1] {
      precondition(renderer.chinTarget(0) == 0)
      precondition(renderer.chinTarget(direction * 4.2) == 0)
      let partial = renderer.chinTarget(direction * 6)
      precondition(abs(partial) > 0 && abs(partial) < 1)
      precondition(renderer.chinTarget(direction * 5) == partial)
      precondition(renderer.chinTarget(direction * 5.9) == partial)
      precondition(renderer.chinTarget(direction * 8) == direction)
      precondition(renderer.chinTarget(direction * 5.5) == direction)
      precondition(abs(renderer.chinTarget(direction * 4)) < 1)
      precondition(renderer.chinTarget(direction * 1.7) == 0)
    }
    renderer.stickiness = 0
    let continuous = renderer.chinTarget(5)
    precondition(
      continuous > 0 && renderer.chinTarget(8) == 1 && renderer.chinTarget(5) == continuous)
    renderer.stickiness = 2.5
    print("Sticky neutral, partial reversal, full hold, release and continuous mode passed")
    motion.receive(Data("13 -50 77\n".utf8))
    for i in 18...25 { _ = scroll(Double(i) / 10) }
    let desired: Float = 0.1435 + 0.35 * (0.57425 - 0.1435)
    precondition(abs(renderer.pan - desired) < 0.001)
    let blue = centerPixel(72)
    precondition(blue[0] > blue[1])
    motion.receive(Data("13 -34 77\n".utf8))
    for i in 26...33 { _ = scroll(Double(i) / 10) }
    precondition(abs(renderer.pan + desired) < 0.001)
    let mint = centerPixel(128)
    precondition(mint[1] > mint[0])
    renderer.centering = 1
    for i in 34...41 { _ = scroll(Double(i) / 10) }
    precondition(abs(renderer.pan + 0.57425) < 0.001)
    precondition(centerPixel() == below)
    print("Reduced tilt, symmetric centering and full focus passed")
    motion.receive(Data("listening\ncen".utf8))
    precondition(motion.hasListener && motion.hardwareResets == 2)
    motion.receive(Data("ter 13 -34 77\n13 -35 77\n".utf8))
    precondition(motion.hardwareResets == 3)
    precondition(abs(motion.angles.y - .pi / 180) < 0.001)
    precondition(scroll(5) == 0)
    precondition(renderer.chinTarget(-3) == 0)
    print("R1 resets the reference and sticky scroll on the marked sample")
    renderer.resetChin()
    precondition(scroll(2) == 0)
    renderer.chinScroll = false
    print("Hybrid pitch range, neutral zone, recenter and both rendered borders passed")
    renderer.displayFrames = []
    renderer.zoom = 1
    precondition(centerPixel(50) == above && renderer.pan == 0)
    print("Zoom, edge scrolling and Fit checks passed")
    renderer.layout = .upper
    precondition(centerPixel() == above)
    renderer.layout = .lower
    precondition(centerPixel() == below)
    print("Native stack, fixed placement and upper/lower focus passed")
    var gesture = TiltSwitch()
    func tilt(_ pitch: Float, _ time: Double) -> StackRenderer.Layout? {
      gesture.observe(pitch: pitch, upper: 6.5, lower: 6.5, now: time)
    }
    precondition(tilt(10, 0) == nil && tilt(0, 0.1) == nil)
    precondition(tilt(7, 0.2) == nil && tilt(0, 0.3) == nil)
    precondition(tilt(7, 0.4) == nil && tilt(7, 0.6) == .upper)
    precondition(tilt(8, 0.9) == nil && tilt(0, 1) == nil)
    precondition(tilt(-7, 1.1) == nil && tilt(-7, 1.3) == .lower)
    renderSize = CGSize(width: 3840, height: 1200)
    renderer.fullHeight = true
    renderer.horizontalPixels = 48
    renderer.verticalPixels = 45
    for selected in [StackRenderer.Layout.lower, .upper] {
      renderer.layout = selected
      let channel = selected == .upper ? 0 : 1
      precondition(centerPixel(0, x: 110)[channel] > 200)
      precondition(centerPixel(200, x: 110)[channel] > 200)
      precondition(centerPixel(42, x: 10)[channel] < 12)
      precondition(centerPixel(42, x: 164)[channel] > 200)
    }
    print("Full-height top and bottom borders, alignment, dwell, and neutral rearm passed")
    renderer.verticalPixels = 0
    renderer.slide = true
    renderer.layout = .lower
    let start = ProcessInfo.processInfo.systemUptime
    precondition(abs(renderer.slidePosition(at: start + 0.16) ?? 10) < 0.03)
    precondition(renderer.slidePosition(at: start + 0.33) == nil)
    precondition(centerPixel(0, x: 110)[1] > 200)
    renderer.layout = .upper
    let upStart = ProcessInfo.processInfo.systemUptime
    let samples = (0...15).map { renderer.slidePosition(at: upStart + Double($0) * 0.02)! }
    precondition(samples.first! < -0.98 && samples.last! > 0.95 && samples == samples.sorted())
    precondition(renderer.slidePosition(at: upStart + 0.33) == nil)
    precondition(centerPixel(200, x: 110)[0] > 200)
    renderer.verticalPixels = 60
    precondition(centerPixel(0, x: 110)[0] > 200)
    precondition(centerPixel(90, x: 110)[0] > 200)
    precondition(centerPixel(180, x: 110)[0] > 200)
    precondition(centerPixel(190, x: 110)[0] < 12)
    renderer.verticalPixels = -60
    precondition(centerPixel(10, x: 110)[0] < 12)
    precondition(centerPixel(20, x: 110)[0] > 200)
    precondition(centerPixel(110, x: 110)[0] > 200)
    precondition(centerPixel(200, x: 110)[0] > 200)
    renderer.verticalPixels = 0
    precondition(centerPixel(200, x: 110)[0] > 200)
    print("Slide vertical alignment, both borders and full-height reset passed")
    renderer.rollDegrees = 1
    renderer.horizontalPixels = 0
    // A clockwise correction lifts the left half of the blue horizontal grid line.
    precondition(centerPixel(100, x: 103, rowOffset: -4)[0] > 220)
    precondition(centerPixel(100, x: 217, rowOffset: 4)[0] > 220)
    let rotation = SlideAlignment(vertical: 0.1, degrees: 1)
    let extent = rotation.fit * (rotation.cosine + rotation.sine * 2560 / 1080)
    precondition(abs(extent - 0.9) < 0.001)
    var rotatedRouter = StackPointer(
      output: beast, lower: router.lower, upper: router.upper, laptop: mac)
    let dx = CGFloat(rotation.fit) * 1280 / 1.8
    let mapped = rotatedRouter.route(
      CGPoint(x: beast.midX + dx * CGFloat(rotation.cosine), y: 540 + dx * CGFloat(rotation.sine)),
      layout: .upper, transform: SIMD4(1, 0, 0, 0), alignment: rotation, dragging: false)!
    precondition(
      abs(mapped.x - router.upper.midX - 640) < 0.1 && abs(mapped.y - router.upper.midY) < 0.1)
    renderer.rollDegrees = 0
    renderer.horizontalPixels = 48
    print("Clockwise correction, corner clearance and pointer alignment passed")
    renderer.displayFrames = [
      CGRect(x: 0, y: 0, width: 2560, height: 1080),
      CGRect(x: 0, y: 1080, width: 2560, height: 1080),
    ]
    precondition(renderer.zoomPivot(CGPoint(x: 1920, y: 1890)) == SIMD2<Float>(0.5, 0.5))
    precondition(renderer.zoomPivot(CGPoint(x: 1920, y: 810)) == .zero)
    renderer.displayFrames = []
    renderer.leanScale = 1.4
    precondition(centerPixel(30, x: 21)[0] > 20)
    renderer.leanScale = 1
    precondition(centerPixel(30, x: 21)[0] < 12)
    print("Slide zoom and active-screen cursor pivot passed")
    renderer.slide = false
    print("Two-stop slide timing, monotonic motion and both full-height endpoints passed")
    renderer.continuous = true
    renderer.layout = .both
    renderer.chinScroll = true
    renderer.lowerTilt = 6.5
    renderer.upperTilt = 6.5
    motion.receive(Data("center 0 0 0\n".utf8))
    func settle(_ tilt: Float) -> Float {
      motion.receive(Data("0 \(-tilt) 0\n".utf8))
      let start = ProcessInfo.processInfo.systemUptime
      for frame in 0...60 {
        _ = renderer.framing(aspect: 3.2, pointer: nil, now: start + Double(frame) / 60)
      }
      return renderer.pan
    }
    precondition(abs(renderer.framing(aspect: 3.2, pointer: nil).y + 1.005) < 0.001)
    precondition(centerPixel(0, x: 110)[1] > 200 && centerPixel(200, x: 110)[1] > 200)
    precondition(abs(settle(-10) + 1.005) < 0.001)
    precondition(abs(settle(1) + 1.005) < 0.001)
    let early = settle(2.5)
    let halfway = settle(4)
    precondition(early > -0.9 && early < -0.65 && abs(halfway) < 0.01)
    let rising = settle(5)
    precondition(rising > -0.9 && rising < 0.9)
    precondition(abs(settle(6.5) - 1.005) < 0.001)
    precondition(centerPixel(0, x: 110)[0] > 200)
    precondition(centerPixel(180, x: 110)[0] > 200 && centerPixel(195, x: 110)[0] < 12)
    renderer.upperMargin = 0
    precondition(centerPixel(200, x: 110)[0] > 200)
    renderer.upperMargin = 0.1
    precondition(abs(settle(4) - 1.005) < 0.001)
    precondition(abs(settle(0) + 1.005) < 0.001)
    _ = settle(7)
    motion.receive(Data("center 0 -7 0\n".utf8))
    precondition(abs(renderer.framing(aspect: 3.2, pointer: nil).y + 1.005) < 0.001)
    print("Lower rest, upward scroll, hold, neutral return and instant R1 centering passed")
    renderer.restOnLower = false
    motion.receive(Data("center 0 0 0\n".utf8))
    precondition(settle(0) == 0)
    precondition(centerPixel(50)[0] > centerPixel(50)[1])
    precondition(centerPixel(150)[1] > centerPixel(150)[0])
    renderer.stickiness = 0
    let middle = settle(3.575)
    precondition(abs(middle - 0.5025) < 0.002)
    precondition(abs(settle(6.5) - 1.005) < 0.001)
    precondition(centerPixel(0, x: 110)[0] > 200 && centerPixel(200, x: 110)[0] > 200)
    precondition(abs(settle(-3.575) + middle) < 0.002)
    precondition(abs(settle(-6.5) + 1.005) < 0.001)
    precondition(centerPixel(0, x: 110)[1] > 200 && centerPixel(200, x: 110)[1] > 200)
    precondition(settle(0) == 0)
    print("Continuous full-height seam, intermediate tilts and both screen edges passed")
    renderer.stickiness = 2.5
    for side: Float in [-1, 1] {
      precondition(settle(side * 3.5) == 0)
      let partial = settle(side * 5)
      precondition(side * partial > 0.2 && side * partial < 0.8)
      precondition(settle(side * 3) == partial)
      precondition(settle(side * 4.9) == partial)
      let end = settle(side * 6.5)
      precondition(abs(end - side * 1.005) < 0.001)
      precondition(abs(settle(side * 4) - end) < 0.001)
      let returning = settle(side * 2.5)
      precondition(side * returning > 0 && side * returning < 1)
      precondition(settle(0) == 0)
    }
    _ = settle(7)
    motion.receive(Data("center 0 -7 0\n".utf8))
    precondition(settle(7) == 0)
    print("Full-height neutral, partial and full holds, release and R1 reset passed")
    renderer.threeStops = true
    motion.receive(Data("center 0 0 0\n".utf8))
    renderer.upperMargin = 0.25
    var clock = ProcessInfo.processInfo.systemUptime
    func hold(_ pitch: Float, frames: Int = 32) -> Float {
      motion.receive(Data("0 \(-pitch) 0\n".utf8))
      for _ in 0..<frames {
        clock += 1.0 / 60
        _ = renderer.framing(aspect: 3.2, pointer: nil, now: clock)
      }
      return renderer.pan
    }
    precondition(hold(0) == -1)
    precondition(hold(9.9, frames: 90) == -1)
    precondition(hold(12) == 0)
    precondition(hold(8, frames: 60) == 0)
    precondition(hold(12, frames: 60) == 0)
    precondition(hold(0) == 0)
    precondition(centerPixel(99, x: 110)[0] > centerPixel(99, x: 110)[1])
    precondition(centerPixel(101, x: 110)[1] > centerPixel(101, x: 110)[0])
    precondition(hold(12) == 1)
    precondition(hold(0) == 1)
    for direction: Float in [-1, 1] {
      precondition(hold(direction * 12) == 0)
      precondition(hold(direction * 12, frames: 40) == direction)
      precondition(hold(direction * 12, frames: 90) == direction)
      let channel = direction > 0 ? 0 : 1
      precondition(centerPixel(0, x: 110)[channel] > 200 && centerPixel(200, x: 110)[channel] > 200)
      precondition(hold(0) == direction)
    }
    renderer.gestureUp = 15
    renderer.gestureDown = 8
    precondition(hold(-9) == 0)
    precondition(hold(0) == 0)
    precondition(hold(13, frames: 90) == 0)
    precondition(hold(16) == 1)
    print("Held tilt continues both ways, release cancels, endpoints hold and split stays selected")
    motion.receive(Data("center 0 -9 0\n".utf8))
    precondition(renderer.framing(aspect: 3.2, pointer: nil).y == -1)
    print("Three stops, full borders, split seam, return hold and R1 passed")
    if !CommandLine.arguments.contains("--displays") { return }
    let ids = [createStackDisplay(0), createStackDisplay(1)]
    defer { releaseStackDisplays() }
    try await Task.sleep(for: .seconds(2))
    guard ids[0] != 0, ids[1] != 0, ids[0] != ids[1] else {
      throw StackError("Display creation failed")
    }
    for id in ids {
      print(id, CGDisplayBounds(id), CGDisplayIsActive(id))
      guard CGDisplayIsActive(id) != 0,
        CGDisplayBounds(id).size == CGSize(width: 2560, height: 1080)
      else { throw StackError("Invalid virtual monitor") }
    }
    releaseStackDisplays()
    try await Task.sleep(for: .seconds(2))
    print(
      "After release", ids.map { CGDisplayIsOnline($0) }, NSScreen.screens.map { $0.localizedName })
    let screens = NSScreen.screens.compactMap {
      $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }
    guard Set(ids).isDisjoint(with: screens) else { exit(1) }
    print("Both displays released.")
  }
}
