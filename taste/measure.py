#!/usr/bin/env python3
"""Measures the look of screens, to compare a reference with our own window: python3 taste/measure.py a.webp b.png
No dependencies: sips (macOS) reads the image. Everything is measured at 800 px wide, so sizes do not matter."""
import collections, os, struct, subprocess, sys, tempfile

WIDTH = 800


def pixels(path):
    with tempfile.TemporaryDirectory() as d:
        bmp = os.path.join(d, "a.bmp")
        subprocess.run(["sips", "-s", "format", "bmp", "--resampleWidth", str(WIDTH), path, "--out", bmp], check=True, capture_output=True)
        data = open(bmp, "rb").read()
    start, (w, h), bits = struct.unpack_from("<I", data, 10)[0], struct.unpack_from("<ii", data, 18), struct.unpack_from("<H", data, 28)[0]
    if bits not in (24, 32):
        sys.exit(f"{path}: {bits}-bit image, not supported")
    n, stride = bits // 8, (w * bits // 8 + 3) // 4 * 4
    rows = [[(data[i + 2], data[i + 1], data[i]) for i in range(start + y * stride, start + y * stride + w * n, n)] for y in range(abs(h))]
    return rows if h < 0 else rows[::-1]


def lightness(p):
    """CIE L*, 0 black to 100 white."""
    r, g, b = ((c / 255 / 12.92) if c <= 10 else ((c / 255 + 0.055) / 1.055) ** 2.4 for c in p)
    y = 0.2126 * r + 0.7152 * g + 0.0722 * b
    return 116 * y ** (1 / 3) - 16 if y > 0.008856 else 903.3 * y


def report(path):
    rows = pixels(path)
    h, w = len(rows), len(rows[0])
    total = w * h
    seen = {}
    light = [[seen[p] if p in seen else seen.setdefault(p, lightness(p)) for p in row] for row in rows]
    flat = [v for row in light for v in row]
    share = lambda test: 100 * sum(map(test, flat)) / total
    colour = 100 * sum(max(p) - min(p) > 40 for row in rows for p in row) / total
    edges = 100 * sum(abs(light[y][x] - light[y][x + 1]) > 8 or abs(light[y][x] - light[y + 1][x]) > 8 for y in range(h - 1) for x in range(w - 1)) / total
    soft = 100 * sum(0.2 < max(abs(light[y][x] - light[y][x + 4]), abs(light[y][x] - light[y + 4][x])) < 4 for y in range(h - 4) for x in range(w - 4)) / total
    main = collections.Counter(tuple(c // 16 * 16 + 8 for c in p) for row in rows for p in row).most_common(6)
    print(f"{path}  ({w}x{h})")
    print(f"  white {share(lambda v: v >= 95):.0f} %   light {share(lambda v: 80 <= v < 95):.0f} %   middle {share(lambda v: 30 <= v < 80):.0f} %   dark {share(lambda v: v < 30):.0f} %")
    print(f"  colour {colour:.1f} %   hard edges {edges:.1f} % (how busy)   soft shading {soft:.0f} % (depth)")
    print("  main  " + "  ".join(f"#{r:02x}{g:02x}{b:02x} {100 * n / total:.0f} %" for (r, g, b), n in main))


if __name__ == "__main__":
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    for path in sys.argv[1:]:
        report(path)
