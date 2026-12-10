## What this changes

<!-- One behavior per pull request. Say what a reader will notice. -->

## Part of Fern

- [ ] KOReader user patch (`patches/`)
- [ ] Patch to a KOReader file (`patches/koreader-*.patch`)
- [ ] Audiobook plugin (`forks/audiobook.koplugin`)
- [ ] NickelMenu fork or launcher (`forks/NickelMenu`, `nickelmenu/`)
- [ ] Renderer (`renderer/`, including `renderer/patches/`)
- [ ] Docs or release tooling

## How it was checked

- [ ] `tests/run-host.sh` passes (paste the summary line below)
- [ ] `tests/run-host.sh --fork` passes, if the plugin changed
- [ ] Rendered in the harness, if a menu or sheet changed
- [ ] Tried on a real Kobo Libra Colour (say which firmware)

```
Summary:
```

## Not tested

<!-- What you could not check. A simulation is not a device test. -->

## Rollback

<!-- How a user undoes this change: usually "delete the patch file" or "restore the previous file". -->

- [ ] No private data in the diff: no serials, addresses, Wi-Fi names, server URLs or tokens.
