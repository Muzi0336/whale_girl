#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
ARTIFACTS="$ROOT/artifacts/linux"
MODE=both
DEBUG_LINUXDEPLOY_APPDIR=
if [[ "${GITHUB_ACTIONS:-}" == "true" ]]; then
  OUT="$ARTIFACTS"
else
  OUT="$ROOT/download"
fi
TOOLS="$ROOT/installer/linux/tools"
PROJECT_GUI_SMOKE_ROOT="$ROOT/.tools/gui-smoke"
export PATH="$TOOLS:$PATH"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --mode) MODE=${2:?missing mode}; shift 2 ;;
    --out) OUT=${2:?missing output}; shift 2 ;;
    --debug-linuxdeploy-executables) DEBUG_LINUXDEPLOY_APPDIR=${2:?missing appdir}; shift 2 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done

case "$MODE" in
  deb|appimage|both) ;;
  *) echo "--mode must be deb, appimage, or both" >&2; exit 2 ;;
esac

appimage_deploy_executables() {
  local appdir="$1"
  printf '%s\n' \
    "$appdir/opt/whale-girl/runtime/node" \
    "$appdir/opt/whale-girl/whale-girl-launcher" \
    "$appdir/usr/bin/python3" \
    "$appdir/usr/bin/xprop"
}

debug_linuxdeploy_executables() {
  local appdir path
  appdir=$(cd "${1:?}" && pwd)
  while IFS= read -r path; do
    [[ -x "$path" ]] || { echo "missing executable: $path" >&2; exit 1; }
    printf '%s\n' "$path"
  done < <(appimage_deploy_executables "$appdir")
}

if [[ -n "$DEBUG_LINUXDEPLOY_APPDIR" ]]; then
  debug_linuxdeploy_executables "$DEBUG_LINUXDEPLOY_APPDIR"
  exit 0
fi

verify_appimage_tools() {
  local linuxdeploy="$TOOLS/linuxdeploy-x86_64.AppImage"
  local gtk_plugin="$TOOLS/linuxdeploy-plugin-gtk"
  local appimagetool="${APPIMAGETOOL:-$TOOLS/appimagetool-x86_64.AppImage}"
  local runtime="${APPIMAGE_RUNTIME_FILE:-$TOOLS/runtime-x86_64}"
  (
    cd "$TOOLS"
    sha256sum -c CHECKSUMS.sha256
  )
  [[ -x "$linuxdeploy" ]] || { echo "linuxdeploy is missing or not executable: $linuxdeploy" >&2; exit 1; }
  [[ -x "$gtk_plugin" ]] || { echo "linuxdeploy GTK plugin is missing or not executable: $gtk_plugin" >&2; exit 1; }
  [[ -x "$appimagetool" ]] || { echo "appimagetool is missing or not executable: $appimagetool" >&2; exit 1; }
  [[ -f "$runtime" ]] || { echo "AppImage runtime file is missing: $runtime" >&2; exit 1; }
}

if [[ "$MODE" == appimage || "$MODE" == both ]]; then
  verify_appimage_tools
fi

VER=$(node "$ROOT/scripts/platform-version.js" linux | node -e 'let s="";process.stdin.on("data",d=>s+=d).on("end",()=>console.log(JSON.parse(s).version))')
NODE_BIN=${WHALE_NODE:-}
if [[ -z "$NODE_BIN" ]]; then
  if [[ -x "$ROOT/runtime/node" ]]; then NODE_BIN="$ROOT/runtime/node"
  elif [[ -x "$ROOT/runtime/node.exe" ]]; then echo "runtime/node.exe is Windows-only" >&2; exit 1
  else NODE_BIN=$(command -v node || true)
  fi
fi
[[ -n "$NODE_BIN" && -x "$NODE_BIN" ]] || { echo "node binary not found" >&2; exit 1; }

