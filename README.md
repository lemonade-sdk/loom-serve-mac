# loom-serve-mac

Automated macOS Apple Silicon (`darwin_arm64`) builds of `loom-serve` pulled from [`ROCm/hrx-system`](https://github.com/ROCm/hrx-system) and packaged for [Lemonade](https://github.com/lemonade-sdk/lemonade) and [`amdgpu_mac`](https://github.com/lemonade-sdk/amdgpu_mac).

## How it works

- This repository contains only build configuration, packaging metadata, and GitHub Actions workflows — all `loom-serve` sources are checked out directly from `ROCm/hrx-system` at matching release tags (`vX.Y.Z`).
- A nightly workflow checks `ROCm/hrx-system` for any stable `vX.Y.Z` release tags not yet published here, builds `//loom/src/loom/tools/loom-serve` natively on Apple Silicon (`macos-15`), wraps it in `LoomServe.app` (`com.lemonade.loom-serve`), signs and notarizes it with Developer ID, and publishes `loom-serve-<version>-darwin_arm64.zip` + `SHA256SUMS.txt` under the **exact same tag** (`v0.3.0`, etc.).
- Because Lemonade resolves Loom SDK releases by the exact tag named in each model card (and `latest_loom_tag()` reads the latest `vX.Y.Z` GitHub release), matching `ROCm/hrx-system`'s tags keeps macOS releases aligned with Lemonade automatically.

## Archive layout

```
LoomServe.app/
  Contents/
    Info.plist
    embedded.provisionprofile   (when provisioned for DriverKit UserClient Access)
    _CodeSignature/
    MacOS/
      loom-serve
```

Packaging `loom-serve` inside `LoomServe.app` allows macOS AMFI to validate its embedded Developer ID provisioning profile (including `com.apple.developer.driverkit.userclient-access`) when communicating with `amdgpu_mac`'s DriverKit extension on SIP-enabled Macs.

## Repository secrets (for Developer ID signing & notarization)

Matches the `lemonade-sdk` secret naming convention:

- `MACOS_DEV_SIGNING_IDENTITY_KEY` — Base64-encoded Developer ID Application `.p12`
- `APPLE_CERTIFICATE_PASSWORD` — Password for the `.p12`
- `MACOS_APP_CONNECT_KEY_GERAMY` — App Store Connect API key `.p8` (raw PEM or base64)
- `APPLE_LOOM_SERVE_PROVISION_PROFILE_BASE64` *(optional)* — Base64-encoded Developer ID `.provisionprofile` for `com.lemonade.loom-serve` with `com.apple.developer.driverkit.userclient-access`
