# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

# Unified Formal Verification Facade powered by `LeanPoo.Verification` (`leanpoo-verify`):
# - Lean 4 parallel dependency-DAG verifier + per-import `.olean`/receipt cache
#   + `ProcessGuard` (`LeanPoo.Verification.LeanDag`)
# - Quint feature adapter (`LeanPoo.Quint`): direct `.qnt` + POO-projected verifier
# - Anti-confirmation-bias differential conformance + receipt bridge (`LeanPoo.Verification.Conformance`)
# - Whole-repo import-graph discovery & isolated overlay production-code mutation
#   verification (`LeanPoo.Verification.Discovery` + `SourceMutation`)
# - Whole-repo formal coverage audit (`verify-formal-audit`)
# - FunFlow CBMC C11 harness verifier (`dev/verify-formal-funflow.ss`)

formal_workers := env_var_or_default("KONTINUUM_FORMAL_WORKERS", GERBIL_BUILD_CORES)
quint_sim_steps := env_var_or_default("KONTINUUM_QUINT_STEPS", "25")
quint_sim_samples := env_var_or_default("KONTINUUM_QUINT_SAMPLES", "2000")
lean_poo_dir := env_var_or_default("KONTINUUM_LEAN_POO_DIR", "../lean-poo")

[private]
_formal scope *args:
    @KONTINUUM_QUINT_STEPS="{{ quint_sim_steps }}" KONTINUUM_QUINT_SAMPLES="{{ quint_sim_samples }}" \
      {{ run_env }} gerbil env gxi "-:p{{ formal_workers }},max-heap={{ gerbil_max_heap }}" \
      dev/verify-formal-funflow.ss --scope "{{ scope }}" --workers "{{ formal_workers }}" {{ args }}

[group('proofs')]
list-formal *args: (_formal "all" "--list" args)

[group('proofs')]
verify-quint *args:
    @lp="{{ lean_poo_dir }}"; \
    if [ -d "$lp/.lake/build/lib/lean" ]; then \
      just --justfile "{{ justfile() }}" verify-quint-all {{ args }}; \
    else \
      just --justfile "{{ justfile() }}" _formal quint {{ args }}; \
    fi

# Verify ALL locally verifiable `.lean` proofs (root + all subdirs, standalone +
# `LeanPoo`-importing + `QuintProjection` + local dependency DAGs) via
# `LeanPoo.Quint.LeanDag` (`-DwarningAsError=true`, `ProcessGuard`, per-import cache).
[group('proofs')]
verify-lean *args:
    @set -euo pipefail; \
    root="{{ justfile_directory() }}"; lp="{{ lean_poo_dir }}"; \
    if [ -x "$lp/.lake/build/bin/leanpoo-verify" ] && [ -d "$lp/.lake/build/lib/lean" ]; then \
      "$lp/.lake/build/bin/leanpoo-verify" \
        --lean-scan "$root/dev/proofs/lean" \
        --lean-path "$lp/.lake/build/lib/lean" \
        --olean-dir "$root/.cache/lean-olean" \
        --cache-dir "$root/.cache/lean-verify" \
        --workers "{{ formal_workers }}" --quiet {{ args }}; \
      echo "KONTINUUM_LEAN_ALL_VERIFY_OK"; \
    else \
      just --justfile "{{ justfile() }}" _formal lean {{ args }}; \
    fi

[group('proofs')]
verify-cbmc *args: (_formal "cbmc" args)

[group('proofs')]
verify-formal *args:
    @lp="{{ lean_poo_dir }}"; \
    if [ -x "$lp/.lake/build/bin/leanpoo-verify" ] && [ -d "$lp/.lake/build/lib/lean" ]; then \
      just --justfile "{{ justfile() }}" verify-lean {{ args }}; \
      just --justfile "{{ justfile() }}" verify-quint-all; \
      just --justfile "{{ justfile() }}" verify-cbmc {{ args }}; \
      just --justfile "{{ justfile() }}" verify-formal-audit; \
    else \
      just --justfile "{{ justfile() }}" _formal all {{ args }}; \
    fi

