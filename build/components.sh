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
INSTALL="$W/install/opt/wmb/wine"   # compile.sh: --prefix /opt/wmb/wine, DESTDIR install
[[ -d "$INSTALL/lib/wine" ]] || die "no Wine install in $INSTALL; run compile.sh first"
# Components link their PE files in MinGW mode, where lld writes the build
# time into each one's header and debug directory: -Brepro (handed to
# lld-link) makes it a hash of the output instead, as for Wine's own (which
# compile.sh links in MSVC mode).
PE_REPRO="-Wl,-Xlink=-Brepro"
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
            -DCMAKE_SHARED_LINKER_FLAGS="$PE_REPRO" \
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

# --- DXMT ---------------------------------------------------------------------
# As DXMT's own release jobs build it for arm64, against this build's Wine
# tree (its import libraries, winebuild, ntdll.so and winemac.so), with
# llvm-mingw and the toolchain's LLVM for DXMT: one meson build for the
# ARM64X DLLs, which also builds the Unix half, winemetal.so, natively;
# one for the i386 DLLs (DXMT's CI uses GCC for those; llvm-mingw builds
# them too). Installed into lib/dxmt/, which Wine loads only when
# WINEDLLPATH_DXMT names it (macfixes' winemetal-stub and the placeholder
# DLLs let it load from there).
build_dxmt() {
    local version="$1" t b cross native prefix fam marm nv
    local llvm="$TC/libexec/llvm-dxmt"
    [[ $WMB_ARCH == arm64 ]] || die "dxmt is built for arm64 builds only (x86_64 builds: not yet)"
    [[ -f "$llvm/lib/libLLVMCore.a" ]] || die "dxmt: toolchain $TOOLCHAIN has no LLVM for DXMT ($llvm)"
    xcrun --find metal >/dev/null 2>&1 && xcrun metal --version >/dev/null 2>&1 ||
        die "dxmt: Xcode's Metal Toolchain isn't installed (xcodebuild -downloadComponent MetalToolchain)"
    S="$CW/dxmt-$version"
    fetch_component dxmt "$version" "$S"
    local map="/wmb/components/dxmt-$version"
    local dest="$INSTALL/lib/dxmt"
    rm -rf "$dest"
    export MACOSX_DEPLOYMENT_TARGET="$DEPLOYMENT_TARGET"
    # The Mac side: Xcode's clang, as for Wine's own Unix side. No
    # objc_msgSend selector stubs: winemetal_unix.c also calls objc_msgSend
    # directly, so ld gives the symbol two GOT slots and picks one for the
    # stubs at random, and winemetal.so came out different from build to
    # build (one word in each stub). Without them there's one slot.
    native="$TMPDIR/dxmt-native.txt"
    cat > "$native" <<EOF
[binaries]
c = '/usr/bin/clang'
cpp = '/usr/bin/clang++'
objc = '/usr/bin/clang'
strip = '/usr/bin/strip'

[built-in options]
c_args = ['-ffile-prefix-map=$S=$map', '-fno-objc-msgsend-selector-stubs']
cpp_args = ['-ffile-prefix-map=$S=$map', '-fno-objc-msgsend-selector-stubs']
objc_args = ['-ffile-prefix-map=$S=$map', '-fno-objc-msgsend-selector-stubs']
EOF
    for t in arm64x i386; do
        case $t in
            arm64x) prefix=arm64ec-w64-mingw32; fam=aarch64; marm="'-marm64x', "; nv=true ;;
            # No NVAPI or NGX in 32-bit: games use them from 64-bit only
            # (the placeholders are nvapi64.dll and nvngx.dll), and clang
            # refuses nvapi.cpp's lambda as a stdcall MONITORENUMPROC.
            i386) prefix=i686-w64-mingw32; fam=x86; marm=""; nv=false ;;
        esac
        b="$CW/dxmt-$version-build-$t"
        rm -rf "$b"
        cross="$TMPDIR/dxmt-$t.txt"
        cat > "$cross" <<EOF
[binaries]
c = '$prefix-clang'
cpp = '$prefix-clang++'
ar = '$prefix-ar'
strip = '$prefix-strip'
windres = '$prefix-windres'

[properties]
needs_exe_wrapper = true

[built-in options]
c_args = [$marm'-ffile-prefix-map=$S=$map', '-ffile-prefix-map=$b=$map/build']
cpp_args = [$marm'-ffile-prefix-map=$S=$map', '-ffile-prefix-map=$b=$map/build']
c_link_args = [$marm'$PE_REPRO']
cpp_link_args = [$marm'$PE_REPRO']

[host_machine]
system = 'windows'
cpu_family = '$fam'
cpu = '$fam'
endian = 'little'
EOF
        log "dxmt: $t"
        meson setup --cross-file "$cross" --native-file "$native" \
            -Dwine_build_path="$BUILD_SRC" -Dnative_llvm_path="$llvm" \
            -Denable_nvapi=$nv -Denable_nvngx=$nv \
            --buildtype release --prefix "$dest" "$b" "$S" \
            > "$CW/dxmt-$version-setup-$t.log" 2>&1 ||
            { tail -30 "$CW/dxmt-$version-setup-$t.log" >&2; die "dxmt: meson setup failed ($CW/dxmt-$version-setup-$t.log)"; }
        # Stripped: DXMT's release build has DWARF in its DLLs, and the
        # build ships PE files without debug sections (no PDBs for
        # components: nothing of them goes in the -debug asset).
        { meson compile -C "$b" && meson install -C "$b" --no-rebuild --strip; } > "$CW/dxmt-$version-build-$t.log" 2>&1 ||
            { tail -30 "$CW/dxmt-$version-build-$t.log" >&2; die "dxmt: build failed ($CW/dxmt-$version-build-$t.log)"; }
    done
    # Import libraries aren't shipped (Wine's aren't either).
    find "$dest" -name '*.a' -delete
    (cd "$INSTALL" && find lib/dxmt -type f | sort) >> "$out/files.txt"
    ! grep -rqF "$CW" "$dest" || die "dxmt: lib/dxmt contains the build path $CW"
    # Licences: DXMT's own, nvapi's (nvapi64.dll is built from its headers),
    # and LLVM's, which winemetal.so links.
    mkdir -p "$out/licenses/nvapi" "$out/licenses/LLVM"
    cp "$S/LICENSE" "$S/COPYING.LIB" "$out/licenses/"
    cp "$S/external/nvapi/License.txt" "$out/licenses/nvapi/" 2>/dev/null ||
        cp "$S"/external/nvapi/LICENSE* "$out/licenses/nvapi/" ||
        die "dxmt: no licence file in external/nvapi"
    cp "$llvm/LICENSE.TXT" "$out/licenses/LLVM/" || die "dxmt: the toolchain's LLVM for DXMT has no LICENSE.TXT"
    echo "external/nvapi" > "$out/submodules-used.txt"
    # The Metal compiler turns DXMT's .metal files into the bytes in its
    # DLLs: record which (Xcode's Metal Toolchain, outside the toolchain).
    xcrun metal --version 2>&1 | head -1 > "$out/tools.txt"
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
        dxmt) build_dxmt "$version" ;;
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
    "tools": (out / "tools.txt").read_text().splitlines() if (out / "tools.txt").exists() else [],
    "patches": patches,
}, open(out / "component.json", "w"), indent=2)
PY
    group_end
done
