# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

# Portable C11 header verification flags (zero tracked `.c` substrate files).
cpu_verify_cflags := env_var_or_default("KONTINUUM_CPU_CFLAGS", if os() == "macos" { "-O3 -std=c11 -Wall -Wextra -Werror" } else { "-O3 -std=c11 -D_POSIX_C_SOURCE=200809L -D_DEFAULT_SOURCE -Wall -Wextra -Werror" })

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
    @{{ run_env }} gerbil env gxi build.ss --ffi compile "$@"

# Build all package mounts via native `gerbil build` (CAS, parallel & daemon ON by default).
[group('build')]
[positional-arguments]
build *args: build-substrate
    @{{ run_env }} gerbil build "$@"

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
    printf '%s\n' \
      '#include <assert.h>' '#include <stdio.h>' \
      '#include "kont_gpu_device.h"' '#include "kont_gpu_dispatch.h"' \
      '#include "kont_interconnect_actuator.h"' \
      '#include "kont_silicon_concurrency.h"' '#include "kont_container_bounds.h"' \
      '#include "kont_hotpath_kernels.h"' \
      '_Static_assert(sizeof(kont_gpu_dispatch_t) == 256, "256B blind GPU dispatch tape");' \
      '_Static_assert(sizeof(kont_ic_desc_t) == 16, "16B blind interconnect descriptor");' \
      '_Static_assert(offsetof(kont_ic_ring_t, mmio_doorbells) == KONT_IC_RING_TELEM_OFF, "telemetry offset 384");' \
      '_Static_assert(sizeof(kont_ic_qp_cmd_t) == 64 && offsetof(kont_ic_qp_mailbox_t, peer_cmds) == 160, "QP mailbox layout");' \
      'int main(void) {' \
      '  assert(kont_gguf_cursor_can_advance(16, 64, 48) == 1);' \
      '  assert(kont_gguf_cursor_can_advance(16, 64, 49) == 0);' \
      '  assert(kont_m16_bpe_heap_cap_sufficient(32, 93) == 1);' \
      '  assert(kont_m16_bpe_heap_cap_sufficient(32, 10) == 0);' \
      '  kont_ic_handle_t *h = kont_ic_open(KONT_IC_PROV_STILL_LOOPBACK, "", 10);' \
      '  assert(h != NULL);' \
      '  for (uint32_t i = 0; i < 31; ++i) assert(kont_ic_post_tx(h, KONT_IC_POST_DEFER_DOORBELL, 0, 0x100000u, 4096u, i) == KONT_IC_OK);' \
      '  assert(atomic_load(&h->ring->mmio_doorbells) == 0u && atomic_load(&h->ring->wrs_posted) == 31u);' \
      '  assert(kont_ic_post_tx(h, 0u, 0, 0x100000u, 4096u, 31u) == KONT_IC_OK);' \
      '  assert(atomic_load(&h->ring->mmio_doorbells) == 1u && atomic_load(&h->ring->wrs_posted) == 32u && atomic_load(&h->ring->coalesced_flushes) == 1u);' \
      '  kont_ic_qp_cmd_t cmd = {0}; cmd.magic = KONT_IC_QP_CMD_MAGIC; cmd.remote_qpn = 0x201u; cmd.remote_psn = 7u; cmd.path_mtu = 5u; cmd.connect_epoch = 1u;' \
      '  cmd.target_state = KONT_IC_QP_STATE_RTS;' \
      '  assert(kont_ic_write_slice(h, KONT_IC_QP_MBOX_OFF + 160u, (const uint8_t *)&cmd, 64u) == 0);' \
      '  assert(kont_ic_post_tx(h, KONT_IC_POST_QP_CONNECT, 0, KONT_IC_QP_MBOX_OFF + 160u, 64u, 0) == KONT_IC_ERR_INTEGRITY);' \
      '  for (uint32_t st = KONT_IC_QP_STATE_INIT; st <= KONT_IC_QP_STATE_RTS; ++st) {' \
      '    cmd.target_state = st; assert(kont_ic_write_slice(h, KONT_IC_QP_MBOX_OFF + 160u, (const uint8_t *)&cmd, 64u) == 0);' \
      '    assert(kont_ic_post_tx(h, KONT_IC_POST_QP_CONNECT, 0, KONT_IC_QP_MBOX_OFF + 160u, 64u, 0) == KONT_IC_OK);' \
      '  }' \
      '  uint32_t cur_st = 0; assert(kont_ic_read_slice(h, KONT_IC_QP_MBOX_OFF + 112u, (uint8_t *)&cur_st, 4u) == 0 && cur_st == KONT_IC_QP_STATE_RTS);' \
      '  kont_ic_close(h);' \
      '  puts("PORTABLE_C11_HEADERS_AND_BOUNDARY_OK (0 .c files in csrc/, 256B GPU tape, 32:1 C11 chained-WR, QP mailbox & bounds verified)");' \
      '  return 0;' '}' \
      | {{ darwin_env }} cc -x c {{ cpu_verify_cflags }} -I"$root/csrc/include" - -o "$pdir/verify_portable_headers"; \
    "$pdir/verify_portable_headers"

# Package self-contained relocatable workstation bundle.
[group('build')]
package-workstation out_dir="dist": build-serve
    @bash "{{ justfile_directory() }}/dev/package-workstation.sh" "{{ out_dir }}"

# Clean package build artifacts via native `gerbil clean`.
[group('build')]
clean:
    @gerbil clean || true
    @rm -rf "{{ native_runtime_dir }}"
