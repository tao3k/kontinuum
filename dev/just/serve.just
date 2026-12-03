# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

smp_serve_bin := gerbil_path + "/bin/kontinuum-serve"

# Incrementally compile True-SMP FFI + server library bundle without relinking
# the full `kontinuum-serve` executable (used by `test-server-unit`).
[group('serve')]
build-serve-libs: build-native-lib build-smp-upstream
    @if [ -z "{{ smp_gerbil_bin }}" ] || [ ! -x "{{ smp_gerbil_bin }}/gxi" ]; then echo "ERROR: KONTINUUM_SMP_GERBIL_BIN not found"; exit 1; fi
    rm -rf "{{ smp_gerbil_path }}/lib/tao3k/kontinuum" "{{ smp_gerbil_path }}/lib/static/tao3k__kontinuum__"*
    @if [ -d "{{ smp_lib_dir }}/.bundle-obj" ]; then find "{{ smp_lib_dir }}/.bundle-obj" -name '*.ldd' -exec sh -c 'for f; do if grep -q -- "-rpath" "$f" 2>/dev/null; then rm -f "$f"; fi; done' _ {} +; fi
    KONTINUUM_SRCDIR="{{ justfile_directory() }}" KONTINUUM_SMP_LIBDIR="{{ smp_lib_dir }}" KONTINUUM_BINDIR="{{ gerbil_path }}/bin" KONTINUUM_SMP_BUILD_DEPS="{{ smp_gerbil_path }}/smp-serve-build-deps" KONTINUUM_NATIVE_RUNTIME_DIR="{{ native_runtime_dir }}" \
      GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib" GERBIL_LOADPATH="{{ smp_lib_dir }}:{{ smp_gerbil_path }}/lib:{{ smp_gerbil_home }}/lib" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxi" "-:p{{ GERBIL_BUILD_CORES }},max-heap={{ gerbil_max_heap }}" dev/build-smp-serve.ss --libs-only

# Compile the OpenAI HTTP/SSE True-SMP inference server binary incrementally via official
# Gerbil v0.19 `:std/make` (ADR-0014 & ADR-0021 Stage 21C), linking directly against
# True-SMP-compiled upstream `tao3k/agentic-ai-lab` (ASCENT + POO) in `smp_gerbil_path/lib`.
[group('serve')]
build-serve: build-native-lib build-smp-upstream
    @if [ -z "{{ smp_gerbil_bin }}" ] || [ ! -x "{{ smp_gerbil_bin }}/gxi" ]; then echo "ERROR: KONTINUUM_SMP_GERBIL_BIN not found"; exit 1; fi
    rm -rf "{{ smp_gerbil_path }}/lib/tao3k/kontinuum" "{{ smp_gerbil_path }}/lib/static/tao3k__kontinuum__"*
    @if [ -d "{{ smp_lib_dir }}/.bundle-obj" ]; then find "{{ smp_lib_dir }}/.bundle-obj" -name '*.ldd' -exec sh -c 'for f; do if grep -q -- "-rpath" "$f" 2>/dev/null; then rm -f "$f"; fi; done' _ {} +; fi
    KONTINUUM_SRCDIR="{{ justfile_directory() }}" KONTINUUM_SMP_LIBDIR="{{ smp_lib_dir }}" KONTINUUM_BINDIR="{{ gerbil_path }}/bin" KONTINUUM_SMP_BUILD_DEPS="{{ smp_gerbil_path }}/smp-serve-build-deps" KONTINUUM_NATIVE_RUNTIME_DIR="{{ native_runtime_dir }}" \
      GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib" GERBIL_LOADPATH="{{ smp_lib_dir }}:{{ smp_gerbil_path }}/lib:{{ smp_gerbil_home }}/lib" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxi" "-:p{{ GERBIL_BUILD_CORES }},max-heap={{ gerbil_max_heap }}" dev/build-smp-serve.ss

# Compile and launch the True-SMP Continuous-Batching OpenAI HTTP/SSE inference server (zero Python/Rust).
[group('serve')]
serve port="8080" model_dir=".cache/models/Qwen2.5-3B-Instruct" dtype="q4_0" backend="auto" format="auto" workers="8": build-serve
    KONTINUUM_PORT="{{ port }}" KONTINUUM_MODEL_DIR="{{ model_dir }}" KONTINUUM_DTYPE="{{ dtype }}" KONTINUUM_BACKEND="{{ backend }}" KONTINUUM_FORMAT="{{ format }}" "{{ smp_serve_bin }}" "-:p{{ workers }},max-heap={{ gerbil_max_heap }}"
