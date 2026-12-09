# Иконка «AirPods для Windows»: скруглённый квадрат с градиентом и белые наушники (как значок в трее).
import io, struct, sys
import numpy as np
from PIL import Image, ImageDraw, ImageFilter

TOP_LEFT = (0x5B, 0x8C, 0xFF)      # голубой
BOTTOM_RIGHT = (0x8E, 0x4D, 0xF5)  # фиолетовый

def tile(size, ss, ring):
    S = size * ss
    margin = {16: 0.0, 20: 0.02, 24: 0.03, 32: 0.04, 40: 0.05, 48: 0.05, 64: 0.06}.get(size, 0.07) * S
    radius = 0.23 * (S - 2 * margin)
    # градиент по диагонали
    y, x = np.mgrid[0:S, 0:S].astype(np.float32)
    t = np.clip((x + y) / (2 * (S - 1)), 0, 1)[..., None]
    a = np.array(TOP_LEFT, np.float32); b = np.array(BOTTOM_RIGHT, np.float32)
    rgb = (a * (1 - t) + b * t).astype(np.uint8)
    grad = Image.fromarray(rgb, 'RGB').convert('RGBA')
    mask = Image.new('L', (S, S), 0)
    ImageDraw.Draw(mask).rounded_rectangle([margin, margin, S - 1 - margin, S - 1 - margin], radius=radius, fill=255)
    img = Image.new('RGBA', (S, S), (0, 0, 0, 0))
    img.paste(grad, (0, 0), mask)
    d = ImageDraw.Draw(img)
    inner = S - 2 * margin
    cx = cy = S / 2
    if ring:
        # кольцо заряда вокруг наушников (как у значка в трее); полупрозрачное - на отдельном слое
        import math
        rr = inner * 0.37
        w = max(ss, inner * 0.05)
        box = [cx - rr, cy - rr, cx + rr, cy + rr]
        track = Image.new('RGBA', (S, S), (0, 0, 0, 0))
        ImageDraw.Draw(track).ellipse(box, outline=(255, 255, 255, 255), width=int(w))
        track.putalpha(track.getchannel('A').point(lambda v: v * 70 // 255))
        img.alpha_composite(track)
        arc = Image.new('RGBA', (S, S), (0, 0, 0, 0))
        ad = ImageDraw.Draw(arc)
        ad.arc(box, -90, 180, fill=(255, 255, 255, 255), width=int(w))
        for ang in (-90, 180):                        # скруглённые концы дуги
            r_mid = rr - w / 2
            px = cx + r_mid * math.cos(math.radians(ang)); py = cy + r_mid * math.sin(math.radians(ang))
            ad.ellipse([px - w / 2, py - w / 2, px + w / 2, py + w / 2], fill=(255, 255, 255, 255))
        img.alpha_composite(arc)
        d = ImageDraw.Draw(img)
        g = inner * 0.42
    else:
        g = inner * (0.66 if size <= 20 else 0.60)
    gx, gy = cx - g / 2, cy - g / 2 + g * 0.02
    stroke = max(ss * (1.6 if size <= 20 else 1.4), g * (0.13 if size <= 24 else 0.11))
    arc_box = [gx + 0.14 * g, gy + 0.10 * g, gx + 0.86 * g, gy + 0.90 * g]
    d.arc(arc_box, 180, 360, fill=(255, 255, 255, 255), width=int(round(stroke)))
    cw, ch = 0.26 * g, 0.42 * g
    for x0 in (gx + 0.06 * g, gx + g - 0.06 * g - cw):
        d.rounded_rectangle([x0, gy + 0.47 * g, x0 + cw, gy + 0.47 * g + ch], radius=cw * 0.42, fill=(255, 255, 255, 255))
    return img.resize((size, size), Image.LANCZOS)

def build(sizes, ring_from):
    return {s: tile(s, 8 if s < 128 else 4, s >= ring_from) for s in sizes}

def write_ico(images, path):
    # маленькие размеры - BMP (32 бит + маска), 256 - PNG (так делают в Windows SDK)
    entries, blobs = [], []
    for s in sorted(images):
        im = images[s].convert('RGBA')
        if s >= 256:
            buf = io.BytesIO(); im.save(buf, 'PNG', optimize=True); data = buf.getvalue()
        else:
            px = np.array(im)[::-1]                       # снизу вверх
            bgra = px[..., [2, 1, 0, 3]].tobytes()
            row = ((s + 31) // 32) * 4
            mask = bytes(row * s)                          # прозрачность берётся из альфа-канала
            hdr = struct.pack('<IiiHHIIiiII', 40, s, s * 2, 1, 32, 0, len(bgra) + len(mask), 0, 0, 0, 0)
            data = hdr + bgra + mask
        entries.append(s); blobs.append(data)
    out = io.BytesIO()
    out.write(struct.pack('<HHH', 0, 1, len(entries)))
    offset = 6 + 16 * len(entries)
    for s, data in zip(entries, blobs):
        out.write(struct.pack('<BBBBHHII', s % 256, s % 256, 0, 0, 1, 32, len(data), offset))
        offset += len(data)
    for data in blobs: out.write(data)
    open(path, 'wb').write(out.getvalue())
    return out.getvalue()

if __name__ == '__main__':
    sizes = [16, 20, 24, 32, 40, 48, 64, 256]
    imgs = build(sizes, ring_from=int(sys.argv[1]) if len(sys.argv) > 1 else 32)
    raw = write_ico(imgs, sys.argv[2] if len(sys.argv) > 2 else '/tmp/AirPods.ico')
    # лист предпросмотра: каждый размер 1:1 и увеличенный, на светлом и тёмном фоне
    zoomed = {sz: (imgs[sz].resize((sz * 4, sz * 4), Image.NEAREST) if sz < 128 else imgs[sz]) for sz in sizes}
    W = sum(max(z.width, 40) + 20 for z in zoomed.values()) + 20
    H = (256 + 60) * 2
    sheet = Image.new('RGBA', (W, H), (0, 0, 0, 255))
    d = ImageDraw.Draw(sheet)
    d.rectangle([0, 0, W, H // 2], fill=(0xF3, 0xF3, 0xF3, 255)); d.rectangle([0, H // 2, W, H], fill=(0x20, 0x20, 0x20, 255))
    x = 20
    for sz in sizes:
        for y0 in (10, H // 2 + 10):
            sheet.alpha_composite(imgs[sz], (x, y0))
            sheet.alpha_composite(zoomed[sz], (x, y0 + sz + 10))
        x += max(zoomed[sz].width, 40) + 20
    sheet.save('/tmp/icon_sheet.png')
    print(len(raw), 'bytes ico')
