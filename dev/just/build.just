# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

# Auto-discovered portable OS-agnostic C11 substrate sources (zero manual source lists).
# Shared identically across Linux (CPU/CUDA/Ascend/ROCm) and macOS (CPU/Metal) builds.
c_portable_dirs := "csrc/core csrc/verify csrc/formats csrc/tokenizers csrc/backends/cpu csrc/backends/linear"
cpu_verify_cflags := env_var_or_default("KONTINUUM_CPU_CFLAGS", if os() == "macos" { "-O3 -std=c11 -Wall -Wextra -Werror" } else { "-O3 -std=c11 -D_POSIX_C_SOURCE=200809L -D_DEFAULT_SOURCE -Wall -Wextra -Werror" })
cpu_expected_isa := env_var_or_default("KONTINUUM_EXPECTED_ISA", "")
cpu_verify_scalar := env_var_or_default("KONTINUUM_VERIFY_SCALAR", "1")

[private]
prepare-store:
    mkdir -p "{{ gerbil_path }}/lib" "{{ smp_gerbil_path }}/lib" "{{ smp_lib_dir }}" "{{ gerbil_path }}/bin" "{{ native_runtime_dir }}"
    if [ ! -e "{{ gerbil_path }}/pkg" ] && [ "{{ lab_cohort_root }}" != "{{ gerbil_path }}" ] && [ -d "{{ lab_cohort_root }}/pkg" ]; then ln -s "{{ lab_cohort_root }}/pkg" "{{ gerbil_path }}/pkg"; fi

# Install standalone dependency cohort via agentic-ai-lab (Gerbil package root).
[group('dependency')]
deps:
    mkdir -p "{{ gerbil_path }}"
    if [ -L "{{ gerbil_path }}/pkg" ]; then rm "{{ gerbil_path }}/pkg"; fi
    GERBIL_PATH="{{ gerbil_path }}" GERBIL_LOADPATH="{{ kontinuum_loadpath }}" {{ darwin_env }} gerbil {{ gerbil_runtime_opts }} deps --install

