# mScope

A viewer for USB digital microscopes and any other UVC camera, for macOS, iPad, Linux, Windows and Android.

## Platforms

| Platform | Code | Build | Tested |
|---|---|---|---|
| macOS 14+ | Swift (`Sources/`) | `./build.sh --run` | With a real USB microscope |
| iPad (iPadOS 17+) | same Swift sources | `./build-ipad.sh --run` | Simulator, image files only |
| Linux | shared web core (`web/`) in Electron (`desktop/`) | `cd desktop && npm ci && npm run dist:linux` | Self-test of the installed `.deb` on Ubuntu 24.04 |
| Windows 10/11 | same, Electron | `cd desktop && npm ci && npm run dist:win` | Self-test on a GitHub Actions Windows runner |
| Android 10+ | shared web core in a Kotlin WebView shell (`android/`) | `cd android && ./gradlew assembleDebug` | Emulator, test pattern and emulated camera |

The two Apple apps are native (AVFoundation, Core Image, Metal, SwiftUI). The other three share one implementation of
the same features in `web/` (WebGL2 pipeline, Canvas overlays, WebCodecs video), wrapped by a thin native shell per
platform. `Sources/mScope/Models.swift` and `web/js/models.js` hold the same settings, subject modes and measurement
maths, so calibration and measurements agree across platforms.

Every build has a camera-free self-test that runs each mode, effect, tool, still format, video and time-lapse and
writes the results to a folder:

```bash
mScope.app/Contents/MacOS/mScope --open some.png --selftest out/      # macOS
cd desktop && npx electron . --selftest out/                          # Linux / Windows (add --camera to use a live camera)
adb shell am start -n local.mscope.android/.MainActivity --ez selftest true   # Android (results in Pictures/, Movies/, Download/)
```

`.github/workflows/desktop.yml` builds the Linux and Windows packages and self-tests them; run it from the Actions tab.

### Not yet tested with real hardware

- **Linux and Windows:** live capture from a USB microscope (only the synthetic test source has been run).
- **iPad:** any camera; external USB cameras need a USB-C iPad.
- **Android:** the app uses whatever cameras Android exposes to apps. Many phones and tablets do **not** expose USB
  (UVC) cameras that way, so a USB microscope may not appear even though the built-in cameras do. Supporting those
  devices needs a native USB video driver in the shell, which has to be developed against a physical device.

### Differences from the Mac app

- Linux, Windows and Android record MP4 with H.264, falling back to VP9 when the system has no H.264 encoder.
- On Android, captures go to *Pictures/mScope* and *Movies/mScope*, and CSV exports to *Download/mScope*.
- Tone controls are tuned to look alike but are separate implementations, so the same slider value is not
  pixel-identical between the Apple apps and the others.

## macOS

```bash
./build.sh --run
```

Requires Xcode 15+ (Swift 5.9+) and macOS 14+. The script produces `mScope.app` in this folder; drag it to
Applications if you like. On first launch macOS asks for camera access.

## Features

**View** — live view with scroll/pinch zoom (up to 40×, true pixels when zoomed in), pan, flip horizontal/vertical,
rotate 90°, fine straighten, freeze frame, keep-window-on-top, camera and resolution picker, hot-plug detection,
"No camera" to release the device for other apps.

**Capture** — stills (PNG/JPEG/TIFF, optionally with scale bar and measurements drawn in), copy to clipboard,
video (HEVC or H.264, recorded with filters applied), time-lapse (video or image sequence).

**Image** — exposure, brightness, contrast, gamma, glare/highlight and shadow control, one-click auto white balance,
temperature/tint, saturation, vibrance, hue, sharpen, clarity, noise reduction, multi-frame averaging,
flat-field correction (evens out lighting, hides lens dust). Effects: grayscale, invert, edge detect, emboss/relief,
threshold, false colour, single R/G/B channel.

**Subject modes** — starting looks for General, Electronics/PCB, Solder joints, Biological (brightfield and
low-contrast), Coins & medals, Relief, Minerals & gems, Documents/print/stamps, Fibres & textiles, Low light.

**Focus aids** — live focus meter with peak marker (status bar), focus peaking, RGB histogram, pixel colour readout.

**Measure** — calibration profiles (drag a line over a known length; one profile per zoom setting), distance, angle,
circle (diameter/area), rectangle, polygon area/perimeter, click-counting in four groups, text notes, live scale bar,
µm/mm/mil/inch units, CSV export.

**Guides** — crosshair with ticks, grid, concentric circles.

**Compare** — blend, split or difference against a reference frame or image file (golden board vs. board under test,
obverse vs. reverse, before vs. after).

**Open Image…** (⌘O) — load a saved image and use the same filters and measurement tools on it.

## iPad

The same sources build an iPad app (iPadOS 17+).

```bash
./build-ipad.sh --run
```

That generates `mScope.xcodeproj` from `project.yml` with [XcodeGen](https://github.com/yonaskolb/XcodeGen)
(`brew install xcodegen`), builds for the iPad simulator and launches it. For a real iPad, run `xcodegen`, open
`mScope.xcodeproj`, choose your team under Signing & Capabilities, and run on the device.

What differs from the Mac:

- **Touch:** one finger drives the selected tool, two fingers pan, pinch zooms, double-tap with the pan tool toggles
  zoom. Angle, polygon, count and note place a point per tap; polygons get an on-screen *Finish shape* button.
- **Layout:** the inspector sits beside the image in landscape and underneath it in portrait or Split View; the top
  bar scrolls sideways.
- **Files:** captures go to the app's folder in Files (*On My iPad › mScope*), with an optional *Also add to Photos*
  switch. Measurements export as a CSV into the same folder. There is no save-folder chooser or keep-on-top.
- **Cameras:** USB (UVC) microscopes need a USB-C iPad on iPadOS 17 or later; the built-in cameras are listed too.

Tested only in the iPad simulator, which has no camera: image files, filters, measurements, stills, video and
time-lapse work there. Live capture from a USB microscope on a real iPad is untested.

## Shortcuts

| | |
|---|---|
| ⌘S | Save still |
| ⌘R | Start/stop recording |
| ⌘F | Freeze |
| ⇧⌘H / ⇧⌘V | Flip horizontal / vertical |
| ⌘[ / ⌘] | Rotate |
| ⌘+ / ⌘− / ⌘0 / ⌘1 | Zoom in / out / fit / actual pixels |
| ⇧⌘P | Focus peaking |
| ⇧⌘B | Auto white balance |
| ⌘Z, Delete | Undo last measurement |
| Esc / Return | Cancel / finish the shape being drawn |
| Right-drag | Pan with any tool |

## Layout

| File | Role |
|---|---|
| `CameraManager.swift` | AVFoundation capture session |
| `FrameProcessor.swift` | Per-frame pipeline, averaging, analysis, recording feed |
| `Pipeline.swift` | Core Image filter chain |
| `Recorder.swift` | Movie writer |
| `ScopeView.swift` | Metal live view, zoom/pan, input |
| `OverlayRenderer.swift` | Guides, measurements, scale bar (screen and export) |
| `AppState.swift` | App model |
| `ContentView.swift`, `InspectorView.swift` | UI |
| `Platform.swift` | macOS/iPadOS shims |
| `SelfTest.swift` | `mScope --open img.png --selftest outDir` exercises the pipeline without a camera |

## Limits

- Hardware controls (the scope's LED brightness, snap button, sensor exposure) are not driven; macOS does not expose
  them for generic UVC devices. Adjustments are applied in software.
- Guides and measurements are not drawn into video, only stills.
