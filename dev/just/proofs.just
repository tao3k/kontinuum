# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

# Modular, Atomic & Scope-Driven Formal Verification Framework (Quint + Lean 4 + CBMC).
#
# Three composable layers (zero duplicated verifier logic):
#   1. Atomic single-unit verifiers (local dev, ~1-5s each):
#        just verify-quint-spec <feature|path.qnt>
#        just verify-lean-suite <Suite|path.lean>
#        just verify-cbmc-harness <harness|path/harness.c>
#   2. Scoped developer gates (default for daily iteration):
#        just verify-formal-changed [base=HEAD]   # auto-selects only touched proofs & C11 CBMC dependents
#        just verify-formal-scope <targets...>    # explicit subset across Quint / Lean / CBMC
#        just list-formal                         # list all auto-discovered formal units
#   3. Full auto-discovered CI gates (GitHub Actions / release qualification):
#        just verify-quint | just verify-lean | just verify-cbmc | just verify-formal

quint_sim_steps := env_var_or_default("KONTINUUM_QUINT_STEPS", "25")
quint_sim_samples := env_var_or_default("KONTINUUM_QUINT_SAMPLES", "2000")

# List all auto-discovered Quint specs, standalone Lean 4 suites, and CBMC harnesses.
[group('proofs')]
list-formal:
    @set -euo pipefail; \
    echo "=== Quint Feature Specs (just verify-quint-spec <name>) ==="; \
    for d in dev/proofs/quint/*/; do \
      [ -d "$d" ] || continue; \
      feat=$(basename "$d"); \
      base=$(echo "$feat" | tr '-' '_'); \
      if [ -f "${d}${base}.qnt" ] || [ -f "${d}${base}_adversarial.qnt" ]; then \
        echo "  $feat"; \
      fi; \
    done; \
    echo "=== Quint Standalone Specs (just verify-quint-spec <path>) ==="; \
    for f in dev/proofs/quint/transactional-plan-rollback/*.qnt; do \
      [ -f "$f" ] || continue; \
      bn=$(basename "$f"); \
      case "$bn" in transactional_plan_rollback*.qnt) continue ;; esac; \
      if grep -qE '^[[:space:]]*run[[:space:]]+' "$f"; then \
        echo "  $f"; \
      fi; \
    done; \
    echo "=== Lean 4 Suites (just verify-lean-suite <Suite>) ==="; \
    for f in dev/proofs/lean/*.lean; do \
      [ -f "$f" ] || continue; \
      grep -q '^import ' "$f" && continue; \
      echo "  $(basename "$f" .lean)"; \
    done; \
    echo "=== CBMC C11 Harnesses (just verify-cbmc-harness <name>) ==="; \
    for h in dev/proofs/cbmc/*/harness.c; do \
      [ -f "$h" ] || continue; \
      echo "  $(basename "$(dirname "$h")")"; \
    done

# Atomic: verify a single Quint feature directory or standalone .qnt file.
[group('proofs')]
verify-quint-spec spec:
    @set -euo pipefail; \
    target="{{ spec }}"; \
    target="${target%/}"; \
    if [ -f "$target" ]; then \
      echo "[quint] typecheck: $target"; \
      quint typecheck "$target"; \
      case "$target" in \
        *_adversarial.qnt) \
          echo "[quint] adversarial: $target"; \
          quint test "$target"; \
          ;; \
        *) \
          if grep -qE '^[[:space:]]*run[[:space:]]+' "$target"; then \
            echo "[quint] standalone test: $target"; \
            quint test "$target"; \
            inv=$(grep -oE '^[[:space:]]*val[[:space:]]+(invAll|allSafetyInvariants|[A-Za-z0-9_]+SafetyInv|noDeadlockOrRaceInv)\b' "$target" | awk '{print $2}' | tail -n 1 || true); \
            if [ -n "$inv" ]; then \
              quint run --invariant="$inv" --max-steps={{ quint_sim_steps }} --max-samples={{ quint_sim_samples }} "$target"; \
            fi; \
          else \
            echo "[quint] sim: $target"; \
            quint run --invariant=invAll --max-steps={{ quint_sim_steps }} --max-samples={{ quint_sim_samples }} "$target"; \
          fi; \
          ;; \
      esac; \
      echo "QUINT_SPEC_OK (spec=${target})"; \
      exit 0; \
    fi; \
    dir=""; \
    if [ -d "$target" ]; then \
      dir="$target"; \
    elif [ -d "dev/proofs/quint/${target}" ]; then \
      dir="dev/proofs/quint/${target}"; \
    else \
      echo "ERROR: Quint spec not found: ${target} (run 'just list-formal')" >&2; exit 1; \
    fi; \
    base=$(basename "$dir" | tr '-' '_'); \
    main="${dir}/${base}.qnt"; \
    adv="${dir}/${base}_adversarial.qnt"; \
    ran=0; \
    if [ -f "$main" ]; then \
      echo "[quint] typecheck + sim: $main"; \
      quint typecheck "$main"; \
      quint run --invariant=invAll --max-steps={{ quint_sim_steps }} --max-samples={{ quint_sim_samples }} "$main"; \
      ran=$((ran + 1)); \
    fi; \
    if [ -f "$adv" ]; then \
      echo "[quint] adversarial: $adv"; \
      quint typecheck "$adv"; \
      quint test "$adv"; \
      ran=$((ran + 1)); \
    fi; \
    if [ "$ran" -eq 0 ]; then \
      echo "ERROR: No ${base}.qnt or ${base}_adversarial.qnt found in ${dir}" >&2; exit 1; \
    fi; \
    echo "QUINT_SPEC_OK (spec=$(basename "$dir"))"

