#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""从一张 1024x1024 的方形源图生成 Android 启动器图标。

用法：
    python tool/generate_android_icons.py path/to/source.png

生成内容（res/ 下）：
- mipmap-<density>/ic_launcher.png
    传统图标（Android 7 及以下）：整图铺满，方形。
- mipmap-<density>/ic_launcher_round.png
    传统圆形图标：整图做圆形裁切，四角透明。
- drawable-<density>/ic_fg_app.png
    自适应图标前景（Android 8+）：整图缩到 108dp 画布的中央 72dp，
    四周留透明边距，保证任意启动器遮罩下主体都完整可见。
    底色由 res/values/colors.xml 的 icon_background 提供。

源图应当是不带透明通道的方形 PNG（iOS 图标规格，1024x1024 最佳）。
"""
import argparse
import os
import sys

from PIL import Image, ImageDraw

# dp 尺寸（Android 自适应图标画布 108dp，安全区 72dp）
ADAPTIVE_CANVAS_DP = 108
ADAPTIVE_SAFE_DP = 72

# 各密度的倍率与 mipmap 传统图标边长（48dp）
DENSITIES = {
    "mdpi": 1.0,
    "hdpi": 1.5,
    "xhdpi": 2.0,
    "xxhdpi": 3.0,
    "xxxhdpi": 4.0,
}
LEGACY_ICON_DP = 48

RES_DIR = os.path.join(
    os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
    "android", "app", "src", "main", "res",
)

SS = 4  # 圆形遮罩的超采样倍率


def load_source(path):
    im = Image.open(path)
    if im.mode != "RGB":
        # 启动器图标不应带透明通道；扁平化到白底
        bg = Image.new("RGB", im.size, (255, 255, 255))
        if im.mode in ("RGBA", "LA", "P"):
            im = im.convert("RGBA")
            bg.paste(im, mask=im.getchannel("A"))
        else:
            bg.paste(im.convert("RGB"))
        im = bg
    return im


def write_legacy_square(src, size, out_path):
    img = src.resize((size, size), Image.LANCZOS)
    img.save(out_path, "PNG", optimize=True)


def write_legacy_round(src, size, out_path):
    big = size * SS
    mask = Image.new("L", (big, big), 0)
    ImageDraw.Draw(mask).ellipse((0, 0, big - 1, big - 1), fill=255)
    mask = mask.resize((size, size), Image.LANCZOS)
    img = src.resize((size, size), Image.LANCZOS).convert("RGBA")
    img.putalpha(mask)
    img.save(out_path, "PNG", optimize=True)


def write_adaptive_foreground(src, scale, out_path):
    canvas = round(ADAPTIVE_CANVAS_DP * scale)
    content = round(ADAPTIVE_SAFE_DP * scale)
    img = Image.new("RGBA", (canvas, canvas), (0, 0, 0, 0))
    art = src.resize((content, content), Image.LANCZOS).convert("RGBA")
    offset = (canvas - content) // 2
    img.paste(art, (offset, offset))
    img.save(out_path, "PNG", optimize=True)


def main():
    parser = argparse.ArgumentParser(description="Generate Android launcher icons")
    parser.add_argument("source", help="方形源图路径（建议 1024x1024 PNG）")
    args = parser.parse_args()

    if not os.path.isfile(args.source):
        sys.exit(f"找不到源图：{args.source}")
    src = load_source(args.source)

    for density, scale in DENSITIES.items():
        mipmap_dir = os.path.join(RES_DIR, f"mipmap-{density}")
        drawable_dir = os.path.join(RES_DIR, f"drawable-{density}")
        os.makedirs(mipmap_dir, exist_ok=True)
        os.makedirs(drawable_dir, exist_ok=True)

        legacy_size = round(LEGACY_ICON_DP * scale)
        write_legacy_square(
            src, legacy_size, os.path.join(mipmap_dir, "ic_launcher.png"))
        write_legacy_round(
            src, legacy_size, os.path.join(mipmap_dir, "ic_launcher_round.png"))
        write_adaptive_foreground(
            src, scale, os.path.join(drawable_dir, "ic_fg_app.png"))

        print(f"{density}: legacy {legacy_size}px, "
              f"adaptive {round(ADAPTIVE_CANVAS_DP * scale)}px "
              f"(content {round(ADAPTIVE_SAFE_DP * scale)}px)")

    print("完成。")


if __name__ == "__main__":
    main()