# Single-source build-time Metal shader header codegen (ADR-0071 Pillar III,
# `REQ-SINGLE-SOURCE-KERNEL-CODEGEN`, `shadow_handwritten_count == 0`):
# Emits ALL 31 `.gerbil/runtime/generated/shaders_*.gen.h` headers directly from
# `kernel/tile-pipeline/*-ast.ss` CSTs across 5 parallel domain groups when missing or stale.
[group('build')]
generate-metal-shaders: prepare-store
    @set -euo pipefail; \
    if [ "$(uname -s)" != "Darwin" ]; then exit 0; fi; \
    root="{{ justfile_directory() }}"; gen_dir="{{ native_runtime_dir }}/generated"; \
    mkdir -p "$gen_dir"; \
    common_deps="$root/dev/codegen/metal-shader-gen.ss $root/kernel/tile-pipeline/shader-bundle-core.ss $root/kernel/tile-pipeline/msl-staging-core.ss $root/kernel/tile-pipeline/cross-backend-ast.ss $root/kernel/tile-pipeline/cross-backend-ast-kernels.ss $root/compiler/abi/gpu-dsl.ss $root/compiler/abi/c-ast.ss $root/compiler/abi/c/tree.ss"; \
    group_stale() { \
      local grp="$1" outs="$2" deps="$3"; \
      local stamp="$gen_dir/.group-${grp}.stamp"; \
      if [ ! -f "$stamp" ]; then return 0; fi; \
      for out in $outs; do if [ ! -f "$out" ]; then return 0; fi; done; \
      for dep in $common_deps $deps; do \
        if [ "$dep" -nt "$stamp" ]; then return 0; fi; \
      done; \
      return 1; \
    }; \
    need_groups=""; \
    if group_stale ptq1 \
      "$gen_dir/shaders_ptq1_s18_roofline.gen.h $gen_dir/shaders_ptq1_s20_pretrans.gen.h $gen_dir/shaders_ptq1_x3_fast.gen.h $gen_dir/shaders_ptq1_x3_strict.gen.h $gen_dir/shaders_looped_depth.gen.h $gen_dir/shaders_hybrid_ssm.gen.h $gen_dir/shaders_hybrid_ssm_27b.gen.h $gen_dir/shaders_q2t_bm8_fast.gen.h $gen_dir/shaders_q2t_bm8_audit.gen.h $gen_dir/shaders_ptq1_b1_fast.gen.h $gen_dir/shaders_ptq1_fast.gen.h $gen_dir/shaders_ptq1_amx.gen.h" \
      "$root/kernel/tile-pipeline/shader-bundles-unary-quant.ss $root/kernel/tile-pipeline/unary-quant-roofline-ast.ss $root/kernel/tile-pipeline/unary-quant-pretrans-ast.ss $root/kernel/tile-pipeline/unary-quant-amx-ast.ss $root/kernel/tile-pipeline/unary-quant-fast-ast.ss $root/kernel/tile-pipeline/unary-quant-strict-ast.ss $root/kernel/tile-pipeline/unary-quant-single-batch-fast-ast.ss $root/kernel/tile-pipeline/unary-quant-alg-ast.ss $root/kernel/tile-pipeline/unary-quant-amx-wide-k-ast.ss $root/kernel/tile-pipeline/looped-depth-ast.ss $root/kernel/tile-pipeline/ssm-ast.ss $root/kernel/tile-pipeline/ssm-ast-ops.ss $root/kernel/tile-pipeline/hybrid-ssm-ast.ss $root/kernel/tile-pipeline/hybrid-ssm-dense-ast.ss $root/kernel/tile-pipeline/ternary-quant-tile-ast.ss $root/kernel/tile-pipeline/msl-staging.ss $root/kernel/tile-pipeline/msl-staging-fwht.ss $root/kernel/tile-pipeline/qwen-hybrid-ops-ast.ss"; then \
      need_groups="${need_groups}ptq1"$'\n'; \
    fi; \
    if group_stale core \
      "$gen_dir/shaders_gemm.gen.h $gen_dir/shaders_f16_gemm.gen.h $gen_dir/shaders_decode_fast.gen.h $gen_dir/shaders_p3b_decode.gen.h $gen_dir/shaders_q2t.gen.h $gen_dir/shaders_spec_tree.gen.h $gen_dir/shaders_p3c_decode_bw.gen.h $gen_dir/shaders_idwr.gen.h" \
      "$root/kernel/tile-pipeline/shader-bundles-core.ss $root/kernel/tile-pipeline/stratum-tile.ss $root/kernel/tile-pipeline/tile-algebra.ss $root/kernel/tile-pipeline/gemm-core-ast.ss $root/kernel/tile-pipeline/half-gemm-ast.ss $root/kernel/tile-pipeline/decode-fast-ast.ss $root/kernel/tile-pipeline/decode-stage-b-ast.ss $root/kernel/tile-pipeline/ternary-quant-core-ast.ss $root/kernel/tile-pipeline/ternary-quant-core-amx-ast.ss $root/kernel/tile-pipeline/spec-tree-ast.ss $root/kernel/tile-pipeline/decode-stage-bw-ast.ss $root/kernel/tile-pipeline/option-interact-ast.ss $root/kernel/tile-pipeline/openjev-head-ast.ss"; then \
      need_groups="${need_groups}core"$'\n'; \
    fi; \
    if group_stale attn \
      "$gen_dir/shaders_attn.gen.h $gen_dir/shaders_flash_gqa.gen.h $gen_dir/shaders_lineage_gqa.gen.h $gen_dir/shaders_flash_gqa_d256.gen.h $gen_dir/shaders_lineage_gqa_d256.gen.h" \
      "$root/kernel/tile-pipeline/shader-bundles-attn.ss $root/kernel/tile-pipeline/attn-core-ast.ss $root/kernel/tile-pipeline/flash-gqa-ast.ss $root/kernel/tile-pipeline/lineage-gqa-ast.ss $root/kernel/tile-pipeline/flash-gqa-wide-ast.ss $root/kernel/tile-pipeline/lineage-gqa-wide-ast.ss"; then \
      need_groups="${need_groups}attn"$'\n'; \
    fi; \
    if group_stale quant \
      "$gen_dir/shaders_dequant_traits.gen.h $gen_dir/shaders_quant_ext.gen.h $gen_dir/shaders_fused_ext.gen.h $gen_dir/shaders_fused_p3.gen.h" \
      "$root/kernel/tile-pipeline/shader-bundles-quant.ss $root/kernel/tile-pipeline/dequant-traits-ast.ss $root/kernel/tile-pipeline/quant-ext-ast.ss $root/kernel/tile-pipeline/fused-ext-ast.ss $root/kernel/tile-pipeline/fused-decode-stage-ast.ss"; then \
      need_groups="${need_groups}quant"$'\n'; \
    fi; \
    if group_stale mla \
      "$gen_dir/shaders_mla_moe.gen.h $gen_dir/shaders_moe_router.gen.h $gen_dir/shaders_mla_amx.gen.h $gen_dir/shaders_moe_fused.gen.h $gen_dir/shaders_qwen4_moe.gen.h" \
      "$root/kernel/tile-pipeline/shader-bundles-mla.ss $root/kernel/tile-pipeline/mla-moe-ast.ss $root/kernel/tile-pipeline/moe-router-ast.ss $root/kernel/tile-pipeline/mla-amx-ast.ss $root/kernel/tile-pipeline/moe-fused-ast.ss $root/kernel/tile-pipeline/qwen-moe-ast.ss $root/kernel/tile-pipeline/qwen-moe-layer-ast.ss $root/kernel/tile-pipeline/stratum-tile.ss $root/kernel/tile-pipeline/tile-algebra.ss"; then \
      need_groups="${need_groups}mla"$'\n'; \
    fi; \
    if group_stale vpt \
      "$gen_dir/shaders_vpt_moe.gen.h" \
      "$root/kernel/tile-pipeline/shader-bundles-vpt.ss $(echo $root/kernel/tile-pipeline/vpt-shaders/*.ss)"; then \
      need_groups="${need_groups}vpt"$'\n'; \
    fi; \
    if [ -n "$(printf '%s' "$need_groups" | sed '/^$/d')" ]; then \
      if [ -n "{{ smp_gerbil_bin }}" ] && [ -x "{{ smp_gerbil_bin }}/gxi" ]; then \
        smp_core_fresh=1; \
        for core_m in compiler/abi/c/tree compiler/abi/c/audit compiler/abi/c-ast compiler/abi/gpu-dsl kernel/tile-pipeline/msl-staging-core; do \
          if [ ! -f "{{ smp_lib_dir }}/tao3k/kontinuum/${core_m}.ssi" ] || [ "$root/${core_m}.ss" -nt "{{ smp_lib_dir }}/tao3k/kontinuum/${core_m}.ssi" ]; then smp_core_fresh=0; break; fi; \
        done; \
        gen_lp="$root:{{ smp_lib_dir }}:{{ smp_gerbil_path }}/lib"; \
        if [ "$smp_core_fresh" -eq 1 ]; then gen_lp="{{ smp_lib_dir }}:{{ smp_gerbil_path }}/lib:$root"; fi; \
        printf '%s' "$need_groups" | sed '/^$/d' | xargs -P 5 -n 1 bash -c \
          'set -euo pipefail; GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib" GERBIL_LOADPATH="'"$gen_lp"'" {{ darwin_env }} "{{ smp_gerbil_bin }}/gxi" "'"$root"'/dev/codegen/metal-shader-gen.ss" --group="$1" "'"$gen_dir"'" && touch "'"$gen_dir"'/.group-$1.stamp"' _; \
      else \
        printf '%s' "$need_groups" | sed '/^$/d' | xargs -P 5 -n 1 bash -c \
          'set -euo pipefail; GERBIL_PATH="{{ gerbil_path }}" GERBIL_LOADPATH="'"$root"':{{ kontinuum_loadpath }}" {{ darwin_env }} gxi "'"$root"'/dev/codegen/metal-shader-gen.ss" --group="$1" "'"$gen_dir"'" && touch "'"$gen_dir"'/.group-$1.stamp"' _; \
      fi; \
    fi

