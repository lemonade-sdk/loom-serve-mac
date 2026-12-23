#!/usr/bin/env bash
# Build, wrap (LoomServe.app), sign, optionally notarize/staple, and archive
# loom-serve for macOS arm64 from upstream ROCm/hrx-system.
set -euo pipefail

repo_root="$(cd "$(dirname "$0")/.." && pwd)"
upstream_repo="https://github.com/ROCm/hrx-system.git"
ref=""
version=""
src_dir="$repo_root/build/hrx-system"
out_dir="$repo_root/dist"
bundle_id="com.lemonade.loom-serve"
sign_identity="${SIGN_IDENTITY:-}"
provision_profile="${PROVISION_PROFILE:-}"
notary_profile="${NOTARY_KEYCHAIN_PROFILE:-}"
notary_keychain="${NOTARY_KEYCHAIN:-}"

usage() {
  cat <<'EOF'
Usage: scripts/build-loom-serve-mac.sh --ref <tag-or-commit> [options]

Options:
  --ref REF                   Git tag, branch, or commit in ROCm/hrx-system (required)
  --version VER               Version string for archive/Info.plist (default: ref without leading 'v')
  --src-dir DIR               Checkout directory (default: build/hrx-system)
  --out-dir DIR               Output directory (default: dist)
  --bundle-id ID              App bundle identifier (default: com.lemonade.loom-serve)
  --identity IDENTITY         Developer ID Application signing identity (omit for ad-hoc)
  --profile PATH              Developer ID .provisionprofile to embed in LoomServe.app
  --notarize-profile PROFILE  xcrun notarytool keychain profile
  --notarize-keychain PATH    Keychain file holding PROFILE
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --ref) ref="$2"; shift 2 ;;
    --version) version="$2"; shift 2 ;;
    --src-dir) src_dir="$2"; shift 2 ;;
    --out-dir) out_dir="$2"; shift 2 ;;
    --bundle-id) bundle_id="$2"; shift 2 ;;
    --identity) sign_identity="$2"; shift 2 ;;
    --profile) provision_profile="$2"; shift 2 ;;
    --notarize-profile) notary_profile="$2"; shift 2 ;;
    --notarize-keychain) notary_keychain="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

[[ -n "$ref" ]] || { echo "error: --ref is required" >&2; usage >&2; exit 2; }
if [[ -z "$version" ]]; then
  version="${ref#v}"
fi

# 1. Fetch ROCm/hrx-system at the requested ref
if [[ ! -d "$src_dir/.git" ]]; then
  echo "==> cloning $upstream_repo ($ref)"
  mkdir -p "$(dirname "$src_dir")"
  git clone --depth 1 --branch "$ref" "$upstream_repo" "$src_dir"
else
  echo "==> fetching $ref in $src_dir"
  git -C "$src_dir" fetch --depth 1 origin "$ref"
  git -C "$src_dir" checkout --force FETCH_HEAD
  git -C "$src_dir" clean -fdx -e bazel-*
fi

commit="$(git -C "$src_dir" rev-parse HEAD)"
echo "==> upstream ROCm/hrx-system commit: $commit (version $version)"

