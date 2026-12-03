Summary: Make a component the flavour bundles work (components/README.md); taken only by flavours that bundle it
Range: 2000-2999

<!-- SPDX-License-Identifier: LGPL-2.1-or-later -->
# bundled

Patches that a component bundled with the build needs from Wine: FEX's
DLLs named as Wine's x86 emulators, for example. A flavour takes this
set only if it bundles the components these patches are for (its
`BUNDLE_<arch>_<version>` lists), and a patch here changes nothing on a
platform where its component isn't bundled.

Each patch's `Why` names the component it's for.

The set's patches apply in order number, together with the other sets
a flavour takes. Layout and header format: [patches/README.md](../../README.md).
