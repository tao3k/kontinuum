# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""Compare sealed exit tables with the named Scheme dispatch cut."""
from copy import deepcopy
from os import environ, pathsep
from pathlib import Path
from subprocess import run
from tempfile import TemporaryDirectory

from check_continuation_demand_source import ROOT, project, read_cut


def reference(dispatch, boundary_shift=2):
    observations = {}
    for line in project(dispatch):
        snapshot, coverage, exits = line.split()
        observations[int(snapshot), int(coverage)] = exits
    answers = []
    for frame in range(2):
        for coverage in range(4):
            for port in range(3):
                for mode in range(2):
                    worlds = [w for w in range(32) if (not frame or w & 3 == 0)
                              and observations[w, coverage][2 * port + mode] == "1"]
                    for probe in range(16):
                        hit = any(probe & (1 << ((w >> boundary_shift) & 3)) for w in worlds)
                        answers.append(f"{frame} {coverage} {port} {mode} {probe} {int(hit)}")
    return answers


def checked_answers():
    with TemporaryDirectory() as work:
        env = environ.copy()
        env["LEAN_PATH"] = pathsep.join(p for p in [work, env.get("LEAN_PATH")] if p)
        lean = ["lean", "-DwarningAsError=true"]
        for module in ["ContinuationDemandSummary", "ContinuationChoiceElimination"]:
            run([*lean, "-o", str(Path(work, f"{module}.olean")), f"dev/proofs/lean/{module}.lean"],
                cwd=ROOT, env=env, check=True)
        driver = Path(work, "Observe.lean")
        driver.write_text("import ContinuationChoiceElimination\n"
                          "#eval Kontinuum.ContinuationChoiceElimination.printWaveAnswers\n")
        return run([*lean, str(driver)], cwd=ROOT, env=env, check=True,
                   capture_output=True, text=True).stdout.splitlines()


if __name__ == "__main__":
    cut = read_cut()
    observed = checked_answers()
    if len(observed) != 768 or observed != reference(cut):
        raise ValueError("Elimination results differ from full-world dispatch projection")
    changed = deepcopy(cut)
    changed[1], changed[3] = changed[3], changed[1]
    if observed == reference(changed) or observed == reference(cut, boundary_shift=3):
        raise ValueError("A wrong guard order or boundary survived")
    print("768 projected source queries agree. Wrong priority and wrong boundary both distinguished.")
