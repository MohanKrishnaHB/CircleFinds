from PIL import Image
from pathlib import Path

root = Path(r"c:/Users/mohan/Documents/Projects/CircleFinds/frontend/circle-finds-v2/assets/images")
src_path = root / "app_launcher_icon.png"
src = Image.open(src_path).convert("RGBA")

# Trim transparent bounds, then center a slightly smaller mark to avoid Android zoom.
bbox = src.getbbox()
trimmed = src.crop(bbox) if bbox else src

def make_transparent_icon(size, inner_size, out_name):
    canvas = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    icon = trimmed.resize((inner_size, inner_size), Image.LANCZOS)
    offset = ((size - inner_size) // 2, (size - inner_size) // 2)
    canvas.alpha_composite(icon, offset)
    canvas.save(root / out_name)

make_transparent_icon(1024, 700, "app_launcher_icon.png")
make_transparent_icon(1024, 620, "adaptive_foreground_icon.png")

ios_canvas = Image.new("RGBA", (1024, 1024), (255, 255, 255, 255))
ios_icon = trimmed.resize((680, 680), Image.LANCZOS)
ios_offset = ((1024 - 680) // 2, (1024 - 680) // 2)
ios_canvas.alpha_composite(ios_icon, ios_offset)
ios_canvas.convert("RGB").save(root / "app_launcher_ios.png")

print("Updated launcher icon assets with safer padding for Android and iOS.")
