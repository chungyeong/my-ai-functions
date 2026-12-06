#!/usr/bin/env python3
"""Tile PNG page images into labeled contact sheets for quick visual review.

Usage:
  contact_sheet.py SRC_DIR OUT_DIR COLS ROWS

Reads SRC_DIR/*.png in name order, pastes COLS x ROWS images per sheet (sized by the first image of
each sheet) with a red frame and file name, and writes OUT_DIR/sheet01.png, sheet02.png, ...
Prints the number of input images. Requires Pillow; exit 2 if it is not importable.
"""
import argparse
import glob
import os
import sys


def positive_int(value):
    number = int(value)
    if number < 1:
        raise argparse.ArgumentTypeError("must be a positive integer")
    return number


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("src_dir", metavar="SRC_DIR", help="directory of *.png page images")
    parser.add_argument("out_dir", metavar="OUT_DIR", help="directory for the sheetNN.png files")
    parser.add_argument("cols", metavar="COLS", type=positive_int, help="images per row")
    parser.add_argument("rows", metavar="ROWS", type=positive_int, help="rows per sheet")
    args = parser.parse_args(argv)
    try:
        from PIL import Image, ImageDraw
    except ImportError:
        print("contact_sheet error: Pillow is required (pip install Pillow)", file=sys.stderr)
        return 2
    files = sorted(glob.glob(os.path.join(glob.escape(args.src_dir), "*.png")))
    if not files:
        print(f"contact_sheet error: no PNG files in {args.src_dir}", file=sys.stderr)
        return 1
    per_sheet = args.cols * args.rows
    try:
        os.makedirs(args.out_dir, exist_ok=True)
        for k in range(0, len(files), per_sheet):
            ims = [Image.open(f) for f in files[k:k + per_sheet]]
            w, h = ims[0].size
            sheet = Image.new("RGB", (args.cols * w, args.rows * h), "white")
            d = ImageDraw.Draw(sheet)
            for i, im in enumerate(ims):
                x, y = (i % args.cols) * w, (i // args.cols) * h
                sheet.paste(im, (x, y))
                d.rectangle([x, y, x + w - 1, y + h - 1], outline="red")
                d.text((x + 4, y + 4), os.path.basename(files[k + i]), fill="red")
            sheet.save(os.path.join(args.out_dir, f"sheet{k // per_sheet + 1:02d}.png"))
    except OSError as exc:
        print(f"contact_sheet error: {exc}", file=sys.stderr)
        return 1
    print(len(files))
    return 0


if __name__ == "__main__":
    sys.exit(main())