# Build the modular audited C11 + pluggable backend native shared library
# (per-file `-MMD -MF` header dependency tracking + content-addressed `.o` cache
# under `.cache/cc-obj/` + transparent `ccache` + parallel across GERBIL_BUILD_CORES).
[private]
build-native-lib: generate-metal-shaders
    @set -euo pipefail; \
    root="{{ justfile_directory() }}"; rt="{{ native_runtime_dir }}"; lib="{{ native_lib_path }}"; jobs="{{ GERBIL_BUILD_CORES }}"; \
    obj_cache="$root/.cache/cc-obj"; mkdir -p "$obj_cache"; \
    cc_prefix=""; if command -v ccache >/dev/null 2>&1; then cc_prefix="ccache "; fi; \
    c_srcs=$(find {{ c_portable_dirs }} -name '*.c' | sort); \
    m_srcs=""; \
    if [ "$(uname -s)" = "Darwin" ]; then m_srcs=$(find csrc/backends/metal csrc/backends/linear -name '*.m' | sort); fi; \
    dep_stale() { \
      local src="$1" obj="$2" dep="$2.d"; \
      if [ ! -f "$obj" ] || [ "$src" -nt "$obj" ] || [ ! -f "$dep" ]; then return 0; fi; \
      local hdrs; hdrs=$(tr '\n' ' ' < "$dep" | sed 's/\\ / /g; s/^[^:]*://'); \
      for h in $hdrs; do \
        if [ ! -f "$h" ] || [ "$h" -nt "$obj" ]; then return 0; fi; \
      done; \
      return 1; \
    }; \
    need_c=""; need_m=""; objs=""; need_link=0; \
    for src in $c_srcs; do \
      rel="${src#csrc/}"; obj="$rt/$(echo "${rel%.c}" | tr '/' '_').o"; objs="${objs} ${obj}"; \
      if dep_stale "$root/$src" "$obj"; then \
        need_c="${need_c}${src}"$'\n'; need_link=1; \
      elif [ ! -f "$lib" ] || [ "$obj" -nt "$lib" ]; then need_link=1; fi; \
    done; \
    for msrc in $m_srcs; do \
      rel="${msrc#csrc/}"; mobj="$rt/$(echo "${rel%.m}" | tr '/' '_').o"; objs="${objs} ${mobj}"; \
      if dep_stale "$root/$msrc" "$mobj"; then \
        need_m="${need_m}${msrc}"$'\n'; need_link=1; \
      elif [ ! -f "$lib" ] || [ "$mobj" -nt "$lib" ]; then need_link=1; fi; \
    done; \
    if [ "$(uname -s)" = "Darwin" ]; then \
      if [ -n "$(printf '%s' "$need_c" | sed '/^$/d')" ]; then \
        printf '%s' "$need_c" | sed '/^$/d' | {{ darwin_env }} xargs -P "$jobs" -n 1 bash -c ' \
          set -euo pipefail; src="$1"; rel="${src#csrc/}"; obj="'"$rt"'/$(echo "${rel%.c}" | tr "/" "_").o"; dep="${obj}.d"; cache="'"$obj_cache"'"; \
          flags="-O3 -std=c11 -Wall -Wextra -fPIC -I\"'"$root"'/csrc/include\" -I\"'"$root"'/csrc/core\" -I\"'"$root"'/csrc/tokenizers\" -DKONT_ENABLE_ACCELERATE -DKONT_ENABLE_METAL"; \
          if [ -n "'"$cc_prefix"'" ]; then \
            ccache cc -O3 -std=c11 -Wall -Wextra -fPIC -MMD -MF "$dep" -c -I"'"$root"'/csrc/include" -I"'"$root"'/csrc/core" -I"'"$root"'/csrc/tokenizers" -DKONT_ENABLE_ACCELERATE -DKONT_ENABLE_METAL "'"$root"'/${src}" -o "$obj"; \
          else \
            key=$( (printf "c:%s\n" "$flags"; cc -E -P -std=c11 -I"'"$root"'/csrc/include" -I"'"$root"'/csrc/core" -I"'"$root"'/csrc/tokenizers" -DKONT_ENABLE_ACCELERATE -DKONT_ENABLE_METAL "'"$root"'/${src}") | shasum -a 256 | awk "{print \$1}" ); \
            if [ -f "$cache/$key.o" ] && [ -f "$cache/$key.d" ]; then \
              cp -f "$cache/$key.o" "$obj"; cp -f "$cache/$key.d" "$dep"; touch "$obj" "$dep"; \
            else \
              cc -O3 -std=c11 -Wall -Wextra -fPIC -MMD -MF "$dep" -c -I"'"$root"'/csrc/include" -I"'"$root"'/csrc/core" -I"'"$root"'/csrc/tokenizers" -DKONT_ENABLE_ACCELERATE -DKONT_ENABLE_METAL "'"$root"'/${src}" -o "$obj"; \
              cp -f "$obj" "$cache/$key.o.tmp.$$" && mv -f "$cache/$key.o.tmp.$$" "$cache/$key.o"; \
              cp -f "$dep" "$cache/$key.d.tmp.$$" && mv -f "$cache/$key.d.tmp.$$" "$cache/$key.d"; \
            fi; \
          fi' _; \
      fi; \
      if [ -n "$(printf '%s' "$need_m" | sed '/^$/d')" ]; then \
        printf '%s' "$need_m" | sed '/^$/d' | {{ darwin_env }} xargs -P "$jobs" -n 1 bash -c ' \
          set -euo pipefail; msrc="$1"; rel="${msrc#csrc/}"; mobj="'"$rt"'/$(echo "${rel%.m}" | tr "/" "_").o"; dep="${mobj}.d"; cache="'"$obj_cache"'"; gen="'"$rt"'/generated"; \
          if [ -n "'"$cc_prefix"'" ]; then \
            ccache cc -O3 -fobjc-arc -Wall -Wextra -fPIC -MMD -MF "$dep" -c -I"$gen" -I"'"$root"'/csrc/include" -I"'"$root"'/csrc/core" -I"'"$root"'/csrc/backends/metal" -DKONT_ENABLE_METAL "'"$root"'/${msrc}" -o "$mobj"; \
          else \
            key=$( (printf "m:arc:O3\n"; cc -E -P -fobjc-arc -I"$gen" -I"'"$root"'/csrc/include" -I"'"$root"'/csrc/core" -I"'"$root"'/csrc/backends/metal" -DKONT_ENABLE_METAL "'"$root"'/${msrc}") | shasum -a 256 | awk "{print \$1}" ); \
            if [ -f "$cache/$key.o" ] && [ -f "$cache/$key.d" ]; then \
              cp -f "$cache/$key.o" "$mobj"; cp -f "$cache/$key.d" "$dep"; touch "$mobj" "$dep"; \
            else \
              cc -O3 -fobjc-arc -Wall -Wextra -fPIC -MMD -MF "$dep" -c -I"$gen" -I"'"$root"'/csrc/include" -I"'"$root"'/csrc/core" -I"'"$root"'/csrc/backends/metal" -DKONT_ENABLE_METAL "'"$root"'/${msrc}" -o "$mobj"; \
              cp -f "$mobj" "$cache/$key.o.tmp.$$" && mv -f "$cache/$key.o.tmp.$$" "$cache/$key.o"; \
              cp -f "$dep" "$cache/$key.d.tmp.$$" && mv -f "$cache/$key.d.tmp.$$" "$cache/$key.d"; \
            fi; \
          fi' _; \
      fi; \
      if [ "$need_link" -eq 1 ] || [ ! -f "$lib" ]; then \
        {{ darwin_env }} cc -shared ${objs} \
          -framework Accelerate -framework Metal -framework MetalPerformanceShaders -framework Foundation -lpthread -lm \
          -install_name "$lib" -o "$lib"; \
      fi; \
      wbin="$rt/kontinuum-metal-eval-worker"; wsrc="$root/csrc/backends/metal/kontinuum_metal_eval_worker.c"; \
      if [ ! -f "$wbin" ] || [ "$wsrc" -nt "$wbin" ] || [ "$lib" -nt "$wbin" ]; then \
        {{ darwin_env }} cc -O3 -std=c11 -Wall -Wextra -I"$root/csrc/include" "$wsrc" \
          -L"$rt" -lkontinuum_substrate -Wl,-rpath,"$rt" -o "$wbin"; \
      fi; \
    else \
      if [ -n "$(printf '%s' "$need_c" | sed '/^$/d')" ]; then \
        printf '%s' "$need_c" | sed '/^$/d' | {{ darwin_env }} xargs -P "$jobs" -n 1 bash -c ' \
          set -euo pipefail; src="$1"; rel="${src#csrc/}"; obj="'"$rt"'/$(echo "${rel%.c}" | tr "/" "_").o"; dep="${obj}.d"; \
          '"$cc_prefix"'cc -O3 -std=c11 -D_POSIX_C_SOURCE=200809L -D_DEFAULT_SOURCE -Wall -Wextra -fPIC -MMD -MF "$dep" -c \
            -I"'"$root"'/csrc/include" -I"'"$root"'/csrc/core" -I"'"$root"'/csrc/tokenizers" \
            "'"$root"'/${src}" -o "${obj}"' _; \
      fi; \
      if [ "$need_link" -eq 1 ] || [ ! -f "$lib" ]; then \
        {{ darwin_env }} cc -shared ${objs} -lpthread -lm -o "$lib"; \
      fi; \
    fi

