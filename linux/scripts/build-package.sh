#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
MODE=both
if [[ "${GITHUB_ACTIONS:-}" == "true" ]]; then
  OUT="$ROOT/artifacts/linux"
else
  OUT="$ROOT/download"
fi
TOOLS="$ROOT/installer/linux/tools"
export PATH="$TOOLS:$PATH"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --mode) MODE=${2:?missing mode}; shift 2 ;;
    --out) OUT=${2:?missing output}; shift 2 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done

case "$MODE" in
  deb|appimage|both) ;;
  *) echo "--mode must be deb, appimage, or both" >&2; exit 2 ;;
esac

VER=$(node "$ROOT/scripts/platform-version.js" linux | node -e 'let s="";process.stdin.on("data",d=>s+=d).on("end",()=>console.log(JSON.parse(s).version))')
NODE_BIN=${WHALE_NODE:-}
if [[ -z "$NODE_BIN" ]]; then
  if [[ -x "$ROOT/runtime/node" ]]; then NODE_BIN="$ROOT/runtime/node"
  elif [[ -x "$ROOT/runtime/node.exe" ]]; then echo "runtime/node.exe is Windows-only" >&2; exit 1
  else NODE_BIN=$(command -v node || true)
  fi
fi
[[ -n "$NODE_BIN" && -x "$NODE_BIN" ]] || { echo "node binary not found" >&2; exit 1; }

STAGE=$(mktemp -d "${TMPDIR:-/tmp}/whale-linux-build.XXXXXX")
trap 'rm -rf "$STAGE"' EXIT
APP="$STAGE/root/opt/whale-girl"
mkdir -p "$APP/runtime" "$APP/linux" "$STAGE/root/usr/bin" \
  "$STAGE/root/usr/share/applications" "$STAGE/root/usr/share/icons/hicolor/scalable/apps" \
  "$STAGE/root/usr/lib/systemd/user" "$STAGE/root/usr/share/metainfo"

cp "$NODE_BIN" "$APP/runtime/node"
chmod 0755 "$APP/runtime/node"
cp "$ROOT/server.js" "$ROOT/package.json" "$ROOT/LICENSE" "$APP/"
cp -a "$ROOT/src" "$ROOT/bridge" "$ROOT/assets" "$ROOT/config" "$ROOT/docs" "$APP/"
cp -a "$ROOT/bridge_linux" "$APP/"
cp -a "$ROOT/linux/whale_gtk" "$ROOT/linux/package.json" "$APP/linux/"
find "$APP" -type d -name __pycache__ -prune -exec rm -rf {} +
find "$APP" -type f -name '*.pyc' -delete
cp "$ROOT/linux/whale-girl.desktop" "$STAGE/root/usr/share/applications/whale-girl.desktop"
cp "$ROOT/linux/cc.zyyc.whalegirl.linux.metainfo.xml" "$STAGE/root/usr/share/metainfo/cc.zyyc.whalegirl.linux.metainfo.xml"
cp "$ROOT/linux/whale-girl.service" "$STAGE/root/usr/lib/systemd/user/whale-girl.service"
sed -i "s/WHALE_PACKAGE_VERSION=0.1.0/WHALE_PACKAGE_VERSION=$VER/" "$STAGE/root/usr/lib/systemd/user/whale-girl.service"
cp "$ROOT/website/whale.svg" "$STAGE/root/usr/share/icons/hicolor/scalable/apps/whale-girl.svg"

cat > "$STAGE/root/usr/bin/whale-girl" <<'EOF'
#!/usr/bin/env bash
set -e
export WHALE_APP_ROOT=${WHALE_APP_ROOT:-/opt/whale-girl}
export PYTHONPATH="$WHALE_APP_ROOT/linux${PYTHONPATH:+:$PYTHONPATH}"
exec python3 -m whale_gtk "$@"
EOF
chmod 0755 "$STAGE/root/usr/bin/whale-girl"

mkdir -p "$OUT"

build_deb() {
  local debroot="$STAGE/deb"
  rm -rf "$debroot"
  cp -a "$STAGE/root" "$debroot"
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
Depends: python3 (>= 3.12), python3-gi, gir1.2-gtk-4.0, libgtk-4-1, python3-cryptography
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
  dpkg-deb --root-owner-group --build "$debroot" "$OUT/whale-girl_${VER}_amd64.deb"
}

build_appimage() {
  local appdir="$STAGE/AppDir"
  rm -rf "$appdir"
  mv "$STAGE/root" "$appdir"
  local python_bin python_stdlib
  python_bin=$(command -v python3)
  python_stdlib=$(python3 - <<'PY'
import sysconfig
print(sysconfig.get_path('stdlib'))
PY
)
  mkdir -p "$appdir/usr/bin" "$appdir/usr/lib"
  cp -L "$python_bin" "$appdir/usr/bin/python3"
  chmod 0755 "$appdir/usr/bin/python3"
  cp -a "$python_stdlib" "$appdir/usr/lib/"
  python3 - <<'PY' | while IFS= read -r dir; do
import site
for item in site.getsitepackages():
    print(item)
PY
    if [[ -d "$dir" ]]; then
      local rel="${dir#/usr/}"
      mkdir -p "$appdir/usr/$(dirname "$rel")"
      cp -a "$dir" "$appdir/usr/$rel"
    fi
  done
  cat > "$appdir/AppRun" <<'EOF'
#!/usr/bin/env bash
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
export WHALE_APP_ROOT="$HERE/opt/whale-girl"
export PYTHONHOME="$HERE/usr"
export PYTHONPATH="$WHALE_APP_ROOT/linux:$HERE/usr/lib/python3/dist-packages:$HERE/usr/local/lib/python3.12/dist-packages${PYTHONPATH:+:$PYTHONPATH}"
export PATH="$HERE/usr/bin:$WHALE_APP_ROOT/runtime:$PATH"
exec "$HERE/usr/bin/whale-girl" "$@"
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
  ARCH=x86_64 DEPLOY_GTK_VERSION=4 APPIMAGE_EXTRACT_AND_RUN=1 "$linuxdeploy" --appdir "$appdir" --plugin gtk
  [[ -n "$appimagetool" && -x "$appimagetool" ]] || { echo "appimagetool is required for AppImage" >&2; exit 1; }
  [[ -f "$runtime" ]] || { echo "AppImage runtime file is required (APPIMAGE_RUNTIME_FILE)" >&2; exit 1; }
  ARCH=x86_64 APPIMAGE_EXTRACT_AND_RUN=1 "$appimagetool" --no-appstream --runtime-file "$runtime" "$appdir" "$OUT/WhaleGirl-${VER}-x86_64.AppImage"
}

[[ "$MODE" == deb || "$MODE" == both ]] && build_deb
[[ "$MODE" == appimage || "$MODE" == both ]] && build_appimage

rm -f "$OUT/SHA256SUMS-linux.txt"
for file in "$OUT"/*.deb "$OUT"/*.AppImage; do
  [[ -f "$file" ]] || continue
  (cd "$OUT" && sha256sum "$(basename "$file")") >> "$OUT/SHA256SUMS-linux.txt"
done
echo "Linux packages written to $OUT"
