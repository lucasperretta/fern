import posixpath
import urllib.parse
import xml.etree.ElementTree as ET
from collections import Counter
from zipfile import ZipFile


def package_anchors(epub):
    """Return IDs in spine/document order. Require every SMIL target to exist exactly once."""
    with ZipFile(epub) as z:
        container = ET.fromstring(z.read("META-INF/container.xml"))
        package = container.find(".//{*}rootfile").get("full-path")
        root = ET.fromstring(z.read(package))

        def relative(base, ref):
            return posixpath.normpath(posixpath.join(posixpath.dirname(base), urllib.parse.unquote(ref)))

        manifest = {i.get("id"): (relative(package, i.get("href")), i.get("media-type"))
                    for i in root.findall("./{*}manifest/{*}item")}
        targets = Counter()
        for path, mime in manifest.values():
            if mime != "application/smil+xml":
                continue
            for entry in ET.fromstring(z.read(path)).findall(".//{*}text"):
                href, anchor = urllib.parse.urldefrag(entry.attrib["src"])
                targets[relative(path, href), urllib.parse.unquote(anchor)] += 1
        ids = {}
        for n, item in enumerate(root.findall("./{*}spine/{*}itemref")):
            path, mime = manifest[item.attrib["idref"]]
            if mime != "application/xhtml+xml":
                continue
            doc = ET.fromstring(z.read(path))
            paragraph_starts = set()
            for paragraph in doc.findall(".//{*}p"):
                # Compare publisher first-line geometry for paragraphs with
                # multiple narrated spans and no visible text preceding them.
                nodes = [e for e in paragraph.iter() if (path, e.get("id")) in targets]
                if len(nodes) > 1 and not (paragraph.text or "").strip():
                    paragraph_starts.add(nodes[0].get("id"))
            for el in doc.iter():
                key = (path, el.get("id"))
                if key in targets:
                    native_id = f"_doc_fragment_{n}_ {key[1]}"
                    if native_id in ids:
                        raise ValueError(f"Duplicate target in rendered document: {native_id}")
                    ids[native_id] = (path, key[1] in paragraph_starts)
        if len(ids) != len(targets):
            raise ValueError(f"{len(ids)} in the spine, {len(targets)} distinct SMIL targets")
        return ids, sum(targets.values()), len({k[0] for k in targets})


def overlay_order(epub):
    """Re-read the author's original SMIL playback order per referenced spine item."""
    with ZipFile(epub) as z:
        container = ET.fromstring(z.read("META-INF/container.xml"))
        package = container.find(".//{*}rootfile").get("full-path")
        root = ET.fromstring(z.read(package))
        manifest = {e.get("id"):e for e in root.findall("./{*}manifest/{*}item")}
        def relative(base, href):
            return posixpath.normpath(posixpath.join(posixpath.dirname(base), urllib.parse.unquote(href)))
        spine = [manifest[e.get("idref")] for e in root.findall("./{*}spine/{*}itemref")]
        positions = {relative(package,e.get("href")):i for i,e in enumerate(spine)}
        groups = []
        for e in spine:
            key = e.get("media-overlay")
            if not key:
                continue
            path = relative(package,manifest[key].get("href"))
            targets = []
            for marker in ET.fromstring(z.read(path)).findall(".//{*}text"):
                doc, anchor = urllib.parse.urldefrag(marker.get("src"))
                targets.append(f"_doc_fragment_{positions[relative(path, doc)]}_ {urllib.parse.unquote(anchor)}")
            groups.append(targets)
        return groups