# Atomic: typecheck a single standalone zero-import Lean 4 proof suite (-DwarningAsError=true).
[group('proofs')]
verify-lean-suite suite:
    @set -euo pipefail; \
    raw="{{ suite }}"; \
    target=""; \
    if [ -f "$raw" ]; then \
      target="$raw"; \
    elif [ -f "dev/proofs/lean/${raw}" ]; then \
      target="dev/proofs/lean/${raw}"; \
    elif [ -f "dev/proofs/lean/${raw}.lean" ]; then \
      target="dev/proofs/lean/${raw}.lean"; \
    else \
      echo "ERROR: Lean 4 suite not found: ${raw} (run 'just list-formal')" >&2; exit 1; \
    fi; \
    if grep -q '^import ' "$target"; then \
      echo "[lean] skipping non-standalone suite (has import): $target"; \
      exit 0; \
    fi; \
    echo "[lean] checking $target ..."; \
    lean -DwarningAsError=true "$target"; \
    echo "LEAN_SUITE_OK (suite=$(basename "$target" .lean) warning_as_error=true)"

# Atomic: run a single CBMC C11 harness (baseline rc=0 + every declared negative mutant rc=10).
[group('proofs')]
verify-cbmc-harness harness:
    @set -euo pipefail; \
    if ! command -v cbmc >/dev/null 2>&1; then \
      echo "CBMC_SKIPPED (cbmc binary not installed on host)"; exit 0; \
    fi; \
    raw="{{ harness }}"; \
    raw="${raw%/}"; \
    h=""; \
    if [ -f "$raw" ]; then \
      h="$raw"; \
    elif [ -f "${raw}/harness.c" ]; then \
      h="${raw}/harness.c"; \
    elif [ -f "dev/proofs/cbmc/${raw}/harness.c" ]; then \
      h="dev/proofs/cbmc/${raw}/harness.c"; \
    else \
      echo "ERROR: CBMC harness not found: ${raw} (run 'just list-formal')" >&2; exit 1; \
    fi; \
    flags=$(sed -n 's/.*CBMC_FLAGS:[[:space:]]*//p' "$h" | head -n 1); \
    mlist=$(sed -n 's/.*CBMC_MUTANTS:[[:space:]]*//p' "$h" | head -n 1); \
    mutants=0; \
    echo "[cbmc] baseline: $h"; \
    cbmc -I csrc/include -I csrc/core $flags "$h" >/dev/null; \
    for m in $mlist; do \
      echo "[cbmc] negative mutant (-D${m}): $h"; \
      set +e; cbmc -I csrc/include -I csrc/core -D"${m}" $flags "$h" >/dev/null 2>&1; rc=$?; set -e; \
      if [ "$rc" -ne 10 ]; then \
        echo "ERROR: mutant -D${m} in $h exited with rc=${rc} (expected 10 = verification failure)" >&2; exit 1; \
      fi; \
      mutants=$((mutants + 1)); \
    done; \
    echo "CBMC_HARNESS_OK (harness=$(basename "$(dirname "$h")") negative_mutants_caught=${mutants})"

