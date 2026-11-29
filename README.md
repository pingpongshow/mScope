<p align="center">
  <img src="desktop/icon.png" width="112" alt="mScope icon">
</p>

<h1 align="center">mScope</h1>

<p align="center">
  A viewer, capture and measurement app for USB digital microscopes and other UVC cameras.
</p>

<p align="center">
  <img alt="Platforms" src="https://img.shields.io/badge/platforms-macOS%20%7C%20iPad%20%7C%20Windows%20%7C%20Linux%20%7C%20Android-3b82f6">
  <img alt="Version" src="https://img.shields.io/badge/version-1.0.0-22c55e">
  <img alt="Swift" src="https://img.shields.io/badge/Swift-5-f05138">
  <img alt="Electron" src="https://img.shields.io/badge/Electron-39-47848f">
  <img alt="Kotlin" src="https://img.shields.io/badge/Kotlin-2.0-7f52ff">
  <a href="LICENSE.md"><img alt="License" src="https://img.shields.io/badge/license-PolyForm%20Noncommercial%201.0.0-lightgrey"></a>
</p>

<p align="center">
  <img src="docs/screenshot.png" width="820" alt="mScope on macOS showing a test pattern with crosshair, circle guide and scale bar">
</p>

## Contents

- [Features](#features)
- [Platform status](#platform-status)
- [Install](#install)
- [Build from source](#build-from-source)
- [Usage](#usage)
- [Self-test](#self-test)
- [Project layout](#project-layout)
- [Known limits](#known-limits)
- [License](#license)

## Features

| | |
|---|---|
| **View** | Live view, zoom to 40× with true pixels, pan, flip horizontal/vertical, rotate 90°, fine straighten, freeze frame, camera and resolution picker, hot-plug detection |
| **Capture** | Stills (PNG, JPEG, TIFF) with optional burned-in scale bar and measurements, video with filters applied, time-lapse as video or image sequence |
| **Image** | Exposure, brightness, contrast, gamma, glare and shadow control, auto white balance, temperature, tint, saturation, vibrance, hue, sharpen, clarity, noise reduction, frame averaging, flat-field correction |
| **Effects** | Grayscale, invert, edge detect, emboss/relief, threshold, false colour, single R/G/B channel |
| **Subject modes** | General, Electronics/PCB, Solder joints, Biological (brightfield and low-contrast), Coins & medals, Relief, Minerals & gems, Documents/print/stamps, Fibres & textiles, Low light |
| **Focus aids** | Live focus meter with peak marker, focus peaking, RGB histogram, pixel colour readout |
| **Measure** | Calibration profiles, distance, angle, circle, rectangle, polygon area/perimeter, click counting in four groups, text notes, live scale bar, µm/mm/mil/inch, CSV export |
| **Guides** | Crosshair with ticks, grid, concentric circles |
| **Compare** | Blend, split or difference against a reference frame or image file |
| **Open image** | Load a saved image and use the same filters and measurement tools on it |

## Platform status

| Platform | Implementation | Tested |
|---|---|---|
| macOS 14+ | Native Swift (AVFoundation, Core Image, Metal, SwiftUI) | ✅ With a real USB microscope |
| iPad (iPadOS 17+) | Same Swift sources | ⚠️ Simulator and image files only |
| Windows 10/11 | Shared web core in Electron | ⚠️ Self-test only, no live camera |
| Linux | Shared web core in Electron | ⚠️ Self-test only, no live camera |
| Android 10+ | Shared web core in a Kotlin WebView shell | ⚠️ Emulator only |

> [!WARNING]
> **Android:** the app shows whatever cameras Android exposes to apps. Many phones and tablets do not expose USB (UVC)
> cameras that way, so a USB microscope may not appear even though the built-in cameras do.

> [!NOTE]
> **iPad:** external USB cameras need a USB-C iPad on iPadOS 17 or later.

## Install

Download the file for your platform from the [latest release](../../releases/latest).

| Platform | File | Steps |
|---|---|---|
| macOS (Apple silicon) | `mScope-<version>-macos-arm64.zip` | Unzip, then right-click → **Open** the first time (the app is not notarised) |
| Windows | `…-windows-x64-setup.exe` or `…-windows-arm64-setup.exe` | Run the installer; `…-portable.exe` runs without installing. Unsigned, so SmartScreen warns |
| Linux (Debian/Ubuntu) | `…-linux-amd64.deb` or `…-linux-arm64.deb` | `sudo apt install ./mScope-<version>-linux-amd64.deb` |
| Linux (other) | `…-linux-x86_64.AppImage` or `…-linux-arm64.AppImage` | `chmod +x` the file and run it |
| Android | `…-android-debug.apk` | Allow installing from unknown sources, then open the APK |
| iPad | `…-ipad-unsigned.ipa` | Must be signed with your own Apple ID first, or [build from source](#ipad) |

Each platform asks for camera access on first launch.

## Build from source

### macOS

Requires Xcode 15+ and macOS 14+.

```bash
./build.sh --run
```

This produces `mScope.app` in the repository folder.

### iPad

Requires Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```bash
./build-ipad.sh --run
```

This generates `mScope.xcodeproj` from `project.yml`, builds for the iPad simulator and launches it. For a real iPad,
run `xcodegen`, open `mScope.xcodeproj`, choose your team under *Signing & Capabilities*, and run on the device.

### Windows and Linux

Requires Node.js 20+.

```bash
cd desktop
npm ci
npm start              # run from source
npm run dist:linux     # AppImage and .deb
npm run dist:win       # installer and portable .exe
```

`.github/workflows/desktop.yml` builds and self-tests both on GitHub Actions; start it from the Actions tab or push a
`v*` tag.

### Android

Requires JDK 17 and the Android SDK (API 35).

```bash
cd android
./gradlew assembleDebug
```

The APK is written to `android/app/build/outputs/apk/debug/`.

## Usage

### Keyboard shortcuts (macOS)

| Shortcut | Action |
|---|---|
| ⌘S | Save still |
| ⌘R | Start/stop recording |
| ⌘F | Freeze |
| ⌘O | Open image |
| ⇧⌘H / ⇧⌘V | Flip horizontal / vertical |
| ⌘[ / ⌘] | Rotate |
| ⌘+ / ⌘− / ⌘0 / ⌘1 | Zoom in / out / fit / actual pixels |
| ⇧⌘P | Focus peaking |
| ⇧⌘B | Auto white balance |
| ⌘Z, Delete | Undo last measurement |
| Esc / Return | Cancel / finish the shape being drawn |
| Right-drag | Pan with any tool |

### Touch (iPad and Android)

One finger drives the selected tool, two fingers pan, and pinch zooms. Angle, polygon, count and note place a point per
tap; polygons get an on-screen **Finish shape** button.

### Calibration

Put something of known length under the scope (a ruler or calibration slide), choose **Measure → New calibration**,
drag a line along it and type its length. Keep one profile per zoom setting of the microscope.

### Where files go

| Platform | Location |
|---|---|
| macOS, Windows, Linux | The folder chosen under **Capture** |
| iPad | *On My iPad › mScope* in Files, optionally also Photos |
| Android | *Pictures/mScope*, *Movies/mScope*, and *Download/mScope* for CSV |

## Self-test

Every build has a camera-free self-test that runs each mode, effect, tool, still format, video and time-lapse and
writes the results to a folder.

```bash
# macOS
mScope.app/Contents/MacOS/mScope --open some.png --selftest out/

# Windows / Linux (add --camera to use a live camera)
cd desktop && npx electron . --selftest out/

# Android (results in Pictures/, Movies/ and Download/)
adb shell am start -n local.mscope.android/.MainActivity --ez selftest true
```

## Project layout

```
Sources/mScope/   Swift app for macOS and iPad
Support/          Info.plist, icons and iPad assets
web/              Shared core for Windows, Linux and Android (WebGL2, Canvas, WebCodecs)
desktop/          Electron shell and packaging
android/          Kotlin WebView shell
```

`Sources/mScope/Models.swift` and `web/js/models.js` hold the same settings, subject modes and measurement maths, so
calibration and measurements agree across platforms.

<details>
<summary>Swift sources</summary>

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
| `SelfTest.swift` | Camera-free self-test |

</details>

<details>
<summary>Web core</summary>

| File | Role |
|---|---|
| `web/js/app.js` | State, render loop, camera, tools, UI |
| `web/js/gl.js` | WebGL2 image pipeline |
| `web/js/overlay.js` | Guides, measurements, still composition, TIFF encoder |
| `web/js/recorder.js` | WebCodecs video and time-lapse |
| `web/js/models.js` | Settings, modes, tools, measurement maths |
| `web/js/platform.js` | Host abstraction (Electron, Android, browser) |
| `web/js/selftest.js` | Camera-free self-test |
| `web/vendor/mp4-muxer.mjs` | [mp4-muxer](https://github.com/Vanilagy/mp4-muxer) (MIT) |

</details>

## Known limits

- Hardware controls (the scope's LED brightness, snap button, sensor exposure) are not driven. Adjustments are applied
  in software.
- Guides and measurements are drawn into stills, not video.
- Windows, Linux and Android record MP4 with H.264, falling back to VP9 when the system has no H.264 encoder. The
  Apple apps record HEVC or H.264.
- Tone controls are separate implementations on the Apple apps and the others, so the same slider value is not
  pixel-identical between them.
- The iPad app has no save-folder chooser or keep-on-top.

## License

mScope is source-available under the [PolyForm Noncommercial License 1.0.0](LICENSE.md). You may use, modify and share
it for any noncommercial purpose, including personal, hobby, educational and research use. Commercial use is not
permitted.

Required Notice: Copyright (c) 2026 pingpongshow (https://github.com/pingpongshow/mScope)

The bundled [mp4-muxer](https://github.com/Vanilagy/mp4-muxer) library is MIT-licensed; see
`web/vendor/mp4-muxer.LICENSE`.
