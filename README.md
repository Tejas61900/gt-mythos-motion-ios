# GT Mythos Motion (iOS 16+ SwiftUI + Metal 2.5D Studio)

Native iOS 16+ GPU-accelerated 2.5D animation renderer tailored for iPhone 14 (A15 Bionic, 6 GB RAM) and the hybrid GT Mythos vertical 9:16 Shorts/Reels workflow.

## Features
- **9:16 Multi-Layer 2.5D Scene Editor (`1080×1920`, 30/60 fps)**: Import Background, Midground/Prop, Subject/Character (with alpha), and Foreground PNG/JPG layers from Photos or Files with per-layer scale, X/Y position, rotation, opacity, Z-depth parallax multiplier, idle breathing oscillation, and blend modes (`Normal`, `Screen`, `Add`).
- **Camera Keyframes & Easing**: Start, optional Mid, and End keyframes with `Linear`, `Ease In-Out`, `Cubic Exponential`, and `Dramatic Punch` easing curves, plus beat-synced impact micro-shake.
- **GPU Mythological VFX (Metal)**: Real-time + offline-identical Divine Aura (rendered behind Subject), rising glowing embers, volumetric fBm mist/smoke drift, dramatic vignette, and cinematic color grade sliders.
- **4 One-Tap GT Mythos Starter Templates**: *Divine Reveal*, *Wrath / Impact*, *Calm Tapasya*, and *Epic Parallax*.
- **Optional Reference Audio Guide**: Import MP3/WAV voiceover timing tracks, auto-match clip duration, scrub synced to audio, and export silent MP4 by default (or toggle audio on).
- **Deterministic Offline Metal-to-MP4 Exporter**: Renders frame-by-frame into `CVPixelBuffer`s via `CVMetalTextureCache` and streams directly into `AVAssetWriter` (H.264 / HEVC, 12–15 Mbps) inside `autoreleasepool` for low peak RAM usage on iPhone 14.
- **Local JSON Project Presets**: Save, reload, and reuse daily templates directly on-device.

## Build (XcodeGen)
```bash
brew install xcodegen
xcodegen generate
xcodebuild -project GTMythosMotion.xcodeproj -scheme GTMythosMotion -configuration Release -sdk iphoneos -derivedDataPath build CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build
```
