#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
#
# Timeout: 30
# Versions: 10.[0-4] 10.1[3-9] 10.2? 1[1-9].* [2-9]?.*
# Guards: winemac-export-macdrv-functions
#
# D3DMetal (Wine 10.0 only) and DXMT draw into Wine's windows through
# winemac's Metal views: they look up the table of functions winemac.so
# exports as macdrv_functions (with dlsym), and without it they can't
# present anything.
#
# Versions leaves out 10.5-10.12, which macfixes builds without the patch:
# the form DXMT uses needs WineHQ's client surfaces (10.13), and the 10.0
# form only served D3DMetal, which crashes from 10.5.
#
# Passes when winemac.so exports the data symbol macdrv_functions. Skipped
# when nm (from the Xcode command line tools) isn't there to look.

so="$T/lib/wine/x86_64-unix/winemac.so"
[[ -f $so ]] || so="$T/lib/wine/aarch64-unix/winemac.so"
if ! syms="$(nm -gU "$so" 2>/dev/null)"; then
    echo "macdrv-functions: skipped: nm can't read $so (no Xcode command line tools?)"
    exit 77
fi
if grep -q -E ' [DS] _macdrv_functions$' <<< "$syms"; then
    echo "macdrv-functions: winemac.so exports macdrv_functions"
    echo "macdrv-functions: ok"
    exit 0
fi
echo "macdrv-functions: winemac.so doesn't export macdrv_functions"
echo "macdrv-functions: FAILED"
exit 1
