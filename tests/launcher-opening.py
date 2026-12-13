"""The Opening Fern message on the Fern entry, through a model of NickelMenu's chain runner.

The model follows forks/NickelMenu: config.c reads each line (trimmed, '#' comments,
menu_item and chain_success/chain_always/chain_failure), and nm_menu_item_do in
src/nickelmenu.cc runs the actions (success flag, skip counts, a toast per toast result,
and a dialog for the error of the last action that ran).

Usage: python3 -B tests/launcher-opening.py [repo root]
"""
# run-host: {repo}
from pathlib import Path
import sys
import unittest

ROOT = (Path(sys.argv.pop(1)).resolve() if len(sys.argv) > 1 and not sys.argv[1].startswith("-")
        else Path(__file__).resolve().parent.parent)
ENTRY = ROOT / "nickelmenu/koreader"
OPENING = "chain_success:dbg_toast:Opening Fern…"
FLAGS = {"chain_success": (True, False), "chain_always": (True, True), "chain_failure": (False, True)}


def parse(text):
    """Return the entry's actions as (on_success, on_failure, action, argument)."""
    actions = []
    for raw in text.splitlines():
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        kind, rest = line.split(":", 1)
        if kind == "menu_item":
            _location, _label, rest = rest.split(":", 2)
            flags = (True, True)
        else:
            flags = FLAGS[kind]
        action, argument = rest.split(":", 1)
        actions.append((*flags, action.strip(), argument.strip()))
    return actions


def run_chain(actions, outcome):
    """nm_menu_item_do: outcome(action, argument) returns ("error", text), ("skip", n),
    ("toast", text) or ("silent",). Returns the actions run, the toasts and the dialog."""
    success, skip, err = True, 0, None
    ran, toasts = [], []
    for on_success, on_failure, action, argument in actions:
        if skip:
            if skip > 0:
                skip -= 1
            continue
        if not ((success and on_success) or (not success and on_failure)):
            continue
        ran.append((action, argument))
        result = outcome(action, argument)
        err = result[1] if result[0] == "error" else None
        if result[0] == "skip":
            skip = result[1]
            continue
        success = err is None
        if result[0] == "toast":
            toasts.append(result[1])
    return ran, toasts, err


def device(keep_wifi_off=False, spawn_fails=False, bluetooth_reply="Bluetooth is already enabled."):
    """Kobo Home's actions as the fork implements them, with chosen results."""
    def outcome(action, argument):
        if action == "skip":
            return ("skip", int(argument))
        if action == "dbg_toast":
            return ("toast", argument)
        if action == "nickel_bluetooth":
            return ("toast", bluetooth_reply)
        if action == "cmd_output":
            if "wifi.py --keep-off" in argument and not keep_wifi_off:
                return ("error", "could not run process: process exited with status 1")
            return ("silent",)
        if action == "cmd_spawn":
            return ("error", "could not start process") if spawn_fails else ("silent",)
        return ("silent",)
    return outcome


class OpeningMessageTest(unittest.TestCase):
    def setUp(self):
        self.text = ENTRY.read_text(encoding="utf-8")
        lines = self.text.splitlines()
        self.before = "\n".join(line for line in lines if line.strip() != OPENING) + "\n"

    def test_message_is_the_last_line_right_after_the_launch(self):
        lines = [line.strip() for line in self.text.splitlines()]
        self.assertEqual(lines.count(OPENING), 1)
        self.assertEqual(lines[-1], OPENING)
        self.assertTrue(lines[-2].startswith("chain_always:cmd_spawn:quiet:"))
        self.assertTrue(self.text.endswith("\n"))

    def test_shown_once_the_launch_has_started(self):
        for keep_off in (False, True):
            for reply in ("Bluetooth is already enabled.", "Bluetooth change requested."):
                with self.subTest(keep_wifi_off=keep_off, bluetooth=reply):
                    ran, toasts, dialog = run_chain(parse(self.text), device(keep_off, bluetooth_reply=reply))
                    self.assertEqual(ran[-2][0], "cmd_spawn")
                    self.assertEqual(ran[-1], ("dbg_toast", "Opening Fern…"))
                    self.assertEqual(toasts[-1], "Opening Fern…")
                    self.assertIsNone(dialog)

    def test_earlier_steps_and_their_order_unchanged(self):
        for keep_off in (False, True):
            for spawn_fails in (False, True):
                with self.subTest(keep_wifi_off=keep_off, spawn_fails=spawn_fails):
                    now = run_chain(parse(self.text), device(keep_off, spawn_fails))
                    before = run_chain(parse(self.before), device(keep_off, spawn_fails))
                    self.assertEqual(now[0][:len(before[0])], before[0])
                    self.assertEqual(now[0][len(before[0]):], [] if spawn_fails else [("dbg_toast", "Opening Fern…")])
                    self.assertEqual(now[2], before[2])
        wifi = [step for step in run_chain(parse(self.text), device())[0] if step[0] == "nickel_wifi"]
        self.assertEqual(wifi, [("nickel_wifi", "enable"), ("nickel_wifi", "autoconnect_silent")])
        self.assertNotIn("nickel_wifi", [step[0] for step in run_chain(parse(self.text), device(True))[0]])

    def test_failed_launch_keeps_its_error_and_shows_no_message(self):
        ran, toasts, dialog = run_chain(parse(self.text), device(spawn_fails=True))
        self.assertEqual(ran[-1][0], "cmd_spawn")
        self.assertNotIn("Opening Fern…", toasts)
        self.assertEqual(dialog, "could not start process")

    def test_model_matches_the_fork(self):
        source = ROOT / "forks/NickelMenu/src/nickelmenu.cc"
        actions = ROOT / "forks/NickelMenu/src/action_c.c"
        if not source.is_file() or not actions.is_file():
            self.skipTest("no NickelMenu fork checkout")
        code = source.read_text()
        for needed in ("if (err == NULL && res && res->type == NM_ACTION_RESULT_TYPE_SKIP)",
                       "} else if (!(success = err == NULL)) {",
                       "!((success && cur->on_success) || (!success && cur->on_failure))",
                       # A toast result outside the SSH hold list shows for 1.5 s through one helper.
                       "nm_show_toast(QString::fromUtf8(res->msg));",
                       "static void nm_show_toast(const QString &text, int duration = 1500) {",
                       "MainWindowController_toast(mwc, text, QStringLiteral(\"\"), duration);",
                       "nm_show_dialog(QString::fromUtf8(it->lbl), QString::fromUtf8(err));"):
            self.assertIn(needed, code)
        self.assertIn('NM_ACTION_(dbg_toast) {\n    return nm_action_result_toast("%s", arg);\n}', actions.read_text())


if __name__ == "__main__":
    unittest.main()
