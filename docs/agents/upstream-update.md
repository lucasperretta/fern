# 🔄 Updating upstream code

Each component's own procedure, linked at the end, only adds steps.

## 🛡️ What must survive

The original Storyteller alignment, the PulseAudio Bluetooth path, and the pause and resume audio clock.

## 🔍 Each change

**A clean apply is not compatibility.** It can still break the paths above: run the tests and, for those paths, the device checks below.

- Compare each patch hunk or local commit with the new upstream code.
- Drop a hunk when upstream implements the same behavior, and verify that it does.

## 📝 What to record

In the component's topic document: the upstream URL; the exact version or commit, or the package checksum; the local changes kept and dropped; the rollback; and the results, labeled as `AGENTS.md` (Honesty) says.

## 🎧 Device checks for audio changes

After any audio change, once a permission covers device testing, on the headphones in use (the reference pair is AirPods Max):

- the original narrator plays;
- a chapter transition;
- the page follows the narration, with the highlight style unchanged;
- repeated pause and resume.

## 🧭 Component procedures

- Audiobook Read-Along: [plugin maintenance](../plugin-maintenance.md#-updating-and-testing);
- Storyteller Sync: its pinned commit in the release package table, `docs/development.md` *(public)* under "Release package";
- the Home tab: [the NickelMenu fork](../nickelmenu-fork.md);
- CREngine: [sentence pagination](../sentence-pagination.md);
- KOReader and the saved baseline: [recovery and upgrades](../recovery-upgrade.md).