# Build the modular audited C11 + pluggable backend engine substrate library & Gerbil FFI.
[group('build')]
build-substrate: build-native-lib
    KONTINUUM_SRCDIR="{{ justfile_directory() }}" KONTINUUM_SMP_LIBDIR="{{ gerbil_path }}/lib" KONTINUUM_BINDIR="{{ gerbil_path }}/bin" KONTINUUM_SMP_BUILD_DEPS="{{ gerbil_path }}/host-ffi-build-deps" KONTINUUM_NATIVE_RUNTIME_DIR="{{ native_runtime_dir }}" KONTINUUM_SMP_RPATH="" \
      GERBIL_PATH="{{ gerbil_path }}" GERBIL_LOADPATH="{{ kontinuum_loadpath }}" {{ darwin_env }} \
      gxi dev/build-smp-serve.ss --ffi-only

# Verify strictly portable POSIX C11 substrate (ZERO Metal/Accelerate) + native SIMD, scalar, CUDA CI & accelerator backends.
# Single unified gate invoked identically locally and from GitHub Actions CI (parallel compile + parallel verifier wave).
[group('build')]
verify-portable-c11: prepare-store
    @set -euo pipefail; \
    root="{{ justfile_directory() }}"; pdir="{{ native_runtime_dir }}/portable-check"; jobs="{{ GERBIL_BUILD_CORES }}"; \
    rm -rf "$pdir"; mkdir -p "$pdir/objs" "$pdir/scalar" "$pdir/logs"; \
    trap 'rm -rf "$pdir"' EXIT; \
    srcs=$(find {{ c_portable_dirs }} csrc/backends/ascend csrc/backends/rocm csrc/backends/vulkan -name '*.c' | sort); \
    objs=""; \
    for src in $srcs; do rel="${src#csrc/}"; objs="${objs} $pdir/objs/$(echo "${rel%.c}" | tr '/' '_').o"; done; \
    printf '%s\n' $srcs | {{ darwin_env }} xargs -P "$jobs" -n 1 bash -c ' \
      set -euo pipefail; src="$1"; rel="${src#csrc/}"; obj="'"$pdir"'/objs/$(echo "${rel%.c}" | tr "/" "_").o"; \
      cc {{ cpu_verify_cflags }} -fPIC -c \
        -I"'"$root"'/csrc/include" -I"'"$root"'/csrc/core" -I"'"$root"'/csrc/tokenizers" \
        "'"$root"'/${src}" -o "${obj}"' _; \
    REF_PLUG="$pdir/libkont_ref_provider_plugin.{{ native_lib_ext }}"; \
    {{ darwin_env }} cc {{ cpu_verify_cflags }} -fPIC -shared -I"$root/csrc/include" \
      "$root/csrc/tools/kontinuum_provider_plugin_ref.c" -o "$REF_PLUG" & p_plug=$!; \
    {{ darwin_env }} cc -shared ${objs} -lpthread -lm -o "$pdir/libkontinuum_portable.{{ native_lib_ext }}" & p_lib=$!; \
    p_sc_objs=""; \
    if [ "{{ cpu_verify_scalar }}" = "1" ]; then \
      printf '%s\n' backends/cpu/cpu_kernels core/hybrid_ssm_cpu core/mla_moe | {{ darwin_env }} xargs -P 3 -n 1 bash -c ' \
        set -euo pipefail; ssrc="$1"; \
        cc {{ cpu_verify_cflags }} -DKONT_CPU_FORCE_SCALAR -fPIC -c \
          -I"'"$root"'/csrc/include" -I"'"$root"'/csrc/core" \
          "'"$root"'/csrc/${ssrc}.c" -o "'"$pdir"'/scalar/$(echo "$ssrc" | tr "/" "_").o"' _ & p_sc_objs=$!; \
    fi; \
    wait "$p_plug"; wait "$p_lib"; \
    if [ -n "$p_sc_objs" ]; then wait "$p_sc_objs"; fi; \
    scalar_objs=""; \
    if [ "{{ cpu_verify_scalar }}" = "1" ]; then \
      for o in $objs; do \
        bn=$(basename "$o"); \
        if [ -f "$pdir/scalar/$bn" ]; then scalar_objs="${scalar_objs} $pdir/scalar/$bn"; else scalar_objs="${scalar_objs} $o"; fi; \
      done; \
    fi; \
    ( {{ darwin_env }} cc {{ cpu_verify_cflags }} -I"$root/csrc/include" \
        "$root/csrc/tools/verify_portable_cpu.c" ${objs} -lpthread -lm -o "$pdir/verify_portable_native" && \
      KONTINUUM_REF_PROVIDER_PLUGIN_SO="$REF_PLUG" "$pdir/verify_portable_native" \
    ) >"$pdir/logs/native.log" 2>&1 & p_nat=$!; \
    p_sca=""; \
    if [ "{{ cpu_verify_scalar }}" = "1" ]; then \
      ( {{ darwin_env }} cc {{ cpu_verify_cflags }} -I"$root/csrc/include" \
          "$root/csrc/tools/verify_portable_cpu.c" ${scalar_objs} -lpthread -lm -o "$pdir/verify_portable_scalar" && \
        KONTINUUM_REF_PROVIDER_PLUGIN_SO="$REF_PLUG" "$pdir/verify_portable_scalar" \
      ) >"$pdir/logs/scalar.log" 2>&1 & p_sca=$!; \
    fi; \
    ( {{ darwin_env }} c++ -O3 -std=c++17 -Wall -Wextra -Werror \
        -I"$root/csrc/include" -I"$root/csrc/core" -I"$root/csrc/verify" \
        "$root/csrc/tools/verify_cuda_vmm_ci.cc" ${objs} -lpthread -lm -o "$pdir/verify_cuda_vmm_ci" && \
      KONTINUUM_REF_PROVIDER_PLUGIN_SO="$REF_PLUG" "$pdir/verify_cuda_vmm_ci" \
    ) >"$pdir/logs/cuda.log" 2>&1 & p_cuda=$!; \
    ( {{ darwin_env }} cc {{ cpu_verify_cflags }} \
        -I"$root/csrc/include" -I"$root/csrc/core" -I"$root/csrc/verify" \
        "$root/csrc/tools/verify_accel_backends_ci.c" ${objs} -lpthread -lm -o "$pdir/verify_accel_backends_ci" && \
      "$pdir/verify_accel_backends_ci" \
    ) >"$pdir/logs/accel.log" 2>&1 & p_acc=$!; \
    fail=0; \
    wait "$p_nat" || fail=1; \
    if [ -n "$p_sca" ]; then wait "$p_sca" || fail=1; fi; \
    wait "$p_cuda" || fail=1; \
    wait "$p_acc" || fail=1; \
    cat "$pdir/logs/native.log"; \
    if [ -f "$pdir/logs/scalar.log" ]; then cat "$pdir/logs/scalar.log"; fi; \
    cat "$pdir/logs/cuda.log"; \
    cat "$pdir/logs/accel.log"; \
    if [ "$fail" -ne 0 ]; then exit 1; fi; \
    grep -q "PORTABLE_CPU_VERIFY_ALL_OK" "$pdir/logs/native.log"; \
    if [ -n "{{ cpu_expected_isa }}" ]; then grep -q "simd_isa={{ cpu_expected_isa }}" "$pdir/logs/native.log"; fi; \
    if [ "{{ cpu_verify_scalar }}" = "1" ]; then grep -q "PORTABLE_CPU_VERIFY_ALL_OK" "$pdir/logs/scalar.log"; fi; \
    grep -q "CUDA_VMM_CI_VERIFY_ALL_OK" "$pdir/logs/cuda.log"; \
    grep -q "ACCEL_BACKENDS_CI_VERIFY_ALL_OK" "$pdir/logs/accel.log"; \
    echo "PORTABLE_POSIX_C11_SUBSTRATE_OK (zero Metal/Accelerate, native SIMD + scalar + CUDA/Ascend/ROCm/Vulkan CI executed & verified)"

