"""The CREngine builds of the saved layout tests: the checkout's working tree, and the revision from
before the change a test covers."""
import io
import os
from pathlib import Path
import subprocess
import sys
import tarfile

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parents[1] / "reading/support"))
from page_layout import ENGINE, missing as missing_for_a_build, run, xxhash_folder  # noqa: E402


def missing(source, marker, revision):
    """What the two builds cannot do without and do not find here, or an empty string. The marker is a
    name that the change added: without it the checkout lacks the change, and the test could only fail."""
    lacks = missing_for_a_build()
    if lacks:
        return lacks
    if marker not in (ENGINE / "crengine/src" / source).read_text(encoding="utf-8", errors="replace"):
        return f"the CREngine checkout lacks the change it checks (no {marker} in {source})"
    if subprocess.run(["git", "-C", str(ENGINE), "cat-file", "-e", revision + "^{commit}"],
                      stderr=subprocess.DEVNULL).returncode:
        return f"the CREngine checkout lacks revision {revision}, which it compares with"
    return ""


def build(probe, folder, revision=None):
    """Build a probe of this folder against the working tree, or against a revision. A failure raises."""
    folder, tree = Path(folder) / (revision or "working-tree"), ENGINE
    folder.mkdir()
    if revision:
        tree = folder / "source"
        with tarfile.open(fileobj=io.BytesIO(run(["git", "-C", ENGINE, "archive", revision, "crengine"]))) as tar:
            tar.extractall(tree)
    run(["bash", HERE / "build-probe.sh", tree, folder / "build", HERE.parent / probe],
        env=dict(os.environ, XXHASH_INCLUDE=xxhash_folder()))
    return str(folder / "build/probe")
