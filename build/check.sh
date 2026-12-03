#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
#
# check.sh <flavour> <version> [release tree]
#
# Static checks on the packaged release tree, run after manifest.sh and
# before archive.sh, so a broken tree never becomes an asset (several are
# gates dappermint/winecx-gptk added after a release went wrong). package.sh
# already refuses references outside the build and unguarded weak imports.
# This adds:
#
#   - layout: the folders and files every build has;
#   - the i386 half isn't empty (else every 32-bit program fails, c0000135);
#   - every PE file is in the folder for its machine, and has no DWARF debug
#     sections (symbols belong in the -debug asset);
#   - every Mach-O is for the build's arch, its code signature verifies, and
#     its minimum macOS is no newer than the build's; arm64's loader,
#     wine.app, is a signed bundle with the provisioning profile inside;
#   - Gecko and Mono are the versions this Wine asks for (addons.c);
#   - no file mentions the build machine's paths, nor does the -debug asset
#     mention the build directory;
#   - every bundled library loads with the toolchain and the usual library
#     folders hidden (the sandbox smoke.sh uses).
#
# The optional third argument checks a tree elsewhere (an unpacked release).

source "$(dirname "$0")/lib.sh"
[[ $# -eq 2 || $# -eq 3 ]] || die "usage: check.sh <flavour> <version> [release tree]"
FLAVOUR="$1"; VERSION="$2"
load_build_inputs "$FLAVOUR" "$VERSION"
load_toolchain "$TOOLCHAIN"
export PATH; PATH="$(clean_path)"
T="${3:-$WMB_WORK_DIR/$BUILD_ID/pkg/$BUILD_ID}"
[[ -x "$T/bin/wine" ]] || die "no release tree at $T"

fails=()
fail() { fails+=("$*"); warn "$*"; }
group_start "Static checks"

# --- Layout ---------------------------------------------------------------------
for p in bin/wine bin/wineserver lib/wine/$WINE_ARCH-unix/ntdll.so lib/wine/$WINE_ARCH-windows/ntdll.dll \
         lib/wine/i386-windows/ntdll.dll lib/wine/$WINE_ARCH-windows/wow64.dll \
         share/wine/wine.inf share/vulkan/icd.d/MoltenVK_icd.json lib/libMoltenVK.dylib \
         lib/GStreamer.framework BUILD-INFO.json README.md LICENSES/wine/COPYING.LIB; do
    [[ -e "$T/$p" ]] || fail "missing $p"
done
# The Vulkan driver manifest must point at the shipped MoltenVK.
icd_lib="$(sed -n 's/.*"library_path" *: *"\([^"]*\)".*/\1/p' "$T/share/vulkan/icd.d/MoltenVK_icd.json" 2>/dev/null)"
[[ -n "$icd_lib" && -f "$T/share/vulkan/icd.d/$icd_lib" ]] ||
    fail "MoltenVK_icd.json's library_path ($icd_lib) isn't a file in the tree"

# --- Both halves of the Windows side -------------------------------------------
n32="$(find "$T/lib/wine/i386-windows" -type f | wc -l | tr -d ' ')"
n64="$(find "$T/lib/wine/$WINE_ARCH-windows" -type f | wc -l | tr -d ' ')"
log "PE files: $n32 i386, $n64 $WINE_ARCH"
[[ $n32 -gt 500 ]] || fail "only $n32 files in lib/wine/i386-windows: the 32-bit half is missing"
[[ $n64 -gt 500 ]] || fail "only $n64 files in lib/wine/$WINE_ARCH-windows"
# arm64: aarch64-windows holds aarch64 and ARM64X files (machine 0xaa64),
# and a few Wine builds as pure ARM64EC (0x8664), which is right for them.
# (Found in 11.23's build; a new one shows up here.) FEX's x86_64 emulator,
# libarm64ecfex.dll, is pure ARM64EC too (components.sh).
ARM64EC_ONLY="dpnsvr.exe hh.exe iexplore.exe vcruntime140_1.dll xtajit64.dll libarm64ecfex.dll"

# Machine type and debug sections, from each PE's headers (Python: no
# objdump on a stock Mac).
# Bundled components' DLLs (lib/dxmt) are checked the same way.
extra_pe=(); [[ ! -d "$T/lib/dxmt" ]] || extra_pe=("$T/lib/dxmt")
/usr/bin/python3 -I - "$T/lib/wine" "$WINE_ARCH" "$ARM64EC_ONLY" ${extra_pe[@]+"${extra_pe[@]}"} > "$WMB_WORK_DIR/pe-check.txt" <<'PY' || fail "PE check failed to run"
import os, struct, sys
root, wine_arch, arm64ec_only = sys.argv[1], sys.argv[2], set(sys.argv[3].split())
want = {"i386-windows": 0x14c, "x86_64-windows": 0x8664, "aarch64-windows": 0xaa64}
want = {a: m for a, m in want.items() if a in ("i386-windows", f"{wine_arch}-windows")}
# lib/wine must have each folder; a component's (lib/dxmt) only those it has.
dirs = [(os.path.join(root, a), a, m) for a, m in want.items()]
dirs += [(os.path.join(r, a), f"{os.path.basename(r)}/{a}", m) for r in sys.argv[4:]
         for a, m in want.items() if os.path.isdir(os.path.join(r, a))]
for d, arch, machine in dirs:
    for name in sorted(os.listdir(d)):
        p = os.path.join(d, name)
        with open(p, "rb") as f:
            head = f.read(4096)
        if head[:2] != b"MZ":
            continue                      # .fon, .tlb, ...: not PE images
        off = struct.unpack_from("<I", head, 0x3c)[0]
        if head[off:off + 4] != b"PE\0\0":
            continue                      # 16-bit modules
        m, nsec = struct.unpack_from("<HH", head, off + 4)
        if arch.endswith("aarch64-windows") and name in arm64ec_only:
            if m != 0x8664:
                print(f"{arch}/{name}: machine {m:#x}, expected 0x8664 (ARM64EC)")
        elif m != machine:
            print(f"{arch}/{name}: machine {m:#x}, expected {machine:#x}")
        optsize = struct.unpack_from("<H", head, off + 20)[0]
        sec = off + 24 + optsize
        for i in range(nsec):
            raw = head[sec + 40 * i: sec + 40 * i + 8].rstrip(b"\0")
            if raw.startswith(b".debug") or raw.startswith(b"/"):   # "/4" = long name, i.e. .debug_*
                print(f"{arch}/{name}: has debug section {raw.decode(errors='replace')}")
                break
PY
if [[ -s "$WMB_WORK_DIR/pe-check.txt" ]]; then
    head -20 "$WMB_WORK_DIR/pe-check.txt" >&2
    fail "$(wc -l < "$WMB_WORK_DIR/pe-check.txt" | tr -d ' ') PE files in the wrong folder or with debug sections"
fi

# --- Mach-O files ---------------------------------------------------------------
# minos as a comparable number (ver_num, lib.sh)
target="$(ver_num "$DEPLOYMENT_TARGET")"
: > "$WMB_WORK_DIR/macho-check.txt"
team="$(sign_team)"   # empty for an ad hoc build
[[ "$(sign_identity)" == - || -n $team ]] || fail "WMB_SIGN_IDENTITY ($WMB_SIGN_IDENTITY) names no team"
while read -r f; do
    rel="${f#"$T/"}"
    lipo -archs "$f" 2>/dev/null | grep -qw "$WMB_ARCH" || echo "$rel: no $WMB_ARCH code" >> "$WMB_WORK_DIR/macho-check.txt"
    # Every file is signed (sign.sh), GStreamer's included. With a Developer
    # ID, notarization also needs the team's certificate, the hardened
    # runtime and a secure timestamp on each.
    if ! why="$(codesign --verify --strict "$f" 2>&1)"; then
        echo "$rel: code signature doesn't verify: ${why##*: }" >> "$WMB_WORK_DIR/macho-check.txt"
    elif [[ -n $team ]]; then
        sig="$(codesign -dvv "$f" 2>&1)"
        grep -qx "TeamIdentifier=$team" <<<"$sig" || echo "$rel: not signed by team $team" >> "$WMB_WORK_DIR/macho-check.txt"
        grep -q 'flags=0x[0-9a-f]*(.*runtime' <<<"$sig" || echo "$rel: no hardened runtime" >> "$WMB_WORK_DIR/macho-check.txt"
        grep -q '^Timestamp=' <<<"$sig" || echo "$rel: no secure timestamp" >> "$WMB_WORK_DIR/macho-check.txt"
    fi
    # The build arch's minimum macOS (LC_BUILD_VERSION minos, or the older
    # LC_VERSION_MIN_MACOSX version).
    minos="$(otool -arch "$WMB_ARCH" -l "$f" 2>/dev/null | awk '
        /cmd LC_BUILD_VERSION/ {b=1} b && /minos/ {print $2; exit}
        /cmd LC_VERSION_MIN_MACOSX/ {v=1} v && / version/ {print $2; exit}')"
    if [[ -z "$minos" ]]; then
        echo "$rel: no minimum macOS recorded" >> "$WMB_WORK_DIR/macho-check.txt"
    elif [[ "$(ver_num "$minos")" -gt "$target" ]]; then
        echo "$rel: minimum macOS $minos, newer than $DEPLOYMENT_TARGET" >> "$WMB_WORK_DIR/macho-check.txt"
    fi
done < <(find "$T/bin" "$T/lib" -type f -perm -u+x -o -type f -name '*.dylib' -o -type f -name '*.so' |
         sort -u | while read -r f; do file -b "$f" | grep -q '^Mach-O' && echo "$f"; done)
# arm64's loader: the bundle's signature (which seals its Info.plist and
# profile), the profile's App ID as identifier, and in a Developer ID build
# the same team, runtime and timestamp as every file. In ad hoc builds it's
# signed with WMB_LOADER_IDENTITY when set (sign.sh), else it can't run.
APP="$T/lib/wine/$WINE_ARCH-unix/wine.app"
if [[ "$WMB_ARCH" == arm64 ]]; then
    if [[ ! -d "$APP" ]]; then
        echo "lib/wine/$WINE_ARCH-unix/wine.app: missing" >> "$WMB_WORK_DIR/macho-check.txt"
    else
        rel="lib/wine/$WINE_ARCH-unix/wine.app"
        [[ -f "$APP/Contents/embedded.provisionprofile" ]] ||
            echo "$rel: no embedded.provisionprofile" >> "$WMB_WORK_DIR/macho-check.txt"
        if ! why="$(codesign --verify --strict "$APP" 2>&1)"; then
            echo "$rel: code signature doesn't verify: ${why##*: }" >> "$WMB_WORK_DIR/macho-check.txt"
        else
            sig="$(codesign -dvv "$APP" 2>&1)"
            grep -qx 'Identifier=au.gare.callum.wine' <<<"$sig" ||
                echo "$rel: identifier isn't au.gare.callum.wine" >> "$WMB_WORK_DIR/macho-check.txt"
            if [[ -n $team ]]; then
                grep -qx "TeamIdentifier=$team" <<<"$sig" || echo "$rel: not signed by team $team" >> "$WMB_WORK_DIR/macho-check.txt"
                grep -q 'flags=0x[0-9a-f]*(.*runtime' <<<"$sig" || echo "$rel: no hardened runtime" >> "$WMB_WORK_DIR/macho-check.txt"
                grep -q '^Timestamp=' <<<"$sig" || echo "$rel: no secure timestamp" >> "$WMB_WORK_DIR/macho-check.txt"
            fi
        fi
    fi
fi
if [[ -s "$WMB_WORK_DIR/macho-check.txt" ]]; then
    head -30 "$WMB_WORK_DIR/macho-check.txt" >&2
    fail "$(wc -l < "$WMB_WORK_DIR/macho-check.txt" | tr -d ' ') Mach-O problems (above)"
fi

# --- Gecko and Mono match what this Wine asks for -------------------------------
if [[ "$WMB_ARCH" == arm64 ]]; then
    # appwiz has no Gecko for aarch64.
    [[ ! -e "$T/share/wine/gecko" ]] || fail "share/wine/gecko in an arm64 build"
else
    [[ -d "$T/share/wine/gecko/wine-gecko-$GECKO_VERSION-x86" ]] || fail "no Gecko $GECKO_VERSION (x86)"
    [[ -d "$T/share/wine/gecko/wine-gecko-$GECKO_VERSION-x86_64" ]] || fail "no Gecko $GECKO_VERSION (x86_64)"
fi
if [[ "$WMB_ARCH" == arm64 && ! -f "$T/lib/wine/aarch64-windows/libwow64fex.dll" ]]; then
    # Mono's installer needs an x86 emulator (package.sh).
    [[ ! -e "$T/share/wine/mono" ]] || fail "share/wine/mono in an arm64 build without an x86 emulator"
else
    [[ -d "$T/share/wine/mono/wine-mono-$MONO_VERSION" ]] || fail "no Mono $MONO_VERSION"
fi
others="$(ls "$T/share/wine/gecko" "$T/share/wine/mono" 2>/dev/null | grep -v -e "^wine-gecko-$GECKO_VERSION-" -e "^wine-mono-$MONO_VERSION\$" -e ':$' -e '^$' || true)"
[[ -z "$others" ]] || fail "other add-on versions in share/wine: $others"

# --- No build-machine paths -----------------------------------------------------
# Wine's own files must name nothing on the build machine (-ffile-prefix-map
# maps the source tree, -pdbaltpath the PDB paths). Bundled libraries keep
# harmless defaults built in (config and locale folders that simply won't
# exist, source names in assert messages), so for them only a path to a
# library or plugin counts: something they'd try to load from the toolchain,
# which works on the build machine and nowhere else.
leak_pat=(-e "/Users/admin/work" -e "$WMB_WORK_DIR/" -e "$WMB_TOOLCHAINS_DIR/")
# Known, fixed in the next toolchain: FreeType 2.14 built
# with HarfBuzz loaded at run time, from the toolchain's path.
KNOWN_LIB_LEAKS="lib/libfreetype.6.dylib:$WMB_TOOLCHAINS_DIR/20261111/lib/libharfbuzz.0.dylib"
# Components built with the build (lib/dxmt) are held to the same rule.
leak_dirs=(bin lib/wine share/wine); [[ ! -d "$T/lib/dxmt" ]] || leak_dirs+=(lib/dxmt)
leaks="$(cd "$T" && grep -r -l -a -F "${leak_pat[@]}" "${leak_dirs[@]}" 2>/dev/null || true)"
if [[ -n "$leaks" ]]; then
    for f in $(head -5 <<<"$leaks"); do
        echo "  $f: $(strings -a "$T/$f" | grep -F "${leak_pat[@]}" | head -1)" >&2
    done
    fail "$(wc -l <<<"$leaks" | tr -d ' ') of Wine's files mention the build machine's paths"
fi
# The debug symbols may name the toolchain (/opt/wmb/toolchains/<id>, the same
# on every builder), but not the build directory, which differs between a VM
# and a Mac: compile.sh makes PDB paths /wmb/src/..., package.sh gives
# dsymutil relative paths. (Not in a quick build, which has no -debug asset.)
DBG="$(dirname "$T")/$(basename "$T")-debug"
if [[ -d "$DBG" ]]; then
    dleaks="$(cd "$DBG" && grep -r -l -a -F -e "/Users/admin/work" -e "$WMB_WORK_DIR/" . 2>/dev/null || true)"
    if [[ -n "$dleaks" ]]; then
        for f in $(head -5 <<<"$dleaks"); do
            echo "  $f: $(strings -a "$DBG/$f" | grep -F -e "/Users/admin/work" -e "$WMB_WORK_DIR/" | head -1 | cut -c1-200)" >&2
        done
        fail "$(wc -l <<<"$dleaks" | tr -d ' ') debug-symbol files mention the build directory"
    fi
fi
for lib in "$T"/lib/*.dylib; do
    rel="lib/$(basename "$lib")"
    while read -r s; do
        [[ -z "$s" || " $KNOWN_LIB_LEAKS " == *" $rel:$s "* ]] && continue
        fail "$rel would load $s"
    done < <(strings -a "$lib" | grep -F "${leak_pat[@]}" | grep -E '\.(dylib|so|bundle)$' || true)
done

# --- Every bundled library loads on its own ---------------------------------------
# In smoke.sh's sandbox (toolchain and library folders unreadable), as the
# build's arch (under Rosetta for x86_64): a library that only loaded because the build machine had a copy
# of something it needs fails here. (dappermint/winecx-gptk found a libiconv
# mismatch that way.)
PROFILE='(version 1)
(allow default)
(deny file-read* file-write*
    (subpath "/opt/wmb") (subpath "/opt/local") (subpath "/usr/local")
    (subpath "/opt/homebrew") (subpath "/Library/Frameworks"))'
for lib in "$T"/lib/*.dylib; do
    sandbox-exec -p "$PROFILE" /usr/bin/arch "-$WMB_ARCH" /usr/bin/python3 -I -c \
        'import ctypes, sys; ctypes.CDLL(sys.argv[1])' "$lib" 2> "$WMB_WORK_DIR/dlopen.txt" ||
        fail "lib/$(basename "$lib") doesn't load on its own: $(tail -1 "$WMB_WORK_DIR/dlopen.txt")"
done

group_end
if [[ ${#fails[@]} -gt 0 ]]; then
    printf '  %s\n' "${fails[@]}" >&2
    die "${#fails[@]} static checks failed"
fi
log "Static checks passed"
