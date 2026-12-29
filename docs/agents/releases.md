# 🚀 Releases and publishing

Only the maintainer's coordinator releases and publishes, and only once the maintainer has decided it. That decision covers the steps agreed with it, not the next release.

## 🏷️ Releases

- Use semantic versioning.
- Before the tag, have the result reviewed (step 6 of [the review steps](../../.claude/skills/build-and-review/references/lead.md)).
- Offer the maintainer a longer Wi-Fi, Bluetooth and sleep test first; it isn't required.
- Before every release, open 24 books in a row on a test Kobo. Compare memory and opening time from first to last. Growth without a known harmless cause holds the release.
- Each release gets a tag, a CHANGELOG entry and a GitHub release with the ZIP from `release/build-release.py` and its SHA256SUMS.
- **Screenshots.** For every release, retake on the reference device each picture in the README and `docs/screenshots.md` *(public)* whose screen changed, and show them to the maintainer before publishing.
- **Pictures in the release notes.** Before publishing, add two or three pictures of the most visible changes to the draft's notes on GitHub, not to `CHANGELOG.md`, linked from the tagged tree (`https://raw.githubusercontent.com/<owner>/<repo>/v<version>/<path>`).
- Follow "To release" in `docs/development.md` *(public)*. The device install of the draft ZIP must pass before the draft is published.

## 🌍 Publishing

- The public repo is https://github.com/lucasperretta/fern. The local clone, commit identity and GitHub access are in the maintainer's private notes.
- Once user-facing changes are reviewed, prepare the update without being asked.
- Before each export, carry every pull request merged on the public repo into the working repo, so the export doesn't drop it.
- Commit the change and make sure every fork is clean: the export takes committed HEAD only.
- Run `release/sync-public.sh` (details: `release/README.md`, working repo only). It runs the privacy scan and stages the mirror. Check the staged diff: content, rights, privacy, links and release materials. Commit it, then push once the maintainer has said yes.
