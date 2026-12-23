# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

# Portable C11 header verification flags (zero tracked `.c` substrate files).
cpu_verify_cflags := env_var_or_default("KONTINUUM_CPU_CFLAGS", if os() == "macos" { "-O3 -std=c11 -Wall -Wextra -Werror" } else { "-O3 -std=c11 -D_POSIX_C_SOURCE=200809L -D_DEFAULT_SOURCE -Wall -Wextra -Werror" })

# Optional RDMA Verbs / Ascend P2P interconnect env bridge (resolved here in Just so
# Nix/Apple SDK un-pollution stays out of Scheme `csrc/build.ss`).
interconnect_env := if env_var_or_default("KONTINUUM_ENABLE_VERBS", "") == "1" {
    if os() == "macos" {
        "KONTINUUM_INTERCONNECT_CC='-isysroot " + `env -u SDKROOT -u DEVELOPER_DIR xcrun --show-sdk-path 2>/dev/null || true` + " -DKONTINUUM_HAVE_VERBS" + (if env_var_or_default("KONTINUUM_ENABLE_ASCEND_P2P", "") == "1" { " -DKONTINUUM_HAVE_ASCEND_P2P" } else { "" }) + "' KONTINUUM_INTERCONNECT_LD='-isysroot " + `env -u SDKROOT -u DEVELOPER_DIR xcrun --show-sdk-path 2>/dev/null || true` + " -lrdma'"
    } else {
        "KONTINUUM_INTERCONNECT_CC='-DKONTINUUM_HAVE_VERBS" + (if env_var_or_default("KONTINUUM_ENABLE_ASCEND_P2P", "") == "1" { " -DKONTINUUM_HAVE_ASCEND_P2P" } else { "" }) + "' KONTINUUM_INTERCONNECT_LD='-libverbs'"
    }
} else if env_var_or_default("KONTINUUM_ENABLE_ASCEND_P2P", "") == "1" {
    "KONTINUUM_INTERCONNECT_CC='-DKONTINUUM_HAVE_ASCEND_P2P'"
} else {
    ""
}

# Install/build dependencies via native `gerbil deps` (concurrent fetch + default CAS).
[group('dependency')]
[positional-arguments]
deps *args:
    @{{ darwin_env }} gerbil deps --install "$@"