# Whole-repo zero-silent-drop formal coverage audit (all `.qnt` + all `.lean`).
[group('proofs')]
verify-formal-audit:
    @set -euo pipefail; \
    root="{{ justfile_directory() }}"; lp="{{ lean_poo_dir }}"; \
    if [ ! -x "$lp/.lake/build/bin/leanpoo-verify" ]; then \
      echo "ERROR: Set KONTINUUM_LEAN_POO_DIR to a built tao3k/lean-poo checkout (missing leanpoo-verify)" >&2; exit 1; \
    fi; \
    "$lp/.lake/build/bin/leanpoo-verify" --audit \
      --root "$root" \
      --scan dev/proofs/quint \
      --lean-scan dev/proofs/lean \
      --lean-path "$lp/.lake/build/lib/lean"

# Anti-confirmation-bias code-bound empirical refutation suite:
# replays randomized Quint ITF traces directly against REAL production Scheme code
# AND verifies active non-vacuity fault-injection kills under `ProcessGuard` + cache.
[group('proofs')]
verify-conformance *args:
    @set -euo pipefail; \
    root="{{ justfile_directory() }}"; lp="{{ lean_poo_dir }}"; \
    if [ ! -x "$lp/.lake/build/bin/leanpoo-verify" ]; then \
      echo "ERROR: Set KONTINUUM_LEAN_POO_DIR to a built tao3k/lean-poo checkout (missing leanpoo-verify)" >&2; exit 1; \
    fi; \
    GERBIL_PATH="{{ GERBIL_PATH }}" \
    GERBIL_LOADPATH="{{ GERBIL_PATH }}/lib:{{ GERBIL_PATH }}/smp-home/lib" \
    "$lp/.lake/build/bin/leanpoo-verify" --refute-suite \
      "$root/t/conformance/refutation-suite.json" \
      --root "$root" \
      --cache-dir "$root/.cache/refutation-receipts" \
      --emit-receipts dev/proofs/lean/LiveRefutationReceipts.lean \
      --receipt-namespace Kontinuum.LiveRefutationReceipts \
      --spdx \
      --audit-lean dev/proofs/lean/LiveRefutationReceipts.lean \
      --audit-proof-dir dev/proofs/lean \
      --exclude-proof dev/proofs/lean/CodeBoundEmpiricalProtocols.lean \
      --require-theorem-witness \
      --source-mutation-cache-dir "$root/.cache/suite-source-mutations" \
      --strict-source-mutations \
      --workers "{{ formal_workers }}" {{ args }}; \
    echo "KONTINUUM_CONFORMANCE_OK"

# Whole-repo automatic `(production .ss <-> existing native gxtest)` discovery
# via `LeanPoo.Verification.Discovery` (zero manual target registration).
[group('proofs')]
verify-repo-discovery *args:
    @set -euo pipefail; \
    root="{{ justfile_directory() }}"; lp="{{ lean_poo_dir }}"; \
    if [ ! -x "$lp/.lake/build/bin/leanpoo-verify" ]; then \
      echo "ERROR: Set KONTINUUM_LEAN_POO_DIR to a built tao3k/lean-poo checkout (missing leanpoo-verify)" >&2; exit 1; \
    fi; \
    "$lp/.lake/build/bin/leanpoo-verify" --verify-mutations \
      --root "$root" \
      --pkg-prefix tao3k/kontinuum \
      --test-dir t/yanxu \
      --test-dir t/integration \
      --test-dir t/conformance \
      --list {{ args }}

# Real production-code isolated-overlay mutation verification directly against
# existing native `gxtest` suites via `LeanPoo.Verification.Discovery` + `SourceMutation`.
[group('proofs')]
verify-mutations *args:
    @set -euo pipefail; \
    root="{{ justfile_directory() }}"; lp="{{ lean_poo_dir }}"; \
    if [ ! -x "$lp/.lake/build/bin/leanpoo-verify" ]; then \
      echo "ERROR: Set KONTINUUM_LEAN_POO_DIR to a built tao3k/lean-poo checkout (missing leanpoo-verify)" >&2; exit 1; \
    fi; \
    GERBIL_PATH="{{ GERBIL_PATH }}" \
    GERBIL_LOADPATH="{{ GERBIL_PATH }}/lib:{{ GERBIL_PATH }}/smp-home/lib" \
    gerbil env "$lp/.lake/build/bin/leanpoo-verify" --verify-mutations \
      --root "$root" \
      --pkg-prefix tao3k/kontinuum \
      --test-dir t/conformance \
      --test-dir t/yanxu \
      --cache-dir "$root/.cache/source-mutations" \
      --workers "{{ formal_workers }}" {{ args }}

