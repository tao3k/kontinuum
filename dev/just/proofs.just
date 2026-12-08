# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

# Unified True-SMP & Scope-Driven Formal Verification powered by FunFlow Durable-DAG
# (`dev/verify-formal-funflow.ss`: parallel workers + watchdog + content-addressed CAS).

formal_workers := env_var_or_default("KONTINUUM_FORMAL_WORKERS", GERBIL_BUILD_CORES)
quint_sim_steps := env_var_or_default("KONTINUUM_QUINT_STEPS", "25")
quint_sim_samples := env_var_or_default("KONTINUUM_QUINT_SAMPLES", "2000")

[private]
run-formal-funflow scope *args:
    @set -euo pipefail; \
    export KONTINUUM_QUINT_STEPS="{{ quint_sim_steps }}" KONTINUUM_QUINT_SAMPLES="{{ quint_sim_samples }}"; \
    if [ -x "{{ smp_gerbil_bin }}/gxi" ] && [ -f "{{ smp_gerbil_path }}/lib/tao3k/agentic-ai-lab/modules/funflow/durable-dag.ssi" ]; then \
      {{ smp_env }} "{{ smp_gerbil_bin }}/gxi" "-:p{{ formal_workers }},max-heap={{ gerbil_max_heap }}" dev/verify-formal-funflow.ss --scope "{{ scope }}" --workers "{{ formal_workers }}" {{ args }}; \
    else \
      {{ std_env }} gxi {{ gerbil_runtime_opts }} dev/verify-formal-funflow.ss --scope "{{ scope }}" --workers "{{ formal_workers }}" {{ args }}; \
    fi

[private]
_dispatch-formal-jobs jobs:
    @tmpd=$(mktemp -d /tmp/kont-formal-XXXXXX); trap 'rm -rf "$tmpd"' EXIT; \
    printf '%s\n' {{ quote(jobs) }} | sed '/^$/d' | xargs -P "{{ formal_workers }}" -n 1 bash -c ' \
      set -uo pipefail; r="${1%%:*}"; t="${1#*:}"; out="'"$tmpd"'/$(echo "${r}_${t}" | tr "/ ." "___").log"; \
      just --justfile "{{ justfile() }}" "$r" "$t" >"$out" 2>&1; rc=$?; cat "$out"; exit "$rc"' _

[group('proofs')]
list-formal *args: (run-formal-funflow "all" "--list" args)

[group('proofs')]
verify-quint-spec spec *args:
    @r="{{ spec }}"; s=$(basename "${r%/}" .qnt); s="${s%_adversarial}"; just --justfile "{{ justfile() }}" run-formal-funflow quint --filter "/${s}" {{ args }} && echo "QUINT_SPEC_OK (spec=${s})"

[group('proofs')]
verify-lean-suite suite *args:
    @s=$(basename "{{ suite }}" .lean); just --justfile "{{ justfile() }}" run-formal-funflow lean --filter "lean/${s}" {{ args }} && echo "LEAN_SUITE_OK (suite=${s} warning_as_error=true)"

[group('proofs')]
verify-cbmc-harness harness *args:
    @r="{{ harness }}"; r="${r%/}"; [ "$(basename "$r")" = "harness.c" ] && r=$(dirname "$r"); n=$(basename "$r"); \
    just --justfile "{{ justfile() }}" run-formal-funflow cbmc --filter "cbmc/${n}/" {{ args }} && echo "CBMC_HARNESS_OK (harness=${n})"

[group('proofs')]
verify-formal-unit unit *args: (run-formal-funflow "all" "--unit" unit args)
    @echo "FORMAL_UNIT_OK (unit={{ unit }})"

[group('proofs')]
verify-formal-scope +targets:
    @set -euo pipefail; jobs=""; q=0; l=0; c=0; \
    for raw in {{ targets }}; do t="${raw%/}"; m=0; \
      if [ -f "$t" ]; then case "$t" in *.qnt) jobs="${jobs}verify-quint-spec:${t}"$'\n'; q=$((q+1)); m=1;; *.lean) jobs="${jobs}verify-lean-suite:${t}"$'\n'; l=$((l+1)); m=1;; */harness.c) jobs="${jobs}verify-cbmc-harness:${t}"$'\n'; c=$((c+1)); m=1;; esac; \
      else [ -d "dev/proofs/quint/$t" ] && { jobs="${jobs}verify-quint-spec:${t}"$'\n'; q=$((q+1)); m=1; }; \
        { [ -f "dev/proofs/lean/$t.lean" ] || [ -f "dev/proofs/lean/$t" ]; } && { jobs="${jobs}verify-lean-suite:${t}"$'\n'; l=$((l+1)); m=1; }; \
        { [ -f "dev/proofs/cbmc/$t/harness.c" ] || [ -f "$t/harness.c" ]; } && { jobs="${jobs}verify-cbmc-harness:${t}"$'\n'; c=$((c+1)); m=1; }; fi; \
      [ "$m" -eq 1 ] || { echo "ERROR: Formal target not found: $raw" >&2; exit 1; }; done; \
    just --justfile "{{ justfile() }}" _dispatch-formal-jobs "$jobs"; \
    echo "FORMAL_SCOPE_OK (quint=$q lean=$l cbmc=$c)"

