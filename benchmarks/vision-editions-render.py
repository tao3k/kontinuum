# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""Render the frozen revisions into a local replay directory."""
import argparse
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import time

from PIL import Image


PDF_SHA = """0a9bff1be3575cf9fe26a4a3d3a9175bc791ecec90de8b9deba4cff75d2b9476
803b95695f178d1804b8cf66ab7ae3d7c8b94e044a045cbff8d9b37435ca4dd4
aa7a3201a45567fda42fedf050c1e1a397b51bcd8f5c4a315abf232670d721cd
df285e492fc7c0169588493018fe473ee1fe9a22e525e80c1ada7f98535af729
bfaaec89262875f927cf1b38b2da2d775f3309b7bea3537f29b606ca67e79065
3c3ac946023fe79165ffcc4fb0696a6281da5f8ee32cbbc0a7c0677400891a41
bdfaa68d8984f0dc02beaca527b76f207d99b666d31d1da728ee0728182df697""".split()
POLY_HEAD = "4106d1a7c1dc37db8c0dd4d51261699d2cb65f4e"
SVG = "docs/media/speed.svg"


def sha(data):
    return hashlib.sha256(data).hexdigest()


def render(cache, repo, poppler):
    out = cache / "raster"
    out.mkdir(exist_ok=True)
    editions = []
    git = ["git", "-C", str(repo)]
    revisions = subprocess.check_output(git + [
        "log", "--first-parent", "--reverse", "--format=%H", "--since=2026-11-15T00:00:00Z",
        POLY_HEAD, "--", SVG], text=True).splitlines()
    assert len(revisions) == 8
    for corpus, versions in (("pdf", PDF_SHA), ("svg", revisions)):
        for edition, version in enumerate(versions, 1):
            prefix = out / f"{corpus}-{edition}"
            if corpus == "pdf":
                src = cache / f"1706.03762v{edition}.pdf"
                fingerprint = sha(src.read_bytes())
                assert fingerprint == version
                cmd = [poppler, "-r", "72", "-png", str(src), str(prefix)]
                source = f"https://arxiv.org/pdf/1706.03762v{edition}"
                payload = None
            else:
                payload = subprocess.check_output(git + ["show", f"{version}:{SVG}"])
                fingerprint = sha(payload)
                cmd = ["rsvg-convert", "--background-color=white", "-o", str(prefix) + "-1.png"]
                source = f"https://github.com/simplexai-labs/PolyStrata/blob/{version}/{SVG}"
            start = time.perf_counter()
            subprocess.run(cmd, input=payload, check=True)
            elapsed = time.perf_counter() - start
            files = sorted(out.glob(prefix.name + "-*.png"), key=lambda p: int(p.stem.split("-")[-1]))
            assert len(files) == ([15, 16, 16, 15, 15, 15, 15][edition-1] if corpus == "pdf" else 1)
            pages = []
            for path in files:
                with Image.open(path) as image:
                    rgb = image.convert("RGB")
                    pages.append(dict(file=path.name, size=rgb.size, rgb=sha(rgb.tobytes())))
            editions.append(dict(corpus=corpus, edition=edition, source=source, sha256=fingerprint,
                                 render_s=elapsed, pages=pages))
    versions = {}
    for cmd in ([poppler, "-v"], ["rsvg-convert", "--version"]):
        versions[Path(cmd[0]).name] = subprocess.check_output(cmd, stderr=subprocess.STDOUT, text=True).splitlines()[0]
    (cache / "raster.json").write_text(json.dumps(dict(versions=versions, editions=editions), indent=2))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cache", type=Path)
    parser.add_argument("poly_repo", type=Path)
    parser.add_argument("--pdftoppm", default=shutil.which("pdftoppm"))
    args = parser.parse_args()
    render(args.cache, args.poly_repo, args.pdftoppm)