[group('proofs')]
verify-quint-spec spec *args:
    @set -euo pipefail; \
    root="{{ justfile_directory() }}"; lp="{{ lean_poo_dir }}"; \
    pol="$root/dev/proofs/quint/quint-policy.json"; \
    t="{{ trim_end_match(spec, '/') }}"; \
    s=$(basename "$t" .qnt); s="${s%_adversarial}"; \
    if [ -x "$lp/.lake/build/bin/leanpoo-verify" ]; then \
      if [ -f "$t" ]; then \
        "$lp/.lake/build/bin/leanpoo-verify" --quint-policy --policy "$pol" \
          --file "$t" --workers "{{ formal_workers }}" --root "$root" {{ args }}; \
      elif [ -f "dev/proofs/quint/$t" ]; then \
        "$lp/.lake/build/bin/leanpoo-verify" --quint-policy --policy "$pol" \
          --file "dev/proofs/quint/$t" --workers "{{ formal_workers }}" --root "$root" {{ args }}; \
      elif [ -d "$t" ]; then \
        "$lp/.lake/build/bin/leanpoo-verify" --quint-policy --policy "$pol" \
          --scan "$t" --workers "{{ formal_workers }}" --root "$root" {{ args }}; \
      elif [ -d "dev/proofs/quint/$t" ]; then \
        "$lp/.lake/build/bin/leanpoo-verify" --quint-policy --policy "$pol" \
          --scan "dev/proofs/quint/$t" --workers "{{ formal_workers }}" --root "$root" {{ args }}; \
      else \
        "$lp/.lake/build/bin/leanpoo-verify" --quint-policy --policy "$pol" \
          --only "$s" --workers "{{ formal_workers }}" --root "$root" {{ args }}; \
      fi && echo "QUINT_SPEC_OK (spec=${s})"; \
    else \
      just --justfile "{{ justfile() }}" _formal quint --filter "/${s}" {{ args }} && echo "QUINT_SPEC_OK (spec=${s})"; \
    fi

[group('proofs')]
verify-lean-suite suite *args:
    @set -euo pipefail; \
    root="{{ justfile_directory() }}"; lp="{{ lean_poo_dir }}"; \
    t="{{ trim_end_match(suite, '/') }}"; \
    s=$(basename "$t" .lean); \
    if [ -x "$lp/.lake/build/bin/leanpoo-verify" ] && [ -d "$lp/.lake/build/lib/lean" ]; then \
      if [ -f "$t" ]; then \
        "$lp/.lake/build/bin/leanpoo-verify" --lean-scan "$root/dev/proofs/lean" \
          --lean-file "${t#dev/proofs/lean/}" --lean-path "$lp/.lake/build/lib/lean" \
          --olean-dir "$root/.cache/lean-olean" --cache-dir "$root/.cache/lean-verify" \
          --workers "{{ formal_workers }}" {{ args }}; \
      elif [ -f "dev/proofs/lean/$t" ]; then \
        "$lp/.lake/build/bin/leanpoo-verify" --lean-scan "$root/dev/proofs/lean" \
          --lean-file "$t" --lean-path "$lp/.lake/build/lib/lean" \
          --olean-dir "$root/.cache/lean-olean" --cache-dir "$root/.cache/lean-verify" \
          --workers "{{ formal_workers }}" {{ args }}; \
      else \
        "$lp/.lake/build/bin/leanpoo-verify" --lean-scan "$root/dev/proofs/lean" \
          --lean-only "$s" --lean-path "$lp/.lake/build/lib/lean" \
          --olean-dir "$root/.cache/lean-olean" --cache-dir "$root/.cache/lean-verify" \
          --workers "{{ formal_workers }}" {{ args }}; \
      fi; \
    else \
      just --justfile "{{ justfile() }}" _formal lean --filter "lean/${s}" {{ args }}; \
    fi && echo "LEAN_SUITE_OK (suite=${s} warning_as_error=true)"

[group('proofs')]
verify-cbmc-harness harness *args:
    @r="{{ trim_end_match(harness, '/') }}"; [ "$(basename "$r")" = "harness.c" ] && r=$(dirname "$r"); n=$(basename "$r"); \
    just --justfile "{{ justfile() }}" _formal cbmc --filter "cbmc/${n}/" {{ args }} && echo "CBMC_HARNESS_OK (harness=${n})"