# Compile all Yuanxu domain mounts declared in init.ss via `gerbil build` (parallel GERBIL_BUILD_CORES).
[group('build')]
build *args: build-substrate
    GERBIL_PATH="{{ gerbil_path }}" GERBIL_LOADPATH="{{ kontinuum_loadpath }}" {{ darwin_env }} gerbil {{ gerbil_runtime_opts }} build {{ args }}

# Sync Kontinuum's dedicated Gerbil-SMP worktree (`smp_kontinuum_worktree`) to the latest
# `smp` branch commit, reusing pre-built artifacts via APFS CoW clone when up-to-date or
# running Gerbil's own Darwin-optimized incremental `./build.sh` when `smp` advances.
[group('build')]
sync-gerbil-smp branch="smp":
    @set -euo pipefail; \
    if [ ! -d "{{ smp_upstream_worktree }}" ]; then echo "ERROR: upstream gerbil-smp worktree not found at {{ smp_upstream_worktree }}"; exit 1; fi; \
    target_rev=$(git -C "{{ smp_upstream_worktree }}" rev-parse "{{ branch }}"); \
    upstream_head=$(git -C "{{ smp_upstream_worktree }}" rev-parse HEAD); \
    if [ ! -d "{{ smp_kontinuum_worktree }}" ]; then \
      echo "[sync-gerbil-smp] Creating dedicated worktree {{ smp_kontinuum_worktree }} @ ${target_rev:0:9} ..."; \
      git -C "{{ smp_upstream_worktree }}" worktree add --detach "{{ smp_kontinuum_worktree }}" "$target_rev"; \
    else \
      cur_rev=$(git -C "{{ smp_kontinuum_worktree }}" rev-parse HEAD); \
      if [ "$cur_rev" != "$target_rev" ]; then \
        echo "[sync-gerbil-smp] Fast-forwarding {{ smp_kontinuum_worktree }} ${cur_rev:0:9} -> ${target_rev:0:9} ..."; \
        git -C "{{ smp_kontinuum_worktree }}" checkout --detach "$target_rev"; \
      fi; \
    fi; \
    stamp="{{ smp_kontinuum_worktree }}/build/.kontinuum-smp-rev"; \
    if [ -x "{{ smp_kontinuum_worktree }}/build/bin/gxi" ] && [ -f "$stamp" ] && [ "$(cat "$stamp")" = "$target_rev" ]; then \
      echo "[sync-gerbil-smp] Already synced @ ${target_rev:0:9}: $({{ smp_kontinuum_worktree }}/build/bin/gxi -v)"; \
      exit 0; \
    fi; \
    if [ "$upstream_head" = "$target_rev" ] && [ -x "{{ smp_upstream_worktree }}/build/bin/gxi" ]; then \
      echo "[sync-gerbil-smp] Reusing built toolchain from {{ smp_upstream_worktree }}/build (CoW clone) ..."; \
      rm -rf "{{ smp_kontinuum_worktree }}/build"; \
      if [ "$(uname -s)" = "Darwin" ]; then /bin/cp -cR "{{ smp_upstream_worktree }}/build" "{{ smp_kontinuum_worktree }}/build"; else cp -a "{{ smp_upstream_worktree }}/build" "{{ smp_kontinuum_worktree }}/build"; fi; \
    else \
      echo "[sync-gerbil-smp] Building Gerbil-SMP incrementally in {{ smp_kontinuum_worktree }} ..."; \
      (cd "{{ smp_kontinuum_worktree }}" && ./build.sh); \
    fi; \
    printf '%s\n' "$target_rev" > "$stamp"; \
    echo "SYNC_GERBIL_SMP_OK rev=${target_rev:0:9} version=$({{ smp_kontinuum_worktree }}/build/bin/gxi -v)"

