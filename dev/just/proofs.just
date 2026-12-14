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
verify-quint *args:
    @lp="{{ lean_poo_dir }}"; \
    if [ -d "$lp/.lake/build/lib/lean" ]; then \
      just --justfile "{{ justfile() }}" verify-quint-all {{ args }}; \
    else \
      just --justfile "{{ justfile() }}" _formal quint {{ args }}; \
    fi

[group('proofs')]
verify-lean *args:
    @just --justfile "{{ justfile() }}" _formal lean {{ args }}; \
    lp="{{ lean_poo_dir }}"; \
    if [ -d "$lp/.lake/build/lib/lean" ]; then \
      just --justfile "{{ justfile() }}" _build-leanpoo-quint-oleans; \
    fi

[group('proofs')]
verify-cbmc *args: (_formal "cbmc" args)

[group('proofs')]
verify-formal *args:
    @lp="{{ lean_poo_dir }}"; \
    if [ -d "$lp/.lake/build/lib/lean" ]; then \
      just --justfile "{{ justfile() }}" verify-lean {{ args }}; \
      just --justfile "{{ justfile() }}" verify-cbmc {{ args }}; \
      just --justfile "{{ justfile() }}" verify-quint-all; \
    else \
      just --justfile "{{ justfile() }}" _formal all {{ args }}; \
    fi

[group('proofs')]
verify-quint-spec spec *args:
    @set -euo pipefail; \
    root="{{ justfile_directory() }}"; lp="{{ lean_poo_dir }}"; \
    t="{{ trim_end_match(spec, '/') }}"; \
    s=$(basename "$t" .qnt); s="${s%_adversarial}"; \
    if [ -x "$lp/.lake/build/bin/leanpoo-quint" ]; then \
      if [ -f "$t" ]; then \
        "$lp/.lake/build/bin/leanpoo-quint" --fast --file "$t" --workers "{{ formal_workers }}" \
          --root "$root" --cache-dir "$root/.cache/quint-verify" {{ args }}; \
      elif [ -f "dev/proofs/quint/$t" ]; then \
        "$lp/.lake/build/bin/leanpoo-quint" --fast --file "dev/proofs/quint/$t" --workers "{{ formal_workers }}" \
          --root "$root" --cache-dir "$root/.cache/quint-verify" {{ args }}; \
      elif [ -d "$t" ]; then \
        "$lp/.lake/build/bin/leanpoo-quint" --fast --scan "$t" --workers "{{ formal_workers }}" \
          --root "$root" --cache-dir "$root/.cache/quint-verify" {{ args }}; \
      elif [ -d "dev/proofs/quint/$t" ]; then \
        "$lp/.lake/build/bin/leanpoo-quint" --fast --scan "dev/proofs/quint/$t" --workers "{{ formal_workers }}" \
          --root "$root" --cache-dir "$root/.cache/quint-verify" {{ args }}; \
      else \
        "$lp/.lake/build/bin/leanpoo-quint" --fast --scan dev/proofs/quint --only "$s" --workers "{{ formal_workers }}" \
          --root "$root" --cache-dir "$root/.cache/quint-verify" {{ args }}; \
      fi && echo "QUINT_SPEC_OK (spec=${s})"; \
    else \
      just --justfile "{{ justfile() }}" _formal quint --filter "/${s}" {{ args }} && echo "QUINT_SPEC_OK (spec=${s})"; \
    fi

