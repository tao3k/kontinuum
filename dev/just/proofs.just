# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

# Formal verification facade powered by FunFlow Durable-DAG (`dev/verify-formal-funflow.ss`:
# True-SMP parallel workers + watchdog + content-addressed SHA-256 CAS).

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
verify-quint *args: (_formal "quint" args)

[group('proofs')]
verify-lean *args: (_formal "lean" args)

[group('proofs')]
verify-cbmc *args: (_formal "cbmc" args)

[group('proofs')]
verify-formal *args: (_formal "all" args)

[group('proofs')]
verify-quint-spec spec *args:
    @s=$(basename "{{ trim_end_match(spec, '/') }}" .qnt); s="${s%_adversarial}"; \
    just --justfile "{{ justfile() }}" _formal quint --filter "/${s}" {{ args }} && echo "QUINT_SPEC_OK (spec=${s})"

[group('proofs')]
verify-lean-suite suite *args:
    @s=$(basename "{{ suite }}" .lean); \
    just --justfile "{{ justfile() }}" _formal lean --filter "lean/${s}" {{ args }} && echo "LEAN_SUITE_OK (suite=${s} warning_as_error=true)"

[group('proofs')]
verify-cbmc-harness harness *args:
    @r="{{ trim_end_match(harness, '/') }}"; [ "$(basename "$r")" = "harness.c" ] && r=$(dirname "$r"); n=$(basename "$r"); \
    just --justfile "{{ justfile() }}" _formal cbmc --filter "cbmc/${n}/" {{ args }} && echo "CBMC_HARNESS_OK (harness=${n})"

[group('proofs')]
verify-formal-unit unit *args: (_formal "all" "--unit" unit args)
    @echo "FORMAL_UNIT_OK (unit={{ unit }})"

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
    changed=$( { git diff --name-only "{{ base }}" 2>/dev/null || true; git diff --cached --name-only 2>/dev/null || true; git ls-files --others --exclude-standard 2>/dev/null || true; } | sort -u ); \
    targets=""; \
    while IFS= read -r f; do [ -n "$f" ] || continue; case "$f" in \
      dev/proofs/quint/*.qnt) [ -f "$f" ] && targets="$targets $f" ;; \
      dev/proofs/quint/*/*) feat=$(echo "$f" | cut -d/ -f4); [ -d "dev/proofs/quint/$feat" ] && targets="$targets $feat" ;; \
      dev/proofs/lean/*.lean) [ -f "$f" ] && ! grep -q '^import ' "$f" && targets="$targets $(basename "$f" .lean)" ;; \
      dev/proofs/cbmc/*/*) hc=$(echo "$f" | cut -d/ -f4); [ -f "dev/proofs/cbmc/$hc/harness.c" ] && targets="$targets $hc" ;; \
    esac; done <<< "$changed"; \
    targets=$(printf '%s\n' $targets | sort -u | tr '\n' ' '); \
    [ -n "${targets// /}" ] || { echo "FORMAL_CHANGED_NONE (base={{ base }})"; exit 0; }; \
    just --justfile "{{ justfile() }}" verify-formal-scope $targets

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

# Build Kontinuum's `LeanPoo.Quint` POO single-source-of-truth specs (`-DwarningAsError=true`)
# and deterministically emit all managed `.qnt` files.
[group('proofs')]
emit-leanpoo-quint *args:
    @set -euo pipefail; \
    root="{{ justfile_directory() }}"; \
    lp="{{ lean_poo_dir }}"; \
    if [ ! -d "$lp/.lake/build/lib/lean" ]; then \
      echo "ERROR: Set KONTINUUM_LEAN_POO_DIR to a built tao3k/lean-poo checkout (missing $lp/.lake/build/lib/lean)" >&2; exit 1; \
    fi; \
    olean="$root/.cache/leanpoo-quint-olean"; mkdir -p "$olean/QuintProjection"; \
    for f in "$root"/dev/proofs/lean/QuintProjection/*Spec.lean; do \
      m=$(basename "$f" .lean); \
      (cd "$lp" && lake env env LEAN_PATH="$lp/.lake/build/lib/lean:$olean" \
        lean -R "$root/dev/proofs/lean" -DwarningAsError=true \
        -o "$olean/QuintProjection/${m}.olean" "$f"); \
    done; \
    (cd "$lp" && lake env env LEAN_PATH="$lp/.lake/build/lib/lean:$olean" \
      lean --run "$root/dev/proofs/lean/QuintProjection/Main.lean" --emit "$root" {{ args }})

# Verify all `LeanPoo.Quint` POO specs compile warning-free, checked-in `.qnt` files
# have 0-byte drift (`--check`), and pass Quint typecheck, test, simulation, and
# red-team negative mutant refutations.
[group('proofs')]
verify-leanpoo-quint:
    @set -euo pipefail; \
    root="{{ justfile_directory() }}"; \
    lp="{{ lean_poo_dir }}"; \
    if [ ! -d "$lp/.lake/build/lib/lean" ]; then \
      echo "ERROR: Set KONTINUUM_LEAN_POO_DIR to a built tao3k/lean-poo checkout (missing $lp/.lake/build/lib/lean)" >&2; exit 1; \
    fi; \
    olean="$root/.cache/leanpoo-quint-olean"; mkdir -p "$olean/QuintProjection"; \
    for f in "$root"/dev/proofs/lean/QuintProjection/*Spec.lean; do \
      m=$(basename "$f" .lean); \
      (cd "$lp" && lake env env LEAN_PATH="$lp/.lake/build/lib/lean:$olean" \
        lean -R "$root/dev/proofs/lean" -DwarningAsError=true \
        -o "$olean/QuintProjection/${m}.olean" "$f"); \
    done; \
    (cd "$lp" && lake env env LEAN_PATH="$lp/.lake/build/lib/lean:$olean" \
      lean --run "$root/dev/proofs/lean/QuintProjection/Main.lean" --check "$root"); \
    while IFS=$'\t' read -r rel modcol mutcol; do \
      [ -n "$rel" ] || continue; \
      mod="${modcol#module=}"; muts="${mutcol#mutants=}"; \
      f="$root/$rel"; \
      quint typecheck "$f"; \
      quint test --main="$mod" "$f"; \
      quint run --main="$mod" --invariant=invAll \
        --max-steps="{{ quint_sim_steps }}" --max-samples="{{ quint_sim_samples }}" "$f" >/dev/null; \
      if [ "$muts" -gt 0 ]; then \
        for nm in $(grep -E '^module neg[0-9]+' "$f" | awk '{print $2}'); do \
          if quint run --main="$nm" --invariant=invAll --max-steps=20 --max-samples=500 "$f" >/dev/null 2>&1; then \
            echo "LEANPOO_QUINT_MUTANT_MISSED: $rel::$nm" >&2; exit 1; \
          fi; \
          echo "LEANPOO_QUINT_MUTANT_CAUGHT: $rel::$nm"; \
        done; \
      fi; \
    done < <(cd "$lp" && lake env env LEAN_PATH="$lp/.lake/build/lib/lean:$olean" \
      lean --run "$root/dev/proofs/lean/QuintProjection/Main.lean" --list); \
    echo "KONTINUUM_LEANPOO_QUINT_VERIFY_ALL_OK"
