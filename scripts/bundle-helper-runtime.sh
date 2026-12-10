#!/bin/bash
# Bundles libsigrok, libsigrokdecode, their decoders, the fx2lafw firmware and a Python runtime into the
# acquisition helper, so the app runs on a Mac without Homebrew.
#
#   bundle-helper-runtime.sh <helper.xpc> [codesign identity]
#
# Every non-system library in the dependency closure of libsigrok and libsigrokdecode is
# copied into Contents/Frameworks and every reference to it is rewritten to @rpath. The
# script fails if any bundled Mach-O still references Homebrew afterwards: a missed
# reference works on the build machine and breaks on every other Mac.
#
# Signing: every bundled binary is signed with the identity, ad hoc ("-") without one;
# arm64 refuses to load a library whose signature install_name_tool invalidated. CODESIGN_FLAGS adds
# flags (the release passes --options runtime --timestamp).

set -euo pipefail

HELPER="${1:?usage: bundle-helper-runtime.sh <helper.xpc> [identity]}"
IDENTITY="${2:--}"
BREW="${HOMEBREW_PREFIX:-/opt/homebrew}"
FRAMEWORKS="$HELPER/Contents/Frameworks"
RESOURCES="$HELPER/Contents/Resources"

ROOTS=(
  "$BREW/opt/libsigrok/lib/libsigrok.4.dylib"
  "$BREW/opt/libsigrokdecode/lib/libsigrokdecode.4.dylib"
)
DECODERS="$BREW/opt/libsigrokdecode/share/libsigrokdecode/decoders"
FIRMWARE="$BREW/share/sigrok-firmware"

for root in "${ROOTS[@]}"; do
  [ -f "$root" ] || { echo "error: $root is missing. Run: brew install libsigrok libsigrokdecode" >&2; exit 1; }
done
[ -d "$DECODERS" ] || { echo "error: $DECODERS is missing" >&2; exit 1; }
ls "$FIRMWARE"/fx2lafw-*.fw >/dev/null 2>&1 || { echo "error: no fx2lafw firmware in $FIRMWARE" >&2; exit 1; }

mkdir -p "$FRAMEWORKS" "$RESOURCES"

is_external() {
  case "$1" in
    "$BREW"/*|/usr/local/*) return 0 ;;
    *) return 1 ;;
  esac
}

deps_of() {
  otool -L "$1" | tail -n +2 | awk '{print $1}'
}

# The Python framework a library links, as "<framework dir> <version>", if any.
python_framework_of() {
  case "$1" in
    */Python.framework/Versions/*/Python)
      local version="${1%/Python}"; version="${version##*/}"
      echo "${1%/Versions/*} $version" ;;
  esac
}

# --- Collect the dependency closure -------------------------------------------------

declare -a QUEUE=("${ROOTS[@]}")
declare -a LIBS=()
PYTHON_FRAMEWORK=""
PYTHON_VERSION=""

while [ "${#QUEUE[@]}" -gt 0 ]; do
  lib="${QUEUE[0]}"; QUEUE=("${QUEUE[@]:1}")
  real="$(realpath "$lib")"
  name="$(basename "$lib")"
  case " ${LIBS[*]-} " in *" $name|"*) continue ;; esac
  LIBS+=("$name|$real")
  while read -r dep; do
    is_external "$dep" || continue
    framework="$(python_framework_of "$dep")"
    if [ -n "$framework" ]; then
      PYTHON_FRAMEWORK="${framework% *}"; PYTHON_VERSION="${framework#* }"
      continue
    fi
    QUEUE+=("$dep")
  done < <(deps_of "$real")
done

# --- Copy libraries -------------------------------------------------------------------

for entry in "${LIBS[@]}"; do
  name="${entry%%|*}"; real="${entry#*|}"
  rm -f "$FRAMEWORKS/$name"
  cp -f "$real" "$FRAMEWORKS/$name"
  chmod u+w "$FRAMEWORKS/$name"
done

# --- Copy Python ----------------------------------------------------------------------