CARGO_BIN="${CARGO:-$ROOT/.tools/rust/cargo/bin/cargo}"
if [[ "$CARGO_BIN" != */* ]]; then
  CARGO_BIN=$(command -v "$CARGO_BIN" || true)
fi
if [[ -n "$CARGO_BIN" && "$CARGO_BIN" != /* ]]; then
  CARGO_BIN=$(cd "$(dirname -- "$CARGO_BIN")" && pwd)/$(basename -- "$CARGO_BIN")
fi
RUSTUP_HOME_DIR="${RUSTUP_HOME:-$ROOT/.tools/rust/rustup}"
CARGO_HOME_DIR="${CARGO_HOME:-$ROOT/.tools/rust/cargo}"
RUST_MANIFEST="$ROOT/linux/rust/Cargo.toml"
RUST_BIN_NAME=whale-girl-launcher

mkdir -p "$ARTIFACTS" "$OUT"
RUN_ID="${GITHUB_RUN_ID:-local}-${GITHUB_RUN_ATTEMPT:-0}-$(date -u +%Y%m%dT%H%M%SZ)-$$"
RUN_ROOT=$(mktemp -d "$ARTIFACTS/build-${VER}-${RUN_ID}.XXXXXX")
echo "Linux package workspace retained: $RUN_ROOT"

BUILD_TMP="$RUN_ROOT/tmpdir"
BUILD_CACHE="$RUN_ROOT/cache"
BUILD_CONFIG="$RUN_ROOT/config"
BUILD_DATA="$RUN_ROOT/data"
BUILD_OUT="$RUN_ROOT/out"
APP="$RUN_ROOT/root/opt/whale-girl"
mkdir -p "$BUILD_TMP" "$BUILD_CACHE" "$BUILD_CONFIG" "$BUILD_DATA" "$BUILD_OUT" \
  "$APP/runtime" "$APP/linux" "$RUN_ROOT/root/usr/bin" \
  "$RUN_ROOT/root/usr/share/applications" "$RUN_ROOT/root/usr/share/icons/hicolor/scalable/apps" \
  "$RUN_ROOT/root/usr/lib/systemd/user" "$RUN_ROOT/root/usr/share/metainfo"

declare -a PLANNED_TARGETS=()
case "$MODE" in
  deb) PLANNED_TARGETS+=("whale-girl_${VER}_amd64.deb") ;;
  appimage) PLANNED_TARGETS+=("WhaleGirl-${VER}-x86_64.AppImage") ;;
  both)
    PLANNED_TARGETS+=("whale-girl_${VER}_amd64.deb")
    PLANNED_TARGETS+=("WhaleGirl-${VER}-x86_64.AppImage")
    ;;
esac
for name in "${PLANNED_TARGETS[@]}"; do
  if [[ -e "$OUT/$name" ]]; then
    echo "refusing to overwrite existing package: $OUT/$name" >&2
    exit 1
  fi
done

[[ -x "$CARGO_BIN" ]] || { echo "cargo binary not found: $CARGO_BIN" >&2; exit 1; }
[[ -f "$RUST_MANIFEST" ]] || { echo "Rust manifest not found: $RUST_MANIFEST" >&2; exit 1; }
RUST_TARGET_DIR="$RUN_ROOT/rust-target"
[[ "$RUST_TARGET_DIR" == /* && "$RUST_TARGET_DIR" == "$RUN_ROOT/rust-target" ]] || {
  echo "Rust target directory must be inside the current build workspace: $RUST_TARGET_DIR" >&2
  exit 1
}
(
  cd "$ROOT/linux/rust" && \
  RUSTUP_HOME="$RUSTUP_HOME_DIR" CARGO_HOME="$CARGO_HOME_DIR" CARGO_TARGET_DIR="$RUST_TARGET_DIR" \
    "$CARGO_BIN" build --release --bin "$RUST_BIN_NAME"
)
RUST_BINARY="$RUST_TARGET_DIR/release/$RUST_BIN_NAME"
[[ -x "$RUST_BINARY" ]] || { echo "Rust launcher binary not found: $RUST_BINARY" >&2; exit 1; }

cp "$NODE_BIN" "$APP/runtime/node"
chmod 0755 "$APP/runtime/node"
cp "$RUST_BINARY" "$APP/whale-girl-launcher"
chmod 0755 "$APP/whale-girl-launcher"
cp "$ROOT/server.js" "$ROOT/package.json" "$ROOT/LICENSE" "$APP/"
cp -a "$ROOT/src" "$ROOT/bridge" "$ROOT/assets" "$ROOT/config" "$ROOT/docs" "$APP/"
cp -a "$ROOT/bridge_linux" "$APP/"
mkdir -p "$APP/linux/scripts"
cp "$ROOT/linux/scripts/plugin-manager.js" "$APP/linux/scripts/plugin-manager.js"
cp -a "$ROOT/linux/whale_gtk" "$ROOT/linux/whale-girl" "$ROOT/linux/package.json" \
  "$ROOT/linux/feature-parity.json" "$ROOT/linux/README.md" "$APP/linux/"
find "$APP" -type f \( -name '*.pyc' -o -name '*.pyo' \) -delete
find "$APP" -depth -type d -name __pycache__ -empty -delete
cp "$ROOT/linux/whale-girl.desktop" "$RUN_ROOT/root/usr/share/applications/whale-girl.desktop"
cp "$ROOT/linux/cc.zyyc.whalegirl.linux.metainfo.xml" "$RUN_ROOT/root/usr/share/metainfo/cc.zyyc.whalegirl.linux.metainfo.xml"
cp "$ROOT/linux/whale-girl.service" "$RUN_ROOT/root/usr/lib/systemd/user/whale-girl.service"
sed -i "s/^Environment=WHALE_PACKAGE_VERSION=.*/Environment=WHALE_PACKAGE_VERSION=$VER/" "$RUN_ROOT/root/usr/lib/systemd/user/whale-girl.service"
cp "$ROOT/website/whale.svg" "$RUN_ROOT/root/usr/share/icons/hicolor/scalable/apps/whale-girl.svg"

cat > "$RUN_ROOT/root/usr/bin/whale-girl" <<'EOF'
#!/usr/bin/env bash
set -e
export WHALE_APP_ROOT=${WHALE_APP_ROOT:-/opt/whale-girl}
exec "$WHALE_APP_ROOT/whale-girl-launcher" "$@"
EOF
chmod 0755 "$RUN_ROOT/root/usr/bin/whale-girl"

build_deb() {
  local debroot="$RUN_ROOT/deb"
  local package="$BUILD_OUT/whale-girl_${VER}_amd64.deb"
  cp -a "$RUN_ROOT/root" "$debroot"
  mkdir -p "$debroot/DEBIAN"
  local bytes
  bytes=$(du -sk "$debroot" | awk '{print $1}')
  cat > "$debroot/DEBIAN/control" <<EOF
Package: whale-girl
Version: $VER
Section: net
Priority: optional
Architecture: amd64
Maintainer: Whale Girl
Installed-Size: $bytes
Depends: python3 (>= 3.12), python3-gi, python3-cryptography, gir1.2-atspi-2.0, gir1.2-gtk-3.0, x11-utils, libatspi2.0-0t64, libgtk-3-0t64, libgtk-4-1, gir1.2-gtk-4.0
Description: Whale Girl Linux desktop console and local chat kernel
EOF
  cat > "$debroot/DEBIAN/postinst" <<'EOF'
#!/bin/sh
set -e
if command -v desktop-file-validate >/dev/null 2>&1; then
  desktop-file-validate /usr/share/applications/whale-girl.desktop || true
fi
exit 0
EOF
  chmod 0755 "$debroot/DEBIAN/postinst"
  dpkg-deb --root-owner-group --build "$debroot" "$package"
}

build_appimage() {
  local appdir="$RUN_ROOT/AppDir"
  local package="$BUILD_OUT/WhaleGirl-${VER}-x86_64.AppImage"
  local python_bin python_stdlib python_version dist_packages pkg_config typelib_dir
  local dynload_dir gi_lib rust_lib libgtk4 libgio libgobject libglib libgtk3 libgdk3 libatspi typelib dynlib executable
  local -a deploy_args dynload_args
  mv "$RUN_ROOT/root" "$appdir"
  python_bin=$(command -v python3)
  python_stdlib=$(python3 - <<'PY'
import sysconfig
print(sysconfig.get_path('stdlib'))
PY
)
  python_version=$(python3 - <<'PY'
import sys
print(f"{sys.version_info.major}.{sys.version_info.minor}")
PY
)
  mkdir -p "$appdir/usr/bin" "$appdir/usr/lib"
  cp -L "$python_bin" "$appdir/usr/bin/python3"
  chmod 0755 "$appdir/usr/bin/python3"
  cp -a "$python_stdlib" "$appdir/usr/lib/"
  dist_packages=/usr/lib/python3/dist-packages
  mkdir -p "$appdir/usr/lib/python3/dist-packages"
  [[ -d "$dist_packages/gi" ]] || { echo "system python gi package is missing" >&2; exit 1; }
  [[ -d "$dist_packages/cryptography" ]] || { echo "system python cryptography package is missing" >&2; exit 1; }
  cp -a "$dist_packages/gi" "$appdir/usr/lib/python3/dist-packages/"
  cp -a "$dist_packages/cryptography" "$appdir/usr/lib/python3/dist-packages/"
  cp "$dist_packages"/_cffi_backend*.so "$appdir/usr/lib/python3/dist-packages/"
  find "$appdir/usr/lib/python3/dist-packages/gi" "$appdir/usr/lib/python3/dist-packages/cryptography" \
    -type f -name '*.pyc' -delete
  find "$appdir/usr/lib/python3/dist-packages/gi" "$appdir/usr/lib/python3/dist-packages/cryptography" \
    -depth -type d -name __pycache__ -empty -delete
  cp /usr/bin/xprop "$appdir/usr/bin/xprop"
  chmod 0755 "$appdir/usr/bin/xprop"
  cat > "$appdir/AppRun" <<EOF
#!/usr/bin/env bash
set -e
HERE=\$(cd "\$(dirname "\$0")" && pwd)
export WHALE_APP_ROOT="\$HERE/opt/whale-girl"
export PYTHONHOME="\$HERE/usr"
export PYTHONPATH="\$WHALE_APP_ROOT:\$WHALE_APP_ROOT/linux:\$HERE/usr/lib/python3/dist-packages"
export PYTHONNOUSERSITE=1
export GI_TYPELIB_PATH="\$HERE/usr/lib/girepository-1.0\${GI_TYPELIB_PATH:+:\$GI_TYPELIB_PATH}"
export LD_LIBRARY_PATH="\$HERE/usr/lib\${LD_LIBRARY_PATH:+:\$LD_LIBRARY_PATH}"
export PATH="\$HERE/usr/bin:\$WHALE_APP_ROOT/runtime:\$PATH"
exec "\$HERE/usr/bin/whale-girl" "\$@"
EOF
  chmod 0755 "$appdir/AppRun"
  ln -sf usr/share/applications/whale-girl.desktop "$appdir/whale-girl.desktop"
  ln -sf usr/share/icons/hicolor/scalable/apps/whale-girl.svg "$appdir/whale-girl.svg"
  cp "$ROOT/tools/remote-console/public/icon.png" "$appdir/whale-girl.png"
  local linuxdeploy="$TOOLS/linuxdeploy-x86_64.AppImage"
  local gtk_plugin="$TOOLS/linuxdeploy-plugin-gtk"
  local appimagetool="${APPIMAGETOOL:-$TOOLS/appimagetool-x86_64.AppImage}"
  local runtime="${APPIMAGE_RUNTIME_FILE:-$TOOLS/runtime-x86_64}"
  [[ -x "$linuxdeploy" && -x "$gtk_plugin" ]] || { echo "repository AppImage tools are missing" >&2; exit 1; }
  pkg_config="${PKG_CONFIG:-}"
  if [[ -z "$pkg_config" ]]; then
    pkg_config=$(command -v pkg-config || command -v pkgconf || true)
  fi
  [[ -n "$pkg_config" ]] || {
    echo "pkg-config or pkgconf is required to build AppImage dependencies" >&2
    exit 1
  }
  typelib_dir=$("$pkg_config" --variable=typelibdir gobject-introspection-1.0 2>/dev/null || true)
  [[ -n "$typelib_dir" && -d "$typelib_dir" ]] || {
    echo "gobject-introspection typelibdir is unavailable; install pkg-config/gobject-introspection build dependencies" >&2
    exit 1
  }
  dynload_dir="$appdir/usr/lib/python${python_version}/lib-dynload"
  gi_lib=$(find "$appdir/usr/lib/python3/dist-packages/gi" -maxdepth 1 -name '_gi*.so' -print -quit)
  rust_lib="$appdir/usr/lib/python3/dist-packages/cryptography/hazmat/bindings/_rust.abi3.so"
  [[ -d "$dynload_dir" ]] || { echo "python lib-dynload directory is missing" >&2; exit 1; }
  [[ -n "$gi_lib" && -f "$gi_lib" ]] || { echo "python gi extension is missing" >&2; exit 1; }
  [[ -f "$rust_lib" ]] || { echo "cryptography Rust extension is missing" >&2; exit 1; }
  libgtk4=$(ldconfig -p | awk '$1 == "libgtk-4.so.1" { print $NF; exit }')
  libgio=$(ldconfig -p | awk '$1 == "libgio-2.0.so.0" { print $NF; exit }')
  libgobject=$(ldconfig -p | awk '$1 == "libgobject-2.0.so.0" { print $NF; exit }')
  libglib=$(ldconfig -p | awk '$1 == "libglib-2.0.so.0" { print $NF; exit }')
  libgtk3=$(ldconfig -p | awk '$1 == "libgtk-3.so.0" { print $NF; exit }')
  libgdk3=$(ldconfig -p | awk '$1 == "libgdk-3.so.0" { print $NF; exit }')
  libatspi=$(ldconfig -p | awk '$1 == "libatspi.so.0" { print $NF; exit }')
  [[ -n "$libgtk4" && -f "$libgtk4" ]] || { echo "libgtk-4.so.1 is missing on build host" >&2; exit 1; }
  [[ -n "$libgio" && -f "$libgio" ]] || { echo "libgio-2.0.so.0 is missing on build host" >&2; exit 1; }
  [[ -n "$libgobject" && -f "$libgobject" ]] || { echo "libgobject-2.0.so.0 is missing on build host" >&2; exit 1; }
  [[ -n "$libglib" && -f "$libglib" ]] || { echo "libglib-2.0.so.0 is missing on build host" >&2; exit 1; }
  [[ -n "$libgtk3" && -f "$libgtk3" ]] || { echo "libgtk-3.so.0 is missing on build host" >&2; exit 1; }
  [[ -n "$libgdk3" && -f "$libgdk3" ]] || { echo "libgdk-3.so.0 is missing on build host" >&2; exit 1; }
  [[ -n "$libatspi" && -f "$libatspi" ]] || { echo "libatspi.so.0 is missing on build host" >&2; exit 1; }
  deploy_args=(--appdir "$appdir")
  while IFS= read -r executable; do
    deploy_args+=(--executable "$executable")
  done < <(appimage_deploy_executables "$appdir")
  deploy_args+=(--library "$gi_lib" --library "$rust_lib")
  deploy_args+=(--library "$libgtk4" --library "$libgio" --library "$libgobject" --library "$libglib")
  deploy_args+=(--library "$libgtk3" --library "$libgdk3" --library "$libatspi")
  deploy_args+=(--plugin gtk)
  TMPDIR="$BUILD_TMP" XDG_CACHE_HOME="$BUILD_CACHE" XDG_CONFIG_HOME="$BUILD_CONFIG" XDG_DATA_HOME="$BUILD_DATA" \
    ARCH=x86_64 DEPLOY_GTK_VERSION=4 APPIMAGE_EXTRACT_AND_RUN=1 "$linuxdeploy" "${deploy_args[@]}"
  find "$dynload_dir" -maxdepth 1 -type f -name '*.so' -print -quit | grep -q . || {
    echo "python lib-dynload has no shared extensions to deploy" >&2
    exit 1
  }
  dynload_args=(--appdir "$appdir" "--deploy-deps-only=$dynload_dir")
  TMPDIR="$BUILD_TMP" XDG_CACHE_HOME="$BUILD_CACHE" XDG_CONFIG_HOME="$BUILD_CONFIG" XDG_DATA_HOME="$BUILD_DATA" \
    ARCH=x86_64 DEPLOY_GTK_VERSION=4 APPIMAGE_EXTRACT_AND_RUN=1 "$linuxdeploy" "${dynload_args[@]}"
  mkdir -p "$appdir/usr/lib/girepository-1.0"
  for typelib in Gtk-3.0.typelib Gdk-3.0.typelib GdkX11-3.0.typelib Atspi-2.0.typelib; do
    [[ -f "$typelib_dir/$typelib" ]] || { echo "required typelib is missing: $typelib" >&2; exit 1; }
    cp -a "$typelib_dir/$typelib" "$appdir/usr/lib/girepository-1.0/"
  done
  [[ -n "$appimagetool" && -x "$appimagetool" ]] || { echo "appimagetool is required for AppImage" >&2; exit 1; }
  [[ -f "$runtime" ]] || { echo "AppImage runtime file is required (APPIMAGE_RUNTIME_FILE)" >&2; exit 1; }
  TMPDIR="$BUILD_TMP" XDG_CACHE_HOME="$BUILD_CACHE" XDG_CONFIG_HOME="$BUILD_CONFIG" XDG_DATA_HOME="$BUILD_DATA" \
    ARCH=x86_64 APPIMAGE_EXTRACT_AND_RUN=1 "$appimagetool" --no-appstream --runtime-file "$runtime" "$appdir" "$package"
}

verify_common_payload() {
  local label="$1"
  local package_root="$2"
  local app_root="$3"
  local entry="$package_root/usr/bin/whale-girl"
  local rel
  for rel in \
    server.js package.json LICENSE src bridge bridge_linux assets config docs \
    whale-girl-launcher linux/whale_gtk linux/whale-girl linux/package.json linux/scripts/plugin-manager.js \
    linux/feature-parity.json linux/README.md; do
    [[ -e "$app_root/$rel" ]] || { echo "$label smoke: missing $rel" >&2; return 1; }
  done
  [[ -x "$app_root/runtime/node" ]] || { echo "$label smoke: node runtime is not executable" >&2; return 1; }
  [[ -x "$app_root/whale-girl-launcher" ]] || { echo "$label smoke: Rust launcher is not executable" >&2; return 1; }
  [[ -x "$entry" ]] || { echo "$label smoke: whale-girl entry is missing" >&2; return 1; }
  grep -Fq 'export WHALE_APP_ROOT' "$entry" || { echo "$label smoke: wrapper does not export WHALE_APP_ROOT" >&2; return 1; }
  grep -Fq 'exec "$WHALE_APP_ROOT/whale-girl-launcher" "$@"' "$entry" || {
    echo "$label smoke: wrapper does not exec the Rust launcher" >&2
    return 1
  }
  [[ -f "$package_root/usr/share/applications/whale-girl.desktop" ]] || {
    echo "$label smoke: desktop entry is missing" >&2
    return 1
  }
  if [[ "$label" == "appimage" ]]; then
    [[ -x "$package_root/AppRun" ]] || { echo "appimage smoke: AppRun is missing" >&2; return 1; }
    [[ -x "$package_root/usr/bin/python3" ]] || { echo "appimage smoke: embedded python3 is missing" >&2; return 1; }
    [[ -x "$package_root/usr/bin/xprop" ]] || { echo "appimage smoke: xprop is missing" >&2; return 1; }
  else
    [[ -f "$package_root/usr/lib/systemd/user/whale-girl.service" ]] || {
      echo "deb smoke: systemd user service is missing" >&2
      return 1
    }
  fi
  [[ ! -e "$app_root/linux/bridge-certification.json" ]] || {
    echo "$label smoke: certification file must not be packaged" >&2
    return 1
  }
  "$app_root/runtime/node" - "$app_root/linux/feature-parity.json" <<'NODE'
const fs = require('node:fs');
const file = process.argv[2];
const value = JSON.parse(fs.readFileSync(file, 'utf8').replace(/^\uFEFF/, ''));
if (!Array.isArray(value.features) || value.features.length === 0) process.exit(1);
NODE
  "$app_root/runtime/node" -e 'require(process.argv[1]);' "$app_root/linux/scripts/plugin-manager.js"
}

verify_deb_depends() {
  local package="$1"
  local depends
  local dep
  depends=$(dpkg-deb -f "$package" Depends)
  for dep in \
    'python3 (>= 3.12)' python3-gi python3-cryptography gir1.2-atspi-2.0 gir1.2-gtk-3.0 \
    x11-utils libatspi2.0-0t64 libgtk-3-0t64 libgtk-4-1 gir1.2-gtk-4.0; do
    [[ "$depends" == *"$dep"* ]] || { echo "deb smoke: missing dependency: $dep" >&2; return 1; }
  done
}

run_plugin_manager_smoke() {
  local label="$1"
  local package_root="$2"
  local app_root="$3"
  local python_cmd="$4"
  local node_cmd="$5"
  local smoke_root="$RUN_ROOT/smoke/plugin-manager-$label"
  local home="$smoke_root/home"
  local config="$smoke_root/config"
  local data="$smoke_root/data"
  local fixtures="$smoke_root/fixtures"
  local tmp="$smoke_root/tmp"
  local zip_path="$fixtures/package-smoke.zip"
  local path_prefix expected_prefix
  mkdir -p "$home" "$config" "$data" "$fixtures" "$tmp"
  if [[ "$label" == "appimage" ]]; then
    path_prefix="$package_root/usr/bin:$app_root/runtime:/usr/bin:/bin"
    expected_prefix="$package_root/usr"
  else
    path_prefix="/usr/bin:/bin:$app_root/runtime"
    expected_prefix=
  fi
  env -i PATH="$path_prefix" \
    HOME="$home" \
    XDG_CONFIG_HOME="$config" \
    XDG_DATA_HOME="$data" \
    WHALE_CONFIG_HOME="$config/whale-girl" \
    WHALE_DATA_HOME="$data/whale-girl" \
    TMPDIR="$tmp" \
    PYTHONHOME="${expected_prefix:-}" \
    PYTHONPATH="$app_root:$app_root/linux${expected_prefix:+:$expected_prefix/lib/python3/dist-packages}" \
    LD_LIBRARY_PATH="${expected_prefix:+$expected_prefix/lib}" \
    "$python_cmd" -I -B - "$zip_path" "$app_root/package.json" "$expected_prefix" <<'PY'
import json
import os
import sys
import zipfile

zip_path, package_json, expected_prefix = sys.argv[1:4]
if expected_prefix:
    prefix = os.path.realpath(expected_prefix)
    assert os.path.realpath(sys.prefix) == prefix
    assert os.path.commonpath([os.path.realpath(zipfile.__file__), prefix]) == prefix
with open(package_json, "r", encoding="utf-8") as handle:
    package_version = json.load(handle)["version"]
manifest = {
    "format": "whale-plugin/1",
    "level": 4,
    "id": "package-smoke",
    "name": "Package Smoke",
    "author": "Package Smoke",
    "version": "1.0.0",
    "minAppVersion": package_version,
    "description": "Package smoke fixture",
    "entry": "plugin.js",
    "runtime": "node-full",
    "provides": {"tool.run@1": {"mode": "tool", "scope": "manual"}},
    "calls": [],
}
with zipfile.ZipFile(zip_path, "w", zipfile.ZIP_DEFLATED) as archive:
    for name, data in (
        ("plugin.json", json.dumps(manifest, separators=(",", ":")).encode("utf-8")),
        ("plugin.js", b"exports.providers = { 'tool.run@1': input => input };\n"),
    ):
        info = zipfile.ZipInfo(name)
        info.external_attr = 0o600 << 16
        archive.writestr(info, data)
PY
  env -i PATH="$path_prefix" \
    HOME="$home" \
    XDG_CONFIG_HOME="$config" \
    XDG_DATA_HOME="$data" \
    WHALE_CONFIG_HOME="$config/whale-girl" \
    WHALE_DATA_HOME="$data/whale-girl" \
    TMPDIR="$tmp" \
    "$node_cmd" - "$app_root/linux/scripts/plugin-manager.js" "$zip_path" "$label" <<'NODE'
const fs = require('node:fs');
const path = require('node:path');
const managerPath = process.argv[2];
const zipPath = process.argv[3];
const configFile = path.join(process.env.WHALE_CONFIG_HOME, 'config.json');
fs.mkdirSync(path.dirname(configFile), { recursive: true });
fs.writeFileSync(configFile, JSON.stringify({ features: { plugins: true } }));
const { createPluginManager } = require(managerPath);
const manager = createPluginManager({ env: process.env });
const call = (name, request) => {
  const response = manager.request(request);
  if (!response.ok) {
    console.error(`${name} failed: ${response.error.code}`);
    process.exit(1);
  }
  return response.result;
};
const installed = call('install', { operation: 'install', zipPath });
if (installed.id !== 'package-smoke' || installed.source !== 'local') process.exit(1);
const listed = call('list', { operation: 'list' });
if (!listed.pluginsEnabled || listed.plugins.length !== 1 || listed.plugins[0].id !== 'package-smoke') process.exit(1);
const removed = call('uninstall', { operation: 'uninstall', id: 'package-smoke' });
if (removed.removed !== true) process.exit(1);
console.log(`plugin-manager ${process.argv[4]} smoke ok install=1 list=1 uninstall=1`);
NODE
  [[ ! -e "$app_root/tests" ]] || { echo "plugin-manager smoke: tests directory leaked into package" >&2; return 1; }
  [[ -z "$(find "$app_root" \( -name __pycache__ -o -name .cache \) -print -quit)" ]] || {
    echo "plugin-manager smoke: cache or bytecode leaked into package" >&2
    return 1
  }
}

verify_gui_smoke_tools() {
  command -v timeout >/dev/null 2>&1 || { echo "timeout is required for GUI smoke" >&2; return 1; }
}

resolve_gui_xvfb_run() {
  local candidate="${WHALE_XVFB_RUN:-}"
  if [[ -n "$candidate" ]]; then
    [[ -x "$candidate" ]] || { echo "WHALE_XVFB_RUN is not executable: $candidate" >&2; return 1; }
    printf '%s\n' "$candidate"
    return 0
  fi
  candidate="$PROJECT_GUI_SMOKE_ROOT/bin/xvfb-run"
  if [[ -x "$candidate" ]]; then
    printf '%s\n' "$candidate"
    return 0
  fi
  candidate=$(command -v xvfb-run || true)
  [[ -n "$candidate" ]] || { echo "xvfb-run is required for GUI smoke" >&2; return 1; }
  printf '%s\n' "$candidate"
}

gui_smoke_tool_path() {
  local root="$PROJECT_GUI_SMOKE_ROOT/root"
  if [[ -d "$root/usr/bin" ]]; then
    printf '%s:%s' "$root/usr/bin" "$root/usr/sbin"
  fi
}

verify_appimage_gtk_hook() {
  local package_root="$1"
  local hook="$package_root/apprun-hooks/linuxdeploy-plugin-gtk.sh"
  local marker
  grep -Eq 'source[[:space:]]+.*apprun-hooks.*linuxdeploy-plugin-gtk\.sh' "$package_root/AppRun" || {
    echo "appimage smoke: AppRun does not source the linuxdeploy GTK hook" >&2
    return 1
  }
  [[ -f "$hook" ]] || { echo "appimage smoke: linuxdeploy GTK hook is missing" >&2; return 1; }
  for marker in XDG_DATA_DIRS GSETTINGS_SCHEMA_DIR GTK_PATH GDK_PIXBUF; do
    grep -Fq "$marker" "$hook" || { echo "appimage smoke: GTK hook missing $marker" >&2; return 1; }
  done
}

run_deb_gui_smoke() {
  local package_root="$1"
  local app_root="$2"
  local smoke_root="$RUN_ROOT/smoke/gui-deb"
  local home="$smoke_root/home"
  local config="$smoke_root/config"
  local data="$smoke_root/data"
  local runtime="$smoke_root/runtime"
  local tmp="$smoke_root/tmp"
  local stdout_log="$smoke_root/stdout.log"
  local stderr_log="$smoke_root/stderr.log"
  local code xvfb_run tool_path
  verify_gui_smoke_tools
  xvfb_run=$(resolve_gui_xvfb_run)
  tool_path=$(gui_smoke_tool_path)
  mkdir -p "$home" "$config" "$data" "$runtime" "$tmp"
  set +e
  env -i PATH="${tool_path:+$tool_path:}/usr/bin:/bin" \
    HOME="$home" \
    XDG_CONFIG_HOME="$config" \
    XDG_DATA_HOME="$data" \
    XDG_RUNTIME_DIR="$runtime" \
    WHALE_CONFIG_HOME="$config/whale-girl" \
    WHALE_DATA_HOME="$data/whale-girl" \
    TMPDIR="$tmp" \
    WHALE_KERNEL_PORT=18788 \
    WHALE_APP_ROOT="$app_root" \
    "$xvfb_run" -a timeout --kill-after=2s 8s "$package_root/usr/bin/whale-girl" >"$stdout_log" 2>"$stderr_log"
  code=$?
  set -e
  [[ $code -eq 124 ]] || { echo "deb GUI smoke: process exited before timeout (code $code)" >&2; return 1; }
  ! grep -Fq 'Gtk-CRITICAL' "$stderr_log" || { echo "deb GUI smoke: Gtk-CRITICAL detected" >&2; return 1; }
}

run_appimage_gui_smoke() {
  local package_root="$1"
  local smoke_root="$RUN_ROOT/smoke/gui-appimage"
  local home="$smoke_root/home"
  local config="$smoke_root/config"
  local data="$smoke_root/data"
  local runtime="$smoke_root/runtime"
  local tmp="$smoke_root/tmp"
  local stdout_log="$smoke_root/stdout.log"
  local stderr_log="$smoke_root/stderr.log"
  local code lib found xvfb_run tool_path
  verify_gui_smoke_tools
  xvfb_run=$(resolve_gui_xvfb_run)
  tool_path=$(gui_smoke_tool_path)
  mkdir -p "$home" "$config" "$data" "$runtime" "$tmp"
  set +e
  env -i PATH="$package_root/usr/bin${tool_path:+:$tool_path}:/usr/bin:/bin" \
    HOME="$home" \
    XDG_CONFIG_HOME="$config" \
    XDG_DATA_HOME="$data" \
    XDG_RUNTIME_DIR="$runtime" \
    WHALE_CONFIG_HOME="$config/whale-girl" \
    WHALE_DATA_HOME="$data/whale-girl" \
    TMPDIR="$tmp" \
    WHALE_KERNEL_PORT=18788 \
    LD_DEBUG=libs \
    "$xvfb_run" -a timeout --kill-after=2s 8s "$package_root/AppRun" >"$stdout_log" 2>"$stderr_log"
  code=$?
  set -e
  [[ $code -eq 124 ]] || { echo "AppImage GUI smoke: process exited before timeout (code $code)" >&2; return 1; }
  ! grep -Fq 'Gtk-CRITICAL' "$stderr_log" || { echo "AppImage GUI smoke: Gtk-CRITICAL detected" >&2; return 1; }
  for lib in libgtk-4.so.1 libgio-2.0.so.0 libgobject-2.0.so.0; do
    found=0
    grep -Fq "calling init: $package_root/usr/lib/$lib" "$stdout_log" "$stderr_log" && found=1
    grep -Fq "file=$package_root/usr/lib/$lib" "$stdout_log" "$stderr_log" && found=1
    [[ $found -eq 1 ]] || { echo "AppImage GUI smoke: $lib not loaded from package usr/lib" >&2; return 1; }
  done
}

smoke_deb() {
  local package="$1"
  local smoke_root="$RUN_ROOT/smoke/deb-${VER}"
  local app_root="$smoke_root/opt/whale-girl"
  verify_deb_depends "$package"
  mkdir -p "$smoke_root"
  dpkg-deb -x "$package" "$smoke_root"
  verify_common_payload "deb" "$smoke_root" "$app_root"
  "$app_root/runtime/node" --version >/dev/null
  [[ -x /usr/bin/xprop ]] || { echo "deb smoke: xprop is not executable" >&2; return 1; }
  env -i PATH=/usr/bin:/bin ldd /usr/bin/xprop >/dev/null
  (
    cd "$smoke_root"
    env -i PATH=/usr/bin:/bin PYTHONNOUSERSITE=1 PYTHONPATH="$app_root:$app_root/linux" \
      /usr/bin/python3 -B - "$app_root" <<'PY'
import os
import sys

app_root = os.path.realpath(sys.argv[1])
import gi
gi.require_version("Atspi", "2.0")
gi.require_version("Gtk", "3.0")
gi.require_version("GdkX11", "3.0")
from gi.repository import Atspi, GdkX11, Gtk
import cryptography
import bridge_linux.atspi
import bridge_linux.daemon
import bridge_linux.db
import bridge_linux.x11

assert os.path.commonpath([app_root, os.path.realpath(bridge_linux.__file__)]) == app_root
PY
  )
  run_plugin_manager_smoke "deb" "$smoke_root" "$app_root" /usr/bin/python3 "$app_root/runtime/node"
  run_deb_gui_smoke "$smoke_root" "$app_root"
}

smoke_appimage() {
  local package="$1"
  local smoke_root="$RUN_ROOT/smoke/appimage-${VER}"
  local package_root="$smoke_root/squashfs-root"
  local app_root="$package_root/opt/whale-girl"
  local smoke_home="$RUN_ROOT/smoke/home"
  local smoke_tmp="$RUN_ROOT/smoke/tmp"
  local python_path="$app_root:$app_root/linux:$package_root/usr/lib/python3/dist-packages"
  local typelib
  mkdir -p "$smoke_home" "$smoke_tmp"
  mkdir -p "$smoke_root"
  chmod 0755 "$package"
  (
    cd "$smoke_root"
    TMPDIR="$BUILD_TMP" XDG_CACHE_HOME="$BUILD_CACHE" XDG_CONFIG_HOME="$BUILD_CONFIG" XDG_DATA_HOME="$BUILD_DATA" \
      "$package" --appimage-extract >/dev/null
  )
  [[ -d "$package_root" ]] || { echo "appimage smoke: extraction failed" >&2; return 1; }
  verify_common_payload "appimage" "$package_root" "$app_root"
  [[ ! -e "$package_root/usr/local" ]] || { echo "appimage smoke: /usr/local leaked into package" >&2; return 1; }
  [[ -z "$(find "$package_root/usr" -path '*site-packages*' -print -quit)" ]] || {
    echo "appimage smoke: developer site-packages leaked into package" >&2
    return 1
  }
  [[ -z "$(find "$package_root" \( -name .tools -o -name rust-target -o -name bridge-certification.json \) -print -quit)" ]] || {
    echo "appimage smoke: development toolchain leaked into package" >&2
    return 1
  }
  for typelib in Gtk-3.0.typelib Gdk-3.0.typelib GdkX11-3.0.typelib Atspi-2.0.typelib; do
    [[ -f "$package_root/usr/lib/girepository-1.0/$typelib" ]] || {
      echo "appimage smoke: missing typelib $typelib" >&2
      return 1
    }
  done
  verify_appimage_gtk_hook "$package_root"
  env -i PATH="$package_root/usr/bin:/usr/bin:/bin" LD_LIBRARY_PATH="$package_root/usr/lib" \
    "$app_root/runtime/node" --version >/dev/null
  env -i PATH="$package_root/usr/bin:/usr/bin:/bin" LD_LIBRARY_PATH="$package_root/usr/lib" \
    ldd "$package_root/usr/bin/xprop" >/dev/null
  (
    cd "$smoke_root"
    env -i PATH="$package_root/usr/bin:/usr/bin:/bin" \
      PYTHONHOME="$package_root/usr" \
      PYTHONPATH="$python_path" \
      PYTHONNOUSERSITE=1 \
      LD_LIBRARY_PATH="$package_root/usr/lib" \
      GI_TYPELIB_PATH="$package_root/usr/lib/girepository-1.0" \
      HOME="$smoke_home" TMPDIR="$smoke_tmp" \
      "$package_root/usr/bin/python3" -B - "$package_root" "$app_root" <<'PY'
import os
import sys

package_root = os.path.realpath(sys.argv[1])
app_root = os.path.realpath(sys.argv[2])

def inside(path, root):
    return os.path.commonpath([os.path.realpath(path), root]) == root

assert os.path.realpath(sys.prefix) == os.path.join(package_root, "usr")
import gi
gi.require_version("Atspi", "2.0")
gi.require_version("Gtk", "3.0")
gi.require_version("GdkX11", "3.0")
from gi.repository import Atspi, GdkX11, Gtk
import cryptography
import bridge_linux.atspi
import bridge_linux.daemon
import bridge_linux.db
import bridge_linux.x11

assert inside(gi.__file__, package_root)
assert inside(cryptography.__file__, package_root)
assert inside(bridge_linux.__file__, app_root)
assert inside(bridge_linux.atspi.__file__, app_root)
PY
  )
  run_plugin_manager_smoke "appimage" "$package_root" "$app_root" "$package_root/usr/bin/python3" "$app_root/runtime/node"
  run_appimage_gui_smoke "$package_root"
}

declare -a BUILT_PACKAGES=()
if [[ "$MODE" == deb || "$MODE" == both ]]; then
  build_deb
  BUILT_PACKAGES+=("$BUILD_OUT/whale-girl_${VER}_amd64.deb")
fi
if [[ "$MODE" == appimage || "$MODE" == both ]]; then
  build_appimage
  BUILT_PACKAGES+=("$BUILD_OUT/WhaleGirl-${VER}-x86_64.AppImage")
fi

for package in "${BUILT_PACKAGES[@]}"; do
  case "$package" in
    *.deb) smoke_deb "$package" ;;
    *.AppImage) smoke_appimage "$package" ;;
    *) echo "unsupported built package: $package" >&2; exit 1 ;;
  esac
