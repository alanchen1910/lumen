import AppKit
import CoreGraphics

let screens = NSScreen.screens
if screens.isEmpty {
    print("No displays visible to this process.")
    exit(1)
}
for screen in screens {
    guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
          let mode = CGDisplayCopyDisplayMode(id) else { continue }
    print("\(screen.localizedName): \(mode.width)×\(mode.height) logical, \(mode.pixelWidth)×\(mode.pixelHeight) pixels, \(mode.refreshRate) Hz")
    guard CGDisplayIsBuiltin(id) == 0,
          let modes = CGDisplayCopyAllDisplayModes(id, nil) as? [CGDisplayMode] else { continue }
    let sizes = Set(modes.filter { [1920,3840].contains($0.pixelWidth) && [1080,1200].contains($0.pixelHeight) }
        .map { "\($0.pixelWidth)×\($0.pixelHeight) at \($0.refreshRate) Hz" })
    print("Matching display modes:", sizes.sorted().joined(separator: ", "))
}
