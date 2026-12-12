"""Check the research report against both trees and index the formal properties."""
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import argparse
import gzip
import hashlib
import io
import re
import subprocess
import tarfile
import zipfile
from collections import Counter
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
REPORT = ROOT / "docs/architecture/engine-optimization-results.org"
ADR = re.compile(r"adr-\d{4}-.+\.org")
LINK = re.compile(r"\[\[([^\]]+)\]\[([^\]]+)\]\]")
BLOB = "https://github.com/tao3k/kontinuum/blob/"
AREAS = ("docs", "dev/proofs", "dev/sysml", "project.sysml", "justfile")
PINNED_AREAS = ("dev/architecture", "dev/proofs", "dev/sysml", "docs", "project.sysml", "justfile")
SOURCE_BRANCH = "feat/inward-convergence-v2"
ARTIFACTS = ROOT / "dev/evidence/artifacts"


def stage_xiii_evidence():
    bundle, = ARTIFACTS.glob("engine-optimization-*.zip")
    original = bundle.with_name(bundle.stem + "-report.org.gz")
    with zipfile.ZipFile(bundle) as archive:
        receipt = archive.read("gates/coverage.log").decode()
    revision = re.search(r"ENGINE_OPTIMIZATION_COVERAGE_OK .* upstream=([a-f0-9]{40})$", receipt, re.M)[1]
    fingerprint = re.search(r"^pinned .+ sha256=([a-f0-9]{64})$", receipt, re.M)[1]
    with gzip.open(original, "rt") as f:
        text = f.read()
    anchors = {}
    for target, label in LINK.findall(text):
        if target.startswith(BLOB + revision + "/") and "#" in target:
            path, anchor = target[len(BLOB + revision + "/"):].split("#", 1)
            anchors[(path, label)] = anchor
    return revision, fingerprint, anchors


def check_org_versions(path, data):
    # An exponent in ordinary decimal scientific notation can resemble a short Git ID.
    content = re.sub(r"\b\d+\.\d+[eE][+-]?\d+\b", "", data.decode())
    token = re.search(r"(?<![\w])(?:[0-9a-fA-F]{40}|[0-9a-fA-F]{64}|"
                      r"(?=[0-9a-f]*[a-f])(?=[0-9a-f]*\d)[0-9a-f]{7,39})(?![\w])", content)
    if token or re.search(r"^#\+(?:UPSTREAM_REV|(?:PINNED|LOCAL)_(?:PROOF|ORG)_INPUTS):", content, re.M):
        raise SystemExit(f"{path}: use a source name or evidence receipt instead of a literal digest")


def pinned_files(revision):
    paths = subprocess.check_output(["git", "ls-tree", "-r", "--name-only", "-z", revision], cwd=ROOT)
    other_org = [s for s in paths.decode().split("\0") if design(s) and not s.startswith(
        ("dev/architecture/", "dev/proofs/", "docs/"))]
    archive = subprocess.check_output(["git", "archive", revision, "--", *PINNED_AREAS, *other_org], cwd=ROOT)
    with tarfile.open(fileobj=io.BytesIO(archive)) as tree:
        return {m.name: tree.extractfile(m).read() for m in tree if m.isfile()}


def design(path):
    return path.endswith(".org")


def model(path):
    under = path.startswith("dev/proofs/")
    return under and (path.endswith((".lean", ".qnt", ".litmus")) or path.endswith("/harness.c"))


def proof_input(path):
    return model(path) or path.endswith(".sysml") or path in {"justfile", "dev/verify-formal-funflow.ss"} or (
        path.startswith("dev/just/") and path.endswith(".just")
    ) or (
        path.startswith("dev/proofs/") and
        (path.endswith(".py") or path.startswith("dev/proofs/funflow/") and path.endswith(".ss"))
    )


def inventory(files, label, show):
    digest = hashlib.sha256()
    counts = Counter()
    patterns = {
        ".lean": r"^\s*(?:(?:private|protected)\s+)?(theorem|lemma|example|#guard)\b\s*([^\s(:]+)?",
        ".qnt": r"^\s*(run)\s+(\w+)",
        ".c": r"^\s*(assert)\s*\((.*)",
        ".litmus": r"^(exists|forall|~exists)\s*(.*)",
    }
    for path, data in sorted(files.items()):
        if not proof_input(path):
            continue
        digest.update(path.encode() + b"\0" + hashlib.sha256(data).digest())
        if not model(path):
            continue
        ext = Path(path).suffix
        counts[ext] += 1
        if show:
            print(f"{label}\t{path}\tfile")
        for i, line in enumerate(data.decode().splitlines(), 1):
            match = re.match(patterns[ext], line)
            if match and (show or ext == ".qnt"):
                if ext == ".qnt":
                    counts["named_runs"] += 1
                if show:
                    print(f"{label}\t{path}:{i}\t{match[0].strip()}")
    print(label, dict(sorted(counts.items())), "sha256=" + digest.hexdigest())
    return digest.hexdigest()


