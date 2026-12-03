# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

# Declarative True-SMP & Scope-Driven Formal Verification Framework powered by
# `tao3k/agentic-ai-lab/modules/funflow/durable-dag` (`dev/verify-formal-funflow.ss`):
#   1. Atomic single-unit verifiers (parallel across mutants/sims + watchdog + CAS):
#        just verify-quint-spec <feature|path.qnt>
#        just verify-lean-suite <Suite|path.lean>
#        just verify-cbmc-harness <harness|path/harness.c>
#   2. Scoped developer gates (auto-select touched proofs & C11 CBMC dependents):
#        just verify-formal-changed [base=HEAD]
#        just verify-formal-scope <targets...>
#        just list-formal
#   3. Full auto-discovered CI gates (FunFlow DAG + True-SMP -:pN + per-node watchdog):
#        just verify-quint | just verify-lean | just verify-cbmc | just verify-formal
#      Pass `--no-cache`, `--filter SUBSTR`, `--timeout S`, or `--workers N`.

formal_workers := env_var_or_default("KONTINUUM_FORMAL_WORKERS", GERBIL_BUILD_CORES)
quint_sim_steps := env_var_or_default("KONTINUUM_QUINT_STEPS", "25")
quint_sim_samples := env_var_or_default("KONTINUUM_QUINT_SAMPLES", "2000")

[private]
run-formal-funflow scope *args:
    @set -euo pipefail; \
    if [ -n "{{ smp_gerbil_bin }}" ] && [ -x "{{ smp_gerbil_bin }}/gxi" ] && [ -f "{{ smp_gerbil_path }}/lib/tao3k/agentic-ai-lab/modules/funflow/durable-dag.ssi" ]; then \
      GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" \
        DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib" \
        GERBIL_LOADPATH="{{ smp_gerbil_path }}/lib:{{ smp_lib_dir }}:{{ justfile_directory() }}" \
        KONTINUUM_QUINT_STEPS="{{ quint_sim_steps }}" KONTINUUM_QUINT_SAMPLES="{{ quint_sim_samples }}" \
        "{{ smp_gerbil_bin }}/gxi" "-:p{{ formal_workers }},max-heap={{ gerbil_max_heap }}" \
        dev/verify-formal-funflow.ss --scope "{{ scope }}" --workers "{{ formal_workers }}" {{ args }}; \
    else \
      GERBIL_PATH="{{ gerbil_path }}" GERBIL_LOADPATH="{{ kontinuum_loadpath }}" \
        KONTINUUM_QUINT_STEPS="{{ quint_sim_steps }}" KONTINUUM_QUINT_SAMPLES="{{ quint_sim_samples }}" \
        gxi {{ gerbil_runtime_opts }} \
        dev/verify-formal-funflow.ss --scope "{{ scope }}" --workers "{{ formal_workers }}" {{ args }}; \
    fi

# List all auto-discovered FunFlow formal nodes (Quint, Lean 4, CBMC) and CAS status.
[group('proofs')]
list-formal *args: (run-formal-funflow "all" "--list" args)

# Atomic: verify a single Quint feature directory or standalone .qnt file via FunFlow + SMP.
[group('proofs')]
verify-quint-spec spec *args:
    @set -euo pipefail; \
    raw="{{ spec }}"; raw="${raw%/}"; \
    stem=$(basename "$raw" .qnt); \
    stem="${stem%_adversarial}"; \
    just --justfile "{{ justfile() }}" run-formal-funflow quint --filter "/${stem}" {{ args }}; \
    echo "QUINT_SPEC_OK (spec=${stem})"

# Atomic: typecheck a single standalone zero-import Lean 4 suite via FunFlow + SMP.
[group('proofs')]
verify-lean-suite suite *args:
    @set -euo pipefail; \
    raw="{{ suite }}"; stem=$(basename "$raw" .lean); \
    just --justfile "{{ justfile() }}" run-formal-funflow lean --filter "lean/${stem}" {{ args }}; \
    echo "LEAN_SUITE_OK (suite=${stem} warning_as_error=true)"

