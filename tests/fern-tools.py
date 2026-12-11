"""Fern tools on the Kobo Home long-press list: runs nickelmenu/fern-tools/test-tools.py.

That test lives next to the helper it checks, so it also runs on its own
(python3 -B test-tools.py). This wrapper lets tests/run-host.sh find it by name.
Every device path is redirected into a temporary fake tree; nothing touches a Kobo.
"""
import os
import subprocess
import sys

test = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "nickelmenu", "fern-tools", "test-tools.py")
sys.exit(subprocess.call([sys.executable, "-B", test]))
