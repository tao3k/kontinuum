# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

smp_serve_bin := gerbil_path + "/bin/kontinuum"
smp_build_max_heap := env_var_or_default("KONTINUUM_BUILD_MAX_HEAP", "6G")

# Incrementally compile True-SMP FFI + server libraries via native content-addressed CAS
# (`compile --cas`, ADR-0164) without relinking the full `kontinuum` executable.
[group('serve')]
build-serve-libs: build-native-lib build-smp-upstream
    @if [ -z "{{ smp_gerbil_bin }}" ] || [ ! -x "{{ smp_gerbil_bin }}/gxi" ]; then echo "ERROR: KONTINUUM_SMP_GERBIL_BIN not found"; exit 1; fi
    rm -rf "{{ smp_gerbil_path }}/lib/tao3k/kontinuum" "{{ smp_gerbil_path }}/lib/static/tao3k__kontinuum__"*
    @if [ -d "{{ smp_lib_dir }}/.bundle-obj" ]; then find "{{ smp_lib_dir }}/.bundle-obj" -name '*.ldd' -exec sh -c 'for f; do if grep -q -- "-rpath" "$f" 2>/dev/null; then rm -f "$f"; fi; done' _ {} +; fi
    GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib" GERBIL_LOADPATH="{{ smp_lib_dir }}:{{ smp_gerbil_path }}/lib:{{ smp_gerbil_home }}/lib" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxi" "-:p{{ GERBIL_BUILD_CORES }},max-heap={{ smp_build_max_heap }}" build.ss --server-libs --libdir "{{ smp_lib_dir }}" compile --cas

# Compile the OpenAI HTTP/SSE True-SMP inference server binary incrementally via official
# Gerbil v0.19 `:std/build-script` + native CAS (`compile --cas`, ADR-0014, ADR-0161, ADR-0164),
# linking against True-SMP-compiled upstream `tao3k/agentic-ai-lab` in `smp_gerbil_path/lib`.
[group('serve')]
build-serve: build-native-lib build-smp-upstream
    @if [ -z "{{ smp_gerbil_bin }}" ] || [ ! -x "{{ smp_gerbil_bin }}/gxi" ]; then echo "ERROR: KONTINUUM_SMP_GERBIL_BIN not found"; exit 1; fi
    rm -rf "{{ smp_gerbil_path }}/lib/tao3k/kontinuum" "{{ smp_gerbil_path }}/lib/static/tao3k__kontinuum__"*
    @if [ -d "{{ smp_lib_dir }}/.bundle-obj" ]; then find "{{ smp_lib_dir }}/.bundle-obj" -name '*.ldd' -exec sh -c 'for f; do if grep -q -- "-rpath" "$f" 2>/dev/null; then rm -f "$f"; fi; done' _ {} +; fi
    GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib" GERBIL_LOADPATH="{{ smp_lib_dir }}:{{ smp_gerbil_path }}/lib:{{ smp_gerbil_home }}/lib" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxi" "-:p{{ GERBIL_BUILD_CORES }},max-heap={{ smp_build_max_heap }}" build.ss --server --libdir "{{ smp_lib_dir }}" --bindir "{{ gerbil_path }}/bin" compile --cas

# Diagnostic parallel debug build for inspecting `link-executable` / compiler steps
# WITHOUT ever disabling parallel separate-object compilation (`parallelize: #t`).
[group('serve')]
build-serve-debug: build-native-lib build-smp-upstream
    @if [ -z "{{ smp_gerbil_bin }}" ] || [ ! -x "{{ smp_gerbil_bin }}/gxi" ]; then echo "ERROR: KONTINUUM_SMP_GERBIL_BIN not found"; exit 1; fi
    GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib" GERBIL_LOADPATH="{{ smp_lib_dir }}:{{ smp_gerbil_path }}/lib:{{ smp_gerbil_home }}/lib" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxi" "-:p{{ GERBIL_BUILD_CORES }},max-heap={{ smp_build_max_heap }}" build.ss --server --libdir "{{ smp_lib_dir }}" --bindir "{{ gerbil_path }}/bin" compile --cas --debug

# Start the resident True-SMP 8-core WorkspaceDaemon for `--server-libs` (ADR-0169).
# Pays the one-time Yuanxu Server graph projection once, then auto-attaches subsequent
# `just build-serve-libs` calls in < 1s with kqueue watch + speculative CAS pre-warming.
[group('serve')]
serve-libs-daemon-start: build-native-lib build-smp-upstream
    @if [ -z "{{ smp_gerbil_bin }}" ] || [ ! -x "{{ smp_gerbil_bin }}/gxi" ]; then echo "ERROR: KONTINUUM_SMP_GERBIL_BIN not found"; exit 1; fi
    GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib" GERBIL_LOADPATH="{{ smp_lib_dir }}:{{ smp_gerbil_path }}/lib:{{ smp_gerbil_home }}/lib" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxi" "-:p{{ GERBIL_BUILD_CORES }},max-heap={{ smp_build_max_heap }}" build.ss --server-libs --libdir "{{ smp_lib_dir }}" daemon start --max-heap-mb 4096