# Scoped: verify an explicit list of Quint specs, Lean 4 suites, and/or CBMC harnesses.
# Example: just verify-formal-scope scheme-dag-lowering SchemeDagLowering scheme-dag-desc-c11
[group('proofs')]
verify-formal-scope +targets:
    @set -euo pipefail; \
    q_count=0; l_count=0; c_count=0; \
    for raw in {{ targets }}; do \
      t="${raw%/}"; \
      matched=0; \
      if [ -f "$t" ]; then \
        case "$t" in \
          *.qnt) just --justfile "{{ justfile() }}" verify-quint-spec "$t"; q_count=$((q_count + 1)); matched=1 ;; \
          *.lean) just --justfile "{{ justfile() }}" verify-lean-suite "$t"; l_count=$((l_count + 1)); matched=1 ;; \
          */harness.c) just --justfile "{{ justfile() }}" verify-cbmc-harness "$t"; c_count=$((c_count + 1)); matched=1 ;; \
        esac; \
      else \
        if [ -d "dev/proofs/quint/${t}" ] || ( [ -d "$t" ] && [[ "$t" == dev/proofs/quint/* ]] ); then \
          just --justfile "{{ justfile() }}" verify-quint-spec "$t"; q_count=$((q_count + 1)); matched=1; \
        fi; \
        if [ -f "dev/proofs/lean/${t}.lean" ] || [ -f "dev/proofs/lean/${t}" ]; then \
          just --justfile "{{ justfile() }}" verify-lean-suite "$t"; l_count=$((l_count + 1)); matched=1; \
        fi; \
        if [ -f "dev/proofs/cbmc/${t}/harness.c" ] || [ -f "${t}/harness.c" ]; then \
          just --justfile "{{ justfile() }}" verify-cbmc-harness "$t"; c_count=$((c_count + 1)); matched=1; \
        fi; \
      fi; \
      if [ "$matched" -eq 0 ]; then \
        echo "ERROR: Formal target not found across Quint/Lean/CBMC: ${raw} (run 'just list-formal')" >&2; exit 1; \
      fi; \
    done; \
    echo "FORMAL_SCOPE_OK (quint=${q_count} lean=${l_count} cbmc=${c_count})"

# Scoped (recommended for local dev): auto-detect and verify ONLY formal specs/proofs
# touched since `base` (including untracked files and C11 files #included by CBMC harnesses).
# Leave full cross-repo verification (`just verify-formal`) to GitHub CI.
[group('proofs')]
verify-formal-changed base="HEAD":
    @set -euo pipefail; \
    changed=$( \
      { \
        git diff --name-only "{{ base }}" 2>/dev/null || true; \
        git diff --cached --name-only 2>/dev/null || true; \
        git ls-files --others --exclude-standard 2>/dev/null || true; \
      } | sed '/^$/d' | sort -u \
    ); \
    q_list=""; l_list=""; c_list=""; \
    while IFS= read -r f; do \
      [ -n "$f" ] || continue; \
      case "$f" in \
        dev/proofs/quint/transactional-plan-rollback/*.qnt) \
          bn=$(basename "$f"); \
          case "$bn" in \
            transactional_plan_rollback*.qnt) q_list="${q_list}"$'\n'"transactional-plan-rollback" ;; \
            *) if [ -f "$f" ] && grep -qE '^[[:space:]]*run[[:space:]]+' "$f"; then q_list="${q_list}"$'\n'"$f"; fi ;; \
          esac ;; \
        dev/proofs/quint/*/*) \
          feat=$(echo "$f" | cut -d/ -f4); \
          if [ -d "dev/proofs/quint/${feat}" ]; then q_list="${q_list}"$'\n'"${feat}"; fi ;; \
        t/yanxu/Proofs.Quint/*/*) \
          feat=$(echo "$f" | cut -d/ -f4); \
          if [ -d "dev/proofs/quint/${feat}" ]; then q_list="${q_list}"$'\n'"${feat}"; fi ;; \
        dev/proofs/lean/*.lean) \
          if [ -f "$f" ] && ! grep -q '^import ' "$f"; then l_list="${l_list}"$'\n'"$(basename "$f" .lean)"; fi ;; \
        dev/proofs/cbmc/*/*) \
          hc=$(echo "$f" | cut -d/ -f4); \
          if [ -f "dev/proofs/cbmc/${hc}/harness.c" ]; then c_list="${c_list}"$'\n'"${hc}"; fi ;; \
        csrc/*.c|csrc/*.h|csrc/*/*.c|csrc/*/*.h|csrc/*/*/*.c|csrc/*/*/*.h) \
          bn=$(basename "$f"); \
          for h in dev/proofs/cbmc/*/harness.c; do \
            [ -f "$h" ] || continue; \
            if grep -qE "#include[[:space:]]+\"([^\"]*/)?${bn}\"" "$h"; then \
              c_list="${c_list}"$'\n'"$(basename "$(dirname "$h")")"; \
            fi; \
          done ;; \
      esac; \
    done <<< "$changed"; \
    q_uniq=$(printf '%s\n' "$q_list" | sed '/^$/d' | sort -u); \
    l_uniq=$(printf '%s\n' "$l_list" | sed '/^$/d' | sort -u); \
    c_uniq=$(printf '%s\n' "$c_list" | sed '/^$/d' | sort -u); \
    if [ -z "$q_uniq" ] && [ -z "$l_uniq" ] && [ -z "$c_uniq" ]; then \
      echo "FORMAL_CHANGED_NONE (base={{ base }}; no touched Quint/Lean/CBMC targets; full CI suite is 'just verify-formal')"; \
      exit 0; \
    fi; \
    echo "=== Scoped Formal Verification (base={{ base }}) ==="; \
    [ -n "$q_uniq" ] && echo "  Quint: $(echo "$q_uniq" | tr '\n' ' ')"; \
    [ -n "$l_uniq" ] && echo "  Lean:  $(echo "$l_uniq" | tr '\n' ' ')"; \
    [ -n "$c_uniq" ] && echo "  CBMC:  $(echo "$c_uniq" | tr '\n' ' ')"; \
    q_count=0; l_count=0; c_count=0; \
    while IFS= read -r q; do \
      [ -n "$q" ] || continue; \
      just --justfile "{{ justfile() }}" verify-quint-spec "$q"; \
      q_count=$((q_count + 1)); \
    done <<< "$q_uniq"; \
    while IFS= read -r l; do \
      [ -n "$l" ] || continue; \
      just --justfile "{{ justfile() }}" verify-lean-suite "$l"; \
      l_count=$((l_count + 1)); \
    done <<< "$l_uniq"; \
    while IFS= read -r c; do \
      [ -n "$c" ] || continue; \
      just --justfile "{{ justfile() }}" verify-cbmc-harness "$c"; \
      c_count=$((c_count + 1)); \
    done <<< "$c_uniq"; \
    echo "FORMAL_CHANGED_OK (base={{ base }} quint=${q_count} lean=${l_count} cbmc=${c_count})"

# Full CI gate: typecheck, adversarial tests, and invariant simulations across ALL Quint models.
[group('proofs')]
verify-quint:
    @set -euo pipefail; \
    specs=0; standalone=0; \
    for d in dev/proofs/quint/*/; do \
      [ -d "$d" ] || continue; \
      feat=$(basename "$d"); \
      base=$(echo "$feat" | tr '-' '_'); \
      if [ -f "${d}${base}.qnt" ] || [ -f "${d}${base}_adversarial.qnt" ]; then \
        just --justfile "{{ justfile() }}" verify-quint-spec "$feat"; \
        specs=$((specs + 1)); \
      fi; \
    done; \
    for f in dev/proofs/quint/transactional-plan-rollback/*.qnt; do \
      [ -f "$f" ] || continue; \
      bn=$(basename "$f"); \
      case "$bn" in transactional_plan_rollback*.qnt) continue ;; esac; \
      if grep -qE '^[[:space:]]*run[[:space:]]+' "$f"; then \
        just --justfile "{{ justfile() }}" verify-quint-spec "$f"; \
        standalone=$((standalone + 1)); \
      fi; \
    done; \
    echo "QUINT_VERIFY_ALL_OK (specs=${specs} standalone=${standalone})"

# Full CI gate: typecheck ALL standalone zero-import Lean 4 proof suites (-DwarningAsError=true).
[group('proofs')]
verify-lean:
    @set -euo pipefail; \
    count=0; \
    for f in dev/proofs/lean/*.lean; do \
      [ -f "$f" ] || continue; \
      grep -q '^import ' "$f" && continue; \
      just --justfile "{{ justfile() }}" verify-lean-suite "$(basename "$f" .lean)"; \
      count=$((count + 1)); \
    done; \
    echo "LEAN_VERIFY_ALL_OK (suites=${count} warning_as_error=true)"

# Full CI gate: run ALL CBMC bit-accurate C11 & weak-memory PSO harnesses + negative mutants.
[group('proofs')]
verify-cbmc:
    @set -euo pipefail; \
    if ! command -v cbmc >/dev/null 2>&1; then \
      echo "CBMC_SKIPPED (cbmc binary not installed on host)"; exit 0; \
    fi; \
    harnesses=0; \
    for h in dev/proofs/cbmc/*/harness.c; do \
      [ -f "$h" ] || continue; \
      just --justfile "{{ justfile() }}" verify-cbmc-harness "$(basename "$(dirname "$h")")"; \
      harnesses=$((harnesses + 1)); \
    done; \
    echo "CBMC_VERIFY_ALL_OK (harnesses=${harnesses})"

# Full CI gate: complete Quint + Lean 4 + CBMC verification (GitHub Actions / release gate).
# For local iteration, prefer `just verify-formal-changed` or `just verify-formal-scope`.
[group('proofs')]
verify-formal: verify-quint verify-lean verify-cbmc