[group('proofs')]
verify-formal-unit unit *args:
    @set -euo pipefail; \
    lp="{{ lean_poo_dir }}"; \
    if [ -d "$lp/.lake/build/lib/lean" ] && [ -d "dev/proofs/quint/{{ unit }}" ] && [[ " {{ args }} " != *" --list "* ]]; then \
      just --justfile "{{ justfile() }}" verify-quint-dir "dev/proofs/quint/{{ unit }}"; \
      just --justfile "{{ justfile() }}" _formal non-quint --unit "{{ unit }}" {{ args }}; \
    else \
      just --justfile "{{ justfile() }}" _formal all --unit "{{ unit }}" {{ args }}; \
    fi; \
    echo "FORMAL_UNIT_OK (unit={{ unit }})"

[group('proofs')]
verify-formal-scope +targets:
    @set -euo pipefail; \
    printf '%s\n' {{ targets }} | xargs -P "{{ formal_workers }}" -n 1 bash -c ' \
      set -euo pipefail; t="${1%/}"; \
      if [[ "$t" == *.qnt ]] || [ -d "dev/proofs/quint/$t" ]; then just --justfile "{{ justfile() }}" verify-quint-spec "$t"; \
      elif [[ "$t" == *.lean ]] || [ -f "dev/proofs/lean/$t.lean" ] || [ -f "dev/proofs/lean/$t" ]; then just --justfile "{{ justfile() }}" verify-lean-suite "$t"; \
      elif [[ "$t" == */harness.c ]] || [ -f "dev/proofs/cbmc/$t/harness.c" ] || [ -f "$t/harness.c" ]; then just --justfile "{{ justfile() }}" verify-cbmc-harness "$t"; \
      else echo "ERROR: Formal target not found: $1" >&2; exit 1; fi' _

