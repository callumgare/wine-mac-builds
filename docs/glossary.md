<!-- SPDX-License-Identifier: LGPL-2.1-or-later -->
# Glossary

The terms this project uses in its code, documentation, JSON and website.
Use these words with these meanings, and add a term here when a new one
comes up.

## What gets built

**WineHQ release.** A version of Wine as WineHQ publishes it: a signed
source tarball such as `wine-11.21.tar.xz`.

**Wine version.** The version number of a WineHQ release: `10.0`, `11.21`,
`11.0-rc2`.

**Channel.** What kind of WineHQ release a version is, from its number:

- **stable:** `X.0` and `X.0.Y`
- **development:** `X.Y`
- **release candidate:** `X.0-rcN`

**Patch.** One change to Wine, identified by its **patch name**
(`ntdll-rosetta-mxcsr`: the module, then what it does). A name is unique
within its base and never changes once a published build has applied the
patch. A patch has one or more copies.

**Copy.** One `.patch` file of a patch, for the Wine versions in its file
name: `ntdll-rosetta-mxcsr@11.21,11.22.patch`. Each starts with a header in
the format of [patches/README.md](../patches/README.md), saying what the
patch changes, what kind of change it is and where it came from. A patch
has a separate copy wherever its diff differs between versions.

**Order number.** The four digits before a patch's name in its folder
(`2006-ntdll-rosetta-mxcsr`). A build applies its patches in number order.
Numbers order patches; they don't identify them.

**Base.** The source a patch applies to: `winehq` (WineHQ's releases) or,
later, `crossover` (CodeWeavers' tree). Each base has its own patch sets,
numbers and pinned versions, under `patches/<base>/` and
`inputs/<base>/`.

**Patch set.** A named group of patches taken for the same reason, applied
as a whole: a flavour takes all of a set's patches or none. A patch set can
be part of more than one flavour, and never has the same name as one. Sets
are grouped by why a flavour takes them, not by which part of Wine they
change (that's a patch's `Category`).

**Layer.** A range of order numbers (`0001-0999`, `1000-1999`, ...) that
holds sets taken by the same flavours. Sets taken by more flavours are in
lower layers, so a patch never depends on one that some of its flavours
lack.

**Feature.** A capability that several patches make up, such as running
D3DMetal or showing a program's windows in a host app. Each of those
patches names it in its `Feature` key, and
[patches/features.md](../patches/features.md) says, per Wine version,
whether the feature works. BUILD-INFO records the status for the build's
version.

**Flavour.** A source plus the patch sets applied to it, and the
components it bundles. Flavours built from the same source are configured
and packaged the same way, so their patch sets and components are the only
differences between them.
`wine` is WineHQ's release with only what's needed to build and package
it; other flavours have their own names (`macfixes`). Each flavour is
defined in `flavours/`.

**Component.** Software a flavour bundles with Wine and builds from source
with it, per platform and Wine version (`BUNDLE_<arch>_<version>` in the
flavour file): FEX and DXMT on arm64. Each version is pinned in
`components/<name>/<version>.sh`, and our changes to it are patches in
`components/<name>/patches/` (components/README.md). Not the libraries the
toolchain builds and packaging bundles (MacPorts ports, MoltenVK,
GStreamer), though BUILD-INFO.json lists those as components too.

**Standalone component.** A component built and published on its own
rather than bundled with Wine, for use beside it: cabextract. Its builds
are named like Wine's (`cabextract-1.12-build1-macos-x86_64`) and pushed
to GitHub's container registry, not to releases
([components/README.md](../components/README.md)).

## What gets published

**Build.** One build of a flavour and Wine version, numbered from 1:
`wine-macfixes-11.21-build1`. That is the build's **build name**. The
plain `wine` flavour leaves its name out: `wine-11.21-build1`. A build is
never changed once published; a fix is a new build.

**Build number.** The `buildN` part. It goes up by one for every new build
of the same flavour and Wine version.

**Platform.** The kind of Mac a build runs on: `macos-x86_64` (Intel
code, which Apple silicon Macs run under Rosetta 2) or `macos-arm64`
(Apple silicon natively; Wine 11.23 or later, macOS 27 or later). The part
after `macos-` is the build's **arch**, `WMB_ARCH` in the build scripts.
Wine's own folder names say `aarch64` for arm64 (`lib/wine/aarch64-unix`).
A flavour says which platforms each Wine version is built for
(`PLATFORMS_<version>` in `flavours/<name>.sh`; x86_64 alone if it
doesn't).

**Build ID.** A build name plus a platform:
`wine-macfixes-11.21-build1-macos-x86_64`. Every file of a build starts
with its build ID, and so does its release's tag.

**Release.** The GitHub release that publishes one build ID's files. It is
how the files are published, not a separate thing to choose between: the
website and the JSON list builds.

**Release files.** The files in a release: the build archive (`.tar.xz`),
debug symbols (`-debug.tar.xz`), tests (`-tests.tar.xz`), corresponding
source (`-sources.tar.xz`), the SBOM (`.spdx.json`), BUILD-INFO
(`.build-info.json`), test results (`.tests.json`), the notarization
record (`.notary.json`) and checksums (`.SHA256SUMS`, which covers every
file but the test results and the notarization record: those are written
after it).

**BUILD-INFO.json.** The record of what went into a build: source, patches
with their headers, toolchain, environment, configure options and
components. It is at the top of the build archive, and it is also a
release file (`<build ID>.build-info.json`).

**Buildless name.** A build name without its build number:
`wine-macfixes-11.21`. Its website page, JSON and download URLs always
point at the latest build of that flavour and Wine version.

**Latest build.** The highest-numbered build of a flavour and Wine version
that isn't experimental or withdrawn. Per platform, it's the highest such
build that has that platform: if build2 was built for x86_64 alone,
build1 stays the latest arm64 build, and the buildless name's arm64
downloads point at it.

## A build's status

**Draft.** A release that hasn't been published. Drafts can be deleted, and
nothing outside the project should depend on one.

**Experimental.** A build whose name ends in `-experimental`. It may be
removed; every other published build is kept.

**Withdrawn.** A published build with a known problem. It stays
downloadable, and the website says why it was withdrawn. It is never the
latest build.

**Superseded.** A build ID with a later latest build (above) of its
platform. A build is superseded once all its build IDs are.

## How builds are made

**Inputs.** The pinned sources for one Wine version of a base, shared by
every flavour built on it: `inputs/<base>/<version>.sh`. Which patches a
build applies comes from its flavour's patch sets.

**Toolchain.** The compilers and libraries a build is made with,
identified by a date-based ID (`20261115`) and defined in
`toolchains/<id>.sh`. Each is for one arch (`TOOLCHAIN_ARCH`); an inputs
file names the x86_64 one as `TOOLCHAIN` and the arm64 one as
`TOOLCHAIN_ARM64`.

**Recipe.** This repository at the commit a build was made from.

**Signed, notarized.** A release's programs and libraries (every Mach-O
file in the build archive) are signed with the project's Developer ID and
checked by Apple's notary service, which macOS asks before it first runs
them. Builds that are never released (quick builds, VM builds) are signed
ad hoc: a signature with no identity behind it. The exception is arm64's
loader, `wine.app`, which macOS won't launch ad hoc: in those builds it
alone is signed with a Developer ID (`WMB_LOADER_IDENTITY`). The other
archives hold no code macOS runs and aren't signed.

**Same code.** Two builds whose files are identical apart from their code
signatures, as `tools/same-code` checks. Rebuilding a release gives the
same code, not the same bytes: each signature carries a timestamp.
