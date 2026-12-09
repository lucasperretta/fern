"""Rasterize the approved Home artwork. Requires CairoSVG, Cairo and Pillow."""
from io import BytesIO
import json
from pathlib import Path

import cairosvg
from PIL import Image

root = Path(__file__).resolve().parents[1]
target = root / "assets" / "home-backgrounds"
target.mkdir(parents=True, exist_ok=True)
styles = json.loads(Path(__file__).with_name("styles.json").read_text())
for style in styles:
    for number, (_, artwork) in enumerate(style["options"], 1):
        artwork = artwork.replace("<svg ", '<svg xmlns="http://www.w3.org/2000/svg" ', 1)
        png = cairosvg.svg2png(bytestring=artwork.encode(), output_width=768, output_height=912)
        with Image.open(BytesIO(png)) as image:
            image.convert("RGB").save(
                target / f"{style['id'].lower()}-{number}.jpg",
                quality=90, subsampling=0, optimize=True,
            )
