#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
#
# manifest.sh <flavour> <version>
#
# Writes BUILD-INFO.json, LICENSES/ and README.md into the release tree, and
# out/<build id>.build-info.json and out/<build id>.spdx.json.

source "$(dirname "$0")/lib.sh"

[[ $# -eq 2 ]] || die "usage: manifest.sh <flavour> <version>"
FLAVOUR="$1"; VERSION="$2"
load_build_inputs "$FLAVOUR" "$VERSION"
load_toolchain "$TOOLCHAIN"
export PATH; PATH="$(clean_path)"

export W="$WMB_WORK_DIR/$BUILD_ID"
export T="$W/pkg/$BUILD_ID"
export BUILD_SRC   # the compiled source tree (load_build_inputs)
export WMB_ROOT WMB_OUT_DIR TC BUILD_ID BUILD_NAME FLAVOUR FLAVOUR_DESCRIPTION BUILD_NUMBER TOOLCHAIN \
    DEPLOYMENT_TARGET WINE_VERSION WINE_URL WINE_SHA256 WINE_SIGNING_KEY WINE_RELEASE_EPOCH \
    GECKO_VERSION GECKO_X86_URL GECKO_X86_SHA256 GECKO_X86_64_URL GECKO_X86_64_SHA256 \
    MONO_VERSION MONO_URL MONO_SHA256 \
    WMB_CACHE_DIR GECKO_SRC_URL GECKO_SRC_SHA256 MONO_SRC_URL MONO_SRC_SHA256 \
    MOLTENVK_VERSION MOLTENVK_URL MOLTENVK_SHA256 GSTREAMER_VERSION GSTREAMER_URL GSTREAMER_SHA256 \
    GSTREAMER_SRC_BUNDLE_URL GSTREAMER_SRC_BUNDLE_SHA256 GSTREAMER_SRC_CERBERO_URL GSTREAMER_SRC_CERBERO_SHA256 \
    GSTREAMER_SRC_MODULES_URL GSTREAMER_SRC_MODULES_SHA256 \
    GSTREAMER_SRC_FREI0R_URL GSTREAMER_SRC_FREI0R_SHA256 GSTREAMER_SRC_DVDNAV_URL GSTREAMER_SRC_DVDNAV_SHA256 \
    GSTREAMER_SRC_DVDREAD_URL GSTREAMER_SRC_DVDREAD_SHA256 GSTREAMER_SRC_SVTJPEGXS_URL GSTREAMER_SRC_SVTJPEGXS_SHA256 \
    MACPORTS_PORTS_REPO MACPORTS_PORTS_COMMIT GCENX_PORTS_REPO GCENX_PORTS_COMMIT \
    TOOLCHAIN_ARCHIVE_REPO TOOLCHAIN_SOURCES_SHA256
# (bash can't export arrays.)
export GCENX_PORTS_USED_LIST="${GCENX_PORTS_USED[*]}"
export MACPORTS_PORT_PATCHES_LIST="${MACPORTS_PORT_PATCHES[*]+${MACPORTS_PORT_PATCHES[*]}}"
# A string copy: bash can't export an array, and assigning to PATCHES itself
# only replaced its first element, so the list never reached manifest.py.
export PATCH_LIST="${PATCHES[*]}"
export PATCH_BASE PATCH_SETS_LIST="${PATCH_SETS[*]}"
WMB_SIGN_TEAM="$(sign_team)"; export WMB_SIGN_TEAM
export WMB_REPO_URL="${WMB_REPO_URL:-$(git -C "$WMB_ROOT" remote get-url origin 2>/dev/null | sed 's|\.git$||; s|^git@github.com:|https://github.com/|' || true)}"

group_start "Manifest"
/usr/bin/python3 -I "$WMB_ROOT/build/manifest.py"
/usr/bin/python3 -I "$WMB_ROOT/build/sources.py"
group_end
