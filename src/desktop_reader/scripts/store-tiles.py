"""Makes the Microsoft Store's logo images in assets/appx/ from assets/icon.png. Run it again if the icon changes."""
from pathlib import Path

from PIL import Image

assets = Path(__file__).resolve().parent.parent / 'assets'
icon = Image.open(assets / 'icon.png').convert('RGBA')
icon = icon.crop(icon.getbbox())
out = assets / 'appx'
out.mkdir(exist_ok=True)


def tile(name, width, height, share):
    """The icon centred on a clear tile, its longer side filling `share` of the tile's shorter side."""
    scale = min(width, height) * share / max(icon.size)
    small = icon.resize((max(1, round(icon.width * scale)), max(1, round(icon.height * scale))), Image.LANCZOS)
    canvas = Image.new('RGBA', (width, height), (0, 0, 0, 0))
    canvas.alpha_composite(small, ((width - small.width) // 2, (height - small.height) // 2))
    canvas.save(out / name, optimize=True)


for suffix, factor in (('', 1), ('.scale-200', 2)):
    tile(f'StoreLogo{suffix}.png', 50 * factor, 50 * factor, 0.9)
    tile(f'Square150x150Logo{suffix}.png', 150 * factor, 150 * factor, 0.66)
    tile(f'Wide310x150Logo{suffix}.png', 310 * factor, 150 * factor, 0.66)
tile('Square44x44Logo.png', 44, 44, 0.9)
# Without these the taskbar draws the icon small, on a plate of its own.
for size in (16, 24, 32, 48, 256):
    tile(f'Square44x44Logo.targetsize-{size}_altform-unplated.png', size, size, 1.0)
