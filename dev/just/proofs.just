# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

# Thin Formal Verification Facade delegating orchestration to `dev/formal-dispatch.sh`
# (`LeanPoo.Verification` / `leanpoo-verify` + FunFlow fallback).

formal_workers := env_var_or_default("KONTINUUM_FORMAL_WORKERS", GERBIL_BUILD_CORES)
quint_sim_steps := env_var_or_default("KONTINUUM_QUINT_STEPS", "25")
quint_sim_samples := env_var_or_default("KONTINUUM_QUINT_SAMPLES", "2000")
lean_poo_dir := env_var_or_default("KONTINUUM_LEAN_POO_DIR", justfile_directory() + "/dev/proofs/lean")

formal_env := "KONTINUUM_ROOT=\"" + justfile_directory() + "\" KONTINUUM_LEAN_POO_DIR=\"" + lean_poo_dir + "\" KONTINUUM_FORMAL_WORKERS=\"" + formal_workers + "\" KONTINUUM_QUINT_STEPS=\"" + quint_sim_steps + "\" KONTINUUM_QUINT_SAMPLES=\"" + quint_sim_samples + "\" KONTINUUM_MAX_HEAP=\"" + gerbil_max_heap + "\" GERBIL_PATH=\"" + GERBIL_PATH + "\" GERBIL_LOADPATH=\"" + GERBIL_PATH + "/lib:" + GERBIL_PATH + "/smp-home/lib\""

[private]
_dispatch cmd *args:
    @{{ formal_env }} bash "{{ justfile_directory() }}/dev/formal-dispatch.sh" "{{ cmd }}" {{ args }}

[private]
_formal scope *args:
    @KONTINUUM_QUINT_STEPS="{{ quint_sim_steps }}" KONTINUUM_QUINT_SAMPLES="{{ quint_sim_samples }}" \
      {{ run_env }} gerbil env gxi "-:p{{ formal_workers }},max-heap={{ gerbil_max_heap }}" \
      dev/verify-formal-funflow.ss --scope "{{ scope }}" --workers "{{ formal_workers }}" {{ args }}

[group('proofs')]
list-formal *args: (_formal "all" "--list" args)

[group('proofs')]
verify-lean *args: (_dispatch "lean" args)

[group('proofs')]
verify-lean-suite suite *args: (_dispatch "lean-suite" suite args)

[group('proofs')]
verify-quint *args: (_dispatch "quint" args)

[group('proofs')]
verify-quint-all *args: (_dispatch "quint" args)

[group('proofs')]
verify-quint-spec spec *args: (_dispatch "quint-spec" spec args)

[group('proofs')]
verify-quint-policy *args: (_dispatch "quint-policy" args)

[group('proofs')]
verify-quint-dir dir *args: (_dispatch "quint-dir" dir args)

[group('proofs')]
emit-leanpoo-quint *args: (_dispatch "emit-quint" args)

[group('proofs')]
verify-leanpoo-quint *args: (_dispatch "verify-leanpoo-quint" args)

[group('proofs')]
verify-leanpoo-quint-bmc *args: (_dispatch "verify-leanpoo-quint-bmc" args)

[group('proofs')]
verify-cbmc *args: (_formal "cbmc" args)

[group('proofs')]
verify-cbmc-harness harness *args: (_dispatch "cbmc-harness" harness args)

[group('proofs')]
sync-lean-deps: (_dispatch "sync-lean-deps")

[group('proofs')]
build-leanpoo-ffi: (_dispatch "build-leanpoo-ffi")

[group('proofs')]
verify-lean-scheme-equivalence: (_dispatch "lean-scheme-equivalence")

[group('proofs')]
verify-formal *args: (_dispatch "formal" args)

[group('proofs')]
verify-formal-audit *args: (_dispatch "audit" args)

[group('proofs')]
verify-conformance *args: (_dispatch "conformance" args)

[group('proofs')]
verify-repo-discovery *args: (_dispatch "discovery" args)

[group('proofs')]
verify-mutations *args: (_dispatch "mutations" args)

[group('proofs')]
verify-formal-unit unit *args: (_dispatch "unit" unit args)

[group('proofs')]
verify-formal-scope +targets: (_dispatch "scope" targets)

[group('proofs')]
verify-formal-changed base="HEAD": (_dispatch "changed" base)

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
