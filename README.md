<div align="center">

# CamBar

**A native macOS menu-bar mirror & instant Polaroid card camera for Apple Silicon.**

[![Platform](https://img.shields.io/badge/macOS-14.0%2B-black?style=flat-square&logo=apple)](https://github.com/rayanrayanhussain9-coder/CamBar)
[![Architecture](https://img.shields.io/badge/Apple%20Silicon-arm64-0071e3?style=flat-square)](https://github.com/rayanrayanhussain9-coder/CamBar)
[![Swift](https://img.shields.io/badge/Swift-5-FA7343?style=flat-square&logo=swift&logoColor=white)](https://github.com/rayanrayanhussain9-coder/CamBar)
[![Metal](https://img.shields.io/badge/MetalFX-4K%20%2B%20CAS-6e56cf?style=flat-square)](https://github.com/rayanrayanhussain9-coder/CamBar)

*Click the aperture icon in your menu bar for a razor-sharp, naturally mirrored live camera popover — zero Dock clutter, instant Polaroid moment cards, and adaptive macOS Liquid Glass controls.*

</div>

---

## Why CamBar?

Standard macOS camera previews stretch fixed webcam frames across large windows, making them look soft and washed out. **CamBar** keeps live preview compact and crisp at `1080p` with MetalFX + Contrast-Adaptive Sharpening (`CAS`), turns the camera completely off when closed, and prints captured moments onto fixed-density **Polaroid Photo Cards** so your saved photos always stay sharp.

---

## Highlights

- **Menu-Bar Popover (`480 × 270`, 16:9):** Edge-to-edge mirrored live feed with subtle trackpad haptic feedback on open. Camera hardware powers off immediately on close.
- **Two Clean Modes (Top-Right Icon Toggle):**
  | Mode | Purpose |
  | :--- | :--- |
  | **Mirror Mode** | Distraction-free live mirror with only the corner mode toggle visible. |
  | **Capture Mode** | Reveals quality presets, face-optimized filters, `3s` self-timer, album, and shutter button. |
- **Three Live Quality Presets (`Normal` · `Raw` · `4K`):**
  - **`Raw`** — Untouched `1080p` sensor stream.
  - **`Normal`** — Balanced `1080p` with light denoise and subtle clarity.
  - **`4K`** — `1080p → 3840×2160` MetalFX perceptual scaling, shadow/highlight dynamic-range recovery, dual-radius sharpening, and Metal Contrast-Adaptive Sharpening (`CAS`).
- **Face-Optimized Real Filters:** `Normal`, `Soft Glam` (Vision face-tracked skin glow with crisp eyes/hair), `Paris`, `Tokyo`, `Retro 90s`, and `B&W` — applied seamlessly across both Mirror and Capture modes.
- **Instant Polaroid Moment Cards & Album:** Capturing plays macOS's camera shutter sound, flashes the frame, and saves a `2×` Retina Polaroid card PNG to `~/Pictures/CamBar` with an editable handwritten caption (`SnellRoundhand`) and automatic date stamp (`dd - MM - yyyy`).
- **Adaptive macOS Liquid Glass:** Uses native `NSGlassEffectView` on macOS 26+ (with `NSVisualEffectView` fallback on macOS 14–15) and stays open when adjusting macOS's green Control Center Video Effects pill.
- **Launch at Login:** Starts automatically in your menu bar whenever your Mac restarts (toggleable anytime from the menu-bar icon right-click menu).

---

## Quick Start

### Requirements
- **Mac:** Apple Silicon (`arm64`, M1–M5)
- **OS:** macOS 14.0+
- **Toolchain:** Xcode Command Line Tools (`xcode-select --install`) — *no full Xcode project needed*

### One-Command Install (Recommended)
Run this in Terminal to download, build, install to `/Applications/CamBar.app`, and launch CamBar automatically:

```bash
curl -fsSL https://raw.githubusercontent.com/rayanrayanhussain9-coder/CamBar/main/install.sh | bash
```

### Manual Clone & Build
```bash
git clone https://github.com/rayanrayanhussain9-coder/CamBar.git
cd CamBar
bash build.sh
```

Grant camera access when macOS prompts on first click. Saved Polaroid cards live locally in `~/Pictures/CamBar`.

### Uninstall
```bash
curl -fsSL https://raw.githubusercontent.com/rayanrayanhussain9-coder/CamBar/main/uninstall.sh | bash
```

Saved Polaroid cards remain safely in `~/Pictures/CamBar` unless you delete them manually.

---

## Keyboard Shortcuts

| Shortcut | Action |
| :--- | :--- |
| `Space` / `⌘ S` | Capture Polaroid photo card *(in Capture Mode)* |
| `⌘ T` | 3-second self-timer capture |
| `⌘ G` | Open Moments Album |
| `⌘ L` | Open latest Polaroid card |
| `⌘ C` | Copy last captured photo |
| `⌘ E` | Cycle Quality (`Normal` → `Raw` → `4K`) |
| `⌃ 1` / `⌃ 2` / `⌃ 3` | Select `Normal` / `Raw` / `4K` |
| `⌘ 1` – `⌘ 6` | Select filter (`Normal`, `Soft Glam`, `Paris`, `Tokyo`, `Retro 90s`, `B&W`) |
| `⌘ O` | Open `~/Pictures/CamBar` in Finder |
| `Esc` | Close menu-bar popover |

---

## Project Structure

```text
CamBar/
├── main.swift               # App entry point (accessory menu-bar lifecycle)
├── AppDelegate.swift        # Status item, popover monitors, top menu bar & shutter sound
├── Models.swift             # Persistent modes, quality presets & filter settings
├── CameraPipeline.swift     # 1080p AVCaptureSession, MetalFX 4K & capture pipeline
├── FilterEngine.swift       # Core Image ISP tuning & face-aware filters
├── FaceTracker.swift        # Throttled Vision face tracking for Soft Glam / Paris
├── MetalPreviewView.swift   # Aspect-fill Metal renderer with CAS fragment shader
├── CameraCanvasView.swift   # Adaptive Liquid Glass corner controls & mode toggle
├── PhotoCardWindow.swift    # Interactive Polaroid card viewer & 2x PNG exporter
├── GalleryWindow.swift      # 3-column Moments Album window
├── PhotoStore.swift         # Card discovery & persistent caption storage
├── build.sh                 # Terminal compiler, Info.plist generator & ad-hoc codesign
├── install.sh               # One-command GitHub installer (/Applications/CamBar.app)
└── uninstall.sh             # One-command clean uninstaller
```
