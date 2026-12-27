#!/usr/bin/env python3
"""アプリケーションアイコン res/kxsleepkeeper.ico と res/kxsleepkeeper-test.ico を生成する。

後者はプレリリース（版の名前に -test が付く版）のもので、地と印の色を入れ替えてある。
どちらを実行ファイルへ埋めるかは scripts/build.ps1 が版の名前から決める。

外部ライブラリを使わずに PNG を組み立て、PNG 形式のエントリを持つ ICO として書き出す。
Windows Vista 以降は PNG エントリの ICO を読めるため、この形式で足りる。
生成物はリポジトリに含めるので、通常のビルドでこのスクリプトを走らせる必要はない。
"""
import math
import struct
import zlib

SIZES = [16, 24, 32, 48, 64, 128, 256]

PANEL = (0x1F, 0x23, 0x2B, 0xFF)
ACCENT = (0x5A, 0xA9, 0xFF, 0xFF)

SS = 4  # スーパーサンプリングの倍率

# 以下は一辺に対する比である。
INSET = 0.06
CORNER = 0.2
# 月の円と、それを欠けさせる円。欠けさせる円を右上へずらして、左下に弧を残す。
MOON_RADIUS = 0.3
CUT_RADIUS = 0.26
CUT_X = 0.13
CUT_Y = -0.1

# この大きさ以下では弧を太くする。トレイの 16 画素では、元の太さの弧は 2 画素に満たず、かすれて見える。
SMALL_SIZE = 24
SMALL_CUT_RADIUS = 0.23


def blend(dst, src):
    a = src[3] / 255.0
    return tuple(int(src[i] * a + dst[i] * (1 - a)) for i in range(3)) + (255,)


def rounded_rect(x, y, w, h, radius, px, py):
    if px < x or py < y or px >= x + w or py >= y + h:
        return False
    cx = min(max(px, x + radius), x + w - radius)
    cy = min(max(py, y + radius), y + h - radius)
    return (px - cx) ** 2 + (py - cy) ** 2 <= radius ** 2 or (
        x + radius <= px < x + w - radius or y + radius <= py < y + h - radius
    )


def moon(px, py, size):
    """三日月の形。円から、右上へずらした円を除いた残りである。"""
    x = (px - size / 2) / size
    y = (py - size / 2) / size
    cut = SMALL_CUT_RADIUS if size <= SMALL_SIZE else CUT_RADIUS
    if math.hypot(x, y) > MOON_RADIUS:
        return False
    return math.hypot(x - CUT_X, y - CUT_Y) > cut


def render(size, inverted):
    background, mark = (ACCENT, PANEL) if inverted else (PANEL, ACCENT)
    pixels = [[(0, 0, 0, 0) for _ in range(size)] for _ in range(size)]
    inset = size * INSET
    side = size - inset * 2
    radius = size * CORNER

    for py in range(size):
        for px in range(size):
            inside = 0
            glyph = 0
            for sy in range(SS):
                for sx in range(SS):
                    fx = px + (sx + 0.5) / SS
                    fy = py + (sy + 0.5) / SS
                    if rounded_rect(inset, inset, side, side, radius, fx, fy):
                        inside += 1
                        if moon(fx, fy, size):
                            glyph += 1
            total = SS * SS
            if inside == 0:
                continue

            base = background
            if glyph:
                base = blend(base, mark[:3] + (int(255 * glyph / total),))
            pixels[py][px] = base[:3] + (int(255 * inside / total),)
    return pixels


def to_png(pixels):
    size = len(pixels)
    raw = bytearray()
    for row in pixels:
        raw.append(0)
        for r, g, b, a in row:
            raw += bytes((r, g, b, a))

    def chunk(tag, data):
        body = tag + data
        return struct.pack(">I", len(data)) + body + struct.pack(">I", zlib.crc32(body) & 0xFFFFFFFF)

    header = struct.pack(">IIBBBBB", size, size, 8, 6, 0, 0, 0)
    return (
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", header)
        + chunk(b"IDAT", zlib.compress(bytes(raw), 9))
        + chunk(b"IEND", b"")
    )


def write_ico(path, inverted):
    images = [(size, to_png(render(size, inverted))) for size in SIZES]

    out = bytearray(struct.pack("<HHH", 0, 1, len(images)))
    offset = 6 + 16 * len(images)
    for size, data in images:
        out += struct.pack(
            "<BBBBHHII", size if size < 256 else 0, size if size < 256 else 0, 0, 0, 1, 32, len(data), offset
        )
        offset += len(data)
    for _, data in images:
        out += data

    with open(path, "wb") as handle:
        handle.write(bytes(out))
    print("wrote %s (%d bytes)" % (path, len(out)))


def main():
    write_ico("res/kxsleepkeeper.ico", False)
    write_ico("res/kxsleepkeeper-test.ico", True)


if __name__ == "__main__":
    main()
