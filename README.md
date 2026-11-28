# NPQ VirtualCam

A rootless jailbreak tweak for iOS 18.6 (Dopamine 3, iPhone 11 Pro / A13) that intercepts AVFoundation camera frames at the system level and substitutes them with a looping MP4/MOV video.

## Components

| Component | Path | Purpose |
|-----------|------|---------|
| **Tweak (dylib)** | `/var/jb/Library/MobileSubstrate/DynamicLibraries/NPQVirtualCam.dylib` | Injected into target apps to intercept camera frames |
| **Control App** | `/var/jb/Applications/NPQVirtualCamApp.app` | Standalone settings app for video selection and configuration |
| **Shared Config** | `/var/jb/var/mobile/Library/NPQVirtualCam/config.plist` | Cross-process configuration (Darwin notifications for sync) |
| **Video Storage** | `/var/jb/var/mobile/Library/NPQVirtualCam/Videos/` | User-selected video files |

## Architecture

```
┌─────────────────────────────────────────────────────────────────┐
│                    Control App (NPQVirtualCamApp)               │
│  ┌─────────────────┐    ┌──────────────────┐    ┌────────────┐  │
│  │ Video Picker    │    │ Config UI        │    │ Darwin     │  │
│  │ (PHPicker)      │───▶│ (switches, etc.) │───▶│ notify(3)  │  │
│  └─────────────────┘    └──────────────────┘    └──────┬─────┘  │
└─────────────────────────────────────────────────────────│────────┘
                                                          │
                              ┌───────────────────────────┘
                              ▼
┌─────────────────────────────────────────────────────────────────┐
│                      Shared Config (config.plist)               │
│  GlobalEnabled, VideoPath, RotateDegrees, Mirror, FillMode,    │
│  TargetFPS, Loop, AudioEnabled                                  │
└─────────────────────────────────────────────────────────────────┘
                              ▲
                              │
┌─────────────────────────────────────────────────────────────────┐
│                    Injected Tweak (per-process)                 │
│  ┌──────────────┐    ┌────────────────┐    ┌────────────────┐  │
│  │ VCFrameSource│◀───│ VCFrameScheduler│───▶│ VCDelegateProxy│  │
│  │ (decoder +   │    │ (dispatch_     │    │ (delivers to   │  │
│  │  factory)    │    │  source_t FPS) │    │  app delegate) │  │
│  └──────────────┘    └────────────────┘    └────────────────┘  │
│           │                                       ▲             │
│           │                                       │             │
│           ▼                                       │             │
│  ┌─────────────────────────────────────────────┐  │             │
│  │ Logos Hooks:                                │  │             │
│  │ • AVCaptureVideoDataOutput.setSampleBuffer  │──┘             │
│  │ • AVCaptureSession.startRunning/stopRunning │                │
│  │ • AVCapturePhotoOutput.capturePhoto         │                │
│  │ • AVCaptureVideoPreviewLayer                │                │
│  │ • AVCaptureConnection                       │                │
│  └─────────────────────────────────────────────┘                │
└─────────────────────────────────────────────────────────────────┘
```

## Features

- **System-wide virtual camera** — Works in Camera, FaceTime, WhatsApp, Instagram, Zoom, Safari (WebRTC), and 60+ other apps
- **Real-time configuration** — Changes in the control app take effect immediately via Darwin notifications
- **Video format support** — H.264 / HEVC (MP4/MOV) via AVAssetReader streaming (no full-file memory load)
- **Pixel format** — Prefers NV12 (kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange) for Camera compatibility; falls back to 32BGRA
- **Rotation & mirroring** — 0°/90°/180°/270° rotation, horizontal flip, fit/fill modes
- **Configurable FPS** — 24, 25, 30, 60 FPS with precise `dispatch_source_t` timer
- **Looping** — Seamless loop with configurable behavior
- **Photo capture substitution** — Still photo captures also use virtual frame
- **Preview layer transform** — Mirroring/rotation applied to preview so user sees what the app sees

## Requirements

- iOS 18.x (tested on 18.6)
- Dopamine 3 (rootless, `/var/jb` prefix) or compatible rootless jailbreak
- A13 (iPhone 11 series) or newer (arm64/arm64e)
- ElleKit, Substrate, or Substitute

## Installation

### From .deb (recommended)

