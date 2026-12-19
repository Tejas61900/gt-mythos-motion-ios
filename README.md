# Audio Share for iOS

Native SwiftUI + `AVAudioEngine` iOS 16+ client port of [mkckr0/audio-share](https://github.com/mkckr0/audio-share).
Connects directly to `AudioShareServer.exe` (Windows) or `as-cmd` (Linux/Windows) over local Wi-Fi with zero third-party dependencies.

## Features
- **100% Protocol-Compatible** with `mkckr0/audio-share` v0.3.x (TCP handshake, proto3 `AudioFormat`, heartbeat, and UDP PCM stream).
- **All 5 PCM Formats Supported:** 32-bit Float, 8-bit, 16-bit, 24-bit packed, and 32-bit integer little-endian PCM.
- **Low-Latency Ring Buffer:** Configurable 20–150 ms buffer with automatic latency-drift protection.
- **Background Audio & Lock Screen Controls:** Keeps playing with the iPhone screen off via `UIBackgroundModes: audio` and `MPNowPlayingInfoCenter`.
- **Independent Volume & Loudness Boost:** Soft-clipped gain boost up to +18 dB.
- **Auto-Reconnect:** Automatically retries every 3 seconds if Wi-Fi drops.

## Build & Sideload (No Mac Required)
1. Create a new GitHub repository and push this folder to `main`.
2. Open the **Actions** tab on GitHub — the **Build Unsigned iOS IPA** workflow will automatically compile `AudioShare-iOS.ipa`.
3. Download `AudioShare-iOS.ipa` from the workflow artifacts (or push a tag like `v1.0.0` to create a GitHub Release) and sideload it onto your iPhone using **SideStore** or **AltStore**.
4. Open **Audio Share** on iPhone, allow **Local Network** permission, enter your PC's IP (e.g. `192.168.1.105`) and Port (`65530`), and tap **Start Listening**.
