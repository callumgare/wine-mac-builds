#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
#
# components.sh <flavour> <version>: build the components the flavour bundles
# on this platform at this version (BUNDLE_<arch>_<version> in the flavour
# file; components/README.md) and install them into the build's tree. Runs
# after compile.sh, before package.sh. Without a list it does nothing.
#
# For each component, work/<build id>/components/<name>/ gets:
#   component.json   what BUILD-INFO.json says about it (manifest.py)
#   licenses/        the licence texts of what went into its files: its
#                    own at the top, a folder for each part with its own
#   <name>-<version>-src.tar.xz
#                    its source as built from, before our patches (the
#                    -sources asset; the patches are in the recipe)
#
# The source is fetched into the downloads cache, copied, patched at fuzz 0
# and built with the toolchain, in a path without the build number and with
# that path mapped out of the output, so builds are reproducible.

source "$(dirname "$0")/lib.sh"

[[ $# -eq 2 ]] || die "usage: components.sh <flavour> <version>"
FLAVOUR="$1"; VERSION="$2"
load_build_inputs "$FLAVOUR" "$VERSION"
[[ ${#BUNDLE[@]} -gt 0 ]] || exit 0
load_toolchain "$TOOLCHAIN"
[[ -f "$TC/.complete" ]] || die "toolchain $TOOLCHAIN isn't installed at $TC; run: ./wmb toolchain $TOOLCHAIN"

W="$WMB_WORK_DIR/$BUILD_ID"
INSTALL="$W/install"
[[ -d "$INSTALL/lib/wine" ]] || die "no Wine install in $INSTALL; run compile.sh first"
CW="$WMB_WORK_DIR/components/$SRC_NAME"   # without the build number, as Wine's source
export PATH="$TC/bin:$(clean_path):$TC/libexec/llvm-mingw/bin"
export ZERO_AR_DATE=1
export TMPDIR="/tmp/wmb-$SRC_NAME-components"
rm -rf "$TMPDIR"; mkdir -p "$TMPDIR"
unset CPATH LIBRARY_PATH DYLD_LIBRARY_PATH DYLD_FALLBACK_LIBRARY_PATH CFLAGS CXXFLAGS LDFLAGS
rm -rf "$W/components"; mkdir -p "$W/components"

# fetch_component <name> <version> <dest>: the pinned source, with our
# patches applied, in <dest>; the unpatched source archive in $out.
fetch_component() {
    local name="$1" version="$2" dest="$3" p
    log "$name $version: source ($COMPONENT_GIT_URL at ${COMPONENT_GIT_COMMIT:0:12})"
    git_checkout "$COMPONENT_GIT_URL" "$COMPONENT_GIT_COMMIT" "$CACHE" ${COMPONENT_SUBMODULES[@]+"${COMPONENT_SUBMODULES[@]}"}
    rm -rf "$dest"; mkdir -p "$dest"
    rsync -a --exclude .git "$CACHE/" "$dest/"
    # The source as fetched, for the -sources asset: the same bytes from the
    # same pins (deterministic_tar: sorted, fixed owners and times).
    deterministic_tar "$(dirname "$dest")" "$(basename "$dest")" "$out/$name-$version-src.tar.xz" "$COMPONENT_EPOCH"
    while IFS= read -r p; do
        [[ -n "$p" ]] || continue
        log "$name: applying $p"
        patch -d "$dest" -p1 -F0 -N --no-backup-if-mismatch -s < "$WMB_ROOT/$p" ||
            die "$p doesn't apply to $name $version at fuzz 0"
    done < <(/usr/bin/python3 -I "$WMB_ROOT/build/components.py" patches "$name" "$version")
}

# used_submodules <ninja build dir> <target>...: the submodules (as paths
# under the source) whose files went into the targets: every object's
# headers from ninja's depfile log, and every source ninja compiled.
used_submodules() {
    local b="$1"; shift
    { ninja -C "$b" -t inputs "$@"; ninja -C "$b" -t deps; } 2>/dev/null |
        sed -E 's/^[[:space:]]+//' | sed "s|^$S/||" |
        grep -oE "^($(IFS='|'; echo "${COMPONENT_SUBMODULES[*]}"))/" | sort -u | sed 's|/$||'
}

# --- FEX ----------------------------------------------------------------------
# Its two Wine DLLs, as FEX's own wine_build CI job builds them: FEX's MinGW
# toolchain file with llvm-mingw, Release, no LTO, generic tuning.
# libwow64fex.dll (aarch64) runs 32-bit x86 programs, libarm64ecfex.dll
# (ARM64EC) x86_64 ones; Wine finds them in lib/wine/aarch64-windows (the
# bundled patch set's wine.inf names them).
build_fex() {
    local version="$1" t triple dll b
    S="$CW/fex-$version"
    fetch_component fex "$version" "$S"
    local map="/wmb/components/fex-$version"
    : > "$TMPDIR/fex-submodules"
    for t in wow64 arm64ec; do
        case $t in wow64) triple=aarch64-w64-mingw32; dll=wow64fex ;; arm64ec) triple=arm64ec-w64-mingw32; dll=arm64ecfex ;; esac
        b="$CW/fex-$version-build-$t"
        rm -rf "$b"
        log "fex: lib$dll.dll ($triple)"
        cmake -S "$S" -B "$b" -G Ninja -DCMAKE_BUILD_TYPE=Release \
            -DCMAKE_TOOLCHAIN_FILE=Data/CMake/toolchain_mingw.cmake -DMINGW_TRIPLE="$triple" \
            -DCMAKE_MAKE_PROGRAM="$TC/bin/ninja" \
            -DENABLE_LTO=False -DENABLE_ASSERTIONS=False -DENABLE_JEMALLOC_GLIBC_ALLOC=False \
            -DBUILD_TESTING=False -DTUNE_ARCH=generic -DTUNE_CPU=none -DRANGES_NATIVE=OFF \
            -DOVERRIDE_VERSION="FEX-$version" -DOVERRIDE_HASH="$COMPONENT_GIT_COMMIT" \
            -DCMAKE_C_FLAGS="-ffile-prefix-map=$S=$map -ffile-prefix-map=$b=$map/build" \
            -DCMAKE_CXX_FLAGS="-ffile-prefix-map=$S=$map -ffile-prefix-map=$b=$map/build" \
            > "$CW/fex-$version-cmake-$t.log" 2>&1 ||
            { tail -30 "$CW/fex-$version-cmake-$t.log" >&2; die "fex: cmake failed ($CW/fex-$version-cmake-$t.log)"; }
        ninja -C "$b" "$dll" > "$CW/fex-$version-ninja-$t.log" 2>&1 ||
            { tail -30 "$CW/fex-$version-ninja-$t.log" >&2; die "fex: build failed ($CW/fex-$version-ninja-$t.log)"; }
        install -m 644 "$b/Bin/lib$dll.dll" "$INSTALL/lib/wine/aarch64-windows/lib$dll.dll"
        echo "lib/wine/aarch64-windows/lib$dll.dll" >> "$out/files.txt"
        used_submodules "$b" "$dll" >> "$TMPDIR/fex-submodules"
        # Nothing of the build directory's path may be left in the DLL.
        ! grep -qF "$CW" "$b/Bin/lib$dll.dll" || die "fex: lib$dll.dll contains the build path $CW"
    done
    # Licences: FEX's own, and each submodule's whose files went in.
    mkdir -p "$out/licenses"
    cp "$S/LICENSE" "$out/licenses/LICENSE"
    local sub lic found
    for sub in $(sort -u "$TMPDIR/fex-submodules"); do
        found=0
        for lic in "$S/$sub"/{LICENSE,LICENSE.txt,LICENSE.md,LICENCE,COPYING,COPYING.txt,LICENSE_1_0.txt}; do
            [[ -f "$lic" ]] || continue
            mkdir -p "$out/licenses/$(basename "$sub")"
            cp "$lic" "$out/licenses/$(basename "$sub")/"
            found=1
        done
        [[ $found -eq 1 ]] || die "fex: no licence file in $sub, whose files are in FEX's DLLs"
    done
    sort -u "$TMPDIR/fex-submodules" > "$out/submodules-used.txt"
}

# --- Each component -----------------------------------------------------------
for entry in "${BUNDLE[@]}"; do
    name="${entry%%:*}"; version="${entry#*:}"
    [[ "$name" != "$entry" && -n "$version" ]] || die "BUNDLE entry '$entry' isn't <name>:<version>"
    pin="$WMB_ROOT/components/$name/$version.sh"
    [[ -f "$pin" ]] || die "no components/$name/$version.sh"
    group_start "Component: $name $version"
    unset COMPONENT_NAME COMPONENT_VERSION COMPONENT_LICENSE COMPONENT_HOMEPAGE \
        COMPONENT_GIT_URL COMPONENT_GIT_COMMIT COMPONENT_SUBMODULES COMPONENT_EPOCH
    # shellcheck source=/dev/null
    source "$pin"
    [[ "$COMPONENT_VERSION" == "$version" ]] || die "$pin says version $COMPONENT_VERSION"
    export COMPONENT_NAME COMPONENT_VERSION COMPONENT_LICENSE COMPONENT_HOMEPAGE COMPONENT_GIT_URL COMPONENT_GIT_COMMIT
    export CACHE="$WMB_CACHE_DIR/components/$name-$COMPONENT_GIT_COMMIT"
    export SUBS="${COMPONENT_SUBMODULES[*]-}"
    out="$W/components/$name"; mkdir -p "$out"; : > "$out/files.txt"
    case "$name" in
        fex) [[ $WMB_ARCH == arm64 ]] || die "fex is for arm64 builds"; build_fex "$version" ;;
        *) die "build/components.sh doesn't know how to build $name" ;;
    esac
    # What manifest.py puts in BUILD-INFO.json.
    /usr/bin/python3 -I - "$out" "$name" "$WMB_ROOT" <<'PY'
import json, os, pathlib, subprocess, sys
out, name, root = pathlib.Path(sys.argv[1]), sys.argv[2], sys.argv[3]
e = os.environ
subs = {}
cache = pathlib.Path(e["CACHE"])
for path in e.get("SUBS", "").split():
    subs[path] = subprocess.run(["git", "-C", str(cache), "rev-parse", f"HEAD:{path}"],
                                check=True, capture_output=True, text=True).stdout.strip()
used = (out / "submodules-used.txt").read_text().split() if (out / "submodules-used.txt").exists() else []
patches = json.loads(subprocess.run(["/usr/bin/python3", "-I", f"{root}/build/components.py", "json",
                                     name, e["COMPONENT_VERSION"]], check=True, capture_output=True, text=True).stdout)
json.dump({
    "name": e["COMPONENT_NAME"], "id": name, "version": e["COMPONENT_VERSION"],
    "license": e["COMPONENT_LICENSE"], "homepage": e["COMPONENT_HOMEPAGE"],
    "source": {"git": e["COMPONENT_GIT_URL"], "commit": e["COMPONENT_GIT_COMMIT"],
               "submodules": subs, "archive": f"{name}-{e['COMPONENT_VERSION']}-src.tar.xz"},
    "submodules_in_files": used,
    "files": (out / "files.txt").read_text().split(),
    "patches": patches,
}, open(out / "component.json", "w"), indent=2)
PY
    group_end
done
