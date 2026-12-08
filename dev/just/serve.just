# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

smp_serve_bin := gerbil_path + "/bin/kontinuum"
smp_build_max_heap := env_var_or_default("KONTINUUM_BUILD_MAX_HEAP", "6G")
config_dir := env_var_or_default("KONTINUUM_CONFIG_DIR", justfile_directory() + "/.data/config")

[private]
_prep-serve: build-native-lib build-smp-upstream
    @test -x "{{ smp_gerbil_bin }}/gxi" || { echo "ERROR: KONTINUUM_SMP_GERBIL_BIN not found"; exit 1; }
    rm -rf "{{ smp_gerbil_path }}/lib/tao3k/kontinuum" "{{ smp_gerbil_path }}/lib/static/tao3k__kontinuum__"*
    @if [ -d "{{ smp_lib_dir }}/.bundle-obj" ]; then (find "{{ smp_lib_dir }}/.bundle-obj" -name '*.ldd' -exec grep -l -- "-rpath" {} + 2>/dev/null || true) | xargs rm -f; fi

# Incremental True-SMP CAS builds (ADR-0164 / ADR-0169).
[group('serve')]
build-serve-libs: _prep-serve
    {{ smp_env }} "{{ smp_gerbil_bin }}/gxi" "-:p{{ GERBIL_BUILD_CORES }},max-heap={{ smp_build_max_heap }}" build.ss --server-libs --libdir "{{ smp_lib_dir }}" compile --cas

[group('serve')]
build-serve: _prep-serve
    {{ smp_env }} "{{ smp_gerbil_bin }}/gxi" "-:p{{ GERBIL_BUILD_CORES }},max-heap={{ smp_build_max_heap }}" build.ss --server --libdir "{{ smp_lib_dir }}" --bindir "{{ gerbil_path }}/bin" compile --cas

[group('serve')]
build-serve-debug: _prep-serve
    {{ smp_env }} "{{ smp_gerbil_bin }}/gxi" "-:p{{ GERBIL_BUILD_CORES }},max-heap={{ smp_build_max_heap }}" build.ss --server --libdir "{{ smp_lib_dir }}" --bindir "{{ gerbil_path }}/bin" compile --cas --debug

# Resident True-SMP WorkspaceDaemon & CAS inspection (ADR-0169).
[private]
_serve-ctl rt_opts *args:
    {{ smp_env }} "{{ smp_gerbil_bin }}/gxi" "{{ rt_opts }}" build.ss {{ args }}

[group('serve')]
serve-libs-daemon-start: build-native-lib build-smp-upstream (_serve-ctl ("-:p" + GERBIL_BUILD_CORES + ",max-heap=" + smp_build_max_heap) "--server-libs" "--libdir" smp_lib_dir "daemon" "start" "--max-heap-mb" "4096")

[group('serve')]
serve-libs-daemon-status: (_serve-ctl "-:p2,max-heap=1G" "--server-libs" "--libdir" smp_lib_dir "daemon" "status")

[group('serve')]
serve-libs-daemon-stop: (_serve-ctl "-:p2,max-heap=1G" "--server-libs" "--libdir" smp_lib_dir "daemon" "stop")

[group('serve')]
serve-daemon-start: build-native-lib build-smp-upstream (_serve-ctl ("-:p" + GERBIL_BUILD_CORES + ",max-heap=" + smp_build_max_heap) "--server" "--libdir" smp_lib_dir "--bindir" (gerbil_path + "/bin") "daemon" "start" "--max-heap-mb" "4096")

[group('serve')]
serve-daemon-status: (_serve-ctl "-:p2,max-heap=1G" "--server" "--libdir" smp_lib_dir "--bindir" (gerbil_path + "/bin") "daemon" "status")

[group('serve')]
serve-daemon-stop: (_serve-ctl "-:p2,max-heap=1G" "--server" "--libdir" smp_lib_dir "--bindir" (gerbil_path + "/bin") "daemon" "stop")

[group('serve')]
serve-cas-stats: (_serve-ctl "-:p2,max-heap=1G" "--server-libs" "--libdir" smp_lib_dir "cas" "stats")

[group('serve')]
serve port="8080" model_dir=".cache/models/Qwen2.5-3B-Instruct" dtype="q4_0" backend="auto" format="auto" workers="8" cfg_dir=config_dir: build-serve
    "{{ smp_serve_bin }}" "-:p{{ workers }},max-heap={{ gerbil_max_heap }}" serve --port "{{ port }}" --model-dir "{{ model_dir }}" --dtype "{{ dtype }}" --backend "{{ backend }}" --format "{{ format }}" --config-dir "{{ cfg_dir }}"

[group('serve')]
kontinuum *args: build-serve
    "{{ smp_serve_bin }}" {{ args }}

[group('serve')]
serve-dev port="8080" model_dir=".cache/models/Qwen2.5-3B-Instruct" dtype="q4_0" backend="auto" format="auto" workers="8" cfg_dir=config_dir: build-serve-libs
    KONTINUUM_PORT="{{ port }}" KONTINUUM_MODEL_DIR="{{ model_dir }}" KONTINUUM_DTYPE="{{ dtype }}" KONTINUUM_BACKEND="{{ backend }}" KONTINUUM_FORMAT="{{ format }}" KONTINUUM_CONFIG_DIR="{{ cfg_dir }}" \
      {{ smp_env }} "{{ smp_gerbil_bin }}/gxi" "-:p{{ workers }},max-heap={{ gerbil_max_heap }}" -e '(import "./server/http-plane/kontinuum.ss") (main "serve")'

[private]
_config cmd cfg_dir domain="":
    {{ smp_env }} "{{ smp_gerbil_bin }}/gxi" -e '(import :tao3k/kontinuum/runtime/config/cli-bridge) (let* ((d "{{ domain }}") (args (append (list "{{ cmd }}" "--config-dir" "{{ cfg_dir }}") (if (string=? d "") (quote ()) (list "--domain" d)))) (rc (run-kontinuum-config-subcommand! args))) (unless (= rc 0) (exit rc)))'

[group('serve')]
config-sync cfg_dir=config_dir: (_config "sync" cfg_dir)

[group('serve')]
config-check cfg_dir=config_dir: (_config "check" cfg_dir)

[group('serve')]
config-show cfg_dir=config_dir domain="serving": (_config "show" cfg_dir domain)
