# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

# Benchmark facade on native `gerbil` (CAS, parallel build & test caching ON by default).

[group('benchmark')]
[positional-arguments]
build-benchmarks *args: build-native-lib
    @{{ run_env }} gerbil env gxi build.ss --benchmarks compile "$@"

[group('benchmark')]
[positional-arguments]
test-benchmarks *args: build-benchmarks
    @{{ run_env }} gerbil test t/yanxu/Benchmarks/... "$@"

[group('benchmark')]
bench-aot: build
    @out="{{ GERBIL_PATH }}/bin/kontinuum-aot-bench"; \
    {{ run_env }} gerbil env gxc -O -exe \
      -cc-options "-I{{ justfile_directory() }}/csrc/include" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}" \
      -o "$out" benchmarks/aot-hotpath-bench.ss; \
    "$out"

[group('benchmark')]
bench-suite scenario="all" model="qwen4-35b-a3b" dtype="": build-serve
    @{{ run_env }} gerbil env gxi benchmarks/kontinuum-suite.ss "{{ scenario }}" "{{ model }}" "{{ dtype }}"

# Run any declarative fixture suite directly against an ALREADY-RUNNING server (ZERO restarts).
[group('benchmark')]
bench-live-suite fixture_dir="benchmarks/temporal-causality/fixtures/openai-temporal-causality" server_url="http://127.0.0.1:8080" config_dir=".data/config":
    @{{ run_env }} gerbil env gxi -e '(import :tao3k/kontinuum/std/testing/scenario-suite-contract :tao3k/kontinuum/std/testing/scenario-suite-runner) (let* ((t (make-default-scenario-server-target base-url: "{{ server_url }}" config-dir: "{{ config_dir }}")) (m (load-scenario-fixture-suite "{{ fixture_dir }}")) (r (run-scenario-fixture-suite! t m))) (display (format-scenario-suite-report r)) (unless (scenario-suite-report-passed? r) (exit 1)))'

# Run standalone pure-Scheme POO Tile Crucible combat tuner, self-crystallizer & quiescent hot-swap verifier.
[group('benchmark')]
[positional-arguments]
tune-crucible *args: build
    @{{ run_env }} gerbil env gxi dev/tune-tile-crucible.ss "$@"

# Capture live Apple Silicon Metal 6-wave + 3-tier EMMU blind-tape calibration and freeze FNV-1a-sealed snapshot.
[group('benchmark')]
[positional-arguments]
capture-metal-calibration out=".cache/macos-apple-pro-calibration.json" *args: build
    @{{ run_env }} gerbil env gxi dev/tune-tile-crucible.ss --capture-calibration --require-hardware --out-calibration "{{ out }}" "$@"

# Execute 4-epoch crystallized catalog disk persistence, cold-boot, mid-turn zero-tear hot-recovery & tamper drill.
[group('benchmark')]
[positional-arguments]
drill-catalog-recovery bundle_dir=".cache/crystallized-catalog-bundle" *args: build
    @{{ run_env }} gerbil env gxi dev/tune-tile-crucible.ss --recovery-drill --bundle-dir "{{ bundle_dir }}" "$@"

# Execute 3-node homogeneous vs heterogeneous `R2-2` federated `tile-catalog` capsule gossip & quiescent admin drill.
[group('benchmark')]
[positional-arguments]
drill-federated-catalog-gossip *args: build
    @{{ run_env }} gerbil env gxi -e '(import :tao3k/kontinuum/scenarios/federated-tile-catalog-gossip/objects) (let ((r (run-federated-tile-catalog-gossip-fixture!))) (displayln (federated-catalog-gossip-report->json r)) (unless (hash-get (federated-catalog-gossip-report->hash r) "ok") (exit 2)))' "$@"

# End-to-end bare-metal Apple Silicon Metal calibration, 4-epoch bundle persistence, 4-layer config injection & R2-2 gossip acceptance.
[group('benchmark')]
[positional-arguments]
accept-bare-metal-tile-catalog config_dir=".data/config" bundle_dir=".cache/crystallized-catalog-bundle" out_report=".cache/bare-metal-tile-catalog-acceptance.json" *args: build
    @{{ run_env }} gerbil env gxi dev/accept-bare-metal-tile-catalog.ss --config-dir "{{ config_dir }}" --bundle-dir "{{ bundle_dir }}" --require-hardware --out-report "{{ out_report }}" "$@"

# Export sealed OpenAPI 3.1 + JSON Schema 2020-12 external Weaver & Marlin tuning contract with FNV-1a digest.
[group('benchmark')]
export-open-tuning-schema out=".cache/tile-crucible-open-tuning-openapi.json": build
    @{{ run_env }} gerbil env gxi -e '(import :tao3k/kontinuum/server/http-plane/tile-crucible-openapi) (export-tile-crucible-openapi-file! "{{ out }}") (displayln "OPENAPI_SCHEMA_EXPORTED path={{ out }} digest=" (tile-crucible-openapi-digest))'

# Run zero-dependency Weaver & Marlin 16-route OpenAPI 3.1 loopback TCP or live-server wire conformance drill.
[group('benchmark')]
drill-weaver-marlin-wire server_url="":
    @if [ -n "{{ server_url }}" ]; then python3 "{{ justfile_directory() }}/dev/weaver_marlin_reference_client.py" --base-url "{{ server_url }}"; else python3 "{{ justfile_directory() }}/dev/weaver_marlin_reference_client.py" --self-test; fi
