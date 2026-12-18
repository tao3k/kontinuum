# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

# Thin test facade over native `gerbil test` (parallel cores, incremental cache,
# shared CAS pass-only receipts, COW zygote pool & DRR host scheduler ON by default).

[group('test')]
[positional-arguments]
test *args:
    @if [ "$#" -eq 0 ]; then {{ run_env }} gerbil test t/yanxu/...; else {{ run_env }} gerbil test "$@"; fi

# Fast inner-loop targeted mount compile + `gerbil test` (skips unrelated mounts & server relink).
[group('test')]
[positional-arguments]
dev-test mounts *args:
    @just build-mounts "{{ mounts }}"
    @{{ run_env }} gerbil test "$@"

[group('test')]
[positional-arguments]
test-server-unit *args: build-serve-libs
    @if [ "$#" -eq 0 ]; then {{ run_env }} gerbil test t/integration/server/...; else {{ run_env }} gerbil test "$@"; fi

[group('test')]
[positional-arguments]
test-e2e *args: build-serve
    @if [ "$#" -eq 0 ]; then {{ run_env }} gerbil test t/integration/http/...; else {{ run_env }} gerbil test "$@"; fi

[group('test')]
[positional-arguments]
verify-fast *args: build-serve-libs verify-portable-c11
    @if [ "$#" -eq 0 ]; then {{ run_env }} gerbil test t/integration/server/...; else {{ run_env }} gerbil test "$@"; fi

[group('test')]
[positional-arguments]
verify-dev *args: build-serve verify-portable-c11
    @if [ "$#" -eq 0 ]; then {{ run_env }} gerbil test t/integration/server/... t/integration/http/...; else {{ run_env }} gerbil test t/integration/server/... "$@"; fi

[group('verification')]
verify-phase0: build
    @{{ run_env }} gerbil env gxi -e '(import (only-in :clan/poo/object .get) :tao3k/kontinuum/init) ((.get (.get Scenarios bootstrap-baseline) run-phase0-verification))'

[group('verification')]
verify-script script model_dir=".cache/models/Qwen2.5-3B-Instruct" workers="4": build-serve
    @out="{{ GERBIL_PATH }}/bin/kontinuum-$(basename "{{ script }}" .ss)"; \
    {{ run_env }} gerbil env gxc -O -exe -o "$out" \
      -cc-options "-I{{ justfile_directory() }}/csrc/include -D___SINGLE_HOST_LIMIT=512{{ darwin_cc_extra }}" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}{{ darwin_ld_extra }}" "{{ script }}"; \
    KONTINUUM_SERVE_BIN="{{ serve_bin }}" KONTINUUM_MODEL_DIR="{{ model_dir }}" "$out" "-:p{{ workers }},max-heap={{ gerbil_max_heap }}"
