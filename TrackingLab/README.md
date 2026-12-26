# Lumen Tracking Lab

This local experiment measures the pose of one Beast front camera relative to four AprilTag 36h11 markers on a MacBook. It runs independently of Lumen. It does not change how Lumen renders or anchors desktops.

## Try it

Run these commands from the root of the Lumen repository. The build requires Xcode, uv, Python 3.12 and an Apple Development identity by default. For an ad hoc local build, set `LUMEN_SIGN_IDENTITY=-`. Keep the app in dist so it can find the project’s Python environment.

```sh
./TrackingLab/build.sh
.build-stack/vision/bin/python TrackingLab/test.py
open "dist/Lumen Tracking Lab.app"
```

Connect the glasses, grant Camera access and leave the board visible on the built-in screen at its original size. Aim the front camera at the board. The app accepts at least three tags and automatically sets an origin after 15 samples with less than 15 mm of depth variation. Use Command–R to reset. Try a measured lean forward, a sideways translation, and a slow turn. Escape, Stop camera or closing the window ends the session.

## Limits

- The board scale comes from macOS’s reported physical screen width and the window’s point dimensions. Moving the board, lid or laptop changes the reference.
- A pinhole model starts at an assumed 75° horizontal field of view with centered principal point and zero lens distortion. Treat distances and angles as estimates. The three angles are rotation-vector components near the origin. They are not independent Euler angles at large rotations.
- The app filters camera poses, rejects large reprojection errors and clears the readout when tracking drops. The origin is retained until reset. Pure rotation and an oblique view can introduce apparent translation. Markerless tracking is a separate mode.
- AVFoundation delivers the selected Beast UVC camera’s frames. Only luminance goes through an in-memory pipe to a local OpenCV process. The app overwrites one ignored numeric summary at `.build-stack/tracking-status.json` once per second. Its missed count assumes a 30 Hz target. Measure actual throughput from fps. No image files or video recordings are created.

## First hardware run

On an M4 Pro with Lumen’s two desktops active, the camera delivered 1920 × 1080 at about 24.8 fps. The tracker processed 993 of 994 frames and returned 612 poses. This includes startup and periods with the board out of view. Four-tag samples showed around one pixel of reprojection error. The board was reacquired after disappearing. The estimated forward component varied by over 180 mm. Ground truth was unavailable, so these results establish feasibility of marker tracking only.

Before using translation in the main app, calibrate intrinsics and distortion, measure return-to-origin drift and translation error against known distances, quantify end-to-end latency, and check for false motion during head rotation. Use a separate opt-in mode with a safe fallback when the board leaves view.

## Live lean preview

From the repository root, run `open "dist/Lumen Tracking Lab.app" --args --lean` with Tracking Lab closed. The preview floats over the Beast output for up to two minutes. It leaves Lumen's virtual displays running. Look at the board, press Command–R at rest, and keep the markers visible while leaning. A mint dot indicates tracking. Escape in Tracking Lab ends the camera session and closes the overlay.

Only the estimated forward coordinate changes the size of the sample reading card. A simulated 800 mm distance, 6 mm dead zone and ±200 mm movement limit bound the scale to 80–133%. Loss of the board freezes the last size. Three valid readings are required before resuming with a limited rate of change. The percentage is a rendering scale, not a calibrated distance. The lab writes the current frame number, tag count, tracking status and scale into the ignored .build-stack/lean-status.txt. The image stays local and the main desktop renderer is separate.

Run `swiftc -parse-as-library TrackingLab/Lean.swift TrackingLab/LeanTests.swift -o .build-stack/lean-tests` and execute `.build-stack/lean-tests` for the simulated lean, loss and reacquisition checks.

## Markerless reading test

Run `open "dist/Lumen Tracking Lab.app" --args --markerless` while the lab is closed. Look toward a stationary textured area above the MacBook and use Command–R to set a resting reference. Lean forward and return, then turn without leaning. The camera stream ends after two minutes or on Escape. The status file contains anonymous counts and relative expansion estimates. No frames are saved.

The tracker uses sparse forward/backward optical flow and a robust planar homography. It estimates the change in solid angle near the camera axis. A pure rotation should give unit scale for an ideal pinhole camera with known intrinsics. ORB matches can reestablish the reference when tracks fail. After a second of lost tracking, a new scene establishes a local reference at the previous estimated scale. The estimate can drift across these resets. Re-zero on a scene change.

The first hardware run returned estimates for 595 of 1669 analyzed frames. A 17-point fit coincided with a jump to the upper zoom limit. The revised version requires 30 matches and 10% spatial coverage, uses a five-sample median, suppresses small changes and bounds the rendered response. Run `.build-stack/vision/bin/python TrackingLab/test_markerless.py` for synthetic zoom, rotation, loss, reinitialization and weak-match tests.

