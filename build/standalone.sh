#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
#
# standalone.sh <component> <version>   e.g. standalone.sh cabextract 1.12
#
# Builds a standalone component (components/README.md): one program built
# from its pinned upstream source and published on its own, not inside a
# Wine build. For the platform WMB_ARCH says (x86_64 unless arm64), which
# the component's STANDALONE_PLATFORMS must list. Writes to WMB_OUT_DIR,
# with BUILD_ID <component>-<version>-build<N>-macos-<arch> (N from
# WMB_BUILD_NUMBER, 0 for a local build, as Wine builds):
#
#   <build ID>.tar.xz           <build ID>/bin/<program>, the licence texts in
#                               share/licenses/<component>/, BUILD-INFO.json
#   <build ID>-sources.tar.xz   the upstream tarball as published, our
#                               patches to it, and the scripts that built it
#   <build ID>.build-info.json  what went into the build
#   <build ID>.spdx.json        the SBOM
#   <build ID>.SHA256SUMS       the four above
#   <build ID>.notary.json      Apple's verdict (Developer ID builds only)
#
# Compiled with Xcode's clang and SDK (as Wine is), thin for the one arch,
# at the minimum macOS of the toolchain the component names for it
# (STANDALONE_TOOLCHAIN[_ARM64]: the Wine builds' own), and linked against
# nothing outside /usr/lib and /System. The checks below stop the build
# otherwise. Upstream's test suite runs on the built program. Signing and
# notarization are as for a Wine build (lib.sh's sign_identity): a
# Developer ID with the hardened runtime and a timestamp when
# WMB_SIGN_IDENTITY is set, ad hoc otherwise; with a Developer ID it needs
# the login keychain (the user's GUI session).

source "$(dirname "$0")/lib.sh"

