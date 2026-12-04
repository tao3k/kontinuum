# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""Replay exact full-page token grids and independent crop CLS requests on MPS."""
import argparse
from collections import OrderedDict
from dataclasses import dataclass
import hashlib
import json
from pathlib import Path
import platform
import resource
import time

import numpy as np
from PIL import Image, __version__ as pillow_version
from safetensors.torch import load_file
import timm
import torch
import torchvision
from torchvision.transforms import functional as tv


WEIGHTS = "21d4764d94f6c3ffdb6da3581115a0a1ee2d505537d96883b540e54766407c9e"
MODEL = "deit_tiny_patch16_224.fb_in1k"
ARMS = ["full", "previous", "lru", "four", "batch4", "one", "one-lru"]
CAPACITY = 32
clock = time.perf_counter_ns


def digest(data):
    return hashlib.sha256(data).hexdigest()


def load_pages(cache):
    data = json.loads((cache / "raster.json").read_text())
    corpora = {}
    for record in data["editions"]:
        pages = []
        start = clock()
        for meta in record["pages"]:
            with Image.open(cache / "raster" / meta["file"]) as im:
                rgb = im.convert("RGB")
            assert list(rgb.size) == meta["size"] and digest(rgb.tobytes()) == meta["rgb"]
            pages.append(rgb)
        record["stage_ns"] = clock() - start
        corpora.setdefault(record["corpus"], []).append(pages)
    return data, corpora


