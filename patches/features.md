<!-- SPDX-License-Identifier: LGPL-2.1-or-later -->
# Features

A feature is a capability that several patches make up, such as running
D3DMetal. Each of those patches names it in its header's `Feature` key
([README.md](README.md)), and this file says once, per Wine version,
whether the feature works, so the patches' headers don't each have to say
it and drift apart.

Each feature is a `## <name>` section with a `Summary:` line, then one
line per Wine version or group of versions: `- <version>, ...: <status>`.
`build/patch_header.py` checks that every feature here is named by a
patch, that every `Feature` a patch names is here, and that every version
a feature's patches cover has a status. `build/manifest.py` records the
status for the build's version in `BUILD-INFO.json`.

## d3dmetal
Summary: Apple's D3DMetal (Game Porting Toolkit), supplied by the user, as the Direct3D renderer
- 10.0: works as far as tested: with D3DMetal 3.0, a console probe on build0 created a DXGI factory and a D3D12 device (macOS 26.7.2, M1 Max, 2026-11-25); not yet tried with a game or on screen. Wine 11.x isn't supported: D3DMetal 3.0 needs the GSBASE model Wine had until 10.4, and from 10.5 (WineHQ 3a16aabb) it crashes when a program creates a DXGI factory (11.22 build0, 2026-11-25), so these patches have no 11.x copies.
- 10.1, 10.2, 10.3, 10.4: not tested: the same patches as 10.0, ported 2026-12-04

## embedding
Summary: an app that embeds Wine shows a program's windows in its own, with input sent back, and can load helper code into the Mac driver and keep helper programs out of the Dock and off fullscreen games
- 11.23: works: in wine-macfixes-11.23-build1, and with view layers in build3. On a quick build of the same code, Second Chance's integration tests passed with games' windows hosted (85 of 87 games; both failures also on 11.22), and its pointer and focus checks found nothing that 11.22 doesn't also do (2026-12-03). Metal and Vulkan renderers show nothing in the host in build1; with view layers (build3), DXMT and MoltenVK programs drew in wmh-testhost's CALayerHost, and Key Fairy Demo on DXMT drew in Second Chance's host window and took clicks (2026-12-04).
- 11.22: works: Second Chance's integration tests passed with games' windows hosted, in host8 (2026-11-22) and in host16, which added host displays (confirmed on a 14" MacBook Pro). Metal and Vulkan renderers (DXVK, vkd3d, D3DMetal) show nothing in the host. The 2026-11-26 review fixes aren't in a build yet.
- 10.1, 10.2, 10.3, 10.4, 10.5, 10.6, 10.7, 10.8, 10.9, 10.10, 10.11, 10.12, 10.13, 10.14, 10.15, 10.16, 10.17, 10.18, 10.19, 10.20, 11.0, 11.1, 11.2, 11.3, 11.4, 11.5, 11.6, 11.7, 11.8, 11.9, 11.10, 11.11, 11.12, 11.13, 11.14, 11.15, 11.16, 11.17, 11.18, 11.19, 11.20, 11.21: options only, not tested: these versions have the Mac driver's plugin and ActivationPolicy options (winemac-plugins, winemac-activation-policy) but not host mode (winemac-host-windows, winemac-host-displays), which starts at 11.22, so an app can't host a program's windows
