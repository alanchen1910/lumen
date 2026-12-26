<p align="center"><img src="Assets/Lumen.png" width="104" alt="Lumen"></p>

# Lumen

Lumen is a macOS menu bar app that gives you two stacked ultrawide desktops on VITURE Beast glasses. Put an editor on the lower desktop and a dashboard on the upper one. Tilt your head up to switch, then relax. The dashboard stays in view until you tilt down.

![Illustration of the two desktops and the Slide transition](Assets/slide.svg)

The Beast handles spatial anchoring. Lumen reads head orientation to control navigation, captures each virtual desktop with ScreenCaptureKit, and draws the result using Metal. The illustration above shows Slide mode.

## Requirements

- [uv](https://docs.astral.sh/uv/) for the local vision helper. The build uses Python 3.12, OpenCV, NumPy and PyInstaller in an isolated build environment. The app bundles the helper.

- An Apple silicon Mac, macOS 14 or newer and Xcode with the macOS SDK. Hardware testing so far covers an M4 Pro MacBook Pro on macOS 26.7.4.
- One VITURE Beast connected directly over USB-C with video and data. Use firmware supporting native 1200p and Ultrawide. The reference firmware is 0.01.029_20261123.
- The **VITURE XR Glasses SDK** for macOS arm64, available from [VITURE Developer](https://www.viture.com/en-US/developer). Select the Glasses SDK. The Unity package targets a different platform.

## Build from source

Unpack the SDK at the repository root so that `SDK/include/viture_glasses_provider.h` and `SDK/aarch64/libglasses.dylib` exist. Alternatively, set `LUMEN_SDK` to the absolute path of the unpacked directory. It should also contain LICENSE and NOTICE.

Run these commands from the project directory. The default build uses your Apple Development signing identity. For a local ad hoc build without a certificate, run `LUMEN_SIGN_IDENTITY=- ./build.sh` in place of the first command.

```sh
./build.sh
./install.sh
open "$HOME/Applications/Lumen.app"
```

If you have multiple signing identities, set `LUMEN_SIGN_IDENTITY` to one certificate fingerprint. Quit Lumen before installing an update. Using a consistent signing identity helps macOS recognize your existing Screen Recording permission. Ad hoc builds may need a new grant after each rebuild.

## First session

1. Quit SpaceWalker and Immersive 3D. Set the Beast to native Single or Ultrawide at 1200p and 60 Hz.
2. Open the **eyeglasses menu → Show Lumen**. Use **Test in glasses** to try the grid preview. Blue is Upper and mint is Lower.
3. Stop the preview. Allow **Screen & System Audio Recording** for Lumen in System Settings → Privacy & Security. Reopen the app if prompted and choose **Start desktops**.
4. While looking straight ahead, hold **R1** in Anchor mode. Move a window onto **Lumen Upper** or **Lumen Lower** using the green macOS window button. The VITURE display is the combined output.
5. Tilt up or down by 10° for about 150 ms. Return to neutral before your next gesture. Adjust either threshold in Desktops.
6. Move important windows back to the Mac before stopping. macOS may rearrange windows when the temporary monitors disappear.

**Open at Login** runs Lumen in the menu bar. **Start on connect** starts a workspace once per connection. A manual stop lasts until you start again or reconnect. Hold Shift at launch to open controls without starting a workspace.

| Mode | Behavior |
| --- | --- |
| Slide | A 320 ms vertical transition between the two desktops. The selected view stays put. |
| Snap | The same gesture switches immediately. |
| Three stops | Lower, a 50/50 split and Upper. Hold another 550 ms to continue through the split. |
| Scroll | Pitch controls the position continuously. Choose Lower or the middle seam as the resting view. |

Full height uses 3840 × 1200 at 60 Hz. Both virtual desktops run at 2560 × 1080. The regular stacked layout fits both into 1920 × 1200. Keep cursor off Beast routes the pointer to a usable screen. Stop the live session before using the Glasses panel for device controls.

### Sleep and wake

Lumen remembers an active workspace during display or system sleep. When the Beast returns, Lumen first tries to restart capture on the existing virtual monitors. If those monitors or the tracker are unavailable, it attempts to rebuild the session. A manual **Stop** cancels recovery. Lean-to-zoom stays off after sleep.

We tested both paths on an M4 Pro MacBook Pro running macOS 26.7.4 with a VITURE Beast and two 2560 × 1080 desktops in Slide mode.

| Test | Observed result |
| --- | --- |
| Display sleep | Both virtual display IDs survived. Both capture streams restarted about two seconds after wake, and the head-tracking helper stayed running. |
| Manual Mac sleep | Both desktops returned automatically in their previous positions after wake. |

The manual test verified display placement. macOS may move individual windows if Lumen has to recreate a display. Overnight sleep and waking with the Beast unplugged still need hardware testing.

If the desktops stay dark, give the Beast up to 15 seconds to reconnect. Open **Show Lumen** from the eyeglasses menu to check the status. Choose **Start desktops** if the session stopped. Hold R1 if the resting angle has shifted.

### Optional lean-to-zoom

In a live Full height Slide session, enable **Lean to zoom** and grant Camera access. Face a stationary, detailed part of your surroundings, then hold R1 at rest. Lean toward the screen to enlarge the area under the pointer. **Zero lean** sets a new reference. Sensitivity starts at 6× and maximum zoom at 142%. Adjust smoothing if the image jitters.

Lumen processes frames from the Beast camera locally in memory. This feature estimates relative motion from visual detail. It can lose its reference in low light, near plain surfaces or around moving objects. It starts off in every new session. The separate [Tracking Lab](TrackingLab/README.md) contains the marker and markerless experiments.

### Alignment and shortcuts

Slide starts with neutral alignment. Hold R1 before adjusting the offsets. Positive values move the desktop right or up. The optional +60 px preset fits the desktop into 1080 rows while preserving its aspect ratio. In Slide, positive R1 rotation raises the left edge. Reset rotation and vertical offset for full height.

| Shortcut | Action |
| --- | --- |
| Control–Option–Up or Down | Select Upper or Lower |
| Control–Option–0 | Resume automatic navigation or overview where supported |
| Control–Option–C | Zero pitch and reset lean in Hybrid mode |
| Control–Option–Escape | Stop the workspace or preview |

## Troubleshooting and development

- **No live picture** — Check screen capture access for the installed copy. If permission points at an earlier ad hoc build, remove the stale entry and add the current app. Protected media may appear black.
- **No movement** — Check the pitch readout and use Control–Option–C. R1 detection relies on a firmware-specific notification. The experimental Mac tracking mode can disable native controls during use.
- **Display recovery** — Stop the session. Hold L+ on the glasses, select Default with L1, and reconnect USB-C if needed. Check the selected resolution and scaling in Displays.
- **Compatibility** — Virtual monitors use undocumented macOS interfaces. OS updates may affect them. ScreenCaptureKit captures only the two virtual desktops in live mode. Lumen processes frames in memory.

Run `./test.sh` and `./stack-test.sh` on a Mac with Metal. They cover startup, wake recovery, preferences, pointer routing, gestures, zoom, rendering and alignment without the vendor SDK. With live sessions stopped, `./stack-test.sh --displays` also creates and removes two monitors. That check can move windows.

The app lifecycle and wake recovery live in Stack.swift and Login.swift. LeanCamera.swift sends camera luminance frames to the bundled LumenVision worker. Lumen.swift controls the glasses. Bridge.cpp handles the SDK session and Recenter.h recognizes R1 reports. Virtual.m manages temporary displays. Keep the coordinate transforms in Renderer.swift and Pointer.swift aligned.

## License

Lumen is an independent project. VITURE does not provide or endorse it. The original project code is available under the [MIT license](LICENSE). The VITURE SDK is separately licensed and must be obtained directly from [VITURE](https://www.viture.com/en-US/developer). The repository excludes its headers and binaries. Local builds bundle the runtime libraries and their notices. Review the [VITURE SDK agreement](https://www.viture.com/viture-sdk-license-agreement) before distributing a build.
