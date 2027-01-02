# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""Measure delivery from PDF source to host CLS, including renderer and MPS on one clock."""
import argparse
from collections import OrderedDict
import ctypes
import importlib
import json
from pathlib import Path
from time import perf_counter_ns as clock

from PIL import Image
from safetensors.torch import load_file
import timm
import torch

vision = importlib.import_module("vision-editions")
library = importlib.import_module("vision-editions-slice").library
ROUTES = ["full-batch4", "full-one-lru", "slice-one-lru"]


def serve(model, lib, doc, page, size, route, memo):
    q = page % 4
    requested = vision.bounds(size, q)
    left, top, right, bottom = requested if route == "slice-one-lru" else (0, 0, *size)
    width, height = right-left, bottom-top
    buf = ctypes.create_string_buffer(width*height*3)
    if not lib.render_view(doc, page, left, top, width, height, left, top, width, height,
                           buf, len(buf), False):
        raise RuntimeError("native PDF render failed")
    im = Image.frombytes("RGB", (width,height), buf.raw)
    if route == "full-batch4":
        views = [vision.prepare(im, i) for i in range(4)]
        return vision.readout(model, views, False)[q].tobytes(), False
    view = vision.prepare(im, -1 if route == "slice-one-lru" else q)
    key = ("pdf", vision.WEIGHTS, "MPS-fp32-B1:bicubic224-v1", size, requested, q, view.tobytes())
    if key in memo:
        memo.move_to_end(key)
        return memo[key], True
    value = vision.readout(model, [view], False)[0].tobytes()
    if len(memo) == vision.CAPACITY:
        memo.popitem(last=False)
    memo[key] = value
    return value, False


@torch.inference_mode()
def main(cache):
    assert torch.backends.mps.is_available()
    torch.set_num_threads(1)
    weights = cache / "model.safetensors"
    assert vision.digest(weights.read_bytes()) == vision.WEIGHTS
    model = timm.create_model(vision.MODEL, pretrained=False)
    model.load_state_dict(load_file(weights))
    model.eval().float().to("mps")
    lib = library(cache)
    frozen = json.loads((cache / "results.json").read_text())
    editions = [e for e in frozen["manifest"]["editions"] if e["corpus"] == "pdf"]
    receipts = {(r["edition"], r["page"]): r for r in frozen["reference"]["pdf"]["receipts"]}
    oracle = {}
    for ed in editions:
        revision = ed["edition"]
        assert vision.digest((cache / f"1706.03762v{revision}.pdf").read_bytes()) == ed["sha256"]
        for p, meta in enumerate(ed["pages"]):
            with Image.open(cache / "raster" / meta["file"]) as src:
                im = src.convert("RGB")
            assert vision.digest(im.tobytes()) == meta["rgb"]
            q = p % 4
            view = vision.prepare(im, q)
            value = vision.readout(model, [view], False)[0].tobytes()
            assert vision.digest(value) == receipts[revision, p+1]["crops"][q]
            oracle[revision, p] = value
    vision.readout(model, [view]*4, False)
    records = []
    for trial in range(5):
        order = ROUTES[trial%3:] + ROUTES[:trial%3]
        for route in order:
            memo = OrderedDict()
            for ed in editions:
                revision = ed["edition"]
                path = cache / f"1706.03762v{revision}.pdf"
                start = clock()
                grant = vision.Grant("pdf",revision,1)
                doc = lib.open_edition(bytes(path))
                assert doc
                open_ns = clock() - start
                pages = []
                try:
                    for p, meta in enumerate(ed["pages"]):
                        start = clock()
                        value, hit = serve(model, lib, doc, p, tuple(meta["size"]), route, memo)
                        out = vision.deliver(value, grant, vision.Grant("pdf",revision,1))
                        elapsed = clock()-start
                        pages.append(dict(page=p+1, ns=elapsed, hit=hit, entries=len(memo),
                                          exact=out == oracle[revision,p], sha=vision.digest(out)))
                finally:
                    start = clock()
                    lib.close_edition(doc)
                    close_ns = clock()-start
                records.append(dict(trial=trial, arm=route, edition=revision, open_ns=open_ns,
                                    close_ns=close_ns, pages=pages))
        print(f"Joint PDF source-to-CLS replay {trial+1}/5", flush=True)
    (cache / "joint.json").write_text(json.dumps(records, indent=2))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cache", type=Path)
    main(parser.parse_args().cache)
