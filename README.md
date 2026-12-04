<!-- SPDX-License-Identifier: LGPL-2.1-or-later -->
# wine-mac-builds

Unofficial builds of [Wine](https://www.winehq.org) for macOS, made automatically for
every Wine release ([official builds are here](https://github.com/Gcenx/macOS_Wine_builds)).
They're aimed at providing builds of wine for apps that bundle it and for people who
want a specific Wine version that will still be downloadable years from now.

**Downloads: [wine-mac-builds.cals.cafe](https://wine-mac-builds.cals.cafe/).**
The site lists every published build with its files, checksums, patches and
test results, and describes each flavour. The same list is at
[/v1/builds.json](https://wine-mac-builds.cals.cafe/v1/builds.json). The
files themselves are this repository's
[GitHub releases](https://github.com/callumgare/wine-mac-builds/releases).

> **Status: first builds.** `wine-macfixes-11.22-build1` is the first published
> build; others follow once they're checked. Published builds are permanent
> (see Goals); unpublished drafts are not.

Each build is for x86_64 (`macos-x86_64`, macOS 10.15 or later; Apple
silicon runs it under Rosetta 2). From Wine 11.23 there's also an arm64
build (`macos-arm64`, macOS 27 or later). Plain `wine` arm64 builds run
arm64 Windows programs only, since WineHQ ships no x86 emulator for macOS.
`macfixes` arm64 builds bundle [FEX](https://github.com/FEX-Emu/FEX) for
x86 and x86_64 programs, and [DXMT](https://github.com/3Shain/dxmt), which
a launcher turns on by setting `WINEDLLPATH_DXMT=<build>/lib/dxmt`.

Builds are signed with the project's Developer ID and notarized. macOS
keeps privacy answers (microphone and the like) by each program's code
signing identifier, which stays the same from build to build. From Wine
11.23 the identifiers start with `au.gare.callum.wine` (before, with
`io.github.callumgare.wine-mac-builds`), so the first launch of an 11.23 or
later build asks those questions again.

## Goals

1. **Stable.** A published build is never removed or changed. Old versions
   stay downloadable at the same URL. The only exception is a build that is
   marked *experimental* when it's published.
2. **Transparent.** Every step from WineHQ's source to the file you download
   is in this repository. Each build records exactly what went into it: the
   source and patches, toolchain, compiler flags and every bundled library.
   You can check it with `gh attestation verify`, and you can rebuild it
   yourself.
3. **Automated.** New Wine releases are built, tested and published by CI.
   A person steps in only when something fails.

This project builds on the great work of others who publish Wine builds for
macOS, especially the [official ones produced by Gcenx](https://github.com/Gcenx/macOS_Wine_builds).
Where these builds differ from others, and why, is in
[docs/differences-to-other-build-setups.md](docs/differences-to-other-build-setups.md).

## Building

The same commands run on a developer's Mac and in CI:

```sh
./wmb vm toolchain 20261111 --archive   # once: the libraries and compilers, in a fresh VM
./wmb vm build wine 11.21               # -> vm-share/out/wine-11.21-build1-macos-x86_64.tar.xz
```

`./wmb vm …` runs the command inside a clean macOS VM ([Tart](https://tart.run))
from the image pinned in `toolchains/<id>.sh`. `./wmb host build …` runs the
same build on the Mac itself, in the logged-in user's GUI session, with the
toolchain installed in `/opt/wmb`. It's how CI makes releases: it signs
the build with the project's Developer ID and has Apple notarize it
(`build/sign.sh`, `build/notarize.sh`). A VM build is signed ad hoc and
isn't released. The two are identical apart from `BUILD-INFO.json` and the
code signatures, which `tools/same-code` leaves out when it compares
builds. `./wmb build …` runs in the current shell, which is quicker for
development.

| Path | What it is |
|---|---|
| `wmb` | the entry point |
| `build/` | the build steps: `toolchain`, `compile`, `package`, `sign`, `manifest`, `archive`, `notarize`, `vm` |
| `toolchains/<id>.sh` | a pinned toolchain: Tart image, MacPorts and ports-tree commits, prebuilt tools |
| `flavours/<name>.sh` | each flavour: configure options, patch sets and Wine versions |
| `inputs/<base>/<version>.sh` | pinned sources for one version (written by `tools/pin`) |
| `patches/` | patches in patch sets, each with a header saying where it came from and why |
| `tools/compare` | fingerprints two builds and reports the differences |
| `tools/same-code` | checks that two builds are identical apart from code signatures |
| `keys/` | WineHQ's release signing key |

## Licence

LGPL-2.1-or-later, the same as Wine. Each build carries the licences of
everything it bundles in its `LICENSES/` folder.

This project isn't affiliated with WineHQ or CodeWeavers.