# Atomic: run a single CBMC C11 harness (baseline + all negative mutants in parallel) via FunFlow + SMP.
[group('proofs')]
verify-cbmc-harness harness *args:
    @set -euo pipefail; \
    raw="{{ harness }}"; raw="${raw%/}"; \
    if [ "$(basename "$raw")" = "harness.c" ]; then raw=$(dirname "$raw"); fi; \
    name=$(basename "$raw"); \
    just --justfile "{{ justfile() }}" run-formal-funflow cbmc --filter "cbmc/${name}/" {{ args }}; \
    echo "CBMC_HARNESS_OK (harness=${name})"

# Atomic: verify a declarative Interface-Mounted FunFlow Proof Unit (Quint + Lean + CBMC together) via SMP + CAS.
[group('proofs')]
verify-formal-unit unit *args:
    @set -euo pipefail; \
    just --justfile "{{ justfile() }}" run-formal-funflow all --unit "{{ unit }}" {{ args }}; \
    echo "FORMAL_UNIT_OK (unit={{ unit }})"

# Scoped: verify an explicit list of Quint specs, Lean 4 suites, and/or CBMC harnesses in parallel.
[group('proofs')]
verify-formal-scope +targets:
    @set -euo pipefail; \
    q_count=0; l_count=0; c_count=0; jobs_list=""; \
    for raw in {{ targets }}; do \
      t="${raw%/}"; matched=0; \
      if [ -f "$t" ]; then \
        case "$t" in \
          *.qnt) jobs_list="${jobs_list}verify-quint-spec:${t}"$'\n'; q_count=$((q_count + 1)); matched=1 ;; \
          *.lean) jobs_list="${jobs_list}verify-lean-suite:${t}"$'\n'; l_count=$((l_count + 1)); matched=1 ;; \
          */harness.c) jobs_list="${jobs_list}verify-cbmc-harness:${t}"$'\n'; c_count=$((c_count + 1)); matched=1 ;; \
        esac; \
      else \
        if [ -d "dev/proofs/quint/${t}" ] || ( [ -d "$t" ] && [[ "$t" == dev/proofs/quint/* ]] ); then \
          jobs_list="${jobs_list}verify-quint-spec:${t}"$'\n'; q_count=$((q_count + 1)); matched=1; \
        fi; \
        if [ -f "dev/proofs/lean/${t}.lean" ] || [ -f "dev/proofs/lean/${t}" ]; then \
          jobs_list="${jobs_list}verify-lean-suite:${t}"$'\n'; l_count=$((l_count + 1)); matched=1; \
        fi; \
        if [ -f "dev/proofs/cbmc/${t}/harness.c" ] || [ -f "${t}/harness.c" ]; then \
          jobs_list="${jobs_list}verify-cbmc-harness:${t}"$'\n'; c_count=$((c_count + 1)); matched=1; \
        fi; \
      fi; \
      if [ "$matched" -eq 0 ]; then \
        echo "ERROR: Formal target not found across Quint/Lean/CBMC: ${raw} (run 'just list-formal')" >&2; exit 1; \
      fi; \
    done; \
    tmpd=$(mktemp -d /tmp/kont-formal-scope-XXXXXX); trap 'rm -rf "$tmpd"' EXIT; \
    printf '%s' "$jobs_list" | sed '/^$/d' | xargs -P "{{ formal_workers }}" -n 1 bash -c ' \
      set -uo pipefail; item="$1"; recipe="${item%%:*}"; target="${item#*:}"; \
      safe=$(echo "${recipe}_${target}" | tr "/ ." "___"); out="'"$tmpd"'/${safe}.log"; \
      just --justfile "{{ justfile() }}" "$recipe" "$target" >"$out" 2>&1; rc=$?; \
      cat "$out"; exit "$rc"' _; \
    echo "FORMAL_SCOPE_OK (quint=${q_count} lean=${l_count} cbmc=${c_count})"

# Scoped (local dev): auto-detect and verify ONLY formal specs/proofs touched since `base` (parallel).
[group('proofs')]
verify-formal-changed base="HEAD":
    @set -euo pipefail; \
    changed=$( { git diff --name-only "{{ base }}" 2>/dev/null || true; git diff --cached --name-only 2>/dev/null || true; git ls-files --others --exclude-standard 2>/dev/null || true; } | sed '/^$/d' | sort -u ); \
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
        dev/proofs/quint/*/*|t/yanxu/Proofs.Quint/*/*) \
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
            if grep -qE "#include[[:space:]]+\"([^\"]*/)?${bn}\"" "$h"; then c_list="${c_list}"$'\n'"$(basename "$(dirname "$h")")"; fi; \
          done ;; \
      esac; \
    done <<< "$changed"; \
    q_uniq=$(printf '%s\n' "$q_list" | sed '/^$/d' | sort -u); \
    l_uniq=$(printf '%s\n' "$l_list" | sed '/^$/d' | sort -u); \
    c_uniq=$(printf '%s\n' "$c_list" | sed '/^$/d' | sort -u); \
    if [ -z "$q_uniq" ] && [ -z "$l_uniq" ] && [ -z "$c_uniq" ]; then \
      echo "FORMAL_CHANGED_NONE (base={{ base }}; no touched Quint/Lean/CBMC targets)"; exit 0; \
    fi; \
    jobs_list=""; q_count=0; l_count=0; c_count=0; \
    while IFS= read -r q; do [ -n "$q" ] || continue; jobs_list="${jobs_list}verify-quint-spec:${q}"$'\n'; q_count=$((q_count + 1)); done <<< "$q_uniq"; \
    while IFS= read -r l; do [ -n "$l" ] || continue; jobs_list="${jobs_list}verify-lean-suite:${l}"$'\n'; l_count=$((l_count + 1)); done <<< "$l_uniq"; \
    while IFS= read -r c; do [ -n "$c" ] || continue; jobs_list="${jobs_list}verify-cbmc-harness:${c}"$'\n'; c_count=$((c_count + 1)); done <<< "$c_uniq"; \
    tmpd=$(mktemp -d /tmp/kont-formal-changed-XXXXXX); trap 'rm -rf "$tmpd"' EXIT; \
    printf '%s' "$jobs_list" | sed '/^$/d' | xargs -P "{{ formal_workers }}" -n 1 bash -c ' \
      set -uo pipefail; item="$1"; recipe="${item%%:*}"; target="${item#*:}"; \
      safe=$(echo "${recipe}_${target}" | tr "/ ." "___"); out="'"$tmpd"'/${safe}.log"; \
      just --justfile "{{ justfile() }}" "$recipe" "$target" >"$out" 2>&1; rc=$?; \
      cat "$out"; exit "$rc"' _; \
    echo "FORMAL_CHANGED_OK (base={{ base }} quint=${q_count} lean=${l_count} cbmc=${c_count})"

# Full CI gate: verify ALL Quint models + adversarial mutant suites via FunFlow + SMP.
[group('proofs')]
verify-quint *args: (run-formal-funflow "quint" args)

# Full CI gate: verify ALL standalone zero-import Lean 4 proof suites via FunFlow + SMP.
[group('proofs')]
verify-lean *args: (run-formal-funflow "lean" args)

# Full CI gate: verify ALL CBMC bit-accurate C11 & PSO harnesses + negative mutants via FunFlow + SMP.
[group('proofs')]
verify-cbmc *args: (run-formal-funflow "cbmc" args)

# Full CI gate: complete declarative FunFlow + True-SMP formal verification gate (Quint + Lean 4 + CBMC).
[group('proofs')]
verify-formal *args: (run-formal-funflow "all" args)