# Apply optional patches in patches/ if any exist
if [[ -d "$repo_root/patches" ]]; then
  shopt -s nullglob
  for patch in "$repo_root/patches"/*.patch; do
    echo "==> applying patch $(basename "$patch")"
    git -C "$src_dir" apply "$patch"
  done
  shopt -u nullglob
fi

# 2. Build //loom/src/loom/tools/loom-serve for macOS arm64
bazel_cmd="bazelisk"
if ! command -v "$bazel_cmd" >/dev/null 2>&1; then
  bazel_cmd="bazel"
fi
command -v "$bazel_cmd" >/dev/null 2>&1 || {
  echo "error: bazelisk or bazel is required" >&2
  exit 1
}

bazel_flags=(
  --config=opt
  --config=macos-arm64
  --copt=-Wno-error=format
  --stamp
  "--embed_label=${version}@${commit}"
  --//loom/config:shared_tools=false
  --//runtime/config/hal:drivers=task,amd-gpu,vulkan
  --//libamdf/config:enabled=true
  --//libamdf/config:families=rdna,cdna
  --//loom/config/arch:enable=amdgpu,spirv,vm
  --//loom/config/emit:enable=elf,spirv,vm
  --//loom/config/execute:enable=iree_hal,iree_vm
  --//loom/config/serve:audio_codecs=wav,mp3,flac
  --//loom/config/serve:image_input=true
  --//loom/config/serve:image_codecs=png,jpeg,gif,webp
)

echo "==> building //loom/src/loom/tools/loom-serve"
(cd "$src_dir" && "$bazel_cmd" build "${bazel_flags[@]}" //loom/src/loom/tools/loom-serve)

built_rel="$(cd "$src_dir" && "$bazel_cmd" cquery "${bazel_flags[@]}" //loom/src/loom/tools/loom-serve \
  --output=starlark --starlark:expr='target.files.to_list()[0].path' | tail -1)"
built_bin="$src_dir/$built_rel"
[[ -f "$built_bin" ]] || { echo "error: built binary missing at $built_bin" >&2; exit 1; }

# 3. Assemble LoomServe.app bundle
work_dir="$(mktemp -d "${TMPDIR:-/tmp}/loom-serve-mac.XXXXXX")"
trap 'rm -rf "$work_dir"' EXIT

app_dir="$work_dir/LoomServe.app"
mkdir -p "$app_dir/Contents/MacOS"
cp "$built_bin" "$app_dir/Contents/MacOS/loom-serve"
chmod 0755 "$app_dir/Contents/MacOS/loom-serve"
strip -x "$app_dir/Contents/MacOS/loom-serve" || true

sed -e "s|@BUNDLE_ID@|${bundle_id}|g" \
    -e "s|@VERSION@|${version}|g" \
    "$repo_root/packaging/Info.plist.in" > "$app_dir/Contents/Info.plist"

echo "==> inspecting Mach-O dependencies"
file "$app_dir/Contents/MacOS/loom-serve"
otool -L "$app_dir/Contents/MacOS/loom-serve"

# Verify executable works before signing
"$app_dir/Contents/MacOS/loom-serve" --version
"$app_dir/Contents/MacOS/loom-serve" --list-drivers

# 4. Prepare entitlements and sign LoomServe.app
ent_plist="$work_dir/entitlements.plist"
cp "$repo_root/packaging/entitlements.plist" "$ent_plist"

if [[ -n "$provision_profile" && -f "$provision_profile" ]]; then
  echo "==> embedding provisioning profile $(basename "$provision_profile")"
  cp "$provision_profile" "$app_dir/Contents/embedded.provisionprofile"
  python3 - "$provision_profile" "$ent_plist" <<'PY'
import plistlib, subprocess, sys

prof_path, ent_path = sys.argv[1], sys.argv[2]
decoded = subprocess.run(
    ["/usr/bin/openssl", "cms", "-verify", "-inform", "DER", "-in", prof_path, "-noverify"],
    capture_output=True, check=True,
).stdout
prof_ent = plistlib.loads(decoded).get("Entitlements", {})
with open(ent_path, "rb") as f:
    ent = plistlib.load(f)

for key in (
    "com.apple.application-identifier",
    "com.apple.developer.team-identifier",
    "com.apple.developer.driverkit.userclient-access",
):
    if key in prof_ent:
        ent[key] = prof_ent[key]

with open(ent_path, "wb") as f:
    plistlib.dump(ent, f)
print("Merged entitlements:", sorted(ent.keys()))
PY
fi

if [[ -n "$sign_identity" ]]; then
  echo "==> signing LoomServe.app with $sign_identity"
  codesign --force --sign "$sign_identity" --options runtime --timestamp \
    --entitlements "$ent_plist" "$app_dir"
  codesign --verify --deep --strict --verbose=2 "$app_dir"
  codesign -d --entitlements - "$app_dir" 2>/dev/null || true
else
  echo "==> ad-hoc signing LoomServe.app (no --identity specified)"
  codesign --force --sign - "$app_dir"
fi

# 5. Notarize & staple LoomServe.app if notary credentials are provided
mkdir -p "$out_dir"
archive_name="loom-serve-${version}-darwin_arm64.zip"
archive_path="$out_dir/$archive_name"

if [[ -n "$notary_profile" ]]; then
  [[ -n "$sign_identity" ]] || { echo "error: --notarize-profile requires --identity" >&2; exit 1; }
  submit_zip="$work_dir/submit.zip"
  ditto -c -k --sequesterRsrc --keepParent "$app_dir" "$submit_zip"

  notary_args=(--keychain-profile "$notary_profile")
  if [[ -n "$notary_keychain" ]]; then
    notary_args+=(--keychain "$notary_keychain")
  fi
  echo "==> submitting $submit_zip for Apple notarization"
  notary_json="$work_dir/notary.json"
  if ! xcrun notarytool submit "$submit_zip" "${notary_args[@]}" --wait --output-format json > "$notary_json"; then
    cat "$notary_json" >&2 || true
    sub_id="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("id",""))' "$notary_json" 2>/dev/null || true)"
    if [[ -n "$sub_id" ]]; then
      xcrun notarytool log "$sub_id" "${notary_args[@]}" >&2 || true
    fi
    exit 1
  fi
  cat "$notary_json"
  status="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("status",""))' "$notary_json")"
  if [[ "$status" != "Accepted" ]]; then
    sub_id="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("id",""))' "$notary_json" 2>/dev/null || true)"
    if [[ -n "$sub_id" ]]; then
      xcrun notarytool log "$sub_id" "${notary_args[@]}" >&2 || true
    fi
    exit 1
  fi
  echo "==> stapling notarization ticket to LoomServe.app"
  xcrun stapler staple "$app_dir"
  xcrun stapler validate "$app_dir"
  spctl -a -t exec -vv "$app_dir" || true
fi

# 6. Package final archive + SHA256SUMS.txt
rm -f "$archive_path"
ditto -c -k --sequesterRsrc --keepParent "$app_dir" "$archive_path"
(cd "$out_dir" && shasum -a 256 "$archive_name" > SHA256SUMS.txt)
cat "$out_dir/SHA256SUMS.txt"
echo "==> built $archive_path"