def exact(label, expected, actual):
    missing, extra = expected - actual, actual - expected
    if missing or extra:
        raise SystemExit(f"{label}: missing={sorted(missing)}, unexpected={sorted(extra)}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--list-properties", action="store_true", help="print source declaration and assertion locations")
    args = parser.parse_args()
    report = REPORT.read_text()
    revision, pinned_fingerprint, frozen_anchors = stage_xiii_evidence()
    pinned = pinned_files(revision)
    local = {}
    for name in (*AREAS, "dev/just", "dev/verify-formal-funflow.ss"):
        p = ROOT / name
        for f in (p.rglob("*") if p.is_dir() else [p]):
            path = f.relative_to(ROOT).as_posix()
            if f.is_file() and (design(path) or proof_input(path)):
                local[path] = f.read_bytes()
    org_paths = subprocess.check_output(
        ["git", "ls-files", "--cached", "--others", "--exclude-standard", "-z", "--", "*.org"], cwd=ROOT)
    for path in filter(None, org_paths.decode().split("\0")):
        if (ROOT / path).is_file():
            local[path] = (ROOT / path).read_bytes()
    for path, data in local.items():
        if design(path):
            check_org_versions(path, data)

    mentioned = {"local": set(), "pinned": set()}
    adr_rows = []
    matched_anchors = set()
    for line in report.splitlines():
        for target, label in LINK.findall(line):
            if target.startswith("file:"):
                path, _, anchor = target[5:].partition("::")
                filename = (REPORT.parent / path).resolve()
                if filename == ARTIFACTS and not anchor:
                    continue
                if not filename.is_file() or anchor and anchor not in filename.read_text():
                    raise SystemExit(f"Missing local evidence: {target}")
                mentioned["local"].add(filename.relative_to(ROOT).as_posix())
            elif target.startswith(BLOB + SOURCE_BRANCH + "/"):
                path = target[len(BLOB + SOURCE_BRANCH + "/"):]
                anchor = frozen_anchors.get((path, label))
                data = pinned.get(path)
                if data is None:
                    data = subprocess.check_output(["git", "show", revision + ":" + path], cwd=ROOT)
                if anchor:
                    matched_anchors.add((path, label))
                    indices = re.fullmatch(r"L(\d+)(?:-L(\d+))?", anchor)
                    lines = data.decode().splitlines()
                    if not indices or not 1 <= int(indices[1]) <= int(indices[2] or indices[1]) <= len(lines):
                        raise SystemExit(f"Invalid pinned line: {target}")
                    if path.endswith(".lean") and not re.search(r"\btheorem\s+" + re.escape(label) + r"\b", lines[int(indices[1])-1]):
                        raise SystemExit(f"Symbol moved: {target} ({label})")
                mentioned["pinned"].add(path)
                if line.startswith("| [[" + target + "][ADR-") and ADR.fullmatch(Path(path).name):
                    adr_rows.append(path)
    exact("Stage XIII source anchors", set(frozen_anchors), matched_anchors)
    adrs = {p for p in pinned if design(p) and ADR.fullmatch(Path(p).name)}
    exact("ADR rows", adrs, set(adr_rows))
    if len(adr_rows) != len(adrs):
        raise SystemExit("Duplicate ADR row")
    for label, tree in (("pinned", pinned), ("local", local)):
        designs = {p for p in tree if design(p) and ROOT/p != REPORT}
        exact(label + " designs", designs, {p for p in mentioned[label] if design(p)})
        fingerprint = inventory(tree, label, args.list_properties)
        if label == "pinned" and fingerprint != pinned_fingerprint:
            raise SystemExit("Stage XIII formal sources differ from the archived gate receipt")
        print(f"{label} Org sources covered: {len(designs)}")
    print(f"ENGINE_OPTIMIZATION_COVERAGE_OK ADR files={len(adrs)} upstream={revision}")


if __name__ == "__main__":
    main()
