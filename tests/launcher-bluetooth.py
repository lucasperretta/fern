"""One-shot launcher tests. Usage: python3 -B test-launch.py [path/to/launcher/files]."""
import importlib.util
import os
from pathlib import Path
import shlex
import stat
import subprocess
import sys
import tempfile
import unittest
from types import SimpleNamespace
from unittest.mock import patch

ROOT = Path(sys.argv.pop(1)).resolve() if len(sys.argv) > 1 else Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("prelaunch", ROOT / "bluetooth.py")
radio = importlib.util.module_from_spec(spec)
spec.loader.exec_module(radio)


class PowerTest(unittest.TestCase):
    def setUp(self):
        self.v = self.replace("VERSION")
        self.v.read_text.return_value = "serial,unused,6.0.279225,other,model,00000390\n"
        self.node = self.replace("RADIO")
        self.node.is_char_device.return_value = True
        self.hci = self.replace("HCI")
        self.hci.is_dir.return_value = True
        self.io = self.replace("os", wraps=os)
        self.io.O_WRONLY, self.io.O_NONBLOCK, self.io.O_NOFOLLOW = os.O_WRONLY, os.O_NONBLOCK, os.O_NOFOLLOW
        self.io.open.return_value = 9
        self.io.close.return_value = None
        self.io.write.return_value = 1
        self.io.fstat.return_value = SimpleNamespace(st_mode=stat.S_IFCHR, st_rdev=os.makedev(156, 0))
        self.cmd = self.replace("subprocess", wraps=subprocess)
        self.cmd.run.return_value = SimpleNamespace(returncode=0, stdout="  variant    boolean true\n")
        self.t = self.replace("time")

    def replace(self, name, **kwargs):
        p = patch.object(radio, name, **kwargs)
        self.addCleanup(p.stop)
        return p.start()

    def test_ready(self):
        self.assertTrue(radio.power_radio())
        self.io.open.assert_not_called()
        self.t.sleep.assert_not_called()
        self.assertIn("org.freedesktop.DBus.Properties.Get", self.cmd.run.call_args.args[0])

    def test_native_finishes_during_grace(self):
        self.hci.is_dir.side_effect = [False, True, True]
        self.assertTrue(radio.power_radio())
        self.io.write.assert_not_called()

    def test_cold_with_stopped_daemon(self):
        self.hci.is_dir.side_effect = [False, False, False, True, True]
        def run(args, **kwargs):
            if args[0] == "pidof":
                return SimpleNamespace(returncode=1)
            if args[0] == "/etc/init.d/bluetooth":
                self.assertEqual(args[1], "start")
                return SimpleNamespace(returncode=0)
            if args[-1] == "variant:boolean:true":
                return SimpleNamespace(returncode=0, stdout="")
            return SimpleNamespace(returncode=0, stdout="variant boolean " + ("true" if self.cmd.run.call_count >= 5 else "false"))
        self.cmd.run.side_effect = run
        self.assertTrue(radio.power_radio())
        self.io.open.assert_called_once_with(self.node, os.O_WRONLY | os.O_NONBLOCK | os.O_NOFOLLOW)
        self.io.write.assert_called_once_with(9, b"1")
        self.io.close.assert_called_once_with(9)
        self.assertEqual(sum("variant:boolean:true" in c.args[0] for c in self.cmd.run.call_args_list),1)

    def test_unsupported_version_or_model(self):
        for bad in ("other", "serial,unused,6.0.279225,other,model,00000391", "serial,unused,7,other,model,00000390"):
            self.v.read_text.return_value = bad
            self.assertTrue(radio.power_radio())
        self.io.open.assert_not_called()
        self.cmd.run.assert_not_called()

    def test_missing_or_wrong_device(self):
        self.node.is_char_device.return_value = False
        self.assertFalse(radio.power_radio())
        self.io.open.assert_not_called()
        self.node.is_char_device.return_value = True
        self.hci.is_dir.return_value = False
        for typ, dev in ((stat.S_IFREG,0), (stat.S_IFCHR,os.makedev(1,3))):
            self.io.fstat.return_value = SimpleNamespace(st_mode=typ, st_rdev=dev)
            self.assertFalse(radio.power_radio())
        self.io.write.assert_not_called()
        self.cmd.run.assert_not_called()

    def test_delayed_and_never_confirmed_power(self):
        for ok, output in ((1,"variant boolean true"),(0,"variant boolean false")):
            self.cmd.run.return_value = SimpleNamespace(returncode=ok, stdout=output)
            self.assertFalse(radio.power_radio())
            self.assertEqual(sum("variant:boolean:true" in c.args[0] for c in self.cmd.run.call_args_list), int(ok==0))
            self.cmd.run.reset_mock()

    def test_native_action_and_launch_anyway(self):
        # The Opening Fern message follows the launch; tests/launcher-opening.py covers it.
        native, *wifi, launch, opening = (ROOT/"koreader").read_text().splitlines()
        self.assertEqual(opening.strip(), "chain_success:dbg_toast:Opening Fern…")
        self.assertEqual(native.split(":")[-2:],["nickel_bluetooth","enable"])
        # Native Wi-Fi is requested after Bluetooth and before the helper chain, unless
        # Fern's Wi-Fi switch is off or the radio needs a restart (tests/wifi-radio.py).
        self.assertEqual([line.strip() for line in wifi],
                         ["chain_always:cmd_output:3000:quiet:/usr/bin/python3 -I "
                          "/mnt/onboard/.adds/kobo-launch/wifi.py --keep-off",
                          "chain_success:skip:2",
                          "chain_always:nickel_wifi:enable", "chain_always:nickel_wifi:autoconnect_silent"])
        prefix, cmd = launch.strip().split("quiet:",1)
        self.assertEqual(prefix, "chain_always:cmd_spawn:")
        with tempfile.TemporaryDirectory() as tmp:
            tmp = Path(tmp)
            for name, script in (("reader",'echo reader >> "$RESULT"'),("logger",'echo warning >> "$RESULT"')):
                p=tmp/name
                p.write_text("#!/bin/sh\n"+script+"\n");p.chmod(0o755)
            # Keep every device path out of the host run; fail if one is no longer present.
            for device, host in (("/usr/bin/python3 -I /mnt/onboard/.adds/kobo-launch/bluetooth.py", tmp/"probe"),
                                 ("/usr/bin/python3 -I /mnt/onboard/.adds/kobo-launch/wifi.py", tmp/"wifi"),
                                 ("/mnt/onboard/.adds/kobo-launch/wifi-launch.trace", tmp/"trace"),
                                 ("/mnt/onboard/.adds/koreader/koreader.sh", tmp/"reader")):
                self.assertIn(device, cmd)
                cmd = cmd.replace(device, shlex.quote(str(host)))
            self.assertNotIn("/mnt/onboard", cmd)
            env = dict(os.environ, PATH=str(tmp)+":"+os.environ["PATH"], RESULT=str(tmp/"result"))
            for condition, wifi_status in (("success", 0), ("error", 0), ("timeout", 0), ("missing", 0), ("success", 1)):
                p = tmp/"probe"
                if condition == "missing":
                    p.unlink(missing_ok=True)
                else:
                    p.write_text("#!/bin/sh\n"+{"success":"exit 0","error":"exit 1","timeout":"kill -ALRM $$"}[condition]+"\n")
                    p.chmod(0o755)
                (tmp/"wifi").write_text("#!/bin/sh\nexit %d\n" % wifi_status); (tmp/"wifi").chmod(0o755)
                subprocess.run(["/bin/sh","-c",cmd],env=env,check=True,capture_output=True)
                result=tmp/"result"
                ok = condition=="success" and wifi_status==0
                self.assertEqual(result.read_text().splitlines(),["reader"] if ok else ["warning","reader"])
                result.unlink()

if __name__ == "__main__":
    unittest.main()
