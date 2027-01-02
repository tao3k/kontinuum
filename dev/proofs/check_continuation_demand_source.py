# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""Compare a bounded Scheme dispatch projection with the checked Lean circuit."""

from copy import deepcopy
from pathlib import Path
from subprocess import run

from sexpdata import Symbol, loads, parse


ROOT = Path(__file__).resolve().parents[2]
VISIT = loads("(vm-race-verified! s branches root-ckpt sp state-kind producer-key winner-box direct?)")
FREEZE = loads("""(for-each (lambda ((b :- vm-branch))
  (when (eq? b.status 'active) (set! b.status 'suspended)
        (set! b.finish-reason 'budget_exhausted))) branches)""")
GUARDS = [
    loads("(or has-winner? stopping?)"),
    loads("(not any-active?)"),
    loads("""(or (not (program-budget-admit-step? bud total-toks
                 (fxmin tot-rew (program-budget-max-rewinds bud)) elapsed-ms))
                 (fx>= w-iter max-waves))"""),
    Symbol("else"),
]


def forms(node):
    if isinstance(node, list):
        yield node
        for child in node:
            yield from forms(child)


def unique(values, name):
    items = list(values)
    if len(items) != 1:
        raise ValueError(f"Expected one {name}, found {len(items)}")
    return items[0]


def definition(program, name):
    return unique((f for f in program if isinstance(f, list) and f[:1] == [Symbol("def")]
                   and isinstance(f[1], list) and f[1][0] == Symbol(name)), name)


def require(condition, reason):
    if not condition:
        raise ValueError(reason)


def read_cut():
    vm = parse((ROOT / "server/scheduler-plane/features/continuation-session/continuation-vm.ss").read_text())
    ir = parse((ROOT / "compiler/program-ir/core.ss").read_text())
    budget = definition(ir, "program-budget-admit-step?")
    require(budget[-1] == loads("""(using (b bud :- program-budget)
      (and (fx< used-toks b.max-tokens) (fx<= used-rewinds b.max-rewinds)
           (< elapsed-ms (exact->inexact b.max-wall-ms))))"""), "budget predicate changed")
    entry = definition(vm, "execute-continuation-program-direct!")
    wave = unique((f for f in forms(entry) if f[:2] == [Symbol("let"), Symbol("wave-lp")]), "wave loop")
    frame = unique((f for f in forms(wave) if f[:1] == [Symbol("let*")] and len(f) == 3
                    and f[2][:1] == [Symbol("cond")] and any(a[0] == GUARDS[2] for a in f[2][1:])),
                   "wave decision frame")
    require(frame[1] == loads("""(
      (elapsed-ms (* (- (now-s) t0) 1000.0))
      (tot-rew (%sum-branches branches vm-branch-rewinds-used))
      (any-active? (pair? (filter (lambda ((b :- vm-branch)) (eq? b.status 'active)) branches)))
      (has-winner? (and (not is-rlvr?) (fx>= (atomic-fxbox-ref winner-box (memory-order acquire)) 0)))
      (stopping? (and (not direct?) (server-shutting-down?))))"""), "wave guard observations changed")
    dispatch = frame[2]
    verifier = definition(vm, "vm-race-verified!")
    outer = unique((f for f in forms(verifier) if f[:1] == [Symbol("let")] and len(f) == 3 and
                    f[1] == [loads("(susp (filter (lambda ((b :- vm-branch)) (eq? b.status 'suspended)) branches))")]),
                   "suspended-roster selection")
    branch = outer[2]
    require(branch[:2] == [Symbol("if"), loads("(null? susp)")] and
            branch[2] == loads("(values (atomic-fxbox-ref winner-box (memory-order acquire)) 0 0.0)"),
            "empty verifier roster exit changed")
    active = branch[3]
    require(active[0] == Symbol("let*") and [str(x[0]) for x in active[1][:7]] ==
            ["t-v0", "n", "bvec", "tvec", "_", "_ov", "vres"] and
            active[1][6] == loads("(vres (fanout-verify-candidates-parallel! sp.verifier tvec 4))"),
            "parallel verifier entry changed")
    return dispatch


def classify(action):
    if action == [loads("(void)")]:
        return "stop"
    if (len(action) == 3 and action[0] == loads("(set! budget-exhausted? #t)") and action[1] == FREEZE):
        require(classify([action[2]]) == "visit", "missing verification after suspension")
        return "freeze and visit"
    if (len(action) == 1 and action[0][:1] == [Symbol("let-values")] and
            action[0][1] == [[[Symbol("_w"), Symbol("pr"), Symbol("vms")], VISIT]]):
        return "visit"
    if (action and action[0][:1] == [Symbol("let")] and
            action[0][1][0][0] == Symbol("use-spec?")):
        return "normal entry"
    raise ValueError("unclassified action before the dispatch cut")


def project(dispatch):
    arms = [(GUARDS.index(arm[0]), classify(arm[1:])) for arm in dispatch[1:]]
    require(sorted(i for i, _ in arms) == list(range(4)) and arms[-1][0] == 3, "incomplete dispatch")
    result = []
    for i in range(32):
        winner, closing, active, exhausted, suspended = (bool(i & (1 << bit)) for bit in range(5))
        guards = [winner or closing, not active, exhausted, True]
        action = next(label for guard, label in arms if guards[guard])
        port, rows = {"stop": (1, []), "normal entry": (2, []), "visit": (0, [0, 1] if suspended else [0]),
                      "freeze and visit": (0, [0, 1] if active or suspended else [0])}[action]
        for mask in range(4):
            field = 2 * port + int(any(not (mask & (1 << r)) for r in rows))
            result.append(f"{i} {mask} " + "".join("1" if j == field else "0" for j in range(6)))
    return result


def main():
    dispatch = read_cut()
    ref = run(["lean", "-DwarningAsError=true", "--run", "dev/proofs/lean/ContinuationDemandSummary.lean"],
              cwd=ROOT, check=True, capture_output=True, text=True).stdout.splitlines()
    require(len(ref) == 128 and project(dispatch) == ref, "source projection disagrees with Lean")
    reordered = deepcopy(dispatch)
    reordered[1], reordered[3] = reordered[3], reordered[1]
    dropped = deepcopy(dispatch)
    exhausted_arm = unique((arm for arm in dropped[1:] if arm[0] == GUARDS[2]), "exhaustion arm")
    exhausted_arm[1:] = [loads("(void)")]
    for fixture in [reordered, dropped]:
        require(project(fixture) != ref, "source mutation escaped the comparison")
    print("128 dispatch and coverage combinations agree with Lean. Both source mutations distinguished.")


if __name__ == "__main__":
    main()
