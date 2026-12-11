# shellcheck shell=bash disable=SC2034
# SPDX-License-Identifier: LGPL-2.1-or-later
# cabextract 1.12: unpacks Microsoft cabinet (.cab) files, as winetricks
# does with Microsoft's redistributables. A standalone component: built and
# published on its own, not bundled with Wine (components/README.md,
# "Standalone components"), by build/standalone.sh. It has no
# dependencies: libmspack, the library that reads cabinets, is part of its
# source (mspack/).
#
# Upstream's tarball, pinned by sha256 (the same hash Homebrew's formula
# pins).

COMPONENT_NAME="cabextract"
COMPONENT_VERSION="1.12"
# src/*.c: GPL version 2 or later; COPYING is the GPL's version 3 text.
# mspack/: LGPL version 2.1.
COMPONENT_LICENSE="GPL-2.0-or-later AND LGPL-2.1-only"
COMPONENT_HOMEPAGE="https://www.cabextract.org.uk/"
COMPONENT_URL="https://www.cabextract.org.uk/cabextract-1.12.tar.gz"
COMPONENT_SHA256="8f39ad5f9c076b9c62c67dea4f8649e75dcc16899a2d8122ca32ba68262cb713"
# The newest file's time in the tarball: SOURCE_DATE_EPOCH for the archives.
COMPONENT_EPOCH=1794462844

# Standalone: the platforms it's built for, and the toolchains whose
# DEPLOYMENT_TARGET and Xcode build it takes, so that it runs wherever the
# Wine builds of the same platform run. It's compiled with Xcode's clang
# and SDK, as Wine is, and links only the system's libraries; nothing from
# the toolchains is used, and they needn't be installed.
STANDALONE_PLATFORMS=(x86_64 arm64)
STANDALONE_TOOLCHAIN="20261115"
STANDALONE_TOOLCHAIN_ARM64="20261203"
# arm64 Wine needs macOS 27 (its loader); cabextract doesn't, and runs on
# every macOS for Apple silicon. From build2 (build1's arm64 was 27.0).
STANDALONE_MIN_MACOS_arm64="11.0"
# What the archive holds besides the licence texts (bin/cabextract).
STANDALONE_PROGRAMS=(cabextract)