# Compile only the True-SMP FFI modules incrementally via official `:std/make` into `smp_lib_dir`.
[private]
build-smp-ffi: build-native-lib build-smp-upstream
    @if [ -z "{{ smp_gerbil_bin }}" ] || [ ! -x "{{ smp_gerbil_bin }}/gxi" ]; then echo "ERROR: KONTINUUM_SMP_GERBIL_BIN not found"; exit 1; fi
    @if [ -f "{{ smp_lib_dir }}/tao3k/kontinuum/csrc/ffi.ssi" ] && [ "{{ smp_gsc_bin }}" -nt "{{ smp_lib_dir }}/tao3k/kontinuum/csrc/ffi.ssi" ]; then \
      echo "[build-smp-ffi] Toolchain updated; refreshing {{ smp_lib_dir }} for ABI parity ..."; \
      rm -rf "{{ smp_lib_dir }}" "{{ smp_gerbil_path }}/smp-ffi-build-deps" "{{ smp_lib_dir }}/smp-serve-build-deps"; \
      mkdir -p "{{ smp_lib_dir }}"; \
    fi
    KONTINUUM_SRCDIR="{{ justfile_directory() }}" KONTINUUM_SMP_LIBDIR="{{ smp_lib_dir }}" KONTINUUM_BINDIR="{{ gerbil_path }}/bin" KONTINUUM_SMP_BUILD_DEPS="{{ smp_gerbil_path }}/smp-ffi-build-deps" KONTINUUM_NATIVE_RUNTIME_DIR="{{ native_runtime_dir }}" KONTINUUM_SMP_RPATH="{{ smp_rpath }}" \
      GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib" GERBIL_LOADPATH="{{ smp_lib_dir }}:{{ smp_gerbil_path }}/lib:{{ smp_gerbil_home }}/lib" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxi" dev/build-smp-serve.ss --ffi-only

