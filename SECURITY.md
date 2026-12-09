# 🔒 Security policy

## Reporting a vulnerability

Report it privately: open the repository's **Security** tab and choose **Report a vulnerability**. Please don't open a public issue or discussion for it.

Include what is affected, how to reproduce it, and what an attacker could do with it. Expect a first reply within two weeks. A fix can take longer; you'll hear how it is going.

## Scope

In scope is what Fern adds or changes:

- the KOReader user patches and modules under `patches/`;
- the patched KOReader core files and the Wi-Fi and Bluetooth launch helpers;
- Fern's forks: the audiobook plugin, the NickelMenu tab and the EPUB renderer changes;
- the optional SSH tools under `ssh/`;
- the install package, `release/build-release.py`, and this repository's workflows.

Out of scope are problems that exist the same way in the upstream projects: KOReader, Audiobook Read-Along, NickelMenu, CREngine, Storyteller Sync, and Kobo's own firmware. Report those to their maintainers. If you are not sure which side a problem is on, report it here and we'll work it out together.

Only the latest release is supported.
