import CoreGraphics
import Darwin

// The inverse transform is shared by pointer routing and the Metal shader.
// Scale to fit the vertical extent of the rotated 2560 × 1080 desktop.
struct SlideAlignment {
  let vertical: Float
  let cosine: Float
  let sine: Float
  let fit: Float
  let zoom: Float
  let pivot: SIMD2<Float>

  init(vertical: Float = 0, degrees: Float = 0, zoom: Float = 1, pivot: SIMD2<Float> = .zero) {
    self.zoom = zoom
    self.pivot = pivot
    self.vertical = vertical
    let radians = degrees * .pi / 180
    cosine = cos(radians)
    sine = sin(radians)
    fit = (1 - abs(vertical)) / (cosine + abs(sine) * (2560.0 / 1080.0))
  }
  // Inverse scale around the cursor in desktop-local coordinates, before rotation.
  var zoomUniforms: SIMD4<Float> {
    let amount = (1 - 1 / zoom)
    return SIMD4(1 / zoom, pivot.x * amount, pivot.y * amount, 0)
  }
  var uniforms: SIMD4<Float> { SIMD4(vertical, cosine, sine, fit) }
}

struct StackPlacement {
  let output: CGPoint?
  let lower: CGPoint
  let upper: CGPoint

  // WindowServer may align a one-point overlap to the exact display corner.
  static func matchesParking(_ current: CGRect, _ requested: CGRect?) -> Bool {
    guard let requested else { return false }
    return current.size == requested.size && abs(current.minX - requested.minX) <= 1
      && abs(current.minY - requested.minY) <= 1
  }

  init(screens: [CGRect], beast: CGRect, park: Bool, desktopHeight: CGFloat) {
    // Place the output on an exposed edge. No other physical screen can
    // extend left of this point. macOS requires a contiguous arrangement.
    if park,
      let left = screens.min(by: {
        $0.minX == $1.minX ? $0.maxY > $1.maxY : $0.minX < $1.minX
      })
    {
      output = CGPoint(x: left.minX - beast.width, y: left.maxY - 1)
    } else {
      output = nil
    }
    let usable = output == nil ? screens + [beast] : screens
    let right = usable.max(by: { $0.maxX < $1.maxX }) ?? beast
    let seam = right.midY.rounded()
    lower = CGPoint(x: right.maxX, y: seam)
    upper = CGPoint(x: right.maxX, y: seam - desktopHeight)
  }
}

// Coordinates here use the macOS global display space, with y increasing down.
struct StackPointer {
  let output: CGRect
  let lower: CGRect
  let upper: CGRect
  let laptop: CGRect?
  var previous: CGPoint?
  var isolate = false
  var physical: [CGRect] = []

  mutating func route(
    _ cursor: CGPoint, layout: StackRenderer.Layout,
    transform: SIMD4<Float>, alignment: SlideAlignment = SlideAlignment(), dragging: Bool
  ) -> CGPoint? {
    let last = previous
    previous = cursor
    guard output.width > 0, output.height > 0 else { return nil }
    if isolate && output.contains(cursor) {
      // Keep the cursor on its originating display, including during a drag.
      let usable = physical + [lower, upper]
      let source = last.flatMap { point in usable.first { $0.contains(point) } }
      let frame = source ?? laptop ?? lower
      let origin = source.flatMap { _ in last } ?? CGPoint(x: frame.midX, y: frame.midY)
      let point = CGPoint(
        x: min(frame.maxX - 12, max(frame.minX + 12, origin.x)),
        y: min(frame.maxY - 12, max(frame.minY + 12, origin.y)))
      previous = point
      return point
    }
    guard !dragging, layout != .tracked else { return nil }
    let aspect = output.width / output.height
    let both = layout == .both
    let height = min(aspect * 1080 / 2560, both ? 0.495 * CGFloat(transform.x) : 1)
    let gap: CGFloat = transform.w < 0 ? 0 : 0.005
    let pan = both ? CGFloat(transform.y) : 0
    let seam = (1 + pan) / 2
    let top = layout == .upper || (both && seam > 0.5)
    let focused = top ? upper : lower

    if output.contains(cursor) {
      // The Beast can sit between Upper and the laptop in macOS's arrangement.
      if let last, let laptop, upper.contains(last) || lower.contains(last),
        cursor.x < last.x && cursor.x < min(upper.minX, lower.minX)
      {
        let source = upper.contains(last) ? upper : lower
        return CGPoint(
          x: laptop.maxX - 12,
          y: laptop.minY + (last.y - source.minY) / source.height * laptop.height)
      }
      let fit = CGFloat(alignment.fit)
      let x = 2 * (cursor.x - output.minX) / output.width - 1
      let dy = 1 - 2 * (cursor.y - output.minY) / output.height - CGFloat(alignment.vertical)
      let dx = (x - CGFloat(transform.z)) * aspect
      let zoom = alignment.zoomUniforms
      let localY = (CGFloat(alignment.sine) * dx + CGFloat(alignment.cosine) * dy) / fit
      let y = localY * CGFloat(zoom.x) + CGFloat(zoom.z) + pan
      let isUpper = both ? y > 0 : top
      let frame = isUpper ? upper : lower
      let margin = both && isUpper ? max(0, CGFloat(transform.w)) : 0
      let h = height - margin
      let w = fit * h * 2560 / 1080 / aspect
      let center = both ? (isUpper ? height + gap + margin : -height - gap) : 0
      let shift = min(1 - w, max(w - 1, CGFloat(transform.z)))
      let alignedX = CGFloat(alignment.cosine) * (x - shift) - CGFloat(alignment.sine) * dy / aspect
      let u = (alignedX / w * CGFloat(zoom.x) + CGFloat(zoom.y) + 1) / 2
      let v = ((center - y) / h + 1) / 2
      return CGPoint(
        x: frame.minX + min(frame.width - 12, max(12, u * frame.width)),
        y: frame.minY + min(frame.height - 12, max(12, v * frame.height)))
    }

    guard lower.contains(cursor) || upper.contains(cursor) else { return nil }
    let source = upper.contains(cursor) ? upper : lower
    let relative = (cursor.y - source.minY) / source.height
    // Keep the pointer on a visible part of the desktop as a tilt changes the crop.
    if both && height > 0.5 {
      let minV = max(
        0, (2 * height + gap - 1 - pan) / (2 * (height - max(0, CGFloat(transform.w)))))
      let maxV = min(1, (1 - gap - pan) / (2 * height))
      if source == upper && relative >= minV || source == lower && relative <= maxV { return nil }
      if (source == upper && minV < 0.95) || (source == lower && maxV > 0.05) {
        let v = source == upper ? minV + 0.015 : maxV - 0.015
        return CGPoint(x: cursor.x, y: source.minY + v * source.height)
      }
      let v = top ? minV + (1 - minV) * relative : maxV * relative
      return CGPoint(
        x: focused.minX + cursor.x - source.minX,
        y: focused.minY + max(0.02, min(0.98, v)) * focused.height)
    }
    if !both && source != focused {
      let destination: CGPoint
      if let last, focused.contains(last) {
        // Ordinary motion crossed the shared edge into the hidden desktop.
        // The upper screen's maxY already belongs to the lower screen.
        destination = CGPoint(
          x: min(focused.maxX - 1, max(focused.minX, cursor.x)),
          y: top ? focused.maxY - 1 : focused.minY)
      } else {
        // Preserve the pointer's position on a view switch or entry from the Mac.
        destination = CGPoint(
          x: focused.minX + cursor.x - source.minX, y: focused.minY + relative * focused.height)
      }
      previous = destination
      return destination
    }
    return nil
  }
}