[group('proofs')]
verify-formal-changed base="HEAD":
    @set -euo pipefail; \
    changed=$( { git diff --name-only "{{ base }}" 2>/dev/null || true; git diff --cached --name-only 2>/dev/null || true; git ls-files --others --exclude-standard 2>/dev/null || true; } | sed '/^$/d' | sort -u ); \
    jobs=""; \
    while IFS= read -r f; do [ -n "$f" ] || continue; case "$f" in \
      dev/proofs/quint/transactional-plan-rollback/*.qnt) bn=$(basename "$f"); case "$bn" in transactional_plan_rollback*.qnt) jobs="${jobs}verify-quint-spec:transactional-plan-rollback"$'\n';; *) [ -f "$f" ] && grep -qE '^[[:space:]]*run[[:space:]]+' "$f" && jobs="${jobs}verify-quint-spec:$f"$'\n';; esac;; \
      dev/proofs/quint/*/*|t/yanxu/Proofs.Quint/*/*) feat=$(echo "$f" | cut -d/ -f4); [ -d "dev/proofs/quint/$feat" ] && jobs="${jobs}verify-quint-spec:$feat"$'\n';; \
      dev/proofs/lean/*.lean) [ -f "$f" ] && ! grep -q '^import ' "$f" && jobs="${jobs}verify-lean-suite:$(basename "$f" .lean)"$'\n';; \
      dev/proofs/cbmc/*/*) hc=$(echo "$f" | cut -d/ -f4); [ -f "dev/proofs/cbmc/$hc/harness.c" ] && jobs="${jobs}verify-cbmc-harness:$hc"$'\n';; \
      csrc/*.c|csrc/*.h|csrc/*/*.c|csrc/*/*.h|csrc/*/*/*.c|csrc/*/*/*.h) bn=$(basename "$f"); for h in dev/proofs/cbmc/*/harness.c; do [ -f "$h" ] && grep -qE "#include[[:space:]]+\"([^\"]*/)?${bn}\"" "$h" && jobs="${jobs}verify-cbmc-harness:$(basename "$(dirname "$h")")"$'\n'; done;; \
    esac; done <<< "$changed"; \
    jobs=$(printf '%s' "$jobs" | sed '/^$/d' | sort -u); \
    [ -n "$jobs" ] || { echo "FORMAL_CHANGED_NONE (base={{ base }})"; exit 0; }; \
    just --justfile "{{ justfile() }}" _dispatch-formal-jobs "$jobs"; \
    echo "FORMAL_CHANGED_OK (base={{ base }})"

[group('proofs')]
verify-quint *args: (run-formal-funflow "quint" args)

[group('proofs')]
verify-lean *args: (run-formal-funflow "lean" args)

[group('proofs')]
verify-cbmc *args: (run-formal-funflow "cbmc" args)

[group('proofs')]
verify-formal *args: (run-formal-funflow "all" args)

[group('proofs')]
paper id="":
    @{{ std_env }} KONTINUUM_PAPER={{ quote(id) }} gxi {{ gerbil_runtime_opts }} -e '(import :clan/poo/object "./init.ss") (display ((.get (.get Dev paper) report) (getenv "KONTINUUM_PAPER")))'

[group('proofs')]
verify-continuation-choice-source:
    @python3 dev/proofs/check_continuation_choice_source.py

[group('proofs')]
verify-engine-optimization-coverage:
    @python3 dev/proofs/check_engine_optimization_coverage.py

[group('proofs')]
verify-27b-weight-paths:
    @just --justfile "{{ justfile() }}" verify-formal-scope ActiveWeightProbe StrictGateUpFusion
    quint typecheck dev/proofs/quint/async-metal-pipeline/weight_window_decisions.qnt && python3 dev/proofs/quint/check_shared_syntax_mutations.py --weight-window
    printf '%s\n' 'ServicePageReserve::WeightProbeDecisions()' 'CaptureReplay::GateUpFusionDecisions()' 'MixedAdmission::ColdWeightBatchDecisions()' 'MixedAdmission::LaterDecodeDecisions()' | xargs -P 4 -I {} sysml -strict -no-record-cache -validate -calc '{}' project.sysml dev/sysml

[group('proofs')]
verify-docs +dirs="docs/templates docs/rfcs docs/designs":
    @set -euo pipefail; docs_gxi="$(command -v gxi)"; \
    if [ -x "{{ smp_gerbil_bin }}/gxi" ] && [ -f "{{ smp_gerbil_path }}/lib/tao3k/agentic-ai-lab/modules/funflow/durable-dag.ssi" ]; then \
      {{ smp_env }} "{{ smp_gerbil_bin }}/gxi" "-:p{{ formal_workers }},max-heap={{ gerbil_max_heap }}" dev/verify-docs-funflow.ss --workers "{{ formal_workers }}" --gxi "$docs_gxi" --gerbil-path "{{ gerbil_path }}" --gerbil-loadpath "{{ kontinuum_loadpath }}" {{ dirs }}; \
    else \
      {{ std_env }} gxi dev/verify-docs-contracts.ss {{ dirs }} && {{ std_env }} gerbil test t/yanxu/Docs/org-contract-adversarial-test.ss; \
    fi