[group('proofs')]
verify-lean-suite suite *args:
    @set -euo pipefail; \
    s=$(basename "{{ suite }}" .lean); \
    if [ -f "dev/proofs/lean/QuintProjection/${s}.lean" ] && [ -d "{{ lean_poo_dir }}/.lake/build/lib/lean" ]; then \
      just --justfile "{{ justfile() }}" _build-leanpoo-quint-oleans; \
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
    changed=$( { git diff --name-only "{{ base }}" 2>/dev/null || true; git diff --cached --name-only 2>/dev/null || true; git ls-files --others --exclude-standard 2>/dev/null || true; } | sort -u ); \
    targets=""; has_lp_quint=0; \
    while IFS= read -r f; do [ -n "$f" ] || continue; case "$f" in \
      dev/proofs/quint/*.qnt) [ -f "$f" ] && targets="$targets $f" ;; \
      dev/proofs/quint/*/*) feat=$(echo "$f" | cut -d/ -f4); [ -d "dev/proofs/quint/$feat" ] && targets="$targets $feat" ;; \
      dev/proofs/lean/QuintProjection/*.lean) [ -f "$f" ] && has_lp_quint=1 ;; \
      dev/proofs/lean/*.lean) [ -f "$f" ] && ! grep -q '^import ' "$f" && targets="$targets $(basename "$f" .lean)" ;; \
      dev/proofs/cbmc/*/*) hc=$(echo "$f" | cut -d/ -f4); [ -f "dev/proofs/cbmc/$hc/harness.c" ] && targets="$targets $hc" ;; \
    esac; done <<< "$changed"; \
    targets=$(printf '%s\n' $targets | sort -u | tr '\n' ' '); \
    if [ "$has_lp_quint" = "1" ] && [ -d "{{ lean_poo_dir }}/.lake/build/lib/lean" ]; then \
      just --justfile "{{ justfile() }}" verify-leanpoo-quint --quiet; \
    fi; \
    if [ -z "${targets// /}" ]; then \
      [ "$has_lp_quint" = "1" ] || echo "FORMAL_CHANGED_NONE (base={{ base }})"; \
      exit 0; \
    fi; \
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

