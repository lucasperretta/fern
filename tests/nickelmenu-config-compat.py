#!/usr/bin/env python3
"""Check Kobo Home configs against the installed Qt6 NickelMenu action registry."""
# run-host: {repo}
import sys
from pathlib import Path

# Qt6-enabled actions from NickelMenu 810e704, src/action.h. Keep this pinned
# to the installed library so adding an action to the fork cannot hide a mismatch.
INSTALLED_ACTIONS = set("""
    cmd_spawn cmd_output dbg_syslog dbg_error dbg_msg dbg_toast kfmon kfmon_id
    nickel_setting nickel_browser nickel_misc nickel_open nickel_wifi
    nickel_bluetooth nickel_orientation nickel_screenshot power skip uninstall
""".split())
CONFIGS = (
    "nickelmenu/koreader",
    "nickelmenu/appearance/options-ui",
    "nickelmenu/fern-tab/options-ui",
    "nickelmenu/fern-tools/tools",
    "nickelmenu/usb-recovery/usb-connect",
    "ssh/local-ssh",
)


def check_configs(repo):
    errors = []
    for config in CONFIGS:
        for number, line in enumerate((repo / config).read_text(encoding="utf-8").splitlines(), 1):
            fields = [field.strip() for field in line.split(":", 4)]
            if fields[0] == "menu_item":
                action = fields[3]
            elif fields[0] in {"chain_success", "chain_failure", "chain_always"}:
                action = fields[1]
            else:
                continue
            if action not in INSTALLED_ACTIONS:
                errors.append(f"{config}:{number}: installed NickelMenu cannot run {action}")
    return errors


if __name__ == "__main__":
    errors = check_configs(Path(sys.argv[1]))
    if errors:
        print("\n".join(errors), file=sys.stderr)
        sys.exit(1)
    print("Default Kobo Home configs use actions supported by the installed Qt6 NickelMenu.")
