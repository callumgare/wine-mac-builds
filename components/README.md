<!-- SPDX-License-Identifier: LGPL-2.1-or-later -->
# Components

Software a flavour bundles alongside Wine, built from source with the
build: FEX and DXMT on arm64, for two. This is the second way flavours differ,
besides patch sets.

```text
components/
  <name>/
    <version>.sh                        the pinned source of one version
    patches/
      <NNNN>-<slug>/
        <slug>@<versions>.patch         our change to it, for those versions
```

- **Which build bundles what.** The flavour file lists each platform's
  components per Wine version, with their versions:
  `BUNDLE_arm64_11_23=(fex:2611.1 dxmt:0.81-rc.0)` (`BUNDLE_<arch>_<Wine version, . and
  - as _>`). Without a list, a build bundles nothing. The lists are the
  flavour's, not the version's inputs (`inputs/`), which every flavour on
  the base shares. A new Wine version's list is written by hand.
- **`<version>.sh`** sets `COMPONENT_NAME`, `COMPONENT_VERSION`,
  `COMPONENT_LICENSE`, `COMPONENT_HOMEPAGE`, and the source:
  `COMPONENT_GIT_URL` and a full `COMPONENT_GIT_COMMIT`, with the
  submodules the build uses in `COMPONENT_SUBMODULES` (fetched at the
  commits the pinned commit records, so git's hashes pin them), and
  `COMPONENT_EPOCH`, the commit's time, for the source archive.
- **How it's built** is `build/components.sh`, one function per
  component. It runs after Wine is compiled and installed (a component
  may build against it) and before packaging, and installs into the same
  tree.
- **Patches** apply in order number, at fuzz 0, to the pinned source.
  `0001`-`0999` are the component's own upstream commits (backports);
  `1000`-`1999` are changes of ours. `<versions>` lists the component
  versions a copy is for, comma-separated. A header comes before the diff,
  as for Wine's patches but shorter:

  | Field | Required | What it says |
  | --- | --- | --- |
  | `SPDX-License-Identifier` | yes | The component's licence. |
  | `Summary` | yes | One line. |
  | `Origin` | yes | One block per source: the component's own project (with `Commit` and `Authors`) or `wine-mac-builds` (with `Version`). |
  | `Upstream` | yes | Whether the component's project has the change. |
  | `Needed until` | yes | When it can go. |
  | `Why` | yes | What goes wrong without it. |

  `build/patch_header.py` checks them.
- The components a build bundled, with their versions, licences and
  patches, are in its `BUILD-INFO.json` (`components`), and their source
  and our patches are in its `-sources` asset.