# Compile shared `LeanPoo.Quint` POO base/mixin and `*Spec.lean` modules into incremental `.olean`s
# (`-DwarningAsError=true`), auto-invalidating whenever upstream `LeanPoo/Quint/*.olean` changes.
[private]
_build-leanpoo-quint-oleans:
    @set -euo pipefail; \
    root="{{ justfile_directory() }}"; \
    lp="{{ lean_poo_dir }}"; \
    if [ ! -d "$lp/.lake/build/lib/lean" ]; then \
      echo "ERROR: Set KONTINUUM_LEAN_POO_DIR to a built tao3k/lean-poo checkout (missing $lp/.lake/build/lib/lean)" >&2; exit 1; \
    fi; \
    olean="$root/.cache/leanpoo-quint-olean"; mkdir -p "$olean/QuintProjection"; \
    upstream=$(find "$lp/.lake/build/lib/lean/LeanPoo" -maxdepth 2 -name '*.olean' -type f 2>/dev/null || true); \
    needs_rebuild() { \
      local src="$1" out="$2" u; \
      [ ! -f "$out" ] && return 0; \
      [ "$src" -nt "$out" ] && return 0; \
      for u in $upstream; do [ "$u" -nt "$out" ] && return 0; done; \
      return 1; \
    }; \
    for f in "$root"/dev/proofs/lean/QuintProjection/*Base.lean "$root"/dev/proofs/lean/QuintProjection/*Mixin.lean; do \
      [ -f "$f" ] || continue; \
      m=$(basename "$f" .lean); out="$olean/QuintProjection/${m}.olean"; \
      if needs_rebuild "$f" "$out"; then \
        (cd "$lp" && lake env env LEAN_PATH="$lp/.lake/build/lib/lean:$olean" \
          lean -R "$root/dev/proofs/lean" -DwarningAsError=true -o "$out" "$f"); \
      fi; \
      upstream="$upstream $out"; \
    done; \
    stale=(); \
    for f in "$root"/dev/proofs/lean/QuintProjection/*Spec.lean; do \
      [ -f "$f" ] || continue; \
      m=$(basename "$f" .lean); out="$olean/QuintProjection/${m}.olean"; \
      if needs_rebuild "$f" "$out"; then stale+=("$f"); fi; \
    done; \
    if [ "${#stale[@]}" -gt 0 ]; then \
      lean_jobs="{{ formal_workers }}"; [ "$lean_jobs" -gt 4 ] && lean_jobs=4; \
      printf '%s\n' "${stale[@]}" | xargs -P "$lean_jobs" -n 1 bash -c ' \
        set -euo pipefail; lp="$1"; root="$2"; olean="$3"; f="$4"; \
        m=$(basename "$f" .lean); out="$olean/QuintProjection/${m}.olean"; \
        (cd "$lp" && lake env env LEAN_PATH="$lp/.lake/build/lib/lean:$olean" \
          lean -R "$root/dev/proofs/lean" -DwarningAsError=true -o "$out" "$f")' _ "$lp" "$root" "$olean"; \
    fi; \
    spec_oleans=$(find "$olean/QuintProjection" -maxdepth 1 -name '*Spec.olean' -type f 2>/dev/null || true); \
    upstream="$upstream $spec_oleans"; \
    reg_stale=(); \
    for f in "$root"/dev/proofs/lean/QuintProjection/*Registry.lean; do \
      [ -f "$f" ] || continue; \
      m=$(basename "$f" .lean); out="$olean/QuintProjection/${m}.olean"; \
      if needs_rebuild "$f" "$out"; then reg_stale+=("$f"); fi; \
    done; \
    if [ "${#reg_stale[@]}" -gt 0 ]; then \
      lean_jobs="{{ formal_workers }}"; [ "$lean_jobs" -gt 4 ] && lean_jobs=4; \
      printf '%s\n' "${reg_stale[@]}" | xargs -P "$lean_jobs" -n 1 bash -c ' \
        set -euo pipefail; lp="$1"; root="$2"; olean="$3"; f="$4"; \
        m=$(basename "$f" .lean); out="$olean/QuintProjection/${m}.olean"; \
        (cd "$lp" && lake env env LEAN_PATH="$lp/.lake/build/lib/lean:$olean" \
          lean -R "$root/dev/proofs/lean" -DwarningAsError=true -o "$out" "$f")' _ "$lp" "$root" "$olean"; \
    fi

# Build Kontinuum's `LeanPoo.Quint` POO single-source-of-truth specs (`-DwarningAsError=true`)
# and deterministically emit changed `.qnt` files (mtime-preserving, supports `--only <substr>`).
[group('proofs')]
emit-leanpoo-quint *args: _build-leanpoo-quint-oleans
    @set -euo pipefail; \
    root="{{ justfile_directory() }}"; lp="{{ lean_poo_dir }}"; olean="$root/.cache/leanpoo-quint-olean"; \
    (cd "$lp" && lake env env LEAN_PATH="$lp/.lake/build/lib/lean:$olean" \
      lean --run "$root/dev/proofs/lean/QuintProjection/Main.lean" --emit "$root" {{ args }})

# Verify all `LeanPoo.Quint` POO specs compile warning-free, checked-in `.qnt` files
# have 0-byte drift (`--check`), and pass parallel content-addressed cached Quint
# verification via `LeanPoo.Quint.Runner` (default `--fast`: native Rust `quint test`
# + `quint run` + red-team negative mutant refutation with 0 JVM startup).
[group('proofs')]
verify-leanpoo-quint *args: _build-leanpoo-quint-oleans
    @set -euo pipefail; \
    root="{{ justfile_directory() }}"; lp="{{ lean_poo_dir }}"; olean="$root/.cache/leanpoo-quint-olean"; \
    (cd "$lp" && lake env env LEAN_PATH="$lp/.lake/build/lib/lean:$olean" \
      lean --run "$root/dev/proofs/lean/QuintProjection/Main.lean" --check "$root"); \
    (cd "$lp" && lake env env LEAN_PATH="$lp/.lake/build/lib/lean:$olean" \
      lean --run "$root/dev/proofs/lean/QuintProjection/Main.lean" \
      --verify --fast --workers "{{ formal_workers }}" \
      --root "$root" --cache-dir "$root/.cache/quint-verify" {{ args }}); \
    echo "KONTINUUM_LEANPOO_QUINT_VERIFY_ALL_OK"

# Verify EVERY `.qnt` specification in `dev/proofs/quint/` directly via
# `LeanPoo.Quint.Loader` + `LeanPoo.Quint.ProcessGuard` + `LeanPoo.Quint.Runner`
# (uses compiled native `leanpoo-quint` binary when present for sub-second scans).
[group('proofs')]
verify-quint-all *args: _build-leanpoo-quint-oleans
    @set -euo pipefail; \
    root="{{ justfile_directory() }}"; lp="{{ lean_poo_dir }}"; olean="$root/.cache/leanpoo-quint-olean"; \
    (cd "$lp" && lake env env LEAN_PATH="$lp/.lake/build/lib/lean:$olean" \
      lean --run "$root/dev/proofs/lean/QuintProjection/Main.lean" --check "$root"); \
    if [ -x "$lp/.lake/build/bin/leanpoo-quint" ]; then \
      "$lp/.lake/build/bin/leanpoo-quint" \
        --fast --scan dev/proofs/quint --quiet --workers "{{ formal_workers }}" \
        --root "$root" --cache-dir "$root/.cache/quint-verify" {{ args }}; \
    else \
      (cd "$lp" && lake env env LEAN_PATH="$lp/.lake/build/lib/lean:$olean" \
        lean --run "$root/dev/proofs/lean/QuintProjection/Main.lean" \
        --verify --fast --scan dev/proofs/quint --quiet --workers "{{ formal_workers }}" \
        --root "$root" --cache-dir "$root/.cache/quint-verify" {{ args }}); \
    fi; \
    echo "KONTINUUM_QUINT_ALL_VERIFY_OK"

# Verify all `.qnt` files under a specific directory via `LeanPoo.Quint.Loader`
# + `ProcessGuard` + content-addressed receipt cache.
[group('proofs')]
verify-quint-dir dir *args:
    @set -euo pipefail; \
    root="{{ justfile_directory() }}"; lp="{{ lean_poo_dir }}"; \
    if [ -x "$lp/.lake/build/bin/leanpoo-quint" ]; then \
      "$lp/.lake/build/bin/leanpoo-quint" \
        --fast --scan "{{ dir }}" --workers "{{ formal_workers }}" \
        --root "$root" --cache-dir "$root/.cache/quint-verify" {{ args }}; \
    else \
      just --justfile "{{ justfile() }}" _build-leanpoo-quint-oleans; \
      olean="$root/.cache/leanpoo-quint-olean"; \
      (cd "$lp" && lake env env LEAN_PATH="$lp/.lake/build/lib/lean:$olean" \
        lean --run "$root/dev/proofs/lean/QuintProjection/Main.lean" \
        --verify --fast --scan "{{ dir }}" --workers "{{ formal_workers }}" \
        --root "$root" --cache-dir "$root/.cache/quint-verify" {{ args }}); \
    fi

# Bounded Apalache SMT model checking + red-team mutant refutation via
# `LeanPoo.Quint.Runner`'s host-bounded multi-port server pool and receipt cache.
[group('proofs')]
verify-leanpoo-quint-bmc *args: _build-leanpoo-quint-oleans
    @set -euo pipefail; \
    root="{{ justfile_directory() }}"; lp="{{ lean_poo_dir }}"; olean="$root/.cache/leanpoo-quint-olean"; \
    (cd "$lp" && lake env env LEAN_PATH="$lp/.lake/build/lib/lean:$olean" \
      lean --run "$root/dev/proofs/lean/QuintProjection/Main.lean" --check "$root"); \
    (cd "$lp" && lake env env LEAN_PATH="$lp/.lake/build/lib/lean:$olean" \
      lean --run "$root/dev/proofs/lean/QuintProjection/Main.lean" \
      --verify --apalache --mutants --workers 4 \
      --root "$root" --cache-dir "$root/.cache/quint-verify" {{ args }})