PY_DEST=""
if [ -n "$PYTHON_FRAMEWORK" ]; then
  PY_SRC="$PYTHON_FRAMEWORK/Versions/$PYTHON_VERSION"
  PY_FW="$FRAMEWORKS/Python.framework"
  PY_DEST="$PY_FW/Versions/$PYTHON_VERSION"
  STDLIB="lib/python$PYTHON_VERSION"
  rm -rf "$PY_FW"
  mkdir -p "$PY_DEST/Resources" "$PY_DEST/lib"
  cp -f "$PY_SRC/Python" "$PY_DEST/Python"
  chmod u+w "$PY_DEST/Python"
  cp -f "$PY_SRC/Resources/Info.plist" "$PY_DEST/Resources/Info.plist"
  # The standard library without tests, tools, GUI toolkits, the installer and caches.
  rsync -a \
    --exclude '__pycache__' --exclude '*.pyc' \
    --exclude '/test/' --exclude '/idlelib/' --exclude '/tkinter/' --exclude '/turtledemo/' \
    --exclude '/ensurepip/' --exclude '/pydoc_data/' --exclude '/site-packages' \
    --exclude '/config-*/' --exclude '/lib2to3/' --exclude '/venv/' \
    "$PY_SRC/$STDLIB/" "$PY_DEST/$STDLIB/"
  mkdir -p "$PY_DEST/$STDLIB/site-packages"
  # Extension modules that link Homebrew libraries (OpenSSL, SQLite, xz, mpdecimal,
  # zstd). No decoder imports them; Python falls back to its built-in modules.
  for module in "$PY_DEST/$STDLIB/lib-dynload/"*.so; do
    if deps_of "$module" | grep -qE "^($BREW|/usr/local)/"; then
      rm -f "$module"
    fi
  done
  ln -sfn "$PYTHON_VERSION" "$PY_FW/Versions/Current"
  ln -sfn "Versions/Current/Python" "$PY_FW/Python"
  ln -sfn "Versions/Current/Resources" "$PY_FW/Resources"
  install_name_tool -id "@rpath/Python.framework/Versions/$PYTHON_VERSION/Python" "$PY_DEST/Python" 2>/dev/null
fi

# --- Decoders -------------------------------------------------------------------------

rm -rf "$RESOURCES/sigrokdecode"
mkdir -p "$RESOURCES/sigrokdecode"
rsync -a --exclude '__pycache__' --exclude '*.pyc' "$DECODERS/" "$RESOURCES/sigrokdecode/decoders/"

# --- Firmware -------------------------------------------------------------------------
# The helper sets SIGROK_FIRMWARE_DIR to this directory before libsigrok starts.

rm -rf "$RESOURCES/sigrok-firmware"; mkdir -p "$RESOURCES/sigrok-firmware"
cp "$FIRMWARE"/fx2lafw-*.fw "$RESOURCES/sigrok-firmware/"

# --- Licenses -------------------------------------------------------------------------
# Every bundled component ships its license text (AGENTS.md §"Dependencies and licenses"):
# the keg's own license files, or the standard text where Homebrew installs none (glib,
# and libserialport, which libsigrok's keg vendors).

