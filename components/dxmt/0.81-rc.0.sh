# shellcheck shell=bash disable=SC2034
# SPDX-License-Identifier: LGPL-2.1-or-later
# DXMT v0.81-rc.0: Direct3D 10 and 11 on Metal. Its DLLs (d3d11, dxgi,
# d3d10core, winemetal, nvapi64, nvngx) and winemetal.so, the Unix half
# that turns DXBC shaders into Metal's with LLVM. Built by
# build/components.sh into lib/dxmt/, which Wine loads only when
# WINEDLLPATH_DXMT names it. The first tag with arm64 builds (v0.80, the
# last release, has x86_64 only).

COMPONENT_NAME="DXMT"
COMPONENT_VERSION="0.81-rc.0"
COMPONENT_LICENSE="LGPL-2.1-or-later"
COMPONENT_HOMEPAGE="https://github.com/3Shain/dxmt"
COMPONENT_GIT_URL="https://github.com/3Shain/dxmt.git"
COMPONENT_GIT_COMMIT="f0f9000034f5c67d20798784df0cf53d9db6976d"   # v0.81-rc.0
# nvapi's headers, for nvapi64.dll; the DirectX headers, for its native
# (non-Wine) build, which isn't built here but is part of the tree.
COMPONENT_SUBMODULES=(external/nvapi include/native/directx)
# The tag's commit time: SOURCE_DATE_EPOCH for its source archive.
COMPONENT_EPOCH=1796021827