# Query status or stop the resident `--server-libs` WorkspaceDaemon (O(1) fast-path).
[group('serve')]
serve-libs-daemon-status:
    GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib" GERBIL_LOADPATH="{{ smp_lib_dir }}:{{ smp_gerbil_path }}/lib:{{ smp_gerbil_home }}/lib" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxi" "-:p2,max-heap=1G" build.ss --server-libs --libdir "{{ smp_lib_dir }}" daemon status

[group('serve')]
serve-libs-daemon-stop:
    GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib" GERBIL_LOADPATH="{{ smp_lib_dir }}:{{ smp_gerbil_path }}/lib:{{ smp_gerbil_home }}/lib" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxi" "-:p2,max-heap=1G" build.ss --server-libs --libdir "{{ smp_lib_dir }}" daemon stop

# Start / inspect / stop the resident True-SMP WorkspaceDaemon for full AOT `--server`.
[group('serve')]
serve-daemon-start: build-native-lib build-smp-upstream
    @if [ -z "{{ smp_gerbil_bin }}" ] || [ ! -x "{{ smp_gerbil_bin }}/gxi" ]; then echo "ERROR: KONTINUUM_SMP_GERBIL_BIN not found"; exit 1; fi
    GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib" GERBIL_LOADPATH="{{ smp_lib_dir }}:{{ smp_gerbil_path }}/lib:{{ smp_gerbil_home }}/lib" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxi" "-:p{{ GERBIL_BUILD_CORES }},max-heap={{ smp_build_max_heap }}" build.ss --server --libdir "{{ smp_lib_dir }}" --bindir "{{ gerbil_path }}/bin" daemon start --max-heap-mb 4096

[group('serve')]
serve-daemon-status:
    GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib" GERBIL_LOADPATH="{{ smp_lib_dir }}:{{ smp_gerbil_path }}/lib:{{ smp_gerbil_home }}/lib" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxi" "-:p2,max-heap=1G" build.ss --server --libdir "{{ smp_lib_dir }}" --bindir "{{ gerbil_path }}/bin" daemon status

[group('serve')]
serve-daemon-stop:
    GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib" GERBIL_LOADPATH="{{ smp_lib_dir }}:{{ smp_gerbil_path }}/lib:{{ smp_gerbil_home }}/lib" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxi" "-:p2,max-heap=1G" build.ss --server --libdir "{{ smp_lib_dir }}" --bindir "{{ gerbil_path }}/bin" daemon stop

# Inspect True-SMP content-addressed build cache statistics (O(1) bypass of Yuanxu projection).
[group('serve')]
serve-cas-stats:
    GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib" GERBIL_LOADPATH="{{ smp_lib_dir }}:{{ smp_gerbil_path }}/lib:{{ smp_gerbil_home }}/lib" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxi" "-:p2,max-heap=1G" build.ss --server-libs --libdir "{{ smp_lib_dir }}" cas stats

# Compile and launch the True-SMP Continuous-Batching OpenAI HTTP/SSE inference server (zero Python/Rust).
[group('serve')]
serve port="8080" model_dir=".cache/models/Qwen2.5-3B-Instruct" dtype="q4_0" backend="auto" format="auto" workers="8": build-serve
    "{{ smp_serve_bin }}" "-:p{{ workers }},max-heap={{ gerbil_max_heap }}" serve --port "{{ port }}" --model-dir "{{ model_dir }}" --dtype "{{ dtype }}" --backend "{{ backend }}" --format "{{ format }}"

# Unified single-binary launcher (`kontinuum <serve|gateway|mesh|desktop> [flags]`).
[group('serve')]
kontinuum *args: build-serve
    "{{ smp_serve_bin }}" {{ args }}

# Lever E fast inner-loop dev server: runs `server/http-plane/kontinuum.ss` (`serve`) directly over
# compiled `.o1` shared libraries (`build-serve-libs`) with ZERO 55MB AOT `exe:` relink.
# Production releases and E2E suites continue using full AOT `just build-serve` / `just serve`.
[group('serve')]
serve-dev port="8080" model_dir=".cache/models/Qwen2.5-3B-Instruct" dtype="q4_0" backend="auto" format="auto" workers="8": build-serve-libs
    KONTINUUM_PORT="{{ port }}" KONTINUUM_MODEL_DIR="{{ model_dir }}" KONTINUUM_DTYPE="{{ dtype }}" KONTINUUM_BACKEND="{{ backend }}" KONTINUUM_FORMAT="{{ format }}" \
      GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" \
      DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib:{{ native_runtime_dir }}" \
      GERBIL_LOADPATH="{{ smp_lib_dir }}:{{ smp_gerbil_path }}/lib:{{ justfile_directory() }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxi" "-:p{{ workers }},max-heap={{ gerbil_max_heap }}" -e '(import "./server/http-plane/kontinuum.ss") (main "serve")'