LICENSES="$RESOURCES/Licenses"
rm -rf "$LICENSES"; mkdir -p "$LICENSES"
LICENSE_TEXTS="$(cd "$(dirname "$0")" && pwd)/licenses"
copy_licenses() { # <keg dir> <name>
  local found=0 file
  for file in "$1"/COPYING* "$1"/LICENSE* "$1"/LICENCE*; do
    [ -f "$file" ] || continue
    mkdir -p "$LICENSES/$2"; cp "$file" "$LICENSES/$2/"; found=1
  done
  if [ "$found" -eq 0 ]; then
    case "$2" in
      glib) mkdir -p "$LICENSES/$2"; cp "$LICENSE_TEXTS/LGPL-2.1.txt" "$LICENSES/$2/" ;;
      *) echo "error: no license text for $2 ($1)" >&2; exit 1 ;;
    esac
  fi
}
KEGS=()
for entry in "${LIBS[@]}"; do
  real="${entry#*|}"
  case "$real" in "$BREW"/Cellar/*) ;; *) continue ;; esac
  rest="${real#"$BREW"/Cellar/}"; keg="$BREW/Cellar/${rest%%/*}/$(echo "$rest" | cut -d/ -f2)"
  case " ${KEGS[*]-} " in *" $keg "*) continue ;; esac
  KEGS+=("$keg"); copy_licenses "$keg" "${rest%%/*}"
done
# The fx2lafw firmware is GPL-2.0-or-later.
mkdir -p "$LICENSES/fx2lafw"; cp "$LICENSE_TEXTS/GPL-2.0.txt" "$LICENSES/fx2lafw/"
# Homebrew's libsigrok vendors libserialport (LGPL-3.0-or-later) inside its own keg.
case " ${LIBS[*]} " in *" libserialport."*) mkdir -p "$LICENSES/libserialport"; cp "$LICENSE_TEXTS/LGPL-3.0.txt" "$LICENSES/libserialport/" ;; esac
if [ -n "$PYTHON_FRAMEWORK" ]; then
  python_keg="$(realpath "$PYTHON_FRAMEWORK")"; python_keg="${python_keg%%/Frameworks/*}"
  copy_licenses "$python_keg" "python"
fi

# --- Rewrite references ---------------------------------------------------------------

rewrite() {
  local binary="$1"
  while read -r dep; do
    is_external "$dep" || continue
    local framework; framework="$(python_framework_of "$dep")"
    if [ -n "$framework" ]; then
      install_name_tool -change "$dep" "@rpath/Python.framework/Versions/${framework#* }/Python" "$binary" 2>/dev/null
    else
      install_name_tool -change "$dep" "@rpath/$(basename "$dep")" "$binary" 2>/dev/null
    fi
  done < <(deps_of "$binary")
}

for entry in "${LIBS[@]}"; do
  name="${entry%%|*}"
  install_name_tool -id "@rpath/$name" "$FRAMEWORKS/$name" 2>/dev/null
  rewrite "$FRAMEWORKS/$name"
  # Libraries find their siblings next to themselves, also when dlopen'ed.
  install_name_tool -add_rpath "@loader_path" "$FRAMEWORKS/$name" 2>/dev/null || true
done

# --- Verify ---------------------------------------------------------------------------

LEAKS=0
while IFS= read -r -d '' file; do
  file -b "$file" | grep -q "Mach-O" || continue
  if deps_of "$file" | grep -qE "^($BREW|/usr/local)/"; then
    echo "error: $file still references Homebrew:" >&2
    deps_of "$file" | grep -E "^($BREW|/usr/local)/" >&2
    LEAKS=1
  fi
done < <(find "$FRAMEWORKS" -type f -print0)
[ "$LEAKS" -eq 0 ] || exit 1

# --- Sign -----------------------------------------------------------------------------

read -r -a FLAGS <<< "${CODESIGN_FLAGS:---timestamp=none}"
sign() { /usr/bin/codesign --force --sign "$IDENTITY" "${FLAGS[@]}" "$@"; }
if [ -n "$PY_DEST" ]; then
  find "$PY_DEST/lib" -type f \( -name '*.so' -o -name '*.dylib' \) -print0 | while IFS= read -r -d '' module; do
    sign "$module"
  done
  sign "$FRAMEWORKS/Python.framework"
fi
for entry in "${LIBS[@]}"; do
  sign "$FRAMEWORKS/${entry%%|*}"
done

echo "Bundled ${#LIBS[@]} libraries${PY_DEST:+, Python $PYTHON_VERSION}, $(ls "$RESOURCES/sigrok-firmware" | wc -l | tr -d ' ') firmware files and $(ls "$RESOURCES/sigrokdecode/decoders" | wc -l | tr -d ' ') decoders into $(basename "$HELPER")"
