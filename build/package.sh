#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
#
# package.sh <flavour> <version>
#
# Turns work/<build id>/install into the release tree (layout below), its
# debug symbols (<build id>-debug) and Wine's tests
# (<build id>-tests), all under work/<build id>/pkg. archive.sh makes the
# tarballs.
#
#   <build id>/
#     bin/ lib/ lib/wine/ share/wine/   Wine's own install layout
#     lib/*.dylib, lib/GStreamer.framework   bundled libraries
#     BUILD-INFO.json  LICENSES/  README.md
#
# The bundled libraries are found the way Gcenx's builds find them: Wine
# dlopen()s them by leaf name (libgnutls.30.dylib) through the
# @loader_path/../../ rpath of lib/wine/<arch>-unix/*.so.
#
# A quick build (WMB_QUICK set) strips the binaries without keeping their
# debug symbols, and instead of winetest.exe takes the test programs of the
# modules whose sources changed (compile.sh's changed-files.txt) and of any
# named in WMB_TESTS ("user32 winemac.drv").

source "$(dirname "$0")/lib.sh"
if [[ "${WMB_ARCH:-x86_64}" == x86_64 ]]; then require_x86_64 "$@"; fi

[[ $# -eq 2 ]] || die "usage: package.sh <flavour> <version>"
FLAVOUR="$1"; VERSION="$2"
load_build_inputs "$FLAVOUR" "$VERSION"
load_toolchain "$TOOLCHAIN"
export PATH; PATH="$(clean_path)"

W="$WMB_WORK_DIR/$BUILD_ID"
SRC="$BUILD_SRC"
PKG="$W/pkg"
T="$PKG/$BUILD_ID"                 # the release tree
D="$PKG/$BUILD_ID-debug"           # its debug symbols
TS="$PKG/$BUILD_ID-tests"          # Wine's own test programs
INSTALLED="$W/install/opt/wmb/wine"
[[ -d "$INSTALLED/lib/wine" ]] || die "nothing installed at $INSTALLED; run compile.sh first"

rm -rf "$PKG"; mkdir -p "$PKG"
cp -Rp "$INSTALLED" "$T"
# Gcenx's builds don't ship the man pages (`make install-lib` installs them).
rm -rf "$T/share/man"
# arm64's loader bundle: its identifier must be the provisioning profile's
# App ID (Wine writes org.winehq.wine). Here, not in sign.sh, so every lane's
# Info.plist is the same and sign.sh changes only signatures.
APP="$T/lib/wine/$WINE_ARCH-unix/wine.app"
if [[ -d "$APP" ]]; then
    plutil -replace CFBundleIdentifier -string au.gare.callum.wine "$APP/Contents/Info.plist"
fi
mkdir -p "$D"

is_macho() { file -b "$1" | grep -q '^Mach-O'; }

# Mach-O files of Wine's own: bin/ and the Unix-side libraries. Not arm64's
# loader, wine.app, which is a bundle: sign.sh signs it as one, and changing
# its binary here would break the seal over its Info.plist and profile.
wine_machos() {
    find "$T/bin" "$T/lib/wine/$WINE_ARCH-unix" -path "$T/lib/wine/$WINE_ARCH-unix/wine.app" -prune -o -type f -print | while read -r f; do
        is_macho "$f" && echo "$f"
    done
}

# --- Bundle libraries ----------------------------------------------------------
group_start "Bundle libraries"
mkdir -p "$T/lib"

# Libraries Wine dlopen()s: configure records their names as SONAME_* in
# config.h (libgnutls.30.dylib, libSDL2-2.0.0.dylib, ...).
dlopened=()
while read -r name; do
    if [[ -e "$TC/lib/$name" ]]; then
        dlopened+=("$TC/lib/$name")
    else
        log "not bundled (not in the toolchain, so the system's is used): $name"
    fi
done < <(sed -n 's/^#define SONAME_[A-Z0-9_]* "\(.*\)"$/\1/p' "$SRC/include/config.h" | sort -u)

# Libraries a Mach-O links against from the toolchain.
toolchain_deps() {
    otool -L "$1" | tail -n +2 | awk '{print $1}' | grep -F "$TC/lib/" || true
}

# Walk the closure. Each library is copied under the name it's referenced
# by (resolving symlinks), so only names something actually uses ship.
# (macOS's bash 3.2 has no associative arrays: the copied file is the
# "seen" marker.)
: > "$W/bundled-libs.txt"
bundle() {
    local lib="$1" name dep
    name="$(basename "$lib")"
    [[ -e "$T/lib/$name" ]] && return
    cp -L "$lib" "$T/lib/$name"
    chmod 0755 "$T/lib/$name"
    echo "$name $lib" >> "$W/bundled-libs.txt"
    for dep in $(toolchain_deps "$lib"); do bundle "$dep"; done
}
for lib in ${dlopened[@]+"${dlopened[@]}"}; do bundle "$lib"; done
for f in $(wine_machos); do
    for dep in $(toolchain_deps "$f"); do bundle "$dep"; done
done
sort -o "$W/bundled-libs.txt" "$W/bundled-libs.txt"
log "Bundled $(wc -l < "$W/bundled-libs.txt" | tr -d ' ') libraries"

# Rewrite every reference into the toolchain to a relative one.
while read -r name _; do
    f="$T/lib/$name"
    install_name_tool -id "@rpath/$name" "$f" 2>/dev/null
    while read -r dep; do
        install_name_tool -change "$dep" "@loader_path/$(basename "$dep")" "$f" 2>/dev/null
    done < <(toolchain_deps "$f")
done < "$W/bundled-libs.txt"
while read -r f; do
    while read -r dep; do
        install_name_tool -change "$dep" "@rpath/$(basename "$dep")" "$f" 2>/dev/null
    done < <(toolchain_deps "$f")
done < <(wine_machos)

# MoltenVK: nothing links it. The Vulkan loader (libvulkan.1.dylib, which
# Wine dlopen()s) finds it through this manifest, as in Gcenx's builds:
# share/vulkan/icd.d/MoltenVK_icd.json -> ../../../lib/libMoltenVK.dylib
bundle "$TC/lib/libMoltenVK.dylib"
install_name_tool -id "@rpath/libMoltenVK.dylib" "$T/lib/libMoltenVK.dylib" 2>/dev/null
mkdir -p "$T/share/vulkan/icd.d"
cp "$TC/share/vulkan/icd.d/MoltenVK_icd.json" "$T/share/vulkan/icd.d/"

# GStreamer.framework, as Gcenx ships it: lib/GStreamer.framework.
cp -Rp "$TC/Library/Frameworks/GStreamer.framework" "$T/lib/"
# Without what only building against GStreamer needs, as Gcenx's has: static
# libraries (~715 MB, one beside every plugin), headers (~40 MB) and
# pkg-config files. Nothing loads them at run time.
G="$T/lib/GStreamer.framework"
find "$G" \( -name '*.a' -o -name '*.la' -o -name '*.pc' \) -type f -delete
find "$G" -type d \( -name include -o -name pkgconfig \) -prune -exec rm -rf {} +
find "$G" -name Headers -type l -delete
# Nor GStreamer's command-line tools (gst-launch-1.0, pkg-config, xmllint
# ...), which Wine never runs: 25 more programs to sign and notarize.
# gst-plugin-scanner, in libexec/, stays: GStreamer runs it.
rm -rf "$G"/Versions/*/bin "$G"/Versions/*/Commands "$G/Commands"
find "$G" -type l ! -exec test -e {} \; -print | sed 's/^/GStreamer.framework: dangling link left: /'
group_end

# --- Run paths -----------------------------------------------------------------
group_start "Run paths"
rpaths() { otool -l "$1" | awk '/cmd LC_RPATH/{getline; getline; print $2}'; }
add_rpath() { rpaths "$1" | grep -qxF "$2" || install_name_tool -add_rpath "$2" "$1" 2>/dev/null; }

# Drop absolute run paths (the toolchain, /Library/Frameworks) from Wine's
# files and the bundled libraries: the build must only ever load what it
# ships. Gcenx's winegstreamer.so and winedmo.so also search
# /Library/Frameworks/GStreamer.framework first; listed in
# docs/differences-to-other-build-setups.md.
while read -r f; do
    while read -r rp; do
        [[ "$rp" == /* ]] && install_name_tool -delete_rpath "$rp" "$f" 2>/dev/null
    done < <(rpaths "$f")
    case "$f" in
        # Only the programs that link a bundled library (wineserver:
        # libinotify) need a way to find lib/; Gcenx's wine has no rpath.
        "$T/bin/"*)
            if otool -L "$f" | grep -v ':$' | awk '{print $1}' | grep -q '^@rpath/'; then
                add_rpath "$f" "@loader_path/../lib"
            fi ;;
        # These find GStreamer's and FFmpeg's libraries in the framework.
        */"$WINE_ARCH"-unix/winegstreamer.so|*/"$WINE_ARCH"-unix/winedmo.so)
            add_rpath "$f" "@loader_path/../../GStreamer.framework/Libraries" ;;
        # The rest dlopen() bundled libraries by leaf name
        # (libgnutls.30.dylib), which dyld looks up through the caller's
        # rpaths: lib/wine/<arch>-unix/../../ is lib/. As Gcenx's builds.
        */"$WINE_ARCH"-unix/*.so)
            add_rpath "$f" "@loader_path/../../" ;;
    esac
done < <(wine_machos; sed "s|^\([^ ]*\) .*|$T/lib/\1|" "$W/bundled-libs.txt")
group_end

# --- Debug symbols -------------------------------------------------------------
# Mac side: a .dSYM per Mach-O (matched by LC_UUID), then strip the debug
# map. Windows side: the .pdb files the build wrote (CROSSDEBUG=pdb).
group_start "Debug symbols"
if [[ -n "${WMB_QUICK:-}" ]]; then
    log "Quick build: stripping without keeping debug symbols"
    while read -r f; do strip -S "$f"; done < <(wine_machos)
else
while read -r f; do
    rel="${f#"$T/"}"
    # A few Unix libraries compile to nothing on macOS (wined3d.so is all
    # behind SONAME_LIBVA, netapi32.so behind SONAME_LIBNETAPI): no debug
    # map, so nothing to split off.
    # (grep -c, not -q: -q stops reading early, nm gets SIGPIPE, and
    # pipefail would make every file look like this.)
    if [[ "$(nm -ap "$f" 2>/dev/null | grep -c ' OSO ' || true)" -eq 0 ]]; then
        log "no debug info (no code compiled in on macOS): $rel"
        continue
    fi
    mkdir -p "$D/$(dirname "$rel")"
    # From inside the tree: the dSYM records the binary's path as given.
    # The debug map's object paths are relative to the source tree
    # (-oso_prefix in compile.sh). dsymutil only warns about objects it can't
    # open, and leaves their DWARF out.
    out="$(cd "$T" && dsymutil --oso-prepend-path "$SRC" --out "$D/$rel.dSYM" "$rel" 2>&1)" || die "dsymutil $rel: $out"
    if grep -q "unable to open object file" <<<"$out"; then
        echo "$out" | head -3 >&2
        die "dsymutil $rel couldn't open its object files"
    fi
    strip -S "$f"
done < <(wine_machos)

# (Not the test programs': those belong to the -tests asset, and nobody
# debugs them from a release.)
(cd "$SRC" && find . -name '*.pdb' -path '*-windows/*' -not -path '*/tests/*' -not -path './programs/winetest/*') | while read -r p; do
    arch="$(basename "$(dirname "$p")")"     # i386-windows, x86_64-windows, aarch64-windows
    mkdir -p "$D/lib/wine/$arch"
    cp "$SRC/$p" "$D/lib/wine/$arch/"
done
fi
group_end

# --- Tests ---------------------------------------------------------------------
# winetest.exe, per architecture, with every test program built in: what
# WineHQ's own test runs use. Kept as a release asset so any build can be
# tested, or compared with another, later.
group_start "Tests"
mkdir -p "$TS"
if [[ -n "${WMB_QUICK:-}" ]]; then
    # dlls/user32/win.c -> dlls/user32, then its tests/<arch>-windows/*.exe.
    mods="$( {
        sed -n 's|^\(dlls/[^/]*\)/.*|\1|p; s|^\(programs/[^/]*\)/.*|\1|p' "$W/changed-files.txt" 2>/dev/null || true
        for m in ${WMB_TESTS:-}; do
            if [[ -d "$SRC/dlls/$m" ]]; then echo "dlls/$m"; else echo "programs/$m"; fi
        done
    } | LC_ALL=C sort -u )"
    n=0
    for m in $mods; do
        for exe in "$SRC/$m"/tests/*-windows/*.exe; do
            [[ -f "$exe" ]] || continue
            arch="$(basename "$(dirname "$exe")")"
            mkdir -p "$TS/$arch"
            cp "$exe" "$TS/$arch/"
            n=$((n + 1))
        done
    done
    log "Quick build: $n test programs, from: $(echo $mods)"
    cat > "$TS/README.md" <<EOF
# Wine's tests for $BUILD_ID

The test programs of the modules this quick build changed or was asked for
(WMB_TESTS). Run one with that build, for all of its tests or just one:

    wine $WINE_ARCH-windows/user32_test.exe
    wine $WINE_ARCH-windows/user32_test.exe win
EOF
else
for arch in i386 "$WINE_ARCH"; do
    exe="$SRC/programs/winetest/$arch-windows/winetest.exe"
    [[ -f "$exe" ]] || die "no $exe: was Wine configured with its tests?"
    mkdir -p "$TS/$arch-windows"
    cp "$exe" "$TS/$arch-windows/"
done
cat > "$TS/README.md" <<EOF
# Wine's tests for $BUILD_ID

\`winetest.exe\` with every one of Wine's test programs built in, from the same
build as $BUILD_ID. Run it with that build:

    wine $WINE_ARCH-windows/winetest.exe -h     # options
    wine i386-windows/winetest.exe -h       # the 32-bit tests

Not needed to use Wine; it's for testing a build or comparing two.
EOF
fi
group_end

# --- Gecko and Mono ------------------------------------------------------------
# What appwiz asks for on each platform: on arm64, Mono's arm64 package
# (which also has the x86 and x86_64 runtimes) and no Gecko. Mono's
# installer runs an x86 program (removeuserinstalls-x86.exe, a custom
# action of its support MSI), so an arm64 build without an x86 emulator
# (FEX, a component) can't install it: the MSI fails with 1627 and appwiz
# waits on an error dialog (wine 11.23 arm64, 2026-12-04). Such a build
# ships no Mono, as it ships no Gecko.
if [[ "$WMB_ARCH" == arm64 && ! -f "$T/lib/wine/aarch64-windows/libwow64fex.dll" ]]; then
    log "No Mono: Mono's installer needs an x86 emulator, which this build doesn't bundle"
elif [[ "$WMB_ARCH" == arm64 ]]; then
    group_start "Mono $MONO_VERSION (arm64)"
    : "${MONO_ARM64_URL:?the inputs file has no MONO_ARM64_URL for arm64 builds}"
    mkdir -p "$T/share/wine/mono"
    tar -xJf "$(fetch "$MONO_ARM64_URL" "$MONO_ARM64_SHA256")" -C "$T/share/wine/mono"
    group_end
else
    group_start "Gecko $GECKO_VERSION, Mono $MONO_VERSION"
    mkdir -p "$T/share/wine/gecko" "$T/share/wine/mono"
    tar -xJf "$(fetch "$GECKO_X86_URL" "$GECKO_X86_SHA256")" -C "$T/share/wine/gecko"
    tar -xJf "$(fetch "$GECKO_X86_64_URL" "$GECKO_X86_64_SHA256")" -C "$T/share/wine/gecko"
    tar -xJf "$(fetch "$MONO_URL" "$MONO_SHA256")" -C "$T/share/wine/mono"
    group_end
fi

# --- Sign ----------------------------------------------------------------------
# Developer ID with WMB_SIGN_IDENTITY set (CI's release builds), else ad hoc.
"$WMB_ROOT/build/sign.sh" "$T" "$VERSION"

# --- Checks --------------------------------------------------------------------
# Nothing may point into the toolchain or the build machine.
group_start "Checks"
bad=0
while read -r f; do
    # (A universal file, like MoltenVK, has a "<file> (architecture ...):"
    # header per architecture; those lines aren't references.)
    if otool -L "$f" 2>/dev/null | grep -v ':$' | awk '{print $1}' | grep -E "^($TC|/opt/|/usr/local/|/Users/)"; then
        warn "$f links outside the build"; bad=1
    fi
    if rpaths "$f" | grep -E '^/'; then
        warn "$f has an absolute run path"; bad=1
    fi
done < <(find "$T/bin" "$T/lib" -path "$T/lib/GStreamer.framework" -prune -o -type f -print | while read -r f; do is_macho "$f" && echo "$f"; done)
[[ $bad -eq 0 ]] || die "the build references files outside itself"

# Wine's own files may weak-import from libSystem only what Wine checks for
# at run time (the same list as Gcenx's 11.21). Anything else is a function
# newer than the minimum macOS that configure detected anyway (see
# NEWER_THAN_TARGET in compile.sh): on an older macOS it's NULL.
# __ulock_wait2: macfixes' msync, behind __builtin_available(macOS 11.0).
WEAK_OK='^_(__ulock_wait2|os_sync_wait_on_address|os_sync_wait_on_address_with_timeout|os_sync_wake_by_address_any|pthread_cpu_number_np|_availability_version_check)$'
while read -r f; do
    dyld_info -imports "$f" | grep 'weak-import.*(from libSystem)' |
        grep -o -E '_[A-Za-z0-9_$]+ \[weak-import\]' | awk '{print $1}' |
        grep -v -E "$WEAK_OK" | sed "s|^|${f#"$T/"}: unguarded weak import |" ||
        true    # (grep finding nothing is the good case)
done < <(wine_machos) > "$W/weak-imports.txt"
if [[ -s "$W/weak-imports.txt" ]]; then
    cat "$W/weak-imports.txt"
    die "Wine uses functions newer than macOS $DEPLOYMENT_TARGET (add them to NEWER_THAN_TARGET in compile.sh)"
fi

# The bundled MacPorts libraries are built against the $DEPLOYMENT_TARGET SDK
# (PORTS_SDK in the toolchain), so they shouldn't weak-import anything from
# libSystem but clang's own availability check. (With a newer SDK, libidn2
# weak-imported macOS 15.4's strchrnul.) MoltenVK and GStreamer are
# upstream's prebuilt binaries and aren't checked.
LIB_WEAK_OK='^__availability_version_check$'
while read -r f; do
    dyld_info -imports "$f" | grep 'weak-import.*(from libSystem)' |
        grep -o -E '_[A-Za-z0-9_$]+ \[weak-import\]' | awk '{print $1}' |
        grep -v -E "$LIB_WEAK_OK" | sed "s|^|${f#"$T/"}: unguarded weak import |" ||
        true
done < <(find "$T/lib" -maxdepth 1 -type f -name '*.dylib' ! -name 'libMoltenVK.dylib') > "$W/lib-weak-imports.txt"
if [[ -s "$W/lib-weak-imports.txt" ]]; then
    cat "$W/lib-weak-imports.txt"
    die "bundled libraries use functions newer than macOS $DEPLOYMENT_TARGET (was the toolchain built against PORTS_SDK?)"
fi
group_end

log "Release tree at $T"
