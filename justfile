# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

set shell := ["bash", "-euo", "pipefail", "-c"]

gerbil_max_heap := env_var_or_default("KONTINUUM_MAX_HEAP", "2G")
gerbil_runtime_opts := "-:max-heap=" + gerbil_max_heap + ",debug=q"
gerbil_path := env_var_or_default("GERBIL_PATH", justfile_directory() + "/.gerbil")

# Reuse a pre-built downstream tao3k/agentic-ai-lab cohort when available; fall back to local .gerbil.
default_lab_root := if path_exists("/Users/guangtao/ghq/github.com/hardenedlinux/deterministic-engineering-qnt/.gerbil/pkg/github.com/tao3k/agentic-ai-lab.tag") == "true" { "/Users/guangtao/ghq/github.com/hardenedlinux/deterministic-engineering-qnt/.gerbil" } else { gerbil_path }
lab_cohort_root := env_var_or_default("AGENTIC_AI_LAB_GERBIL_PATH", default_lab_root)
kontinuum_loadpath := gerbil_path + "/lib:" + lab_cohort_root + "/lib:" + justfile_directory()

homebrew_openssl := `if command -v brew >/dev/null 2>&1; then brew --prefix openssl@3 2>/dev/null || true; fi`
darwin_env := if os() == "macos" { "env -u SDKROOT -u DEVELOPER_DIR -u CPATH -u LIBRARY_PATH COMPILER_PATH=/usr/bin CPATH='" + homebrew_openssl + "/include' LIBRARY_PATH='" + homebrew_openssl + "/lib'" } else { "env" }

native_runtime_dir := gerbil_path + "/runtime"
native_lib_ext := if os() == "macos" { "dylib" } else { "so" }
native_lib_path := native_runtime_dir + "/libkontinuum_substrate." + native_lib_ext
aot_bench_bin := gerbil_path + "/bin/kontinuum-aot-bench"

[group('discovery')]
default:
    @just --list

[private]
prepare-store:
    mkdir -p "{{ gerbil_path }}/lib" "{{ gerbil_path }}/bin" "{{ native_runtime_dir }}"
    if [ ! -e "{{ gerbil_path }}/pkg" ] && [ "{{ lab_cohort_root }}" != "{{ gerbil_path }}" ] && [ -d "{{ lab_cohort_root }}/pkg" ]; then ln -s "{{ lab_cohort_root }}/pkg" "{{ gerbil_path }}/pkg"; fi

# Install standalone dependency cohort via agentic-ai-lab (Gerbil package root).
[group('dependency')]
deps:
    mkdir -p "{{ gerbil_path }}"
    if [ -L "{{ gerbil_path }}/pkg" ]; then rm "{{ gerbil_path }}/pkg"; fi
    GERBIL_PATH="{{ gerbil_path }}" GERBIL_LOADPATH="{{ kontinuum_loadpath }}" {{ darwin_env }} gerbil deps --install

# Build the audited C11 native substrate library and Gerbil :std/ffi bindings (ADR-0002).
[group('build')]
build-native: prepare-store
    {{ darwin_env }} cc -O3 -std=c11 -Wall -Wextra -fPIC -shared \
      -I"{{ justfile_directory() }}/csrc" \
      "{{ justfile_directory() }}/csrc/kontinuum_substrate.c" \
      -lm \
      $(if [ "$(uname -s)" = "Darwin" ]; then printf '%s' "-install_name {{ native_lib_path }}"; fi) \
      -o "{{ native_lib_path }}"
    cd "{{ justfile_directory() }}/csrc" && GERBIL_PATH="{{ gerbil_path }}" GERBIL_LOADPATH="{{ kontinuum_loadpath }}" {{ darwin_env }} \
      gxc -O -d "{{ gerbil_path }}/lib" \
      -cc-options "-I{{ justfile_directory() }}/csrc" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}" \
      kontinuum-ffi.ss

# Compile all Yuanxu domain mounts declared in init.ss (including native C11 substrate).
[group('build')]
build: build-native
    GERBIL_PATH="{{ gerbil_path }}" GERBIL_LOADPATH="{{ kontinuum_loadpath }}" {{ darwin_env }} ./build.ss compile

# Incrementally compile a single Yuanxu mount (Profiles, Runtime, Compiler, Kernel, Scenarios, Proofs.Quint).
[group('build')]
build-mount mount: build-native
    GERBIL_PATH="{{ gerbil_path }}" GERBIL_LOADPATH="{{ kontinuum_loadpath }}" {{ darwin_env }} ./build.ss compile "--mount={{ mount }}"

# Clean local compiled artifacts.
[group('build')]
clean:
    rm -rf "{{ gerbil_path }}/lib/tao3k/kontinuum" "{{ gerbil_path }}/lib/static/tao3k__kontinuum__"* "{{ native_runtime_dir }}" "{{ aot_bench_bin }}"

# Enforce Yuanxu Loader test ownership and t/yanxu/<Mount>/<owner>/ layout contract.
[group('test')]
test-layout: build
    GERBIL_PATH="{{ gerbil_path }}" GERBIL_LOADPATH="{{ kontinuum_loadpath }}" {{ darwin_env }} gerbil {{ gerbil_runtime_opts }} test -v 3 t/integration/module-publication/loader-ownership-test.ss

# Run the Yuanxu layout gate followed by every Loader-owned module suite under t/yanxu/.
[group('test')]
test: test-layout
    GERBIL_PATH="{{ gerbil_path }}" GERBIL_LOADPATH="{{ kontinuum_loadpath }}" {{ darwin_env }} gerbil {{ gerbil_runtime_opts }} test -v 3 't/yanxu/...'

# Execute the RFC 0001 Phase-0 verification scenario through the Yuanxu Scenarios mount.
[group('verification')]
verify-phase0: build
    GERBIL_PATH="{{ gerbil_path }}" GERBIL_LOADPATH="{{ kontinuum_loadpath }}" {{ darwin_env }} gxi {{ gerbil_runtime_opts }} -e '(import (only-in :clan/poo/object .get) :tao3k/kontinuum/init) ((.get (.get Scenarios mvp-phase0) run-phase0-verification))'

# Compile and run the AOT -O native hot-path benchmark executable (ADR-0002 proof).
[group('benchmark')]
bench-aot: build
    GERBIL_PATH="{{ gerbil_path }}" GERBIL_LOADPATH="{{ kontinuum_loadpath }}" {{ darwin_env }} \
      gxc {{ gerbil_runtime_opts }} -O -exe \
      -cc-options "-I{{ justfile_directory() }}/csrc" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}" \
      -o "{{ aot_bench_bin }}" benchmarks/aot-hotpath-bench.ss
    "{{ aot_bench_bin }}"

# Typecheck and bounded-verify Quint formal protocol specs under dev/proofs/quint.
[group('proofs')]
verify-quint:
    quint typecheck dev/proofs/quint/continuation-kv-lifecycle/continuation_kv_lifecycle.qnt
    quint run --invariant=invAll --max-steps=15 --max-samples=500 dev/proofs/quint/continuation-kv-lifecycle/continuation_kv_lifecycle.qnt
