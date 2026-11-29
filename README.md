# mScope

A macOS viewer for USB digital microscopes and any other UVC camera.

## Build and run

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
| `SelfTest.swift` | `mScope --open img.png --selftest outDir` exercises the pipeline without a camera |

## Limits

- macOS only. Capture, filters and UI use AVFoundation, Core Image, Metal and SwiftUI, so another OS means a port,
  not a recompile; `Models.swift` (settings, calibration, measurement maths) is the portable part.
- Hardware controls (the scope's LED brightness, snap button, sensor exposure) are not driven; macOS does not expose
  them for generic UVC devices. Adjustments are applied in software.
- Guides and measurements are not drawn into video, only stills.
