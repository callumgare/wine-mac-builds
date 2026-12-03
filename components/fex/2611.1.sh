# shellcheck shell=bash disable=SC2034
# SPDX-License-Identifier: LGPL-2.1-or-later
# FEX 2611.1: the x86 and x86_64 emulator Wine loads on arm64 (its two DLLs,
# libwow64fex.dll for 32-bit programs and libarm64ecfex.dll for 64-bit
# ones). Built by build/components.sh.

COMPONENT_NAME="FEX"
COMPONENT_VERSION="2611.1"
COMPONENT_LICENSE="MIT"
COMPONENT_HOMEPAGE="https://fex-emu.com"
# GitHub's release tarballs leave out the submodules, so the source is the
# tag's commit and the submodules the build uses, at the commits it
# records (git checks each object's hash, so this pins them as a tarball's
# sha256 would).
COMPONENT_GIT_URL="https://github.com/FEX-Emu/FEX.git"
COMPONENT_GIT_COMMIT="4f9c1f1e36443d22d7655477e34f51b95b685bf1"   # FEX-2611.1
COMPONENT_SUBMODULES=(External/Vulkan-Headers External/drm-headers External/fmt
    External/range-v3 External/rpmalloc External/unordered_dense External/vixl
    External/xxhash Source/Common/cpp-optparse)
# The tag's commit time: SOURCE_DATE_EPOCH for its source archive.
COMPONENT_EPOCH=1794424438
