# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

# Auto-discovering Formal Verification Framework (Quint + Lean 4).
# New standalone Lean 4 proofs (`dev/proofs/lean/*.lean` with zero `import`) and
# Quint specs (`dev/proofs/quint/<feature>/<snake>.qnt` + `*_adversarial.qnt`)
# are picked up automatically with zero Justfile or CI edits.

quint_sim_steps := env_var_or_default("KONTINUUM_QUINT_STEPS", "25")
quint_sim_samples := env_var_or_default("KONTINUUM_QUINT_SAMPLES", "2000")

# Typecheck, run adversarial mutant suites, and run bounded invariant simulations
# across every auto-discovered Quint model under dev/proofs/quint/.
[group('proofs')]
verify-quint:
    @set -euo pipefail; \
    specs=0; advs=0; sims=0; \
    for d in dev/proofs/quint/*/; do \
      base=$(basename "$d" | tr '-' '_'); \
      main="${d}${base}.qnt"; \
      adv="${d}${base}_adversarial.qnt"; \
      if [ -f "$main" ]; then \
        echo "[quint] typecheck + sim: $main"; \
        quint typecheck "$main"; \
        quint run --invariant=invAll --max-steps={{ quint_sim_steps }} --max-samples={{ quint_sim_samples }} "$main"; \
        specs=$((specs + 1)); sims=$((sims + 1)); \
      fi; \
      if [ -f "$adv" ]; then \
        echo "[quint] adversarial: $adv"; \
        quint typecheck "$adv"; \
        quint test "$adv"; \
        advs=$((advs + 1)); \
      fi; \
    done; \
    for f in dev/proofs/quint/transactional-plan-rollback/*.qnt; do \
      bn=$(basename "$f"); \
      case "$bn" in transactional_plan_rollback*.qnt) continue ;; esac; \
      if grep -qE '^[[:space:]]*run[[:space:]]+' "$f"; then \
        echo "[quint] standalone test: $f"; \
        quint typecheck "$f"; \
        quint test "$f"; \
        advs=$((advs + 1)); \
        inv=$(grep -oE '^[[:space:]]*val[[:space:]]+(invAll|allSafetyInvariants|[A-Za-z0-9_]+SafetyInv|noDeadlockOrRaceInv)\b' "$f" | awk '{print $2}' | tail -n 1 || true); \
        if [ -n "$inv" ]; then \
          quint run --invariant="$inv" --max-steps={{ quint_sim_steps }} --max-samples={{ quint_sim_samples }} "$f"; \
          sims=$((sims + 1)); \
        fi; \
      fi; \
    done; \
    echo "QUINT_VERIFY_ALL_OK (specs=${specs} adversarial=${advs} sims=${sims})"

# Typecheck every standalone zero-import Lean 4 proof suite under dev/proofs/lean/
# with -DwarningAsError=true (enforces zero warnings and zero sorry/admit tactics).
[group('proofs')]
verify-lean:
    @set -euo pipefail; \
    count=0; \
    for f in dev/proofs/lean/*.lean; do \
      grep -q '^import ' "$f" && continue; \
      echo "[lean] checking $f ..."; \
      lean -DwarningAsError=true "$f"; \
      count=$((count + 1)); \
    done; \
    echo "LEAN_VERIFY_ALL_OK (suites=${count} warning_as_error=true)"

# Run CBMC bit-accurate C11 & weak-memory PSO harnesses under dev/proofs/cbmc/*/harness.c,
# verifying every baseline harness passes (rc=0) AND every declared negative mutant fails (rc=10).
[group('proofs')]
verify-cbmc:
    @set -euo pipefail; \
    if ! command -v cbmc >/dev/null 2>&1; then \
      echo "CBMC_SKIPPED (cbmc binary not installed on host)"; exit 0; \
    fi; \
    harnesses=0; mutants=0; \
    for h in dev/proofs/cbmc/*/harness.c; do \
      [ -f "$h" ] || continue; \
      flags=$(sed -n 's/.*CBMC_FLAGS:[[:space:]]*//p' "$h" | head -n 1); \
      mlist=$(sed -n 's/.*CBMC_MUTANTS:[[:space:]]*//p' "$h" | head -n 1); \
      echo "[cbmc] baseline: $h"; \
      cbmc -I csrc/include -I csrc/core $flags "$h" >/dev/null; \
      harnesses=$((harnesses + 1)); \
      for m in $mlist; do \
        echo "[cbmc] negative mutant (-D${m}): $h"; \
        set +e; cbmc -I csrc/include -I csrc/core -D"${m}" $flags "$h" >/dev/null 2>&1; rc=$?; set -e; \
        if [ "$rc" -ne 10 ]; then \
          echo "ERROR: mutant -D${m} in $h exited with rc=${rc} (expected 10 = verification failure)"; exit 1; \
        fi; \
        mutants=$((mutants + 1)); \
      done; \
    done; \
    echo "CBMC_VERIFY_ALL_OK (harnesses=${harnesses} negative_mutants_caught=${mutants})"

# Run the complete formal verification gate (Quint + Lean 4 + CBMC).
[group('proofs')]
verify-formal: verify-quint verify-lean verify-cbmc
