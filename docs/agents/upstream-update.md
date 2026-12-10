# 🔄 Updating upstream code

Read this before moving KOReader, the audiobook plugin, Storyteller Sync, the NickelMenu fork or CREngine to a new upstream version, or reapplying a source patch (`patches/*.patch`). The device checks at the end apply after any audio change.

Every section below applies to every component. Each component's own procedure, linked at the end, adds steps; it replaces none of these.

## 🛡️ What must survive

- The original Storyteller alignment.
- The PulseAudio Bluetooth path.
- The pause and resume audio clock.

## 🔍 Each change

**A clean apply is not compatibility.** A patch that applies without conflicts can still break the paths above: run the tests and, for those paths, the device checks below.

- Compare each patch hunk or local commit with the new upstream code.
- Drop a hunk when upstream implements the same behavior, and verify that it does.

## 📝 What to record

In the component's topic document:

- the upstream URL;
- the exact version or commit, or the package checksum;
- the local changes kept and the ones dropped;
- the rollback;
- the results, each labeled proposed, host-tested, installed or verified on the Kobo.

## 🎧 Device checks for audio changes

Once the human approves device testing, on the headphones in use (the reference pair is AirPods Max):

- the original narrator plays;
- a chapter transition;
- the page follows the narration, with the highlight style unchanged;
- repeated pause and resume.

The general device-test rules in [AGENTS.md](../../AGENTS.md#-tests-and-visual-parity) still apply.

## 🧭 Component procedures

Follow the one for your component alongside this file, then come back to [What to record](#-what-to-record):

- the audiobook plugin: [plugin maintenance](../plugin-maintenance.md#-updating-and-testing);
- Storyteller Sync: its pinned commit in the release package table, `docs/development.md` *(public)* under "Release package";
- the Home tab: [the NickelMenu fork](../nickelmenu-fork.md);
- the renderer: [sentence pagination](../sentence-pagination.md);
- KOReader and the saved baseline: [recovery and upgrades](../recovery-upgrade.md).
