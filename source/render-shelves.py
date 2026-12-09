"""Generate recessed back panels and repeatable shelf edges."""
from pathlib import Path
import math
import random

from PIL import Image, ImageChops, ImageDraw, ImageFilter

target = Path(__file__).resolve().parents[1] / 'assets/home-backgrounds'
random.seed(65)
for name, panel, edge in (
    ('shelf-mono', (238, 238, 238), (186, 186, 186)),
    ('shelf-wood', (232, 214, 184), (170, 126, 82)),
):
    for suffix, size, base in (('', (768, 912), panel), ('-ledge', (768, 26), edge)):
        width, height = size
        image = Image.new('RGB', size)
        pixels = image.load()
        grain = [random.uniform(-1, 1) for _ in range(height + width)]
        for y in range(height):
            for x in range(width):
                recess = -7 * (abs(2 * x / width - 1) ** 5) - 4 * (y / height)
                if suffix:
                    thickness = y / (height - 1)
                    edge_distance = min(x, width - 1 - x)
                    bevel = math.exp(-edge_distance / 9)
                    recess = 13 * math.exp(-((thickness - .2) / .15) ** 2) - 21 * thickness ** 1.4
                    recess -= bevel * (14 + 10 * thickness)
                    if x < width / 2:
                        recess += 7 * bevel
                if name == 'shelf-wood':
                    wave = 3 * math.sin(.018 * x + .23 * y + 2 * math.sin(x / 170))
                    detail = wave + 2.4 * grain[y + int(6 + 5 * math.sin(x / 141))] + random.uniform(-.8, .8)
                    if suffix:
                        recess += detail
                pixels[x, y] = tuple(round(max(0, min(255, channel + recess))) for channel in base)
        if suffix:
            supersample = 4
            mask = Image.new('L', (width * supersample, height * supersample))
            ImageDraw.Draw(mask).rounded_rectangle(
                (0, 0, width * supersample - 1, (height - 1) * supersample),
                radius=6 * supersample, fill=255,
            )
            mask = mask.filter(ImageFilter.GaussianBlur(1.7)).resize(size, Image.Resampling.LANCZOS)
            image.putalpha(mask)
            image.save(target / f'{name}{suffix}.png', optimize=True)
        else:
            image.save(target / f'{name}{suffix}.jpg', quality=90, subsampling=0, optimize=True)
            # Broad, irregular grain bands hold up after scaling and e-ink quantization.
            rng = random.Random(731)
            grain = Image.new("L", size)
            draw = ImageDraw.Draw(grain)
            y = -25
            while y < height + 25:
                y += rng.randint(17, 40)
                phase = rng.uniform(0, 2 * math.pi)
                amplitude = rng.uniform(7, 18)
                drift = rng.uniform(-24, 24)
                center = [
                    (x, y + amplitude * math.sin(phase + x / 160)
                         + drift * (x / width - .5) ** 3 + 3 * math.sin(phase - x / 68))
                    for x in range(0, width + 16, 16)
                ]
                half_width = rng.uniform(1.5, 4.8)
                draw.polygon(
                    [(x, v - half_width) for x, v in center]
                    + [(x, v + half_width) for x, v in reversed(center)],
                    fill=rng.randint(14, 32),
                )
            grain = grain.filter(ImageFilter.GaussianBlur(.8))
            multiplier = ImageChops.invert(grain)
            tint = Image.merge("RGB", (multiplier, multiplier, multiplier))
            image = ImageChops.multiply(image, tint)
            image.save(target / f'{name}-grain.jpg', quality=92, subsampling=0, optimize=True)
