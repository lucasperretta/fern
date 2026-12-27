#!/usr/bin/env python3
"""Wait for one pick from a page, print it and end.

    python3 receive.py page.html ready.html [--minutes 25]

Writes ready.html (the page with this receiver's address in it), prints
"READY <address>" and waits. Then it prints "PICK" and the text the page sent,
or "NO PICK" when the time is over. Only this computer can reach it, and only
the page knows the secret part of the address. A pick that arrives cut off is
refused, and the wait goes on. Keep --minutes below the time limit your tool
sets for a background command.
"""
import argparse
import http.server
import pathlib
import secrets
import threading

args = argparse.ArgumentParser()
args.add_argument("page")
args.add_argument("ready")
args.add_argument("--minutes", type=float, default=25)
args = args.parse_args()
MARK, LIMIT = 'data-receiver=""', 10000
secret = "/" + secrets.token_urlsafe(16) + "/"
picks, lock, ended = [], threading.Lock(), threading.Event()


class Receiver(http.server.BaseHTTPRequestHandler):
    def reply(self, status, body=b"", kind="text/plain", length=True):
        self.send_response(status)
        if self.path.startswith(secret):  # a page inside a chat has no address of its own
            self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Content-Type", kind + "; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        if length:
            self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)
        self.wfile.flush()

    def local(self):
        """Refuse other names that merely point at this computer."""
        return self.headers.get("Host") in ("127.0.0.1:%d" % port, "localhost:%d" % port)

    def do_GET(self):
        if self.local() and self.path == "/":
            self.reply(200, page.replace(MARK, 'data-receiver="%s"' % secret, 1).encode(), "text/html")
        elif self.local() and self.path == secret + "open":
            self.reply(200, length=False)
            ended.wait()  # the page sees this request end when the receiver does
        else:
            self.reply(404)

    def do_POST(self):
        size = int(self.headers.get("Content-Length") or 0)
        if not self.local() or self.path != secret or not 0 < size <= LIMIT:
            print("REFUSED a pick: wrong address, empty or too long", flush=True)
            return self.reply(400)
        try:
            body = self.rfile.read(size)
        except ConnectionError:
            body = b""
        if len(body) < size:
            print("REFUSED a pick: it arrived cut off", flush=True)
            try:
                return self.reply(400)
            except ConnectionError:  # nobody is left to answer
                return
        text = body.decode("utf-8", "replace")
        with lock:
            first = not picks
            if first:
                picks.append(text)
        self.reply(200 if first else 409)
        if first:
            threading.Thread(target=server.shutdown).start()

    def log_message(self, *_):
        pass


page = pathlib.Path(args.page).read_text("utf-8")
if MARK not in page:
    raise SystemExit("The page needs " + MARK + " on its body element.")
server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Receiver)
server.daemon_threads = True
port = server.server_port
address = "http://127.0.0.1:%d" % port
pathlib.Path(args.ready).write_text(
    page.replace(MARK, 'data-receiver="%s%s"' % (address, secret), 1), "utf-8")
print("READY " + address + "/", flush=True)
timer = threading.Timer(args.minutes * 60, server.shutdown)
timer.daemon = True
timer.start()
server.serve_forever()
ended.set()
server.server_close()
print("PICK\n" + picks[0] if picks else "NO PICK", flush=True)