# Incrementally compile local upstream `gerbil-poo` + `gebril-yuanxu` + `gerbil-ascent` + `tao3k/agentic-ai-lab`
# inference-boundary modules (`temporal-causality` + physical 4-tuple `kv-prefix-admit`) under True-SMP Gerbil into `smp_gerbil_path/lib`.
# Gateway routing, Cedar policy, and agent orchestration belong strictly in Weaver (ADR-0015).
# Zero network access: reads solely from local `.gerbil/pkg/github.com/tao3k/*` and skips when fresh.
[private]
build-smp-upstream: prepare-store
    @if [ -z "{{ smp_gerbil_bin }}" ] || [ ! -x "{{ smp_gerbil_bin }}/gxc" ]; then echo "ERROR: KONTINUUM_SMP_GERBIL_BIN not found"; exit 1; fi
    @sentinel="{{ smp_gerbil_path }}/lib/tao3k/agentic-ai-lab/modules/ai-agentic-context/funs-epistemic-consolidation.ssi"; \
    if [ -f "$sentinel" ] && [ "$sentinel" -nt "{{ smp_gsc_bin }}" ] && [ -f "{{ smp_gerbil_path }}/lib/tao3k/agentic-ai-lab/modules/temporal-causality/time/func.ssi" ] && [ -f "{{ smp_gerbil_path }}/lib/tao3k/agentic-ai-lab/modules/temporal-causality/truth-maintenance/func.ssi" ] && [ -f "{{ smp_gerbil_path }}/lib/tao3k/agentic-ai-lab/modules/ai-agentic-context/prototypes.ssi" ] && [ -f "{{ smp_gerbil_path }}/lib/tao3k/agentic-ai-lab/modules/ai-agentic-context/funs-trust-lattice.ssi" ] && [ -f "{{ smp_gerbil_path }}/lib/tao3k/agentic-ai-lab/modules/temporal-causality/evidence/calibration.ssi" ] && [ -f "{{ smp_gerbil_path }}/lib/tao3k/agentic-ai-lab/modules/funflow/durable-dag-effects.ssi" ] && [ -f "{{ smp_gerbil_path }}/lib/tao3k/agentic-ai-lab/modules/funflow/durable-dag.ssi" ]; then \
      exit 0; \
    fi; \
    if [ -f "{{ smp_gerbil_path }}/lib/clan/poo/object.ssi" ] && [ "{{ smp_gsc_bin }}" -nt "{{ smp_gerbil_path }}/lib/clan/poo/object.ssi" ]; then \
      rm -rf "{{ smp_gerbil_path }}/lib"; \
      mkdir -p "{{ smp_gerbil_path }}/lib"; \
    fi; \
    pkg_root="{{ gerbil_path }}/pkg/github.com/tao3k"; \
    if [ ! -d "$pkg_root/gerbil-poo" ]; then pkg_root="{{ lab_cohort_root }}/pkg/github.com/tao3k"; fi; \
    lab_src=""; \
    for cand in "$pkg_root/agentic-ai-lab" "{{ parent_directory(upstream_lab_root) }}" "{{ smp_gerbil_path }}/src/agentic-ai-lab"; do \
      if [ -f "$cand/modules/temporal-causality/time/func.ss" ] && [ -f "$cand/modules/temporal-causality/time/bitemporal-cone.ss" ] && [ -f "$cand/modules/ai-agentic-context/prototypes.ss" ]; then \
        lab_src="$cand"; break; \
      fi; \
    done; \
    if [ -z "$lab_src" ]; then \
      echo "ERROR: agentic-ai-lab@0ce15a63+ (RFC 169 temporal-causality/*/func.ss & ai-agentic-context/prototypes.ss) not found; run 'just deps' or set AGENTIC_AI_LAB_UPSTREAM_ROOT"; \
      exit 1; \
    fi; \
    out="{{ smp_gerbil_path }}/lib"; \
    echo "[build-smp-upstream] Compiling local gerbil-poo + gebril-yuanxu + gerbil-ascent + agentic-ai-lab inference-boundary modules ($lab_src) into $out ..."; \
    if [ ! -f "$out/clan/poo/object.ssi" ]; then \
      poo_src="$pkg_root/gerbil-poo"; \
      if ! GERBIL_HOME="{{ smp_gerbil_home }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib" "{{ smp_gerbil_bin }}/gxi" -e '(import (only-in :std/hash/misc hash-ref/default))' >/dev/null 2>&1 && grep -q 'hash-ref/default' "$poo_src/object.ss" 2>/dev/null; then \
        poo_src="{{ smp_gerbil_path }}/src/gerbil-poo"; \
        rm -rf "$poo_src"; mkdir -p "$(dirname "$poo_src")"; \
        cp -RL "$pkg_root/gerbil-poo" "$poo_src"; \
        rm -rf "$poo_src/.git" "$poo_src/.gerbil" "$poo_src/t"; \
        find "$poo_src" -name '*.ss' -exec perl -pi -e 's/\bhash-ref\/default\b/hash-ref\/else/g' {} +; \
      fi; \
      (cd "$poo_src" && GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib" GERBIL_LOADPATH="$out:{{ smp_lib_dir }}" {{ darwin_env }} "{{ smp_gerbil_bin }}/gxi" "{{ justfile_directory() }}/dev/build-smp-poo.ss" "." "$out"); \
    fi; \
    if [ ! -f "$out/tao3k/gebril-yuanxu/types/contracts.ssi" ] && [ ! -f "$out/tao3k/yuanxu/types/contracts.ssi" ]; then (cd "$pkg_root/gebril-yuanxu" && GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib" GERBIL_LOADPATH="$out:{{ smp_lib_dir }}" {{ darwin_env }} "{{ smp_gerbil_bin }}/gxi" -e '(import :std/make "./core-spec.ss") (def mods (quote ("module-system/selection/init-syntax" "module-system/source/autoload-declarations" "module-system/source/module-binding" "prelude" "types/contracts" "composition/roles" "module-system/source/observations" "module-system/building/program-products" "module-system/source/compiled-role" "object/role-syntax" "object/syntax" "ops/types" "ops/progress" "ops/func" "ops/config" "ops/process-script" "module-system/source/objects" "module-system/source/publication" "module-system/schema/relations" "module-system/types" "module-system/config" "module-system/objects" "module-system/authoring/roles" "module-system/source/interface" "module-system/source/role-forms" "utilities/algorithms" "module-system/authoring/import-policy" "utilities/product-syntax" "utilities/final-projection-syntax" "module-system/observability/presentation" "module-system/authoring/admission" "module-system/source/imports" "module-system/selection/flags" "module-system/selection/objects" "module-system/source/init" "module-system/source/admission" "module-system/graph/funs" "utilities/functional" "module-system/feature/model" "module-system/feature/resolver" "module-system/feature/feature-manifest" "module-system/feature/composition" "module-system/convergence/types" "module-system/source/selection" "module-system/feature/scope" "module-system/building/products" "module-system/building/source-package" "module-system/source/types" "module-system/source/deferred-declaration" "module-system/bootstrap/body-inclusion" "module-system/source/config-prelude" "module-system/source/module-prelude" "graph/types-core" "graph/algorithms-list-support" "graph/algorithms" "profile-composition/module-prototype-syntax" "configuration/slot-origin" "admission/source" "configuration/json" "configuration/diagnostics" "types/ports" "module-system/source/build-binding" "module-system/building/interface" "module-system/selection/init-expansion" "module-system/building/program-publication" "module-system/interface" "module-system/source/static-inputs" "module-system/building/build-projection" "module-system/loader/load-path" "module-system/source/collection" "module-system/source/directory" "module-system/source/reader-evaluation" "module-system/source/reader-support" "module-system/source/import-provenance" "module-system/source/reader-session" "module-system/source/role-context" "module-system/source/reader-preparation" "module-system/source/reader-guards" "module-system/source/configuration-reader" "module-system/source/publication-reader" "module-system/source/reader" "module-system/building/configuration-source" "module-system/building/source-closure" "lang" "module-system/source/preparation" "module-system/source/link" "module-system/feature/capability-model" "module-system/building/package" "module-system/building/artifacts" "module-system/source/build" "ops/selected-packages" "ops/objects"))) (def existing (filter (lambda (m) (file-exists? (string-append m ".ss"))) mods)) (def spec (map (lambda (m) (list (quote gxc:) m "-cc-options" "-O0 -D___SINGLE_HOST_LIMIT=512")) existing)) (make spec srcdir: "." libdir: "'"$out"'" optimize: #f)'); fi; \
    if [ ! -f "$out/gerbil-ascent/rules/interface.ssi" ]; then (cd "$pkg_root/gerbil-ascent" && GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib" GERBIL_LOADPATH="$out:{{ smp_lib_dir }}" {{ darwin_env }} "{{ smp_gerbil_bin }}/gxi" -e '(import :std/make) (def (collect-ss d) (let lp ((fs (directory-files d)) (acc (quote ()))) (if (null? fs) acc (let ((f (car fs))) (if (and (> (string-length f) 3) (string=? (substring f (- (string-length f) 3) (string-length f)) ".ss")) (lp (cdr fs) (cons (string-append d "/" (substring f 0 (- (string-length f) 3))) acc)) (lp (cdr fs) acc)))))) (def spec (map (lambda (m) (list (quote gxc:) m "-cc-options" "-O0 -D___SINGLE_HOST_LIMIT=512")) (append (collect-ss "core") (collect-ss "table") (collect-ss "rules") (collect-ss "program")))) (make spec srcdir: "." libdir: "'"$out"'" optimize: #f)'); fi; \
    rm -f "$out"/tao3k/agentic-ai-lab/modules/temporal-causality/*/funs.ssi "$out"/tao3k/agentic-ai-lab/modules/temporal-causality/*/funs*.scm; \
    (cd "$lab_src" && GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib" GERBIL_LOADPATH="$out:{{ smp_lib_dir }}" {{ darwin_env }} "{{ smp_gerbil_bin }}/gxi" -e '(import :std/make) (def spec (map (lambda (m) (list (quote gxc:) m "-cc-options" "-O0 -D___SINGLE_HOST_LIMIT=512")) (quote ("modules/temporal-causality/time/types" "modules/temporal-causality/time/func" "modules/temporal-causality/time/objects" "modules/temporal-causality/time/bitemporal-cone" "modules/temporal-causality/revisions/types" "modules/temporal-causality/revisions/func" "modules/temporal-causality/revisions/objects" "modules/temporal-causality/truth-maintenance/types" "modules/temporal-causality/truth-maintenance/func" "modules/temporal-causality/truth-maintenance/objects" "modules/temporal-causality/evidence/types" "modules/temporal-causality/evidence/func" "modules/temporal-causality/evidence/objects" "modules/temporal-causality/evidence/calibration" "modules/ai-agentic-context/types" "modules/ai-agentic-context/prototypes" "modules/ai-agentic-context/funs-scope" "modules/ai-agentic-context/funs-trust-lattice" "modules/ai-agentic-context/funs-epistemic-consolidation" "modules/funflow/durable-dag-effects" "modules/funflow/durable-dag")))) (make spec srcdir: "." libdir: "'"$out"'" optimize: #f)')

