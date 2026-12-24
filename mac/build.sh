#!/bin/bash
# Build NotchKu.app
#   ./build.sh                 -> build buat Mac ini, jalanin dari folder build/
#   ./build.sh --install       -> build buat Mac ini, copy ke /Applications, lalu jalanin
#   ./build.sh --universal     -> build Universal (Apple Silicon + Intel) + zip
#   ./build.sh --intel         -> build khusus Intel (x86_64) + zip
#   ./build.sh --arm           -> build khusus Apple Silicon (arm64)
#   ./build.sh --dmg           -> bikin installer DMG: Apple Silicon + Intel (di build/dmg/)
# Bisa digabung, misal: ./build.sh --dmg --install
set -uo pipefail
cd "$(dirname "$0")"
exec > >(tee build.log) 2>&1

APP="NotchKu"
MIN_OS="14.0"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Support/Info.plist 2>/dev/null || echo 1.0)"
MODE="native"
INSTALL=0
DMG=0
for arg in "$@"; do
  case "$arg" in
    --install) INSTALL=1 ;;
    --universal) MODE="universal" ;;
    --intel) MODE="intel" ;;
    --arm) MODE="arm" ;;
    --dmg) DMG=1 ;;
  esac
done

if ! command -v swift >/dev/null 2>&1; then
  echo "❌ Swift belum terinstall. Jalanin: xcode-select --install"
  exit 1
fi

# ---------- helper ----------

build_arch() { # $1 = arm64 | x86_64  -> echo path binary (disalin ke build/, biar nggak ketimpa)
  local arch="$1"
  local scratch=".build-$arch"
  local triple="$arch-apple-macosx$MIN_OS"
  echo "→ swift build (release, $arch)…" >&2
  if ! swift build -c release --triple "$triple" --scratch-path "$scratch" >&2; then
    echo "❌ BUILD GAGAL ($arch)" >&2
    return 1
  fi
  local src
  src="$(swift build -c release --triple "$triple" --scratch-path "$scratch" --show-bin-path)/$APP"
  local dst="build/$APP-$arch"
  cp "$src" "$dst" || return 1
  if [[ "$(lipo -archs "$dst")" != "$arch" ]]; then
    echo "❌ Binary $arch ternyata isinya: $(lipo -archs "$dst")" >&2
    return 1
  fi
  echo "$dst"
}

make_app() { # $1 = binary, $2 = path .app tujuan
  local bin="$1" out="$2"
  rm -rf "$out"
  mkdir -p "$out/Contents/MacOS" "$out/Contents/Resources"
  cp "$bin" "$out/Contents/MacOS/$APP"
  cp Support/Info.plist "$out/Contents/Info.plist"
  mkdir -p "$out/Contents/Resources/Pet" && cp Support/Pet/*.png "$out/Contents/Resources/Pet/"
  codesign --force --sign - "$out" >/dev/null 2>&1 || echo "⚠️  codesign gagal ($out), lanjut aja"
}

make_dmg() { # $1 = path .app, $2 = label (AppleSilicon / Intel)
  local app="$1" label="$2"
  local stage="build/dmg-stage-$label"
  local dmg="build/dmg/$APP-$VERSION-$label.dmg"
  rm -rf "$stage"
  mkdir -p "$stage" build/dmg
  cp -R "$app" "$stage/"
  ln -s /Applications "$stage/Applications"           # biar tinggal drag & drop
  cp "Support/Cara Install.txt" "$stage/" 2>/dev/null || true
  rm -f "$dmg"
  if ! hdiutil create -volname "$APP $VERSION ($label)" -srcfolder "$stage" \
        -fs HFS+ -format UDZO -ov "$dmg" >/dev/null; then
    echo "❌ Gagal bikin $dmg"
    return 1
  fi
  rm -rf "$stage"
  echo "💿 $dmg  ($(du -h "$dmg" | cut -f1 | tr -d ' '))"
}

install_app() { # $1 = path .app
  pkill -x "$APP" 2>/dev/null || true
  rm -rf "/Applications/$APP.app"
  cp -R "$1" /Applications/
  open "/Applications/$APP.app"
  echo "✅ Terinstall di /Applications/$APP.app"
}

mkdir -p build
pkill -x "$APP" 2>/dev/null || true

# ---------- mode DMG: Apple Silicon + Intel ----------

if [[ $DMG == 1 ]]; then
  ARM=$(build_arch arm64) || exit 1
  X86=$(build_arch x86_64) || exit 1

  echo "→ Rakit app…"
  make_app "$ARM" "build/arm64/$APP.app"
  make_app "$X86" "build/x86_64/$APP.app"

  echo "→ Bikin DMG…"
  make_dmg "build/arm64/$APP.app" "AppleSilicon" || exit 1
  make_dmg "build/x86_64/$APP.app" "Intel" || exit 1

  # Versi universal buat dipakai di Mac ini
  lipo -create "$ARM" "$X86" -output "build/$APP-universal" || exit 1
  make_app "build/$APP-universal" "build/$APP.app"
  rm -f "build/$APP-arm64" "build/$APP-x86_64" "build/$APP-universal"

  [[ $INSTALL == 1 ]] && install_app "build/$APP.app"
  echo "✅ BUILD SUKSES — installer ada di $(pwd)/build/dmg"
  open build/dmg
  exit 0
fi

# ---------- mode biasa ----------

BIN="build/$APP-bin"
case "$MODE" in
  native)
    echo "→ swift build (release)…"
    swift build -c release || { echo "❌ BUILD GAGAL"; exit 1; }
    cp "$(swift build -c release --show-bin-path)/$APP" "$BIN"
    ;;
  arm)
    ARM=$(build_arch arm64) || exit 1
    cp "$ARM" "$BIN"
    ;;
  intel)
    X86=$(build_arch x86_64) || exit 1
    cp "$X86" "$BIN"
    ;;
  universal)
    ARM=$(build_arch arm64) || exit 1
    X86=$(build_arch x86_64) || exit 1
    lipo -create "$ARM" "$X86" -output "$BIN" || { echo "❌ lipo gagal"; exit 1; }
    ;;
esac
rm -f "build/$APP-arm64" "build/$APP-x86_64"
echo "→ Arsitektur: $(lipo -archs "$BIN")"

OUT="build/$APP.app"
make_app "$BIN" "$OUT"
rm -f "$BIN"

if [[ "$MODE" == "universal" || "$MODE" == "intel" ]]; then
  ZIP="build/$APP-$MODE.zip"
  rm -f "$ZIP"
  ditto -c -k --keepParent "$OUT" "$ZIP"
  echo "📦 Zip siap dibagiin: $(pwd)/$ZIP"
fi

if [[ $INSTALL == 1 ]]; then
  install_app "$OUT"
  echo "✅ BUILD SUKSES"
elif [[ "$MODE" == "native" ]]; then
  open "$OUT"
  echo "✅ BUILD SUKSES — $APP jalan"
else
  echo "✅ BUILD SUKSES — app ada di $(pwd)/$OUT"
fi
