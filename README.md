# CamBar

A lightweight macOS menu-bar mirror & Polaroid card camera app built in pure Swift, Metal, MetalFX, Core Image, and Vision — compiled from the terminal with no Xcode project required.

## Features
- **Menu-Bar Popover (`480×270`, 16:9):** Click the aperture icon in the menu bar for instant mirrored live video with trackpad haptic feedback. Camera turns off automatically when closed.
- **Two Modes (Top-Right Icon Toggle):**
  - **Mirror Mode:** Clean edge-to-edge live mirror.
  - **Capture Mode:** Reveals quality & filter pills, `3s` self-timer, shutter capture, and Moments Album.
- **Quality Modes (`Normal` / `Raw` / `4K`):**
  - **Raw:** Untouched `1080p` camera feed.
  - **Normal:** Balanced `1080p` with gentle denoise and clarity.
  - **4K:** MetalFX spatial upscaling (`1080p → 3840×2160`), shadow/highlight balancing, dual-radius sharpening, and Metal Contrast-Adaptive Sharpening (`CAS`).
- **Face-Optimized Filters:** `Normal`, `Soft Glam`, `Paris`, `Tokyo`, `Retro 90s`, and `B&W` (synced across both Mirror and Capture modes).
- **Polaroid Moment Cards & Album:** Captures play the macOS camera shutter sound and save Polaroid-framed PNGs to `~/Pictures/CamBar` with an editable handwritten caption (`SnellRoundhand`) and date stamp (`dd - MM - yyyy`).
- **Adaptive Liquid Glass UI:** Uses native macOS `NSGlassEffectView` on macOS 26+ (with `NSVisualEffectView` fallback on macOS 14–15).

## Requirements
- Apple Silicon Mac (`arm64`, M1–M5)
- macOS 14.0 or later
- Xcode Command Line Tools (`xcode-select --install`)

## Build & Run
```bash
git clone https://github.com/<your-username>/CamBar.git
cd CamBar
bash build.sh
```

On first launch, grant camera permission when macOS prompts. Saved Polaroid cards are stored locally in `~/Pictures/CamBar`.

## Project Structure
- `main.swift` / `AppDelegate.swift` — Menu-bar status item, popover lifecycle (stays open during Control Center Video Effects), top-left application menu bar, and shutter audio.
- `Models.swift` — Settings persistence (`PopupMode`, `QualityMode`, `ColorFilter`).
- `CameraPipeline.swift` — `1080p` `AVCaptureSession`, MetalFX pipeline, and in-memory capture.
- `FilterEngine.swift` / `FaceTracker.swift` — Core Image quality processing, filters, and Vision face tracking.
- `MetalPreviewView.swift` — Aspect-fill Metal renderer with Contrast-Adaptive Sharpening (`CAS`).
- `CameraCanvasView.swift` — Adaptive glass overlay controls and `Mirror | Capture` toggle.
- `PhotoCardWindow.swift` / `GalleryWindow.swift` / `PhotoStore.swift` — Polaroid card editor/renderer and 3-column album browser.
- `build.sh` — Compiles the Swift sources into `CamBar.app` and launches it.