# Compile the shared True-SMP modular benchmark libraries into `smp_lib_dir` (parallel incremental :std/make).
[private]
build-smp-libs: build-smp-ffi
    GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib" GERBIL_LOADPATH="{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxi" "-:p{{ GERBIL_BUILD_CORES }},max-heap={{ gerbil_max_heap }}" -e '(import :std/make) (def cc "-I{{ justfile_directory() }}/csrc/include -D___SINGLE_HOST_LIMIT=512") (def ld "-L{{ native_runtime_dir }} -lkontinuum_substrate") (def mods (quote ("benchmarks/lib/common" "benchmarks/lib/adaptive-scheduler" "benchmarks/lib/compare-tree-workloads" "benchmarks/lib/compare-agent-workloads" "benchmarks/lib/metal-mvp0-workloads" "benchmarks/lib/smp-fork-baselines"))) (make (map (lambda (m) (list (quote gxc:) m "-cc-options" cc "-ld-options" ld)) mods) srcdir: "{{ justfile_directory() }}" libdir: "{{ smp_lib_dir }}" build-deps: "{{ smp_gerbil_path }}/smp-bench-libs-deps" optimize: #t parallelize: #t)'

# Gate G1 (Linux): Build audited NVIDIA CUDA VMM + 0-ULP FP16/Q4_0 backend on Linux+NVCC hosts (H100/B200).
[group('build')]
build-cuda arch="sm_90": prepare-store
    @if [ "$(uname -s)" != "Linux" ]; then echo "ERROR: CUDA production backend targets Linux"; exit 1; fi
    @if ! command -v nvcc >/dev/null 2>&1; then echo "ERROR: nvcc not found (run on Linux + NVIDIA GPU host)"; exit 1; fi
    srcs=$(find {{ c_portable_dirs }} -name '*.c' | sort); \
    nvcc -O3 -arch={{ arch }} -Xcompiler -fPIC -shared \
      -I"{{ justfile_directory() }}/csrc/include" \
      -I"{{ justfile_directory() }}/csrc/core" \
      -I"{{ justfile_directory() }}/csrc/tokenizers" \
      -DKONT_ENABLE_CUDA \
      "{{ justfile_directory() }}/csrc/backends/cuda/cuda_backend.cu" \
      ${srcs} \
      -lcuda -lcudart -lcublas -lpthread -lm \
      -o "{{ native_runtime_dir }}/libkontinuum_substrate.so"

# Gate G2 (Linux): Build Huawei Ascend 910B/910C CANN/AscendCL NPU backend on Linux+CANN hosts.
[group('build')]
build-ascend cann_root="/usr/local/Ascend/ascend-toolkit/latest": prepare-store
    @if [ "$(uname -s)" != "Linux" ]; then echo "ERROR: Ascend NPU backend targets Linux"; exit 1; fi
    @if [ ! -f "{{ cann_root }}/include/acl/acl.h" ]; then echo "ERROR: Ascend CANN SDK not found at {{ cann_root }}"; exit 1; fi
    @set -euo pipefail; \
    root="{{ justfile_directory() }}"; rt="{{ native_runtime_dir }}"; \
    srcs=$(find {{ c_portable_dirs }} csrc/backends/ascend -name '*.c' | sort); \
    objs=""; for src in $srcs; do rel="${src#csrc/}"; objs="${objs} $rt/$(echo "${rel%.c}" | tr '/' '_').o"; done; \
    printf '%s\n' $srcs | xargs -P "{{ GERBIL_BUILD_CORES }}" -n 1 bash -c ' \
      set -euo pipefail; src="$1"; rel="${src#csrc/}"; obj="'"$rt"'/$(echo "${rel%.c}" | tr "/" "_").o"; \
      cc -O3 -std=c11 -D_POSIX_C_SOURCE=200809L -D_DEFAULT_SOURCE -Wall -Wextra -fPIC -c \
        -I"'"$root"'/csrc/include" -I"'"$root"'/csrc/core" -I"'"$root"'/csrc/tokenizers" -I"{{ cann_root }}/include" \
        -DKONT_ENABLE_ASCEND "'"$root"'/${src}" -o "${obj}"' _; \
    cc -shared ${objs} -L"{{ cann_root }}/lib64" -lascendcl -lpthread -lm \
      -Wl,-rpath,"{{ cann_root }}/lib64" \
      -o "$rt/libkontinuum_substrate.so"

# Gate G3 (Linux): Build AMD ROCm/HIP backend on Linux+ROCm hosts (Instinct MI250/MI300X).
[group('build')]
build-rocm rocm_root="/opt/rocm": prepare-store
    @if [ "$(uname -s)" != "Linux" ]; then echo "ERROR: ROCm/HIP backend targets Linux"; exit 1; fi
    @if ! command -v hipcc >/dev/null 2>&1; then echo "ERROR: hipcc not found (run on Linux + AMD ROCm host)"; exit 1; fi
    srcs=$(find {{ c_portable_dirs }} csrc/backends/rocm -name '*.c' | sort); \
    hipcc -O3 -fPIC -shared \
      -I"{{ justfile_directory() }}/csrc/include" \
      -I"{{ justfile_directory() }}/csrc/core" \
      -I"{{ justfile_directory() }}/csrc/tokenizers" \
      -I"{{ rocm_root }}/include" \
      -DKONT_ENABLE_ROCM \
      ${srcs} -lpthread -lm \
      -o "{{ native_runtime_dir }}/libkontinuum_substrate.so"

# Stage III: Package self-contained relocatable multi-agent workstation bundle (`dist/kontinuum-workstation-<os>-<arch>/` + `.tar.gz`).
[group('build')]
package-workstation out_dir="dist": build-serve
    bash "{{ justfile_directory() }}/dev/package-workstation.sh" "{{ out_dir }}"

# Clean local compiled artifacts.
[group('build')]
clean:
    if [ -d "{{ gerbil_path }}" ]; then GERBIL_PATH="{{ gerbil_path }}" GERBIL_LOADPATH="{{ kontinuum_loadpath }}" {{ darwin_env }} gerbil {{ gerbil_runtime_opts }} clean || true; fi
    rm -rf "{{ gerbil_path }}/lib/tao3k/kontinuum" "{{ gerbil_path }}/lib/static/tao3k__kontinuum__"* "{{ smp_lib_dir }}" "{{ native_runtime_dir }}" "{{ gerbil_path }}/bin/kontinuum-"*
