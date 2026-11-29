# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""Replay independent faults against the actual shared-syntax Quint assertions."""

from pathlib import Path
from shutil import copytree
from subprocess import PIPE, STDOUT, run
from tempfile import TemporaryDirectory


MODELS = Path(__file__).resolve().parent / "async-metal-pipeline"
MODEL = "shared_syntax_mask.qnt"

# Each original expression identifies the one transition changed in a run.
FAULTS = [
    ("syntaxOrderTest", "val mask=residual(k,s.table)", "val mask=s.table.post.keys()"),
    ("syntaxSemanticTest", "if (k.ctx.grammar==8) k.ctx.facts else 0", "0"),
    ("syntaxSubscriptionTest", "s.subs.get(id)!=sub) s else {",
     "s.subs.get(id).ticket!=sub.ticket) s else {"),
    ("syntaxGenerationTest", "or s.ticket!=t) s else {...s,phase:Published",
     "or s.ticket.slot!=t.slot) s else {...s,phase:Published"),
    ("syntaxGenerationTest", "else if (s.worker) Draining else Empty", "else Empty"),
    ("syntaxDeadlineTest", "N::readable(ring) or t%8==2", "N::readable(ring)"),
    ("syntaxOrderTest", "{...s,phase:Published,table:table(t.syntax)}",
     "{...s,phase:Published,worker:false,table:table(t.syntax)}"),
    ("syntaxBidsTest", "if (saving>setup) useful else Set()",
     "if (saving>setup) bids.indices() else Set()"),
    ("syntaxShortListTest", "| Allow(ids) => ids |", "| Allow(ids) => ids.intersect(base) |"),
    ("syntaxDeadlineTest", 's.with("phase",Draining) else s', "publish(s,t) else s"),
    ("syntaxDeadlineTest", 't+total(local.with("mask",bind))<=due', "bind>=0"),
]


def check_mutations():
    source = (MODELS / MODEL).read_text()
    command = ["quint", "test", "--backend=typescript", "--match"]
    run([*command, "^syntax.*Test$", MODELS / MODEL], check=True)
    with TemporaryDirectory() as temp:
        model = copytree(MODELS, Path(temp) / "models") / MODEL
        for case, original, mutant in FAULTS:
            if source.count(original) != 1:
                raise ValueError(f"Expected exactly one occurrence of {original!r}")
            model.write_text(source.replace(original, mutant))
            result = run([*command, f"^{case}$", model], stdout=PIPE, stderr=STDOUT, text=True)
            if result.returncode == 0 or case not in result.stdout or "QNT508" not in result.stdout:
                raise RuntimeError(f"Expected failed assertion in {case} for {mutant!r}\n{result.stdout}")
            print(f"{case} rejected {mutant!r}", flush=True)


if __name__ == "__main__":
    check_mutations()