This is a relative zoom experiment. The monocular camera supplies no absolute distance. Multiple objects at different depths, moving people, a vehicle window, lighting changes and inaccurate camera intrinsics can all confound the single-plane estimate. No IMU fusion is active. The normal mode uses the Beast’s 2D signal. The optional stereo test requires separately verified 3840 × 1200 Full SBS, with one view per eye and a stationary frame at the reference plane. Its disparity is illustrative and uncalibrated.

## Stereo reading card

Run `./TrackingLab/build-stereo.sh` in the project root with the vendor SDK in `SDK/` or at `$LUMEN_SDK` and Lumen installed in ~/Applications. Move windows back, quit Lumen and the lab, and leave one Beast attached in native Single or Ultrawide at 1200p. Run `python3 TrackingLab/stereo-test.py`. The test uses a black output window during transitions and checks the hardware mode because both Ultrawide and Full SBS advertise the same resolution. macOS can briefly expose system UI during display changes. Look away while switching. The card should fuse into one view with a blue reference frame. Press Escape in the lab to finish early. The supervisor requests Ultrawide after 90 seconds and relaunches Lumen. If interrupted, check the glasses' display mode and reconnect USB-C if needed.

The stereo card changes disparity with relative expansion. It does not measure absolute distance. First hardware run with the revised filters used 3840 × 1200 Full SBS at 60 Hz. The camera delivered 24.92 fps, with 2095 of 2224 analyzed frames yielding a scale estimate. The wearer described the result as mostly smooth with slight delay and jitter. This measures availability, not accuracy. The room and movement varied between tests. Both desktops returned after the run.

### Filter benchmark

The adaptive version filters five observations at rest and uses a shorter median when two consecutive samples suggest motion. The rate limit and smoothing time vary with the remaining scale change. Run `swiftc -parse-as-library TrackingLab/Lean.swift TrackingLab/ResponseBenchmark.swift -o .build-stack/response && .build-stack/response` to exercise a simulated 10% expansion step sampled at 25 Hz. The first sample over half response moved from 240 ms to 120 ms. This excludes camera, display and system latency. The subsequent matched A/B test used the adaptive version.

### Matched A/B comparison

With the lab and Lumen closed, run `python3 TrackingLab/stereo-test.py --compare` after building the stereo lab. Add `--idle` to reopen Lumen in controls-only mode. A and B use one Full SBS session, one markerless tracker and the same reading card. A sends equal images to both eyes. B shifts the card in opposite directions while the blue frame stays fixed. The comparison starts in A. Space switches A/B manually. The current condition stays visible in the card header. The first version switched automatically every 15 seconds, which made the conditions hard to distinguish. Command–R resets the visual reference. Escape ends the session.

First run yielded 2050 estimates from 2224 frames, 24.92 fps and three scene resets. The wearer perceived the blue frame receding and the green card approaching during forward movement. The depth effect was somewhat convincing, but forward travel felt too small. At 112% scale B adds 4.32 points of displacement per eye over the resting 6 points. The tracker estimates angular expansion, so this is an illustrative response rather than a measured viewing distance. Future tests should keep the resting disparity fixed and compare different motion gains separately from the frame cue.

### Forward sensitivity test

Run `open "dist/Lumen Tracking Lab.app" --args --sensitivity` with the lab closed and the Beast in Ultrawide. Both --markerless and --sensitivity start the two-minute Ultrawide preview at the preferred 6× sensitivity. Stereo tests use the original response. Press Command–R at rest, then lean forward comfortably. Press 1, 2 or 3 to select 2×, 4× or 6× forward sensitivity. Space cycles settings while preserving the reference. The sensitivity multiplier applies to the tracker’s measured expansion after a small dead zone. The separate percentage is the actual card size relative to its starting size. Lean-back response stays the same. Maximum size is 142%.

At 4% simulated expansion the three settings settle at approximately 107%, 115% and 123%. Different environments and reference depths can produce different expansion for the same physical movement. Compare at a fixed lean, then check for unintended zoom at rest. Escape ends the preview. The live Lumen app runs its own copy of the markerless tracker. Stop lean-to-zoom before using the lab.

The wearer preferred 6× for a comfortable reading lean. On the first live sensitivity test, 1,621 of 1,650 analyzed frames yielded estimates at 24.9 camera fps with zero reference changes. These numbers describe that scene only.

### Switch physical display modes

With the main app and lab closed, run `python3 TrackingLab/stereo-test.py --switch` after building the stereo lab. Add `--idle` to return to controls only. This 90-second trial starts at 6×. Tap S in the focused lab to change between 3840 × 1200 Full SBS and ordinary Ultrawide. The overlay turns black while the lab checks macOS resolution and two consecutive device mode reports. The same markerless worker runs throughout. D toggles disparity within SBS, retaining two rendered eye views. Returning from Ultrawide to SBS enables depth. Use 1/2/3 for 2×/4×/6×, Space to cycle, Command–R to zero and Escape to stop. The larger reference frame accommodates the 142% zoom ceiling. Per-eye offset is limited to 13.2 design points. The physical switch may temporarily interrupt capture or change the apparent size. Use D to isolate the effect of eye separation.