[group('proofs')]
verify-formal-changed base="HEAD":
    @set -euo pipefail; \
    root="{{ justfile_directory() }}"; lp="{{ lean_poo_dir }}"; \
    changed=$( { git diff --name-only "{{ base }}" 2>/dev/null || true; git diff --cached --name-only 2>/dev/null || true; git ls-files --others --exclude-standard 2>/dev/null || true; } | sort -u ); \
    q_targets=""; l_files=(); c_targets=""; has_lp_quint=0; \
    while IFS= read -r f; do [ -n "$f" ] || continue; case "$f" in \
      dev/proofs/quint/*.qnt) [ -f "$f" ] && q_targets="$q_targets $f" ;; \
      dev/proofs/quint/*/*) feat=$(echo "$f" | cut -d/ -f4); [ -d "dev/proofs/quint/$feat" ] && q_targets="$q_targets $feat" ;; \
      dev/proofs/lean/QuintProjection/*.lean) [ -f "$f" ] && has_lp_quint=1 && l_files+=("$f") ;; \
      dev/proofs/lean/*.lean|dev/proofs/lean/*/*.lean) [ -f "$f" ] && l_files+=("$f") ;; \
      dev/proofs/cbmc/*/*) hc=$(echo "$f" | cut -d/ -f4); [ -f "dev/proofs/cbmc/$hc/harness.c" ] && c_targets="$c_targets $hc" ;; \
    esac; done <<< "$changed"; \
    ran=0; \
    if [ "${#l_files[@]}" -gt 0 ]; then \
      ran=1; \
      if [ -x "$lp/.lake/build/bin/leanpoo-verify" ] && [ -d "$lp/.lake/build/lib/lean" ]; then \
        l_args=(); for lf in "${l_files[@]}"; do l_args+=(--lean-file "${lf#dev/proofs/lean/}"); done; \
        "$lp/.lake/build/bin/leanpoo-verify" --lean-scan "$root/dev/proofs/lean" \
          "${l_args[@]}" --lean-path "$lp/.lake/build/lib/lean" \
          --olean-dir "$root/.cache/lean-olean" --cache-dir "$root/.cache/lean-verify" \
          --workers "{{ formal_workers }}"; \
      else \
        for lf in "${l_files[@]}"; do just --justfile "{{ justfile() }}" verify-lean-suite "$lf"; done; \
      fi; \
    fi; \
    if [ "$has_lp_quint" = "1" ] && [ -d "$lp/.lake/build/lib/lean" ]; then \
      ran=1; \
      just --justfile "{{ justfile() }}" verify-leanpoo-quint --quiet; \
    fi; \
    targets=$(printf '%s\n' $q_targets $c_targets | sort -u | tr '\n' ' '); \
    if [ -n "${targets// /}" ]; then \
      ran=1; \
      just --justfile "{{ justfile() }}" verify-formal-scope $targets; \
    fi; \
    [ "$ran" = "1" ] || echo "FORMAL_CHANGED_NONE (base={{ base }})"

[group('proofs')]
paper id="":
    @KONTINUUM_PAPER={{ quote(id) }} {{ run_env }} gerbil env gxi -e '(import :clan/poo/object "./init.ss") (display ((.get (.get Dev paper) report) (getenv "KONTINUUM_PAPER")))'

[group('proofs')]
verify-docs *dirs:
    @{{ run_env }} GERBIL_LOADPATH="{{ GERBIL_PATH }}/smp-lib:{{ GERBIL_PATH }}/smp-home/lib:{{ GERBIL_PATH }}/lib" \
      gerbil env gxi "-:p{{ formal_workers }},max-heap={{ gerbil_max_heap }}" dev/verify-docs-funflow.ss \
      --workers "{{ formal_workers }}" --gxi "$(command -v gxi)" \
      --gerbil-path "{{ GERBIL_PATH }}" \
      --gerbil-loadpath "{{ GERBIL_PATH }}/smp-lib:{{ GERBIL_PATH }}/smp-home/lib:{{ GERBIL_PATH }}/lib" {{ dirs }}

[group('proofs')]
plan-docs-settlement *args:
    @{{ run_env }} GERBIL_LOADPATH="{{ GERBIL_PATH }}/smp-lib:{{ GERBIL_PATH }}/smp-home/lib:{{ GERBIL_PATH }}/lib" \
      gerbil env gxi "-:p{{ formal_workers }},max-heap={{ gerbil_max_heap }}" dev/docs-settlement-plan.ss {{ args }}

[group('proofs')]
verify-shannon-adversarial:
    @python3 "{{ justfile_directory() }}/dev/proofs/quint/verify_shannon_boundary_adversarial.py"

[group('proofs')]
verify-openapi-contract-gate:
    @python3 "{{ justfile_directory() }}/dev/verify_openapi_contract_gate.py"

# Build `QuintProjection` `.olean`s via `LeanPoo.Quint.LeanDag` (per-import cached,
# `-DwarningAsError=true`, `ProcessGuard`, automatic toolchain resolution).
[private]
_build-leanpoo-quint-oleans:
    @set -euo pipefail; \
    root="{{ justfile_directory() }}"; lp="{{ lean_poo_dir }}"; \
    if [ ! -x "$lp/.lake/build/bin/leanpoo-verify" ] || [ ! -d "$lp/.lake/build/lib/lean" ]; then \
      echo "ERROR: Set KONTINUUM_LEAN_POO_DIR to a built tao3k/lean-poo checkout (missing $lp/.lake/build/bin/leanpoo-verify)" >&2; exit 1; \
    fi; \
    "$lp/.lake/build/bin/leanpoo-verify" \
      --lean-scan "$root/dev/proofs/lean" \
      --lean-subdir QuintProjection \
      --lean-path "$lp/.lake/build/lib/lean" \
      --olean-dir "$root/.cache/lean-olean" \
      --cache-dir "$root/.cache/lean-verify" \
      --workers "{{ formal_workers }}" --quiet

# Build Kontinuum's `LeanPoo.Quint` POO single-source-of-truth specs (`-DwarningAsError=true`)
# and deterministically emit changed `.qnt` files (mtime-preserving, supports `--only <substr>`).
[group('proofs')]
emit-leanpoo-quint *args: _build-leanpoo-quint-oleans
    @set -euo pipefail; \
    root="{{ justfile_directory() }}"; lp="{{ lean_poo_dir }}"; olean="$root/.cache/lean-olean"; \
    (cd "$lp" && lake env env LEAN_PATH="$lp/.lake/build/lib/lean:$olean" \
      lean --run "$root/dev/proofs/lean/QuintProjection/Main.lean" --emit "$root" {{ args }})

# Verify all `LeanPoo.Quint` POO specs compile warning-free, checked-in `.qnt` files
# have 0-byte drift (`--check`), and pass parallel content-addressed cached Quint
# verification via `LeanPoo.Quint.Policy` (`dev/proofs/quint/quint-policy.json`).
[group('proofs')]
verify-leanpoo-quint *args: _build-leanpoo-quint-oleans
    @set -euo pipefail; \
    root="{{ justfile_directory() }}"; lp="{{ lean_poo_dir }}"; olean="$root/.cache/lean-olean"; \
    (cd "$lp" && lake env env LEAN_PATH="$lp/.lake/build/lib/lean:$olean" \
      lean --run "$root/dev/proofs/lean/QuintProjection/Main.lean" --check "$root"); \
    (cd "$lp" && lake env env LEAN_PATH="$lp/.lake/build/lib/lean:$olean" \
      lean --run "$root/dev/proofs/lean/QuintProjection/Main.lean" \
      --quint-policy --policy "$root/dev/proofs/quint/quint-policy.json" \
      --workers "{{ formal_workers }}" --root "$root" {{ args }}); \
    echo "KONTINUUM_LEANPOO_QUINT_VERIFY_ALL_OK"

# Verify EVERY `.qnt` specification in `dev/proofs/quint/` via the strict
# JSON-POO Quint Policy Engine (`LeanPoo.Quint.Policy` + external-import
# `loadQuintFileResolved` + C4 `$sealed`/`$min`/`$max` contracts + cache).
[group('proofs')]
verify-quint-all *args: _build-leanpoo-quint-oleans
    @set -euo pipefail; \
    root="{{ justfile_directory() }}"; lp="{{ lean_poo_dir }}"; olean="$root/.cache/lean-olean"; \
    (cd "$lp" && lake env env LEAN_PATH="$lp/.lake/build/lib/lean:$olean" \
      lean --run "$root/dev/proofs/lean/QuintProjection/Main.lean" --check "$root"); \
    "$lp/.lake/build/bin/leanpoo-verify" --quint-policy \
      --policy "$root/dev/proofs/quint/quint-policy.json" \
      --quiet --workers "{{ formal_workers }}" --root "$root" {{ args }}; \
    echo "KONTINUUM_QUINT_ALL_VERIFY_OK"

# Run declarative Quint Policy verification with custom profile or agent overlay
# (e.g., `just verify-quint-policy --overlay dev/proofs/quint/overlays/agent-hunt-deep.json`).
[group('proofs')]
verify-quint-policy *args:
    @set -euo pipefail; \
    root="{{ justfile_directory() }}"; lp="{{ lean_poo_dir }}"; \
    "$lp/.lake/build/bin/leanpoo-verify" --quint-policy \
      --policy "$root/dev/proofs/quint/quint-policy.json" \
      --workers "{{ formal_workers }}" --root "$root" {{ args }}

# Verify all `.qnt` files under a specific directory via `LeanPoo.Quint.Policy`.
[group('proofs')]
verify-quint-dir dir *args:
    @set -euo pipefail; \
    root="{{ justfile_directory() }}"; lp="{{ lean_poo_dir }}"; \
    "$lp/.lake/build/bin/leanpoo-verify" --quint-policy \
      --policy "$root/dev/proofs/quint/quint-policy.json" \
      --scan "{{ dir }}" --workers "{{ formal_workers }}" --root "$root" {{ args }}

# Bounded Apalache SMT model checking + red-team mutant refutation via
# declarative `bmc-apalache.json` JSON-POO overlay.
[group('proofs')]
verify-leanpoo-quint-bmc *args: _build-leanpoo-quint-oleans
    @set -euo pipefail; \
    root="{{ justfile_directory() }}"; lp="{{ lean_poo_dir }}"; olean="$root/.cache/lean-olean"; \
    (cd "$lp" && lake env env LEAN_PATH="$lp/.lake/build/lib/lean:$olean" \
      lean --run "$root/dev/proofs/lean/QuintProjection/Main.lean" --check "$root"); \
    (cd "$lp" && lake env env LEAN_PATH="$lp/.lake/build/lib/lean:$olean" \
      lean --run "$root/dev/proofs/lean/QuintProjection/Main.lean" \
      --quint-policy --policy "$root/dev/proofs/quint/quint-policy.json" \
      --overlay "$root/dev/proofs/quint/overlays/bmc-apalache.json" \
      --root "$root" {{ args }})
