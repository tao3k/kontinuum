# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""One-token standing booking instructions on a dedicated, sequential Metal server."""
import json
import uuid
from urllib.request import Request, urlopen


class QuoteReplay:
    # Each instruction authorizes its preferred quote at the live price up to its cap.
    branches = {1: ("Q", 300), 2: ("Q", 200), 3: ("R", 200)}

    def __init__(self, base_url, trace):
        self.url = base_url.rstrip("/") + "/v1/completions"
        self.trace = trace
        self.session = uuid.uuid4().hex
        self.old = {}

    def request(self, branch, price=None, exclude=None, legal=None):
        preferred, cap = self.branches[branch]
        prompt = (
            "<|im_start|>system\nReturn exactly one letter, the selected quote ID."
            "<|im_end|>\n<|im_start|>user\n"
            f"Prefer quote {preferred} whenever its price is within the budget of {cap} dollars. "
            "If it exceeds the budget select backup quote S at 190 dollars.\n"
        )
        if price is not None:
            prompt += f"Quote {preferred} costs {price} dollars."
            if legal:
                prompt += " Eligible quote IDs from the booking system: " + ", ".join(legal) + "."
            prompt += " Which quote should be booked?<|im_end|>\n<|im_start|>assistant\n"
        payload = {"prompt": prompt, "session_id": f"{self.session}-{branch}",
                   "tool_ttl_ms": 600000, "max_tokens": 1}
        if exclude is not None:
            # The branch produces one letter. Its old quote was ruled out by the selector.
            payload["ban_substr"] = exclude
        offset = self.trace.stat().st_size
        req = Request(self.url, data=json.dumps(payload).encode(), headers={"Content-Type": "application/json"})
        with urlopen(req, timeout=60) as response:
            data = json.load(response)
        with self.trace.open("rb") as log:
            log.seek(offset)
            waves = [line.split() for line in log if line.startswith(b"AUDIT_GPU ")]
        if not waves or any(not 0 < float(w[-2]) < float(w[-1]) for w in waves):
            raise RuntimeError("missing or invalid Metal device timestamps")
        if sum(int(w[5]) for w in waves) != 1:
            raise RuntimeError("expected one logits wave on an exclusive server")
        used = data["usage"]["completion_tokens"]
        info = data["kontinuum"]
        if price is not None and (not info["radix_ttl_hit"] or used != 1):
            raise RuntimeError(f"warm one-token request failed: {data}")
        return {"id": branch, "choice": data["choices"][0]["text"].strip(),
                "tokens": used, "cached": info["radix_ttl_cached_tokens"],
                "gpu_ms": sum(float(w[-1]) - float(w[-2]) for w in waves) * 1000}

    def prepare(self):
        for branch in self.branches:
            self.request(branch)
            self.old[branch] = self.request(branch, 180)["choice"]
        print(json.dumps({"initial": self.old}), flush=True)
        if self.old != {branch: preferred for branch, (preferred, _) in self.branches.items()}:
            raise RuntimeError("initial model decisions failed the price oracle")

    def compare(self, selected, eligible):
        oracle = {branch: preferred if (240 if preferred == "Q" else 180) <= cap else "S"
                  for branch, (preferred, cap) in self.branches.items()}
        quotes = {1: "Q", 2: "R", 3: "S"}
        options = {branch: sorted(quotes[q] for b, q in eligible if b == branch) for branch in self.branches}
        if options != {1: ["Q", "S"], 2: ["S"], 3: ["R", "S"]}:
            raise RuntimeError(f"published quote relation failed the independent oracle: {options}")
        published_passed = True
        # Separate arithmetic, a negative token mask and serialization of the published options.
        for trial in range(-2, 4):
            mode = "prompt" if trial == -2 else "exclude" if trial == -1 else "published"
            arms = [("all", list(self.branches)), ("selected", selected)]
            for arm, ids in (arms if trial % 2 == 0 else reversed(arms)):
                decisions = self.old.copy()
                rows = []
                for branch in ids:
                    price = 240 if self.branches[branch][0] == "Q" else 180
                    preferred = self.branches[branch][0]
                    exclude = preferred if mode != "prompt" and branch in selected else None
                    legal = options[branch] if mode == "published" else None
                    row = self.request(branch, price, exclude, legal)
                    rows.append(row)
                    decisions[branch] = row["choice"]
                accepted = decisions == oracle
                print(json.dumps({"trial": trial, "mode": mode, "arm": arm, "requests": rows, "decisions": decisions,
                                  "accepted": accepted}), flush=True)
                if mode == "published":
                    published_passed &= accepted
        if not published_passed:
            raise RuntimeError("published-option decisions failed the price oracle")
