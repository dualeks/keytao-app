#!/usr/bin/env python3
# Requires @tabler/icons-webfont 3.55.0 and fonttools.

import argparse
from pathlib import Path
import re
import subprocess
import sys
from tempfile import TemporaryDirectory

from fontTools.subset import Subsetter
from fontTools.ttLib import TTFont


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("package", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()

    names = Path(__file__).with_name("icon-glyphs.txt").read_text().split()
    dist = args.package / "dist"
    used = {}
    bearing_offsets = {}
    with TemporaryDirectory() as temp:
        subsets = []
        for suffix in ("", "-filled"):
            stem = f"tabler-icons{suffix}"
            css = (dist / f"{stem}.css").read_text()
            codepoints = {
                name + suffix: int(value, 16)
                for name, value in re.findall(
                    r'\.ti-([\w-]+):before\s*\{\s*content:\s*"\\([0-9a-fA-F]+)"', css
                )
            }
            selected = []
            for name in names:
                if name.endswith("-filled") != bool(suffix):
                    continue
                if name not in codepoints:
                    parser.error(f"missing Tabler icon: {name}")
                codepoint = codepoints[name]
                if codepoint in used:
                    parser.error(f"U+{codepoint:X} collision: {used[codepoint]} and {name}")
                used[codepoint] = name
                selected.append(f"{codepoint:X}")
            if not selected:
                continue
            upstream = dist / "fonts" / f"{stem}.ttf"
            with TTFont(upstream) as source:
                cmap = source.getBestCmap()
                for value in selected:
                    codepoint = int(value, 16)
                    glyph = cmap[codepoint]
                    bearing_offsets[codepoint] = source["hmtx"][glyph][1] - source["glyf"][glyph].xMin
            subset = Path(temp) / f"{stem}.ttf"
            subprocess.run([
                Path(sys.executable).with_name("pyftsubset"),
                upstream,
                f"--output-file={subset}",
                "--drop-tables+=GSUB",
                "--no-recalc-timestamp",
                "--unicodes=" + ",".join(selected),
            ], check=True)
            subsets.append(subset)

        merged = Path(temp) / "merged.ttf"
        subprocess.run([
            Path(sys.executable).with_name("pyftmerge"),
            f"--output-file={merged}", *subsets,
        ], check=True)
        with TTFont(merged, recalcTimestamp=False) as font, TTFont(subsets[0]) as source:
            if set(font.getBestCmap()) != used.keys():
                parser.error("font cmap does not match the manifest")
            # Remove the second input's unencoded .notdef glyph.
            subsetter = Subsetter()
            subsetter.populate(unicodes=used)
            subsetter.subset(font)
            # Subsetting recalculates glyph bounds while retaining the old bearings.
            for codepoint, glyph in font.getBestCmap().items():
                advance, _ = font["hmtx"][glyph]
                font["hmtx"][glyph] = (advance, font["glyf"][glyph].xMin + bearing_offsets[codepoint])
            font["head"].created = source["head"].created
            font["head"].modified = source["head"].modified
            for record in font["name"].names:
                if record.nameID in {1, 3, 4, 6, 16}:
                    record.string = "KeyTaoIcons"
            font.save(args.output)


if __name__ == "__main__":
    main()