```bash
# On device (via SSH or terminal app)
dpkg -i com.npq.virtualcam_1.2.0_iphoneos-arm64.deb
# Respring or uicache -a
```

### From source (macOS with Theos)

```bash
git clone https://github.com/your-repo/NPQVirtualCam
cd NPQVirtualCam
make package THEOS_PACKAGE_SCHEME=rootless
# .deb appears in ./packages/
```

### CI/CD

GitHub Actions workflow (`.github/workflows/build-rootless.yml`) builds on `macos-14` with:
- Theos + ldid + dpkg from Homebrew
- iPhoneOS 17.5 SDK (Theos internal)
- Rootless packaging (`THEOS_PACKAGE_SCHEME=rootless`)
- Artifact upload (14-day retention)

## Usage

1. **Install the .deb** and respring
2. **Open "NPQ VirtualCam"** from home screen
3. **Tap "Select Video"** — choose an MP4/MOV from Photos or Files
4. **Configure**:
   - **Enable** — master on/off
   - **Rotate** — 0° / 90° / 180° / 270°
   - **Mirror** — horizontal flip (useful for front camera)
   - **Fill Mode** — Fit (letterbox) or Fill (crop)
   - **Target FPS** — 24 / 25 / 30 / 60
   - **Loop** — seamless loop on/off
   - **Audio** — reserved for future (currently no-op)
5. **Launch any target app** (Camera, WhatsApp, Zoom, etc.) — the virtual video will appear

## Configuration Keys (`config.plist`)

| Key | Type | Default | Description |
|-----|------|---------|-------------|
| `GlobalEnabled` | Boolean | `false` | Master enable switch |
| `VideoPath` | String | `""` | Absolute path to video file |
| `RotateDegrees` | Integer | `0` | 0, 90, 180, 270 |
| `Mirror` | Boolean | `false` | Horizontal flip |
| `FillMode` | Integer | `0` | 0 = fit, 1 = fill |
| `TargetFPS` | Integer | `30` | 24, 25, 30, 60 |
| `Loop` | Boolean | `true` | Loop video |
| `AudioEnabled` | Boolean | `false` | Reserved |

## Directory Structure (rootless)

```
/var/jb/
├── Library/
│   └── MobileSubstrate/
│       └── DynamicLibraries/
│           ├── NPQVirtualCam.dylib
│           └── NPQVirtualCam.plist       # injection filter
├── Applications/
│   └── NPQVirtualCamApp.app/             # control app
└── var/
    └── mobile/
        └── Library/
            └── NPQVirtualCam/
                ├── config.plist           # shared config
                ├── vc.log                 # rotating log (1MB × 3)
                └── Videos/                # user videos
```

**Fallback** (for strict sandboxes): `/var/tmp/NPQVirtualCam/` — mirrored by `postinst`, world-writable.

## Logging

- **OSLog** — `os_log` subsystem `com.npq.virtualcam`, category `general` (visible in Console.app / `idevicesyslog`)
- **File** — `/var/jb/var/mobile/Library/NPQVirtualCam/vc.log` (rotating, 1 MB × 3 files)
- **Levels** — Error, Warn, Info, Debug, Verbose (default: Info)

```bash
# View live logs on device
tail -f /var/jb/var/mobile/Library/NPQVirtualCam/vc.log

# Or via idevicesyslog (USB)
idevicesyslog | grep NPQVirtualCam
```

## Troubleshooting

| Symptom | Fix |
|---------|-----|
| App icon doesn't appear | Run `uicache -a` or respring |
| Tweak not loading | Check `vc.log` for "Global mode OFF" — enable in control app |
| Video not playing | Ensure video is H.264/HEVC MP4/MOV; check `vc.log` for decoder errors |
| Wrong orientation | Adjust RotateDegrees + Mirror in control app |
| Crashes on launch | Verify dylib is signed: `ldid -S /var/jb/Library/MobileSubstrate/DynamicLibraries/NPQVirtualCam.dylib` |

## Uninstall

```bash
dpkg -r com.npq.virtualcam        # keeps videos & config
dpkg -P com.npq.virtualcam        # purge: deletes everything
```

## License

Proprietary — NPQ. All rights reserved.

## Version History

- **1.2.0** — Video hot-swap via `replaceVideoURL`, improved IPC, NV12 pixel format
- **1.1.0** — Photo capture substitution, preview layer transform, rotating log
- **1.0.0** — Initial release: video frame injection, config sync, control app