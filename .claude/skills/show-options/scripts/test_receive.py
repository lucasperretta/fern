#!/usr/bin/env python3
"""A pick that arrives cut off is refused, and the next whole one is taken.

    python3 test_receive.py [another receive.py]
"""
import pathlib
import re
import socket
import struct
import subprocess
import sys
import tempfile

script = sys.argv[1] if len(sys.argv) > 1 else pathlib.Path(__file__).with_name("receive.py")


def send(port, path, text, size, reset=False):
    """Announce size bytes, send text, end the connection; return the answer's first line."""
    with socket.create_connection(("127.0.0.1", port), 5) as line:
        line.sendall(b"POST %s HTTP/1.1\r\nHost: 127.0.0.1:%d\r\nContent-Length: %d\r\n\r\n%s"
                     % (path.encode(), port, size, text))
        if reset:  # break off at once, as a lost connection does
            line.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, struct.pack("ii", 1, 0))
            return ""
        line.shutdown(socket.SHUT_WR)
        return line.makefile("rb").readline().decode()


with tempfile.TemporaryDirectory() as folder:
    page, ready = pathlib.Path(folder, "page.html"), pathlib.Path(folder, "ready.html")
    page.write_text('<body data-receiver="">', "utf-8")
    run = subprocess.Popen([sys.executable, str(script), str(page), str(ready), "--minutes", "0.2"],
                           stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    try:
        run.stdout.readline()  # READY
        port, path = re.search(r"127\.0\.0\.1:(\d+)(/[^\"]+)", ready.read_text("utf-8")).groups()
        whole = "Header: B, höher".encode()
        cut = send(int(port), path, whole[:6], len(whole))
        assert " 400 " in cut, "a cut-off pick was not refused: " + (cut.strip() or "no answer")
        send(int(port), path, whole[:6], len(whole), reset=True)
        assert " 200 " in send(int(port), path, whole, len(whole)), "the whole pick was not taken"
        out, errors = run.communicate(timeout=20)
        assert out.endswith("PICK\n" + whole.decode() + "\n"), "wrong pick: " + out
        assert not errors, errors
    finally:
        run.kill()
print("OK")
