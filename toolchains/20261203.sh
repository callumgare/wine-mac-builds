# shellcheck shell=bash disable=SC2034
# SPDX-License-Identifier: LGPL-2.1-or-later
# Toolchain 20261203: the arm64 toolchain, for macos-arm64 builds. The same
# ports, MacPorts and pins as 20261115 (x86_64), built natively for arm64
# against Xcode's SDK at a macOS 27.0 deployment target, plus the build
# tools FEX and DXMT need, and freedesktop.org's universal GStreamer
# framework (thinned to arm64) in place of Sikarugir's x86_64 one.
#
# Built on meeka (macOS 27.2.1, Xcode 27.2), outside a VM: an arm64
# toolchain has to be built on macOS 27 or later (toolchain.sh), and the
# build image below has not been tried yet. Published by toolchain.yml with
# prebuilt (run 47235855405, 2026-12-04), so it has no provenance
# attestation.

TOOLCHAIN_ARCH="arm64"

# The macOS + Xcode this toolchain is meant to be built and used with: a
# macOS 27 image, since arm64 builds can't run (nor run their configure
# tests) on the macOS 26 one. Not yet checked that its Xcode is 27B52.
TART_IMAGE="ghcr.io/cirruslabs/macos-golden-gate-xcode@sha256:d7641b1d985fd53fbac071c663bf249007b9b387e16b7d576144588acb1d93f9"
XCODE_VERSION="27.2"
XCODE_BUILD="27B52"

# The published archive.
TOOLCHAIN_ARCHIVE_REPO="callumgare/wine-mac-builds/toolchain"
TOOLCHAIN_ARCHIVE_SHA256="4272aba9039d27f920967023586efbe1745a0422f5eb9ae42d593bd8eb913268"
TOOLCHAIN_SOURCES_SHA256="e141ae9aa01203c6238dcbf9754ac709eb1f65899e8ee796626aece26c891893"

# WineHQ's README for 11.23: "macOS 27 (for ARM64)". Its loader is linked
# -x86_64_layout_emulation, which macOS 26.6 can't load (dyld can't map
# the shared cache).
DEPLOYMENT_TARGET="27.0"

# No separate SDK (PORTS_SDK_URL empty): the 10.15 SDK has no arm64. The
# ports are built against Xcode's, which must be this version; package.sh's
# weak-import check catches functions newer than DEPLOYMENT_TARGET.
PORTS_SDK_VERSION="27.2"
PORTS_SDK_URL=""
PORTS_SDK_SHA256=""

# --- MacPorts: builds the shipped libraries from source ---------------------
MACPORTS_VERSION="2.12.7"
MACPORTS_URL="https://github.com/macports/macports-base/releases/download/v2.12.7/MacPorts-2.12.7.tar.bz2"
MACPORTS_SHA256="6a3730de846bb78e3fb4ced2ed8d13f777e6aca2ab2f59cade9ca0d549ccc4ba"

# The ports tree, pinned by commit (2026-11-11).
MACPORTS_PORTS_REPO="https://github.com/macports/macports-ports.git"
MACPORTS_PORTS_COMMIT="fcbcf6329cd65dca854704b25354d045603e4864"

# Gcenx's overlay, only for ports the main tree doesn't have (libinotify).
# Pinned at the 11.21 update.
GCENX_PORTS_REPO="https://github.com/Gcenx/macports-wine.git"
GCENX_PORTS_COMMIT="fc0301b4896daf29bdf7140d7c67ed01f12aaacd"
# Only these ports are taken from the overlay; everything else comes from the
# main tree, so the overlay can't silently replace a main-tree port.
GCENX_PORTS_USED=(devel/libinotify)

# Main-tree ports changed by a patch in patches/macports/ (toolchain.sh
# copies each into the overlay and applies it).
MACPORTS_PORT_PATCHES=(print/freetype)

# More variables for every port's build. ZERO_AR_DATE: the linker's debug
# map (N_OSO) otherwise records each object file's time, so the library's
# UUID and signature differ between two builds.
MACPORTS_EXTRA_ENV=(ZERO_AR_DATE=1)

# Ports installed. The libraries match Gcenx's wine-devel Portfile's
# depends_lib; the rest are its depends_build.
MACPORTS_PORTS=(
    # shipped (depends_lib)
    gnutls
    freetype
    gettext-runtime
    libinotify
    libpcap
    libsdl2
    vulkan-loader
    # build only (depends_build)
    bison
    flex
    pkgconfig
    gettext
    # build only: the bundled components (FEX: cmake, ninja; DXMT: meson)
    cmake
    ninja
    meson
)