done

declare -A SOURCE_SHA=()
declare -A TARGET_SHA=()
for package in "${BUILT_PACKAGES[@]}"; do
  base=$(basename -- "$package")
  target="$OUT/$base"
  if [[ -e "$target" ]]; then
    echo "refusing to overwrite existing package: $target" >&2
    exit 1
  fi
  SOURCE_SHA["$base"]=$(sha256sum -- "$package" | awk '{print $1}')
  cp --no-clobber -- "$package" "$target"
  [[ -f "$target" ]] || { echo "package publish failed: $target" >&2; exit 1; }
  TARGET_SHA["$base"]=$(sha256sum -- "$target" | awk '{print $1}')
  [[ "${SOURCE_SHA[$base]}" == "${TARGET_SHA[$base]}" ]] || {
    echo "sha256 mismatch after publish: $target" >&2
    exit 1
  }
done

SUMS_NEXT="$RUN_ROOT/SHA256SUMS-linux.txt"
: > "$SUMS_NEXT"
if [[ -f "$OUT/SHA256SUMS-linux.txt" ]]; then
  while IFS= read -r line || [[ -n "$line" ]]; do
    skip=0
    for package in "${BUILT_PACKAGES[@]}"; do
      base=$(basename -- "$package")
      case "$line" in
        *"  $base") skip=1; break ;;
      esac
    done
    [[ $skip -eq 1 ]] || printf '%s\n' "$line" >> "$SUMS_NEXT"
  done < "$OUT/SHA256SUMS-linux.txt"
fi
for package in "${BUILT_PACKAGES[@]}"; do
  base=$(basename -- "$package")
  printf '%s  %s\n' "${TARGET_SHA[$base]}" "$base" >> "$SUMS_NEXT"
done
cp -- "$SUMS_NEXT" "$OUT/SHA256SUMS-linux.txt"

for package in "${BUILT_PACKAGES[@]}"; do
  base=$(basename -- "$package")
  verified=$(cd "$OUT" && sha256sum -- "$base" | awk '{print $1}')
  [[ "$verified" == "${TARGET_SHA[$base]}" ]] || {
    echo "sha256 verification failed: $OUT/$base" >&2
    exit 1
  }
  echo "$base sha256=${TARGET_SHA[$base]}"
done
echo "Linux packages written to $OUT"
echo "Linux package workspace retained: $RUN_ROOT"