def bounds(size, view):
    w, h = size
    if view == -1:
        return (0, 0, w, h)
    x, y = view % 2, view // 2
    return (x * (w // 2), y * (h // 2), w if x else w // 2, h if y else h // 2)


def prepare(im, view):
    crop = im if view == -1 else im.crop(bounds(im.size, view))
    return crop.resize((224, 224), Image.Resampling.BICUBIC)


def tensor(im, cfg):
    return tv.normalize(tv.to_tensor(im), cfg["mean"], cfg["std"])


def readout(model, views, all_tokens):
    x = torch.stack([tensor(v, model.pretrained_cfg) for v in views]).to("mps")
    z = model.forward_features(x)
    result = z if all_tokens else z[:, 0, :]
    return result.contiguous().cpu().numpy()


def eq_rows(x, y):
    # View as words so that signed zero is distinguished on FP32 outputs.
    return (x.view(np.uint32) == y.view(np.uint32)).all(axis=-1)


def reference(model, corpus, editions):
    refs, observations, batches, receipts = {}, [], [], []
    stage = {}
    hooks = [layer.register_forward_hook(
        lambda _layer, _args, out, label=label: stage.update({label: out}))
        for label, layer in (("embed", model.patch_embed), ("first", model.blocks[0]))]
    previous = []
    for ed, pages in enumerate(editions, 1):
        current = []
        for p, im in enumerate(pages):
            page = prepare(im, -1)
            # Independent native single-item reference, without the replay cache.
            single = tensor(page, model.pretrained_cfg).unsqueeze(0).to("mps")
            final = model.forward_features(single)[0].contiguous().cpu().numpy()
            embed = stage["embed"][0].cpu().numpy()
            first = stage["first"][0, 1:].cpu().numpy()
            pixels = np.asarray(page).reshape(14, 16, 14, 16, 3).transpose(0, 2, 1, 3, 4).reshape(196, -1)
            assert np.isfinite(final).all() and np.isfinite(first).all() and np.isfinite(embed).all()
            refs[ed, p, "full"] = final.tobytes()
            if p < len(previous):
                old_pix, old_emb, old_first, old_final = previous[p]
                stable = (pixels == old_pix).all(axis=1)
                diverged = stable & ~eq_rows(final[1:], old_final[1:])
                obs = dict(edition=ed, page=p+1, same=int(stable.sum()),
                           embed_diff=int((stable & ~eq_rows(embed, old_emb)).sum()),
                           first_diff=int((stable & ~eq_rows(first, old_first)).sum()),
                           final_diff=int(diverged.sum()),
                           cls_diff=final[0].tobytes() != old_final[0].tobytes())
                if diverged.any():
                    i = int(np.flatnonzero(diverged)[0])
                    d = np.abs(final[i+1] - old_final[i+1])
                    j = int(d.argmax())
                    obs["witness"] = dict(patch=i, component=j, old=float(old_final[i+1,j]),
                                          new=float(final[i+1,j]), rgb=digest(pixels[i].tobytes()),
                                          max_abs=float(d[j]))
                observations.append(obs)
            current.append((pixels, embed, first, final))
            crops = [prepare(im, q) for q in range(4)]
            four = readout(model, crops, False)
            for q, crop in enumerate(crops):
                # Batch geometry belongs to the arithmetic contract.
                one = model.forward_features(tensor(crop, model.pretrained_cfg)[None].to("mps"))[0,0].cpu().numpy()
                assert np.isfinite(one).all() and np.isfinite(four[q]).all()
                refs[ed, p, q] = one.tobytes()
                refs[ed, p, ("batch4", q)] = four[q].tobytes()
                batches.append(dict(edition=ed, page=p+1, quadrant=q,
                                    exact=one.tobytes() == four[q].tobytes(),
                                    max_abs=float(np.abs(one - four[q]).max())))
            receipts.append(dict(edition=ed, page=p+1, grid=digest(refs[ed,p,"full"]),
                                 crops=[digest(refs[ed,p,q]) for q in range(4)],
                                 batch4=[digest(four[q].tobytes()) for q in range(4)]))
        previous = current
    for hook in hooks:
        hook.remove()
    print(f"{corpus}: {len(observations)} paired pages; unchanged pixels with changed first/final token: "
          f"{sum(r['first_diff'] for r in observations)}/{sum(r['final_diff'] for r in observations)}", flush=True)
    return refs, dict(pairs=observations, batches=batches, receipts=receipts)


@dataclass(frozen=True)
class Grant:
    scope: str
    edition: int
    incarnation: int


def deliver(payload, requested, live):
    if requested != live:
        raise PermissionError("stale reader, scope or edition")
    return payload


def replay(model, corpus, editions, refs, arm, trial):
    memo = OrderedDict()
    prev = {}
    records = []
    full = arm in ("full", "previous", "lru")
    cached = arm in ("lru", "previous", "one-lru")
    peak = 0
    for ed, pages in enumerate(editions, 1):
        grant = Grant(corpus, ed, 1)
        if arm == "previous":
            for retired in sorted(set(prev) - set(range(len(pages)))):
                del prev[retired]
        hits = calls = 0
        prep_ns = 0
        elapsed = []
        for p, im in enumerate(pages):
            t = clock()
            q = p % 4  # fixed same-page demand across editions, independent of pixels
            want = -1 if full else q
            views = range(4) if arm in ("four", "batch4") else [want]
            images = [prepare(im, v) for v in views]
            prep_ns += clock() - t
            payload = None
            if cached:
                # Bytes are part of the actual Python key. Hash collisions undergo equality.
                key = (corpus, WEIGHTS, "MPS-fp32-B1:bicubic224-v1", im.size,
                       bounds(im.size, want), want, images[0].tobytes())
                if arm == "previous":
                    old = prev.get(p)
                    if old is not None and old[0] == key:
                        payload = old[1]
                elif key in memo:
                    payload = memo[key]
                    memo.move_to_end(key)
            if payload is None:
                if arm == "four":
                    rows = [readout(model, [v], False)[0].tobytes() for v in images]
                    calls += 4
                    payload = rows[q]
                elif arm == "batch4":
                    rows = readout(model, images, False)
                    payload = rows[q].tobytes()
                    calls += 1
                else:
                    payload = readout(model, images, full)[0].tobytes()
                    calls += 1
                if arm == "previous":
                    prev[p] = (key, payload)
                    peak = max(peak, len(prev))
                elif cached:
                    if len(memo) == CAPACITY:
                        memo.popitem(last=False)
                    memo[key] = payload
                    peak = max(peak, len(memo))
            else:
                hits += 1
            got = deliver(payload, grant, Grant(corpus, ed, 1))
            elapsed.append(clock() - t)
            ref_view = "full" if full else (("batch4", q) if arm == "batch4" else q)
            assert got == refs[ed, p, ref_view], (trial, corpus, arm, ed, p)
        records.append(dict(trial=trial, corpus=corpus, arm=arm, edition=ed, ns=elapsed,
                            preprocess_ns=prep_ns, hits=hits, calls=calls, entries_peak=peak,
                            retained_payload_peak=peak*(224*224*3 + (197*192*4 if full else 192*4))))
    return records


@torch.inference_mode()
def main(cache):
    assert torch.backends.mps.is_available(), "requires native Apple MPS"
    torch.set_num_threads(1)
    model_path = cache / "model.safetensors"
    assert digest(model_path.read_bytes()) == WEIGHTS
    begin = clock()
    model = timm.create_model(MODEL, pretrained=False)
    model.load_state_dict(load_file(model_path))
    model.eval().float().to("mps")
    torch.mps.synchronize()
    setup_ns = clock() - begin
    manifest, corpora = load_pages(cache)
    output = dict(versions=dict(torch=str(torch.__version__), timm=timm.__version__, pillow=pillow_version,
                                torchvision=torchvision.__version__, numpy=np.__version__, os=platform.platform(),
                                device=torch.backends.mps.get_name(), model=MODEL, weights=WEIGHTS),
                  setup_ns=setup_ns, mean=model.pretrained_cfg["mean"], std=model.pretrained_cfg["std"],
                  manifest=manifest, reference={}, runs=[])
    for corpus, editions in corpora.items():
        refs, evidence = reference(model, corpus, editions)
        output["reference"][corpus] = evidence
        for trial in range(5):
            order = [ARMS[(i + trial) % len(ARMS)] for i in range(len(ARMS))]
            for arm in order:
                output["runs"].extend(replay(model, corpus, editions, refs, arm, trial))
            print(f"{corpus}: rotation {trial+1}/5 verified", flush=True)
    grant = Grant("owner", 2, 7)
    for denied in (Grant("other", 2, 7), Grant("owner", 1, 7), Grant("owner", 2, 8)):
        try:
            deliver(b"already computed", grant, denied)
        except PermissionError:
            continue
        raise AssertionError("revocation failed")
    output["process_maxrss_bytes_macos"] = resource.getrusage(resource.RUSAGE_SELF).ru_maxrss
    output["mps_driver_allocated_end_bytes"] = torch.mps.driver_allocated_memory()
    (cache / "results.json").write_text(json.dumps(output, indent=2))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cache", type=Path)
    main(parser.parse_args().cache)
