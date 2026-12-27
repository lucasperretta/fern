# run-host:
# covers: nickelmenu/usb-recovery/control.sh nickelmenu/usb-recovery/usb-connect
# tier: tools
# needs: env:KOBO_STOCK_NICKEL_HELPERS
"""Run isolated fixtures with the extracted stock plug handler and event helper."""
from pathlib import Path
import fcntl, os, subprocess, tempfile, time, unittest

HERE=Path(__file__).resolve().parent
STOCK = Path(os.environ["KOBO_STOCK_NICKEL_HELPERS"])


class Tests(unittest.TestCase):
    def setUp(self):
        self.t=tempfile.TemporaryDirectory(); self.root=Path(self.t.name)
        self.fds=[]; self.native=0
        def write(p, text, mode=0o600):
            dest=self.root/p
            dest.parent.mkdir(parents=True,exist_ok=True)
            dest.write_text(text); dest.chmod(mode)
            return dest
        self.write=write
        def executable(p, text):return write(p,"#!/bin/sh\n"+text+"\n",0o700)
        self.ext=write("sys/class/extcon/extcon0/state","USB=1\nUSB-HOST=0\nSDP=1\nDCP=0\nCDP=0\n")
        self.gadget=write("sys/kernel/config/usb_gadget/kobo/UDC","\n")
        self.lun=write("sys/kernel/config/usb_gadget/kobo/functions/mass_storage.0/lun.0/file","\n")
        self.modules=write("proc/modules","")
        self.mount=write("proc/mounts","dev /mnt/onboard vfat rw,foo 0 0\n")
        self.version=write("mnt/onboard/.kobo/version","xxx,x,6.0.279225,x,x,abc390\n")
        self.conf=write("mnt/onboard/.kobo/Kobo/Kobo eReader.conf","[DeveloperSettings]\n")
        self.nickel=write("proc/123/status","State:\tS (sleeping)\n")
        self.flag=write("proc/123/fdinfo/9","flags:\t0100000\n")
        self.lock=write("run/kobo/udev/lock","")
        self.plug=write("run/kobo/udev/plug","remove\n")
        self.ac=write("run/kobo/udev/ac","add\n")
        self.fifo=self.root/"run/kobo/udev/fifo";os.mkfifo(self.fifo,0o600)
        self.fd=os.open(self.fifo,os.O_RDONLY|os.O_NONBLOCK);self.fds.append(self.fd)
        self.procfd=self.root/"proc/123/fd/9";self.procfd.parent.mkdir();self.procfd.symlink_to(self.fifo)
        executable("bin/pidof",'case "$1" in nickel) echo 123;; *) exit 1;; esac')
        flock=write("bin/flock",'''#!/usr/bin/env python3
import sys,fcntl
try: fcntl.flock(int(sys.argv[-1]),fcntl.LOCK_EX|fcntl.LOCK_NB)
except BlockingIOError: sys.exit(1)
''',0o700)
        common=(STOCK/"udev-common.sh").read_text().replace('/run/kobo/udev',str(self.root/"run/kobo/udev")).replace('/dev/console',str(self.root/"console"))
        common_path=write("firmware/udev-common.sh",common)
        handler=(STOCK/"udev-plug.sh").read_text().replace('/usr/libexec/nickel/udev-common.sh',str(common_path))
        self.stock=write("firmware/stock-plug.sh",handler,0o700)
        wrapper=executable("firmware/udev-plug.sh",f'printf "%s\\n" "$STATE" > {self.root}/forwarded\nexec {self.stock}')
        script=(HERE/"control.sh").read_text()
        for path in ["/sys/class/extcon/extcon0/state","/sys/kernel/config/usb_gadget","/run/kobo/udev","/proc/"]:
            script=script.replace(path,str(self.root)+path)
        script=script.replace('board=/mnt/onboard','board='+str(self.root)+"/mnt/onboard").replace('/usr/libexec/nickel/udev-plug.sh',str(wrapper))
        self.script=write("candidate",script,0o700)
        self.env=dict(os.environ,PATH=str(self.root/"bin")+":"+os.environ['PATH'])
    def tearDown(self):
        for fd in self.fds: os.close(fd)
        self.t.cleanup()
    def run_control(self, mode):
        return subprocess.run(["/bin/sh",str(self.script),mode],env=self.env,capture_output=True,timeout=3)
    def menu(self, native_available=True):
        # Parse the staged config. Chain policies act on the last executed action's status.
        ok=True; events=[]
        for line in (HERE/"usb-connect").read_text().splitlines():
            fields=[f.strip() for f in line.split(":")]
            policy=fields.pop(0)
            if (policy=="chain_success" and not ok) or (policy=="chain_failure" and ok): continue
            if policy=="menu_item":
                self.assertEqual(fields[:2],["main","USB connect"]);fields=fields[2:]
            action,arg=fields[0],fields[1:]
            if action=="cmd_output":
                self.assertEqual(arg[:2],["3500","quiet"])
                mode=arg[-1].split()[-1]
                ok=self.run_control(mode).returncode==0;events.append((mode,ok))
            elif action=="nickel_misc":
                self.assertEqual(arg,["force_usb_connection"]);ok=native_available;self.native+=1;events.append(("native-action",ok))
            else:
                self.assertEqual(action,"dbg_toast");events.append(("blocked",True));ok=True
        return events
    def read_event(self):
        until=time.monotonic()+1
        while time.monotonic()<until:
            try: data=os.read(self.fd,1000)
            except BlockingIOError:data=b''
            if data:return data
            time.sleep(.015)
        return b''
    def verify_no_forward(self):
        self.assertFalse((self.root/"forwarded").exists());self.assertEqual(self.native,0)
    def test_sdp_remove_stock_once(self):
        self.assertEqual(self.menu(),[("native",False),("reconcile",True)])
        self.assertEqual(self.plug.read_text(),"add\n")
        self.assertEqual(self.read_event(),b"usb plug add\n")
        self.assertEqual((self.root/"forwarded").read_text(),"USB=1\nSDP=1\nDCP=0\nCDP=0\n")
        self.assertEqual(self.native,0)
    def test_cdp_remove_stock_once(self):
        self.ext.write_text("USB=1\nSDP=0\nDCP=0\nCDP=1\n")
        self.assertEqual(self.menu()[-1],("reconcile",True));self.assertEqual(self.read_event(),b"usb plug add\n")
    def test_add_invokes_native_only(self):
        self.plug.write_text("add\n");self.assertEqual(self.menu(),[("native",True),("native-action",True)])
        self.assertEqual(self.plug.read_text(),"add\n");self.assertFalse((self.root/"forwarded").exists())
    def test_native_missing_does_not_synthesize_remove(self):
        self.plug.write_text("add\n");self.assertEqual(self.menu(False)[-1],("blocked",True))
        self.assertEqual(self.plug.read_text(),"add\n");self.assertFalse((self.root/"forwarded").exists())
    def test_firmware_deduplicates_existing_add(self):
        self.plug.write_text("add\n")
        result=subprocess.run([str(self.stock)],env=dict(self.env,STATE=self.ext.read_text()),capture_output=True,timeout=3)
        self.assertEqual(result.returncode,0);self.assertEqual(os.read(self.fd,100),b"")
    def test_guards_stop_both_branches(self):
        for saved in ("remove","add"):
            self.plug.write_text(saved+"\n")
            for p,bad in [(self.ext,"USB=0\nSDP=1\n"),(self.ext,"USB=1\nDCP=1\n"),(self.ext,"USB=1\nSDP=1\nCDP=1\n"),
                          (self.ext,"USB=1\nSDP=1\nSDP=0\n"),(self.ext,"USB=1\nSDP=1;garbage\n"),(self.ext,"USB=1\n"),
                          (self.gadget,"active-udc"),(self.lun,"/dev/sda"),(self.modules,"g_mass_storage 123 0 - Live"),
                          (self.mount,"dev /mnt/onboard vfat ro 0 0"),(self.version,"x,x,6.0.0,x,x,390"),
                          (self.conf,"[DeveloperSettings]\nAutoUsbGadget=true\n"),(self.nickel,"State:\tT (stopped)\n")]:
                with self.subTest(saved=saved,path=p.relative_to(self.root),value=bad):
                    orig=p.read_bytes();p.write_text(bad)
                    self.assertEqual(self.menu()[-1],("blocked",True));self.verify_no_forward();self.assertEqual(self.plug.read_text(),saved+"\n")
                    p.write_bytes(orig)
            backlog=self.write("run/kobo/udev/backlog","usb plug add\n")
            self.assertEqual(self.menu()[-1],("blocked",True));backlog.unlink()
            with self.lock.open("r") as f:
                fcntl.flock(f,fcntl.LOCK_EX)
                self.assertEqual(self.menu()[-1],("blocked",True));self.verify_no_forward()
    def test_fifo_and_unknown_state(self):
        self.flag.write_text("flags:\t0100001\n")
        self.assertEqual(self.menu()[-1],("blocked",True));self.verify_no_forward()
        self.flag.write_text("flags:\t0100000\n");self.procfd.unlink()
        self.assertEqual(self.menu()[-1],("blocked",True));self.verify_no_forward()
        self.plug.write_text("unknown\n")
        self.assertEqual(self.menu()[-1],("blocked",True));self.verify_no_forward()

if __name__=="__main__": unittest.main(verbosity=2)
