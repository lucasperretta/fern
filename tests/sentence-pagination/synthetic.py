from io import BytesIO
import wave
from zipfile import ZIP_DEFLATED, ZIP_STORED, ZipFile
from xml.etree import ElementTree as ET


def create(epub):
    xhtml = "http://www.w3.org/1999/xhtml"
    epubns = "http://www.idpf.org/2007/ops"
    ET.register_namespace("", xhtml)
    ET.register_namespace("epub", epubns)
    html = ET.Element(f"{{{xhtml}}}html")
    head = ET.SubElement(html, f"{{{xhtml}}}head")
    ET.SubElement(head, f"{{{xhtml}}}title").text = "Renderer acceptance fixture"
    ET.SubElement(head, f"{{{xhtml}}}style").text = "p { text-indent: 1em; } p.first {text-indent:0;} em {font-style:italic;} strong {font-weight:bold;}"
    body = ET.SubElement(html, f"{{{xhtml}}}body")
    smil = ET.Element("smil", {"xmlns":"http://www.w3.org/ns/SMIL"})
    seq = ET.SubElement(ET.SubElement(smil, "body"), "seq")
    for i in range(171):
        if i % 19 == 0:
            paragraph = ET.SubElement(body, f"{{{xhtml}}}p", {"class": "first"} if i == 0 else {})
        anchor = "oversized" if i == 119 else f"cue-{i}"
        span = ET.SubElement(paragraph, f"{{{xhtml}}}span", {"id": anchor, f"{{{epubns}}}type": "storyteller:sentence-span"})
        span.text = "One " + "short " * (1500 if i == 119 else (3 * i % 21))
        word = ET.SubElement(span, f"{{{xhtml}}}em")
        word.text = "sample"
        word.tail = " "
        last = ET.SubElement(span, f"{{{xhtml}}}strong")
        last.text = "word."
        span.tail = " "
        par = ET.SubElement(seq, "par")
        ET.SubElement(par, "text", src=f"test.xhtml#{anchor}")
        ET.SubElement(par, "audio", src="sample.wav", clipBegin=f"{i}s", clipEnd=f"{i+1}s")
    with ZipFile(epub, "w", ZIP_DEFLATED) as z:
        z.writestr("mimetype", "application/epub+zip", compress_type=ZIP_STORED)
        z.writestr("META-INF/container.xml", '<container xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>')
        z.writestr("content.opf", '<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="book-id"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:identifier id="book-id">urn:suite:synthetic</dc:identifier><dc:title>Renderer acceptance fixture</dc:title><dc:language>en</dc:language><meta property="media:duration">00:02:51</meta><meta property="media:duration" refines="#alignment">00:02:51</meta></metadata><manifest><item id="chapter" href="test.xhtml" media-type="application/xhtml+xml" media-overlay="alignment"/><item id="alignment" href="test.smil" media-type="application/smil+xml"/><item id="audio" href="sample.wav" media-type="audio/wav"/></manifest><spine><itemref idref="chapter"/></spine></package>')
        z.writestr("test.xhtml", ET.tostring(html, encoding="utf-8"))
        z.writestr("test.smil", ET.tostring(smil, encoding="utf-8"))
        silence = BytesIO()
        with wave.open(silence, "wb") as wav:
            wav.setparams((1, 1, 8000, 0, "NONE", "not compressed"))
            wav.writeframes(bytes([128]) * 8000 * 171)
        z.writestr("sample.wav", silence.getvalue())
