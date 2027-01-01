# Mirrored files

Other projects' files, copied unchanged to GitHub's container registry
because the original can no longer be downloaded. Nothing here is built or
changed by this project, and none of it is part of a Wine build.

Each `<name>.json` lists the files with their sha256, where they came from
and their source, which is published beside them. The `mirror` workflow
pushes them to `ghcr.io/callumgare/wine-mac-builds/<name>:<tag>`, one layer
per file, so a file's layer digest is its sha256. A tag is never pushed
twice, and never deleted: others download the files by digest.

To add one: write its `.json`, put the files in `~/wmb-mirror/<name>/` on the
self-hosted Mac, and start the workflow with the name. Mirror only what its
licence allows, with the exact source if the licence asks for it.

- **otvdm** (`dev2714-pr1636`): otvdm's own CI build of pull request 1636,
  which isn't merged. CI no longer serves it. For anything that doesn't need
  that pull request, use
  [otvdm's releases](https://github.com/otya128/winevdm/releases).