# Single-source parallel Metal shader header codegen (Darwin only).
[group('build')]
generate-metal-shaders:
    @set -euo pipefail; [ "$(uname -s)" = "Darwin" ] || exit 0; \
    root="{{ justfile_directory() }}"; gen="{{ native_runtime_dir }}/generated"; mkdir -p "$gen"; \
    common="$root/dev/codegen/metal-shader-gen.ss $root/std/ops/byte-codec-ops.ss $root/std/ops/binary-cursor-ops.ss $root/kernel/tile-pipeline/features/msl-staging/shader-bundle-core.ss $root/kernel/tile-pipeline/features/msl-staging/msl-staging-core.ss $root/kernel/tile-pipeline/features/msl-staging/cross-backend-ast.ss $root/kernel/tile-pipeline/features/msl-staging/cross-backend-ast-kernels.ss $root/compiler/abi/gpu-dsl.ss $root/compiler/abi/c-ast.ss $root/compiler/abi/c/tree.ss"; \
    need=""; \
    check_grp() { local g="$1" s="$gen/.group-$1.stamp"; shift; \
      if [ ! -f "$s" ] || [ -n "$(find $common "$@" -newer "$s" 2>/dev/null | head -n 1)" ]; then need="${need}${g}"$'\n'; fi; }; \
    check_grp ptq1 $root/kernel/tile-pipeline/features/{shader-bundles,unary-quant-ast,decode-ssm-ast,attention-moe-ast,msl-staging}/*.ss; \
    check_grp core $root/kernel/tile-pipeline/features/{shader-bundles,decode-ssm-ast,msl-staging}/*.ss; \
    check_grp attn $root/kernel/tile-pipeline/features/{shader-bundles,attention-moe-ast}/*.ss; \
    check_grp quant $root/kernel/tile-pipeline/features/{shader-bundles,unary-quant-ast,decode-ssm-ast}/*.ss; \
    check_grp mla $root/kernel/tile-pipeline/features/{shader-bundles,attention-moe-ast,decode-ssm-ast,msl-staging}/*.ss; \
    check_grp vpt $root/kernel/tile-pipeline/features/vpt-shaders/*.ss; \
    need=$(printf '%s' "$need" | sed '/^$/d'); [ -n "$need" ] || exit 0; \
    printf '%s\n' $need | xargs -P 6 -n 1 bash -c '{{ run_env }} gerbil env gxi "'"$root"'/dev/codegen/metal-shader-gen.ss" --group="$1" "'"$gen"'" && touch "'"$gen"'/.group-$1.stamp"' _

# Build the blind Apple Metal actuator shared library (1 Objective-C `.m` file, 0 `.c` files).
[private]
build-native-lib: generate-metal-shaders
    @set -euo pipefail; \
    root="{{ justfile_directory() }}"; rt="{{ native_runtime_dir }}"; lib="{{ native_lib_path }}"; \
    mkdir -p "$rt"; \
    if [ "$(uname -s)" = "Darwin" ]; then \
      src="$root/csrc/backends/metal/metal_device_actuator.m"; \
      obj="$rt/backends_metal_metal_device_actuator.o"; dep="${obj}.d"; gen="$rt/generated"; \
      if [ ! -f "$lib" ] || [ ! -f "$obj" ] || [ -n "$(find "$src" "$root/csrc/include" "$root/csrc/backends/metal" "$gen" -name '*.m' -o -name '*.h' | xargs -I{} sh -c '[ "$1" -nt "$2" ] && echo 1' _ {} "$lib" | head -n 1)" ]; then \
        cc_cmd="cc"; command -v ccache >/dev/null 2>&1 && cc_cmd="ccache cc"; \
        {{ darwin_env }} $cc_cmd -O3 -fobjc-arc -Wall -Wextra -fPIC -MMD -MF "$dep" -c -I"$gen" -I"$root/csrc/include" -I"$root/csrc/backends/metal" -DKONT_ENABLE_METAL "$src" -o "$obj"; \
        {{ darwin_env }} cc -shared "$obj" -framework Accelerate -framework Metal -framework MetalPerformanceShaders -framework Foundation -lpthread -lm -install_name "$lib" -o "$lib"; \
      fi; \
    elif [ ! -f "$lib" ]; then \
      printf 'int kont_substrate_abi_version(void){return 13;}\n' | {{ darwin_env }} cc -x c -O2 -std=c11 -fPIC -shared - -o "$lib"; \
    fi

# Build the 13 GPU-only hardware FFI bindings via `build.ss --ffi` (default CAS).
[group('build')]
[positional-arguments]
build-substrate *args: build-native-lib
    @{{ interconnect_env }} {{ run_env }} gerbil env gxi build.ss --ffi compile "$@"

# Build all package mounts via native `gerbil build` (CAS, parallel & daemon ON by default).
[group('build')]
[positional-arguments]
build *args: build-substrate
    @{{ interconnect_env }} {{ run_env }} gerbil build "$@"

# Verify strictly portable POSIX C11 hardware/bounds headers (0 `.c` files in `csrc/`, CI gate).
[group('build')]
verify-portable-c11:
    @set -euo pipefail; \
    root="{{ justfile_directory() }}"; pdir=$(mktemp -d); trap 'rm -rf "$pdir"' EXIT; \
    test "$(find "$root/csrc" -name '*.c' | wc -l | tr -d ' ')" -eq 0; \
    for d in "$root/csrc"/*; do \
      [ -d "$d" ] || continue; bn=$(basename "$d"); \
      case "$bn" in backends|include) ;; *) echo "UNALLOWLISTED_CSRC_SUBDIR: $bn"; exit 1 ;; esac; \
    done; \
    for d in "$root/csrc/backends"/*; do \
      [ -d "$d" ] || continue; bn=$(basename "$d"); \
      case "$bn" in \
        metal) ;; \
        cuda|ascend|rocm|vulkan) \
          test "$(find "$d" -type f \( -name '*.c' -o -name '*.h' -o -name '*.cu' -o -name '*.cuh' -o -name '*.cc' -o -name '*.cpp' -o -name '*.hpp' -o -name '*.m' \) | wc -l | tr -d ' ')" -eq 0 ;; \
        *) echo "UNALLOWLISTED_BACKEND_SUBDIR: $bn"; exit 1 ;; \
      esac; \
    done; \
    {{ darwin_env }} cc {{ cpu_verify_cflags }} -I"$root/csrc/include" "$root/dev/verify-portable-c11.c" -o "$pdir/verify_portable_headers"; \
    "$pdir/verify_portable_headers"; \
    verbs_cc=""; verbs_flags=""; verbs_lib=""; \
    if [ "$(uname -s)" = "Darwin" ] && command -v xcrun >/dev/null 2>&1; then \
      sdk=$(xcrun --show-sdk-path 2>/dev/null || true); \
      if [ -n "$sdk" ] && [ -f "$sdk/usr/include/infiniband/verbs.h" ]; then \
        verbs_cc="xcrun clang"; verbs_flags="-isysroot $sdk"; verbs_lib="-lrdma"; \
      fi; \
    elif [ -f "/usr/include/infiniband/verbs.h" ]; then \
      verbs_cc="cc"; verbs_lib="-libverbs"; \
    fi; \
    if [ -n "$verbs_cc" ]; then \
      {{ darwin_env }} $verbs_cc $verbs_flags {{ cpu_verify_cflags }} -DKONTINUUM_HAVE_VERBS -DKONTINUUM_HAVE_ASCEND_P2P \
        -I"$root/csrc/include" "$root/dev/verify-portable-c11.c" $verbs_lib -o "$pdir/verify_verbs_headers"; \
      "$pdir/verify_verbs_headers"; \
    fi

# Package self-contained relocatable workstation bundle.
[group('build')]
package-workstation out_dir="dist": build-serve
    @bash "{{ justfile_directory() }}/dev/package-workstation.sh" "{{ out_dir }}"

# Clean package build artifacts via native `gerbil clean`.
[group('build')]
clean:
    @gerbil clean || true
    @rm -rf "{{ native_runtime_dir }}"
