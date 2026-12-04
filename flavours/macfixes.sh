# shellcheck shell=bash disable=SC2034
# SPDX-License-Identifier: LGPL-2.1-or-later
#
# Flavour "macfixes": WineHQ's release with fixes and dormant options for
# macOS: what Sikarugir's engines carry, rebuilt one documented patch at a
# time, and fixes of our own. Built like "wine": same configure options,
# add-ons and bundled libraries. The differences are the patch sets and, on
# arm64, the components it bundles (components/README.md): FEX, so x86
# programs run.

source "$WMB_ROOT/flavours/wine.sh"

FLAVOUR_DESCRIPTION="WineHQ's release with fixes for macOS, and options that do nothing until enabled"

PATCH_SETS=(build packaging version-label essential-fixes backports targeted-fixes improvements options programs bundled)
VERSIONS=(10.0 10.1 10.2 10.3 10.5 10.6 10.7 10.8 10.9 10.10 10.11 10.12 10.13 10.14 10.15 10.16 10.17 10.18 10.19 10.20 11.0 11.1 11.2 11.3 11.4 11.5 11.6 11.7 11.8 11.9 11.10 11.11 11.12 11.13 11.14 11.15 11.16 11.17 11.18 11.19 11.20 11.21 11.22 11.23)
# arm64 since its build bundles FEX and DXMT and DXMT draws with it
# (dxmt-d3d11, 2026-12-04).
PLATFORMS_11_23=(x86_64 arm64)
# Components, per platform and version (components/README.md).
BUNDLE_arm64_11_23=(fex:2611.1 dxmt:0.81-rc.0)
