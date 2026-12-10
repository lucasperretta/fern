---
name: fern-install
description: Install a released Fern package on someone's Kobo Libra Colour, with backup, per-file verification and a report. Use when a person asks you to install, update or roll back Fern on their e-reader.
---

# 📦 Fern install

The procedure is [docs/agent-install.md](../../../docs/agent-install.md). Follow it step by step, exactly as written. This skill only says how to hold it.

1. **Read the whole guide before the first command**, including its Rules, "You may write", "Never touch" and "Stop and ask" lists.
2. **Get consent for this install** from the person who owns the Kobo before the first write. A request to "look at" or "check" the device is not consent to change it.
3. **Supported device only:** Kobo Libra Colour, firmware 6.0.x. On anything else, stop and say so.
4. **Back up first and verify the backup.** Verify every file you write by SHA-256, read back from the Kobo.
5. **Stop when a check fails.** "Stopped at step 4 because the hash did not match" is a good outcome. A half-installed device is not. Never improvise a repair the guide does not describe.
6. **Secrets never enter the chat.** Storyteller login happens on the device. Never ask for, accept or repeat a password or token, and never print the serial number.
7. **End with the guide's report**, in its exact shape.

For people rather than agents, the same steps are in [docs/install.md](../../../docs/install.md). What an install touches and how to undo it: [SAFETY.md](../../../SAFETY.md).

Installing a development build from a checkout, instead of a released package, is different work: use the `fern-device` skill.
