# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

# Server build, runtime & config facade on native Gerbil (auto-managed CAS,
# stage0-zygote & idle-TTL host coordinator — no manual background daemons).

serve_bin := GERBIL_PATH + "/bin/kontinuum"
build_max_heap := env_var_or_default("KONTINUUM_BUILD_MAX_HEAP", "6G")
config_dir := env_var_or_default("KONTINUUM_CONFIG_DIR", justfile_directory() + "/.data/config")
build_gxi := run_env + " gerbil env gxi \"-:p" + GERBIL_BUILD_CORES + ",max-heap=" + build_max_heap + "\""

[group('serve')]
[positional-arguments]
build-serve-libs *args: build-native-lib
    @{{ build_gxi }} build.ss --server-libs compile "$@"

[group('serve')]
[positional-arguments]
build-serve *args: build-native-lib
    @{{ build_gxi }} build.ss --server compile "$@"

[group('serve')]
[positional-arguments]
build-serve-debug *args: build-native-lib
    @{{ build_gxi }} build.ss --server compile --debug "$@"

[group('serve')]
serve-cas-stats:
    @{{ build_gxi }} build.ss --server-libs cas stats

[group('serve')]
serve port="8080" model_dir=".cache/models/Qwen2.5-3B-Instruct" dtype="q4_0" backend="auto" format="auto" workers="8" cfg_dir=config_dir: build-serve
    @"{{ serve_bin }}" "-:p{{ workers }},max-heap={{ gerbil_max_heap }}" serve --port "{{ port }}" --model-dir "{{ model_dir }}" --dtype "{{ dtype }}" --backend "{{ backend }}" --format "{{ format }}" --config-dir "{{ cfg_dir }}"

[group('serve')]
[positional-arguments]
kontinuum *args: build-serve
    @"{{ serve_bin }}" "$@"

[group('serve')]
serve-dev port="8080" model_dir=".cache/models/Qwen2.5-3B-Instruct" dtype="q4_0" backend="auto" format="auto" workers="8" cfg_dir=config_dir: build-serve-libs
    @KONTINUUM_PORT="{{ port }}" KONTINUUM_MODEL_DIR="{{ model_dir }}" KONTINUUM_DTYPE="{{ dtype }}" KONTINUUM_BACKEND="{{ backend }}" KONTINUUM_FORMAT="{{ format }}" KONTINUUM_CONFIG_DIR="{{ cfg_dir }}" \
      {{ run_env }} gerbil env gxi "-:p{{ workers }},max-heap={{ gerbil_max_heap }}" -e '(import "./server/http-plane/kontinuum.ss") (main "serve")'

[private]
_config cmd cfg_dir domain="":
    @{{ run_env }} gerbil env gxi -e '(import :tao3k/kontinuum/runtime/config/cli-bridge) (let* ((d "{{ domain }}") (args (append (list "{{ cmd }}" "--config-dir" "{{ cfg_dir }}") (if (string=? d "") (quote ()) (list "--domain" d)))) (rc (run-kontinuum-config-subcommand! args))) (unless (= rc 0) (exit rc)))'

[group('serve')]
config-sync cfg_dir=config_dir: (_config "sync" cfg_dir)

[group('serve')]
config-check cfg_dir=config_dir: (_config "check" cfg_dir)

[group('serve')]
config-show cfg_dir=config_dir domain="serving": (_config "show" cfg_dir domain)
