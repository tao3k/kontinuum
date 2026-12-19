# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""Exact patch histogram maintenance for repeatedly edited documents."""
from collections import Counter, OrderedDict

CAP = 5 * 1024 * 1024


class Document:
    def __init__(self):
        self.patches = Counter()
        self.rows = {}
        self.bins = {}
        self.size = 0
        self.version = None

    def apply(self, blob, split, words, old):
        current = Counter(split.split(blob))
        touched = set()
        for patch in self.patches.keys() | current.keys():
            delta = current[patch] - self.patches[patch]
            if not delta:
                continue
            if patch not in self.rows:
                freq = {
                    t: min(7, v)
                    for t, v in Counter(words.findall(patch.lower())).items()
                }
                self.rows[patch] = freq
                self.size += len(patch) + 12 + sum(len(t) + 5 for t in freq)
            freq = self.rows[patch]
            for t, weight in freq.items():
                if t not in self.bins:
                    self.bins[t] = [0] * 8
                    self.size += len(t) + 4 + 7 * 4
                self.bins[t][weight] += delta
                assert self.bins[t][weight] >= 0
                touched.add(t)
            if not current[patch]:
                del self.rows[patch]
                self.size -= len(patch) + 12 + sum(len(t) + 5 for t in freq)
        out = old.copy() if self.version is not None else {}
        for t in touched:
            hist = self.bins[t]
            weight = next((j for j in range(7, 0, -1) if hist[j]), 0)
            if weight:
                out[t] = weight
            else:
                self.size -= len(t) + 4 + 7 * 4
                del self.bins[t]
                out.pop(t, None)
        self.patches = current
        return out, touched


class Fragments:
    def __init__(self):
        self.live = OrderedDict()
        self.bytes = self.peak = self.evicted = self.oversize = 0

    def pop(self, path):
        item = self.live.pop(path, None)
        if item:
            self.bytes -= item.size + len(path.encode()) + 32
        return item

    def update(self, path, raw, prior, version, old, split, words):
        item = self.pop(path)
        if item is None:
            item = Document()
        else:
            assert item.version == prior
        fresh, diff = item.apply(raw, split, words, old)
        if item.version is None:
            # The first promoted version can remove old terms.
            diff = old.keys() | fresh.keys()
        item.version = version
        size = item.size + len(path.encode()) + 32
        if size <= CAP:
            while self.bytes + size > CAP:
                self.pop(next(iter(self.live)))
                self.evicted += 1
            self.live[path] = item
            self.bytes += size
            self.peak = max(self.peak, self.bytes)
        else:
            self.oversize += 1
        return fresh, diff
