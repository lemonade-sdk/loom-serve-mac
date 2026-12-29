# loom-serve-mac

Automated macOS Apple Silicon (`darwin_arm64`) builds of `loom-serve` pulled from [`ROCm/hrx-system`](https://github.com/ROCm/hrx-system) and packaged for [Lemonade](https://github.com/lemonade-sdk/lemonade) and [`amdgpu_mac`](https://github.com/lemonade-sdk/amdgpu_mac).

## Install & Usage (Signed Release)

Official releases on the [Releases page](https://github.com/lemonade-sdk/loom-serve-mac/releases/latest) are **signed with an Apple Developer ID Application distribution certificate (`Geramy Loveless`, Team ID `YBQ9BU6Q6F`), notarized by Apple, stapled, and embedded with an Apple-approved DriverKit UserClient Access distribution provisioning profile**. They pass Gatekeeper and are directly installable and usable on standard Apple Silicon Macs with SIP enabled — no build from source required.

- **With Lemonade (recommended):** Install the signed [`amdgpu_mac`](https://github.com/lemonade-sdk/amdgpu_mac/releases/latest) DriverKit driver, then load any Loom model in [Lemonade](https://github.com/lemonade-sdk/lemonade). Lemonade downloads and launches the matching `loom-serve-<version>-darwin_arm64.zip` release automatically.
- **Standalone / manual use:**
  1. Install the signed [`amdgpu_mac`](https://github.com/lemonade-sdk/amdgpu_mac/releases/latest) driver so the DriverKit extension and `/Library/MacAMDGPU/runtime/libmlg_drm.dylib` are present.
  2. Download `loom-serve-<version>-darwin_arm64.zip` from [Releases](https://github.com/lemonade-sdk/loom-serve-mac/releases/latest) (optionally verify with `shasum -a 256 -c SHA256SUMS.txt`) and extract `LoomServe.app`.
  3. Run `LoomServe.app/Contents/MacOS/loom-serve --list-drivers` (`rdna`, `cdna`, `amdgpu`, `task`, `vulkan`).

## How it works

- This repository contains only build configuration, packaging metadata, and GitHub Actions workflows — all `loom-serve` sources are checked out directly from `ROCm/hrx-system` at matching release tags (`vX.Y.Z`).
- A nightly workflow checks `ROCm/hrx-system` for any stable `vX.Y.Z` release tags not yet published here, builds `//loom/src/loom/tools/loom-serve` natively on Apple Silicon (`macos-15`), wraps it in `LoomServe.app` (`com.lemonade.loom-serve`), signs and notarizes it with Developer ID, and publishes `loom-serve-<version>-darwin_arm64.zip` + `SHA256SUMS.txt` under the **exact same tag** (`v0.3.0`, etc.).
- Because Lemonade resolves Loom SDK releases by the exact tag named in each model card (and `latest_loom_tag()` reads the latest `vX.Y.Z` GitHub release), matching `ROCm/hrx-system`'s tags keeps macOS releases aligned with Lemonade automatically.

## Archive layout

```
LoomServe.app/
  Contents/
    Info.plist
    embedded.provisionprofile   (Developer ID profile with DriverKit UserClient Access)
    _CodeSignature/
    MacOS/
      loom-serve
```

Packaging `loom-serve` inside `LoomServe.app` allows macOS AMFI to validate its embedded Developer ID provisioning profile (`com.apple.developer.driverkit.userclient-access`) when communicating with `amdgpu_mac`'s DriverKit extension on SIP-enabled Macs.

## Related projects

- **[amdgpu_mac](https://github.com/lemonade-sdk/amdgpu_mac):** signed, notarized upstream Linux `amdgpu` + `amdkfd` DriverKit driver for Thunderbolt AMD GPUs on Apple Silicon.
- **[amdgpu_mtopg](https://github.com/lemonade-sdk/amdgpu_mtopg):** signed, notarized live GPU monitor for `amdgpu_mac` on macOS.
- **[Lemonade](https://github.com/lemonade-sdk/lemonade):** local LLM server that automatically downloads and runs `loom-serve-mac` releases on macOS Apple Silicon.

## Repository secrets (for Developer ID signing & notarization)

Matches the `lemonade-sdk` secret naming convention:

- `MACOS_DEV_SIGNING_IDENTITY_KEY` — Base64-encoded Developer ID Application `.p12`
- `APPLE_CERTIFICATE_PASSWORD` — Password for the `.p12`
- `MACOS_APP_CONNECT_KEY_GERAMY` — App Store Connect API key `.p8` (raw PEM or base64)
- `APPLE_LOOM_SERVE_PROVISION_PROFILE_BASE64` *(optional)* — Base64-encoded Developer ID `.provisionprofile` for `com.lemonade.loom-serve` with `com.apple.developer.driverkit.userclient-access`
