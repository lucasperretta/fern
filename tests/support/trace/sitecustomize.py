"""Notes every file a Python test opens, for the runner's check of the covers: lines.

Python imports this by itself at its start: tests/run_host.py puts this folder on PYTHONPATH and
names the output file in FERN_TRACE. One path per line, whole and with its links followed; a line
that starts with "$" is a command: the folder it runs in, a tab and its text, or its words with a
"\\x1f" before each.
Without FERN_TRACE it does nothing.
"""
import _thread
import os
import sys


def _folder_of(descriptor):
    """The path of an open folder."""
    try:
        return os.readlink("/proc/self/fd/%d" % descriptor)
    except OSError:
        import fcntl
        try:
            return os.fsdecode(fcntl.fcntl(descriptor, getattr(fcntl, "F_GETPATH", 50), b"\0" * 1024).rstrip(b"\0"))
        except OSError:
            return ""


def _watch(out):
    trace = os.open(out, os.O_WRONLY | os.O_APPEND | os.O_CREAT, 0o600)

    # Links are followed now: "link/../b.lua" is not "b.lua", and the test may remove its link.
    def here(path="."):
        try:
            return os.path.realpath(os.fsdecode(path))
        except OSError:         # the current folder is gone
            return ""

    def can_read(mode, flags):
        if isinstance(mode, str) and mode:
            return mode[0] == "r" or "+" in mode
        return not isinstance(flags, int) or flags & os.O_ACCMODE != os.O_WRONLY

    own = _thread._local()      # each thread its own, so that none hides what another opens

    def note(text):
        try:
            os.write(trace, (text.replace("\n", " ") + "\n").encode("utf-8", "surrogateescape"))
        except OSError:         # a child closed the file; its reads are lost, the test goes on
            pass

    def hook(event, args):
        if event == "open" and isinstance(args[0], (str, bytes)):
            if can_read(args[1], args[2]) and not (args[1] is None and getattr(own, "inside", False)):
                note(here(args[0]))
        elif event == "subprocess.Popen":
            words = args[1]
            if isinstance(words, (str, bytes, os.PathLike)):
                command = os.fsdecode(words)
            else:
                command = "".join("\x1f" + (os.fsdecode(w) if isinstance(w, (str, bytes, os.PathLike)) else str(w))
                                  for w in words)
            note("$%s\t%s" % (here(args[2] or "."), command))
        elif event == "os.system":
            note("$%s\t%s" % (here(), os.fsdecode(args[0])))

    class Open:
        """os.open. The event above does not tell the folder that dir_fd= names, so this does.
        An object, not a function: pathlib keeps it in a class, where a function would turn into
        a method."""
        def __init__(self, original):
            self.original = original

        def __call__(self, path, flags, mode=0o777, *, dir_fd=None):
            if dir_fd is None:
                return self.original(path, flags, mode)
            if can_read(None, flags):
                note(here(os.path.join(_folder_of(dir_fd), os.fsdecode(path))))
            own.inside = True       # the event would take the path from the current folder
            try:
                return self.original(path, flags, mode, dir_fd=dir_fd)
            finally:
                own.inside = False

    original = os.open
    os.open = Open(original)
    for functions in (os.supports_dir_fd, os.supports_fd, os.supports_follow_symlinks):
        if original in functions:
            functions.add(os.open)      # shutil asks these sets what it may use
    sys.addaudithook(hook)


if os.environ.get("FERN_TRACE"):
    _watch(os.environ["FERN_TRACE"])
