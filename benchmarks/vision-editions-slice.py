# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""Challenge pushing a requested crop into the PDF renderer."""
import argparse
import ctypes as c
import hashlib
import json
import time
from pathlib import Path

import numpy as np
from PIL import Image


def library(cache):
    lib = c.CDLL(str((cache / "poppler-view.dylib").resolve()))
    lib.open_edition.argtypes = [c.c_char_p]
    lib.open_edition.restype = c.c_void_p
    lib.close_edition.argtypes = [c.c_void_p]
    lib.close_edition.restype = None
    lib.render_view.argtypes = [c.c_void_p] + [c.c_int]*9 + [c.c_void_p, c.c_size_t, c.c_bool]
    lib.render_view.restype = c.c_bool
    return lib


def main(cache, font_hinting):
    lib = library(cache)
    editions = [e for e in json.loads((cache / "raster.json").read_text())["editions"] if e["corpus"] == "pdf"]
    targets = []
    for ed in editions:
        refs = []
        for p, meta in enumerate(ed["pages"]):
            with Image.open(cache / "raster" / meta["file"]) as im:
                w, h = im.size
                q = p % 4
                x, y = (q % 2)*(w//2), (q//2)*(h//2)
                refs.append(im.convert("RGB").crop((x, y, w if q%2 else w//2, h if q//2 else h//2)))
        targets.append(refs)
    records = []
    for trial in range(5):
        arms = ["full", "slice", "halo16"]
        for arm in arms[trial%3:] + arms[:trial%3]:
            for ed, refs in zip(editions, targets):
                path = cache / f"1706.03762v{ed['edition']}.pdf"
                assert hashlib.sha256(path.read_bytes()).hexdigest() == ed["sha256"]
                start = time.perf_counter_ns()
                doc = lib.open_edition(bytes(path))
                assert doc
                open_ns = time.perf_counter_ns() - start
                pages = []
                try:
                    for p, (meta, ref) in enumerate(zip(ed["pages"], refs)):
                        start = time.perf_counter_ns()
                        w, h = meta["size"]
                        q = p % 4
                        x, y = (q%2)*(w//2), (q//2)*(h//2)
                        ow, oh = ref.size
                        halo = 16 if arm == "halo16" else 0
                        left, top = max(x-halo, 0), max(y-halo, 0)
                        right, bottom = min(x+ow+halo, w), min(y+oh+halo, h)
                        if arm == "full":
                            left, top, right, bottom = 0, 0, w, h
                        buf = c.create_string_buffer(ow*oh*3)
                        assert lib.render_view(doc, p, left, top, right-left, bottom-top,
                                               x, y, ow, oh, buf, len(buf), font_hinting)
                        rgb = Image.frombytes("RGB", (ow, oh), buf.raw)
                        small = rgb.resize((224,224), Image.Resampling.BICUBIC)
                        elapsed = time.perf_counter_ns() - start
                        raw_diff = np.any(np.asarray(rgb) != np.asarray(ref), axis=2)
                        expected = ref.resize((224,224), Image.Resampling.BICUBIC)
                        diff = np.any(np.asarray(small) != np.asarray(expected), axis=2)
                        pages.append(dict(page=p+1, ns=elapsed, rgb_diff=int(raw_diff.sum()),
                                          resized_diff=int(diff.sum()), rgb_sha=hashlib.sha256(small.tobytes()).hexdigest()))
                finally:
                    start = time.perf_counter_ns()
                    lib.close_edition(doc)
                    close_ns = time.perf_counter_ns() - start
                records.append(dict(trial=trial, arm=arm, edition=ed["edition"], open_ns=open_ns,
                                    close_ns=close_ns, pages=pages))
        print(f"PDF render challenge {trial+1}/5", flush=True)
    (cache / ("slice.json" if font_hinting else "slice-no-hinting.json")).write_text(json.dumps(records, indent=2))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cache", type=Path)
    parser.add_argument("--no-hinting", action="store_true")
    args = parser.parse_args()
    main(args.cache, not args.no_hinting)
