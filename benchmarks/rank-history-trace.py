# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""Freeze or read the versioned PolyStrata documentation and issue-demand experiment."""
import argparse
from datetime import datetime
import hashlib
import json
import re
import subprocess
from pathlib import Path

PIN = "4106d1a7c1dc37db8c0dd4d51261699d2cb65f4e"
START = "2026-11-20T00:00:00Z"
END = "2026-12-01T00:00:00Z"
WORDS = re.compile(rb"[a-z0-9]{2,}")


def terms(text):
    return tuple(
        dict.fromkeys(t.decode() for t in WORDS.findall(text.encode().lower()))
    )


def git(repo, *args):
    return subprocess.check_output(["git", "-C", str(repo), *args])


def tree(repo, rev):
    rows = git(repo, "ls-tree", "-rz", rev, "--", "docs", "README.md").split(b"\0")
    result = {}
    for row in rows:
        if row:
            meta, path = row.split(b"\t", 1)
            mode, kind, sha = meta.split()
            if (
                path.endswith(b".md")
                and mode in (b"100644", b"100755")
                and kind == b"blob"
            ):
                result[path.decode()] = sha.decode()
    return result


def timeline(repo):
    start = int(datetime.fromisoformat(START).timestamp())
    end = int(datetime.fromisoformat(END).timestamp())
    chain = [
        r.split()
        for r in git(repo, "log", "--first-parent", "--format=%H %ct", PIN)
        .decode()
        .splitlines()
    ]
    before = next(i for i, (_, t) in enumerate(chain) if int(t) < start)
    assert before > 0 and all(int(t) >= start for _, t in chain[:before])
    base = chain[before][0]
    events = []
    previous = tree(repo, base)
    last = start
    for commit, ts in reversed(chain[:before]):
        ts = int(ts)
        assert ts >= last, "nonmonotonic first-parent publication"
        last = ts
        if ts >= end:
            continue
        docs = tree(repo, commit)
        changed = [
            [p, docs.get(p)]
            for p in sorted(previous.keys() | docs.keys())
            if previous.get(p) != docs.get(p)
        ]
        if changed:
            events.append(dict(type="write", ts=ts, rev=commit, edits=changed))
        previous = docs
    return (
        dict(pin=PIN, base=base, start=START, end=END, initial=tree(repo, base)),
        events,
    )


def demand(files):
    nodes = []
    for f in files:
        block = json.loads(Path(f).read_text())["data"]["repository"]["issues"]
        nodes.extend(block["nodes"])
    assert nodes[-1]["createdAt"] < START and nodes[0]["createdAt"] >= END
    assert len({n["number"] for n in nodes}) == len(nodes)
    out = []
    for n in nodes:
        if not START <= n["createdAt"] < END:
            continue
        comments, renames = n["comments"], n["timelineItems"]
        assert (
            not comments["pageInfo"]["hasNextPage"]
            and not renames["pageInfo"]["hasNextPage"]
        )
        edits = sorted(renames["nodes"], key=lambda r: r["createdAt"])

        def title(ts):
            return next(
                (r["previousTitle"] for r in edits if r["createdAt"] > ts), n["title"]
            )

        records = [(n["createdAt"], 0, "", False)] + [
            (r["createdAt"], r["databaseId"], r["body"], r["lastEditedAt"] is not None)
            for r in comments["nodes"]
            if r["createdAt"] < END
        ]
        for ts, c, body, edited in records:
            head = terms(title(ts))[:12]
            extra = (
                tuple(t for t in terms(body) if t not in head)[:8] if not edited else ()
            )
            out.append(
                dict(
                    type="read",
                    ts=int(datetime.fromisoformat(ts).timestamp()),
                    issue=n["number"],
                    comment=c,
                    edited=edited,
                    title=list(head),
                    extra=list(extra),
                )
            )
    return out


def load_blobs(repo, ids):
    ids = sorted(set(ids))
    result = subprocess.run(
        ["git", "-C", str(repo), "cat-file", "--batch"],
        input="".join(i + "\n" for i in ids).encode(),
        stdout=subprocess.PIPE,
        check=True,
    ).stdout
    blobs, pos = {}, 0
    for i in ids:
        end = result.index(b"\n", pos)
        sha, typ, n = result[pos:end].split()
        assert sha.decode() == i and typ == b"blob"
        pos = end + 1
        blob = result[pos : pos + int(n)]
        assert hashlib.sha1(b"blob " + n + b"\0" + blob).hexdigest() == i
        blobs[i] = blob
        pos += int(n) + 1
    assert pos == len(result)
    return blobs


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("repo", type=Path)
    parser.add_argument("issues", nargs="+")
    args = parser.parse_args()
    meta, writes = timeline(args.repo)
    reads = demand(args.issues)
    # Python's stable sort preserves first-parent order at equal seconds.
    events = sorted(
        writes + sorted(reads, key=lambda r: (r["issue"], r["comment"])),
        key=lambda r: (r["ts"], r["type"] == "read"),
    )
    print(json.dumps(dict(meta=meta, events=events), separators=(",", ":")))


if __name__ == "__main__":
    main()