[[ $# -eq 2 ]] || die "usage: standalone.sh <component> <version>"
NAME="$1"; VERSION="$2"
pin="$WMB_ROOT/components/$NAME/$VERSION.sh"
[[ -f $pin ]] || die "no $pin"
# shellcheck source=/dev/null
source "$pin"
[[ -n ${STANDALONE_PLATFORMS+x} ]] || die "$NAME $VERSION isn't a standalone component (no STANDALONE_PLATFORMS in $pin)"
: "${COMPONENT_URL:?}" "${COMPONENT_SHA256:?}" "${COMPONENT_EPOCH:?}" "${STANDALONE_PROGRAMS:?}"

WMB_ARCH="${WMB_ARCH:-x86_64}"
[[ " ${STANDALONE_PLATFORMS[*]} " == *" $WMB_ARCH "* ]] ||
    die "$NAME $VERSION isn't built for $WMB_ARCH (STANDALONE_PLATFORMS: ${STANDALONE_PLATFORMS[*]})"
if [[ $WMB_ARCH == arm64 ]]; then TOOLCHAIN="$STANDALONE_TOOLCHAIN_ARM64"; else TOOLCHAIN="$STANDALONE_TOOLCHAIN"; fi
# Only the definition: its DEPLOYMENT_TARGET and Xcode build.
# shellcheck source=/dev/null
source "$WMB_ROOT/toolchains/$TOOLCHAIN.sh"
[[ ${TOOLCHAIN_ARCH:-x86_64} == "$WMB_ARCH" ]] || die "toolchain $TOOLCHAIN is for ${TOOLCHAIN_ARCH:-x86_64}, not $WMB_ARCH"
# A component may set a lower minimum than the toolchain's for a platform
# (STANDALONE_MIN_MACOS_<arch>): arm64 Wine needs macOS 27 for its loader,
# but a plain program runs on any macOS for Apple silicon (11.0). The
# weak-import check below holds it to that minimum.
mvar="STANDALONE_MIN_MACOS_$WMB_ARCH"
if [[ -n ${!mvar:-} ]]; then
    [[ "$(ver_num "${!mvar}")" -le "$(ver_num "$DEPLOYMENT_TARGET")" ]] ||
        die "$mvar (${!mvar}) is above toolchain $TOOLCHAIN's $DEPLOYMENT_TARGET"
    DEPLOYMENT_TARGET="${!mvar}"
fi

BUILD_NUMBER="${WMB_BUILD_NUMBER:-0}"
[[ "$BUILD_NUMBER" =~ ^(0|[1-9][0-9]*)$ ]] || die "WMB_BUILD_NUMBER='$BUILD_NUMBER' isn't a number"
BUILD_NAME="$NAME-$VERSION-build$BUILD_NUMBER"
BUILD_ID="$BUILD_NAME-macos-$WMB_ARCH"
W="$WMB_WORK_DIR/$BUILD_ID"
SRC="$W/src/$NAME-$VERSION"
PKG="$W/pkg"
T="$PKG/$BUILD_ID"
S="$PKG/$BUILD_ID-sources"

# A Developer ID build signs and notarizes with the login keychain, which
# only the user's GUI session has (from SSH, or a shell another app started,
# codesign fails: errSecInternalComponent): run there, as a one-off
# LaunchAgent (gui_job), as host builds do. The repo, WMB_WORK_DIR and
# WMB_OUT_DIR must then be on the internal disk.
if [[ "$(sign_identity)" != - && -z ${WMB_STANDALONE_IN_GUI:-} ]]; then
    log "$BUILD_ID: running in $(id -un)'s GUI session (Developer ID signing needs its keychain)"
    mkdir -p "$WMB_WORK_DIR" "$WMB_OUT_DIR"
    {
        printf 'export PATH=%q\n' "$PATH"
        export -p | grep -E '^declare -x WMB_' || true
        printf 'export WMB_WORK_DIR=%q WMB_OUT_DIR=%q WMB_CACHE_DIR=%q WMB_STANDALONE_IN_GUI=1\n' \
            "$(cd "$WMB_WORK_DIR" && pwd)" "$(cd "$WMB_OUT_DIR" && pwd)" "$WMB_CACHE_DIR"
        printf 'exec %q %q %q\n' "$WMB_ROOT/build/standalone.sh" "$NAME" "$VERSION"
    } | gui_job "${WMB_GUI_JOB_DIR:-$HOME/Library/Caches/wmb-standalone}" standalone 3600
    exit
fi
export PATH; PATH="$(clean_path)"

xcode_build="$(xcodebuild -version | sed -n 's/^Build version //p')"
if [[ $xcode_build != "$XCODE_BUILD" ]]; then
    [[ $BUILD_NUMBER == 0 ]] || die "Xcode build $xcode_build isn't toolchain $TOOLCHAIN's $XCODE_BUILD"
    warn "Xcode build $xcode_build isn't toolchain $TOOLCHAIN's $XCODE_BUILD (a local build0, so carrying on)"
fi
check_signing
identity="$(sign_identity)"
log "$BUILD_ID: $NAME $VERSION for macos-$WMB_ARCH, macOS $DEPLOYMENT_TARGET or later"

# --- Source -------------------------------------------------------------------
group_start "Source"
tarball="$(fetch "$COMPONENT_URL" "$COMPONENT_SHA256")"
rm -rf "$W"; mkdir -p "$W/src" "$PKG"
tar -xzf "$tarball" -C "$W/src"
[[ -d $SRC ]] || die "$(basename "$tarball") doesn't unpack to $NAME-$VERSION/"
patches=()
while IFS= read -r p; do [[ -n $p ]] && patches+=("$p"); done < <(/usr/bin/python3 -I "$WMB_ROOT/build/components.py" patches "$NAME" "$VERSION")
for p in ${patches[@]+"${patches[@]}"}; do
    log "Applying $p"
    patch -d "$SRC" -p1 -F0 -N --no-backup-if-mismatch < "$WMB_ROOT/$p" || die "$p doesn't apply"
done
group_end

# --- Compile and test ---------------------------------------------------------
group_start "Compile"
export MACOSX_DEPLOYMENT_TARGET="$DEPLOYMENT_TARGET"
SDKROOT="$(xcrun --show-sdk-path)"; export SDKROOT
export ZERO_AR_DATE=1 SOURCE_DATE_EPOCH="$COMPONENT_EPOCH"
CC="/usr/bin/clang -arch $WMB_ARCH"
CFLAGS="-O2 -ffile-prefix-map=$SRC=/src/$NAME-$VERSION"
(
    cd "$SRC"
    ./configure --disable-dependency-tracking --prefix=/usr/local CC="$CC" CFLAGS="$CFLAGS"
    make -j"$(sysctl -n hw.ncpu)"
) || die "couldn't build $NAME"
group_end

group_start "Test (upstream's test suite)"
# x86_64 programs run under Rosetta on Apple silicon.
[[ $WMB_ARCH == x86_64 && "$(uname -m)" != x86_64 ]] && check_oahd
(cd "$SRC" && make check) || { cat "$SRC"/test/*.log 2>/dev/null | tail -50 >&2; die "$NAME's tests failed"; }
group_end

# --- Package and check ----------------------------------------------------------
group_start "Package"
mkdir -p "$T/bin" "$T/share/licenses/$NAME"
for prog in "${STANDALONE_PROGRAMS[@]}"; do
    cp "$SRC/$prog" "$T/bin/$prog"
    chmod 755 "$T/bin/$prog"
done
cp "$SRC/COPYING" "$T/share/licenses/$NAME/COPYING"
if [[ $NAME == cabextract ]]; then
    # libmspack's licence, which the source refers to but doesn't include.
    cp "$WMB_ROOT/LICENSE" "$T/share/licenses/$NAME/COPYING.LIB"
fi
chmod 644 "$T/share/licenses/$NAME"/*

want_minos="$DEPLOYMENT_TARGET"
for prog in "${STANDALONE_PROGRAMS[@]}"; do
    f="$T/bin/$prog"
    archs="$(lipo -archs "$f")"
    [[ $archs == "$WMB_ARCH" ]] || die "bin/$prog is for '$archs', not $WMB_ARCH alone"
    minos="$(otool -l "$f" | awk '/LC_BUILD_VERSION/ { b = 1 } b && $1 == "minos" { print $2; exit }')"
    [[ $minos == "$want_minos" || $minos == "$want_minos.0" ]] ||
        die "bin/$prog: minos ${minos:-none}, not $want_minos"
    bad="$(otool -L "$f" | tail -n +2 | awk '{ print $1 }' | grep -vE '^(/usr/lib/|/System/Library/)' || true)"
    [[ -z $bad ]] || die "bin/$prog links outside the system: $bad"
    # A function newer than the minimum macOS is weakly imported (and
    # missing there): none may be.
    weak="$(nm -m "$f" | grep -E '\(undefined\).* weak ' || true)"
    [[ -z $weak ]] || die "bin/$prog weakly imports (newer than macOS $want_minos?): $weak"
    log "bin/$prog: $archs, minos $minos; links $(otool -L "$f" | tail -n +2 | awk '{ print $1 }' | tr '\n' ' ')"
done
group_end

group_start "Sign"
for prog in "${STANDALONE_PROGRAMS[@]}"; do
    args=(--force --sign "$identity" --identifier "au.gare.callum.$prog")
    [[ $identity == - ]] || args+=(--options runtime --timestamp)
    for try in 1 2 3 4 5; do
        codesign "${args[@]}" "$T/bin/$prog" && break
        [[ $identity != - && $try -lt 5 ]] || die "couldn't sign bin/$prog"
        sleep $((try * 5))
    done
    codesign --verify --strict "$T/bin/$prog" || die "bin/$prog doesn't verify"
    "$T/bin/$prog" --version || die "bin/$prog --version failed"
done
log "signed as $identity"
group_end

# --- Sources ----------------------------------------------------------------
mkdir -p "$S/recipe/components/$NAME" "$S/recipe/build" "$S/recipe/toolchains"
cp "$tarball" "$S/"
for p in ${patches[@]+"${patches[@]}"}; do mkdir -p "$S/$(dirname "$p")"; cp "$WMB_ROOT/$p" "$S/$p"; done
cp "$pin" "$S/recipe/components/$NAME/"
cp "$WMB_ROOT/build/standalone.sh" "$WMB_ROOT/build/lib.sh" "$WMB_ROOT/build/components.py" "$S/recipe/build/"
cp "$WMB_ROOT/toolchains/$TOOLCHAIN.sh" "$S/recipe/toolchains/"
cat > "$S/README.md" <<EOF
# $BUILD_ID: corresponding source

- \`$(basename "$tarball")\`: $NAME $VERSION's source as upstream publishes it,
  $COMPONENT_URL (sha256 $COMPONENT_SHA256).
$( [[ ${#patches[@]} -eq 0 ]] && echo "- No patches: the build is of that source unchanged." || echo "- \`components/$NAME/patches/\`: our changes to it, applied in order." )
- \`recipe/\`: the scripts that built it, from wine-mac-builds at the commit
  BUILD-INFO.json names: \`build/standalone.sh $NAME $VERSION\` with
  WMB_ARCH=$WMB_ARCH.
EOF

# --- BUILD-INFO.json and the SBOM ----------------------------------------------
group_start "Manifest"
commit="$(git -C "$WMB_ROOT" rev-parse HEAD 2>/dev/null || true)"
dirty=false
[[ -z "$(git -C "$WMB_ROOT" status --porcelain -- components build toolchains 2>/dev/null)" ]] || dirty=true
[[ $BUILD_NUMBER == 0 || $dirty == false ]] || die "uncommitted changes in the recipe; a numbered build is built from a commit"
repo_url="${WMB_REPO_URL:-$(git -C "$WMB_ROOT" remote get-url origin 2>/dev/null | sed 's|\.git$||; s|^git@github.com:|https://github.com/|' || true)}"
patches_json="$(/usr/bin/python3 -I "$WMB_ROOT/build/components.py" json "$NAME" "$VERSION")"
progs_json="$(for prog in "${STANDALONE_PROGRAMS[@]}"; do
    printf '%s\t%s\t%s\n' "bin/$prog" "$(sha256_of "$T/bin/$prog")" "$(stat -f %z "$T/bin/$prog")"; done)"
mkdir -p "$WMB_OUT_DIR"
/usr/bin/python3 -I - "$T/BUILD-INFO.json" "$WMB_OUT_DIR/$BUILD_ID.spdx.json" <<PY
import json, sys
info_path, spdx_path = sys.argv[1:]
progs = [dict(zip(("path", "sha256", "size"), l.split("\t"))) for l in """$progs_json""".splitlines() if l]
for p in progs:
    p["size"] = int(p["size"])
info = {
    "schema_version": 1,
    "kind": "standalone component",
    "build_id": "$BUILD_ID",
    "build_name": "$BUILD_NAME",
    "build_number": $BUILD_NUMBER,
    "platform": "macos-$WMB_ARCH",
    "minimum_macos": "$DEPLOYMENT_TARGET",
    "component": {
        "name": "$COMPONENT_NAME",
        "version": "$COMPONENT_VERSION",
        "license": "$COMPONENT_LICENSE",
        "homepage": "$COMPONENT_HOMEPAGE",
        "source": {"url": "$COMPONENT_URL", "sha256": "$COMPONENT_SHA256"},
        "patches": json.loads('''$patches_json'''),
    },
    "programs": progs,
    "signing": {"identity": "developer-id" if "$identity" != "-" else "ad-hoc",
                "team": "$(sign_team)" or None},
    "recipe": {"repository": "$repo_url" or None, "commit": "$commit" or None,
               "uncommitted_changes": $( [[ $dirty == true ]] && echo True || echo False )},
    "toolchain": {"id": "$TOOLCHAIN", "used_for": "minimum macOS and Xcode build only"},
    "environment": {
        "lane": "${WMB_LANE:-local}",
        "macos": "$(sw_vers -productVersion) ($(sw_vers -buildVersion))",
        "xcode": "$(xcodebuild -version | tr '\n' ' ' | sed 's/ *$//')",
        "sdk": "$(xcrun --show-sdk-version)",
        "cc": "$(/usr/bin/clang --version | head -1)",
        # No CI run here, as in a Wine build's BUILD-INFO: the run is in the
        # registry's annotations and the provenance attestation.
    },
}
open(info_path, "w").write(json.dumps(info, indent=2) + "\n")
lic = "$COMPONENT_LICENSE"
spdx = {
    "spdxVersion": "SPDX-2.3",
    "dataLicense": "CC0-1.0",
    "SPDXID": "SPDXRef-DOCUMENT",
    "name": "$BUILD_ID",
    "documentNamespace": ("$repo_url" or "https://github.com/callumgare/wine-mac-builds") + "/spdx/$BUILD_ID",
    "creationInfo": {"created": "$(date -u -r "$COMPONENT_EPOCH" +%Y-%m-%dT%H:%M:%SZ)",
                     "creators": ["Tool: wine-mac-builds build/standalone.sh"]},
    "packages": [{
        "SPDXID": "SPDXRef-$NAME",
        "name": "$COMPONENT_NAME",
        "versionInfo": "$COMPONENT_VERSION",
        "downloadLocation": "$COMPONENT_URL",
        "homepage": "$COMPONENT_HOMEPAGE",
        "checksums": [{"algorithm": "SHA256", "checksumValue": "$COMPONENT_SHA256"}],
        "licenseConcluded": "NOASSERTION",
        "licenseDeclared": lic,
        "copyrightText": "NOASSERTION",
        "filesAnalyzed": False,
        "comment": "Includes its own copy of libmspack (mspack/, LGPL-2.1)." if "$NAME" == "cabextract" else None,
    }],
    "relationships": [{"spdxElementId": "SPDXRef-DOCUMENT", "relationshipType": "DESCRIBES",
                       "relatedSpdxElement": "SPDXRef-$NAME"}],
}
spdx["packages"] = [{k: v for k, v in p.items() if v is not None} for p in spdx["packages"]]
open(spdx_path, "w").write(json.dumps(spdx, indent=2) + "\n")
PY
cp "$T/BUILD-INFO.json" "$WMB_OUT_DIR/$BUILD_ID.build-info.json"
group_end

# --- Archives -----------------------------------------------------------------
group_start "Archive"
rm -f "$WMB_OUT_DIR/$BUILD_ID".tar.xz "$WMB_OUT_DIR/$BUILD_ID"-sources.tar.xz "$WMB_OUT_DIR/$BUILD_ID".notary.json
deterministic_tar "$PKG" "$BUILD_ID" "$WMB_OUT_DIR/$BUILD_ID.tar.xz" "$COMPONENT_EPOCH"
deterministic_tar "$PKG" "$BUILD_ID-sources" "$WMB_OUT_DIR/$BUILD_ID-sources.tar.xz" "$COMPONENT_EPOCH"
(
    cd "$WMB_OUT_DIR"
    shasum -a 256 "$BUILD_ID.tar.xz" "$BUILD_ID-sources.tar.xz" "$BUILD_ID.build-info.json" "$BUILD_ID.spdx.json" \
        > "$BUILD_ID.SHA256SUMS"
    cat "$BUILD_ID.SHA256SUMS"
)
group_end

if [[ $identity != - ]]; then
    "$WMB_ROOT/build/notarize.sh" "$WMB_OUT_DIR/$BUILD_ID.tar.xz"
else
    log "signed ad hoc: not notarized"
fi
ls -l "$WMB_OUT_DIR/$BUILD_ID"*
log "done: $WMB_OUT_DIR/$BUILD_ID.tar.xz"