# --- Prebuilt upstream releases ----------------------------------------------
# Build-only: the compiler for Wine's Windows-side DLLs. The exact file
# Gcenx's cross/llvm-mingw port unpacks.
LLVM_MINGW_VERSION="20261020"
LLVM_MINGW_URL="https://github.com/mstorsjo/llvm-mingw/releases/download/20261020/llvm-mingw-20261020-ucrt-macos-universal.tar.xz"
LLVM_MINGW_SHA256="e9c13e4ede38e715003ffc674d4d00a1088df8235439d1f0c16188ff0704c17e"

# Shipped. Gcenx's 11.21 carries Khronos's prebuilt v1.4.0 (LC_UUID
# F64EE2CD-C80D-3719-88DD-737C309046BB matches), not the newer 1.4.2.
MOLTENVK_VERSION="1.4.0"
MOLTENVK_URL="https://github.com/KhronosGroup/MoltenVK/releases/download/v1.4.0/MoltenVK-macos.tar"
MOLTENVK_SHA256="f4feaf6a4988352de8e6d49874ccc1cd6a45021e3cb476e8531bef7ecc73e93a"

# Shipped. freedesktop.org's official framework, universal (thinned to
# arm64 by toolchain.sh): the runtime package and the devel package (headers
# and .pc files). Built by cerbero at the 1.28.1 tag, so the cerbero bundle
# is its source (GSTREAMER_SRC_BUNDLE_*); Sikarugir's x86_64 build is one
# commit later and has no arm64.
GSTREAMER_VERSION="1.28.1"
GSTREAMER_PKG_URL="https://gstreamer.freedesktop.org/data/pkg/osx/1.28.1/gstreamer-1.0-1.28.1-universal.pkg"
GSTREAMER_PKG_SHA256="02803f73435daabe8fb12b79c38c6775d0efb83af001474558ba25c4f874d305"
GSTREAMER_DEVEL_PKG_URL="https://gstreamer.freedesktop.org/data/pkg/osx/1.28.1/gstreamer-1.0-devel-1.28.1-universal.pkg"
GSTREAMER_DEVEL_PKG_SHA256="df167b41559afbcd743276c6b068cba2ada8f5b69eb68095415a7a5a7515e52c"
GSTREAMER_SRC_BUNDLE_URL="https://gstreamer.freedesktop.org/data/pkg/src/1.28.1/cerbero-1.28.1.tar.gz"
GSTREAMER_SRC_BUNDLE_SHA256="1825a64c035ca8b769d072160862736cc9650259e01a9137d79bc53fcbc58073"
# Sub-packages left out: GStreamer's GTK plugin and Python bindings, which
# Wine doesn't use (Sikarugir's x86_64 framework has neither; it has files
# from every other sub-package).
GSTREAMER_PKG_SKIP=(gtk python)
# The bundle-source leaves out three recipes whose files ship in these
# packages (frei0r-plugins in effects; libdvdnav and libdvdread in
# dvd-gpl; all GPL-2.0-or-later), so their source comes from the URL and
# checksum in cerbero 1.28.1's recipes (the same as the x86_64
# toolchain's). svt-jpeg-xs, the fourth for Sikarugir's framework, isn't
# in these packages.
GSTREAMER_SRC_FREI0R_URL="https://github.com/dyne/frei0r/archive/refs/tags/v2.3.3.tar.gz"
GSTREAMER_SRC_FREI0R_SHA256="aeeefe3a9b44761b2cf110017d2b1dfa2ceeb873da96d283ba5157380c5d0ce5"
GSTREAMER_SRC_DVDNAV_URL="https://download.videolan.org/pub/videolan/libdvdnav/6.1.1/libdvdnav-6.1.1.tar.bz2"
GSTREAMER_SRC_DVDNAV_SHA256="c191a7475947d323ff7680cf92c0fb1be8237701885f37656c64d04e98d18d48"
GSTREAMER_SRC_DVDREAD_URL="https://www.videolan.org/pub/videolan/libdvdread/6.1.3/libdvdread-6.1.3.tar.bz2"
GSTREAMER_SRC_DVDREAD_SHA256="ce35454997a208cbe50e91232f0e73fb1ac3471965813a13b8730a8f18a15369"

# Shipped inside DXMT's winemetal.so (macfixes arm64; build/components.sh):
# LLVM's core libraries at the version DXMT pins (its ci.yml,
# LLVM_VERSION llvmorg-15.0.7), built by build/toolchain.sh into
# libexec/llvm-dxmt. Apache-2.0 WITH LLVM-exception: no source obligation.
DXMT_LLVM_VERSION="15.0.7"
DXMT_LLVM_URL="https://github.com/llvm/llvm-project/releases/download/llvmorg-15.0.7/llvm-project-15.0.7.src.tar.xz"
DXMT_LLVM_SHA256="8b5fcb24b4128cf04df1b0b9410ce8b1a729cb3c544e6da885d234280dedeac6"
