# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

# Portable C11 header verification flags (zero tracked `.c` substrate files, ADR-0204).
cpu_verify_cflags := env_var_or_default("KONTINUUM_CPU_CFLAGS", if os() == "macos" { "-O3 -std=c11 -Wall -Wextra -Werror" } else { "-O3 -std=c11 -D_POSIX_C_SOURCE=200809L -D_DEFAULT_SOURCE -Wall -Wextra -Werror" })
cpu_expected_isa := env_var_or_default("KONTINUUM_EXPECTED_ISA", "")
cpu_verify_scalar := env_var_or_default("KONTINUUM_VERIFY_SCALAR", "1")

[private]
prepare-store:
    mkdir -p "{{ gerbil_path }}/lib" "{{ smp_gerbil_path }}/lib" "{{ smp_lib_dir }}" "{{ gerbil_path }}/bin" "{{ native_runtime_dir }}"
    if [ ! -e "{{ gerbil_path }}/pkg" ] && [ "{{ lab_cohort_root }}" != "{{ gerbil_path }}" ] && [ -d "{{ lab_cohort_root }}/pkg" ]; then ln -s "{{ lab_cohort_root }}/pkg" "{{ gerbil_path }}/pkg"; fi

[group('dependency')]
deps:
    mkdir -p "{{ gerbil_path }}"
    if [ -L "{{ gerbil_path }}/pkg" ]; then rm "{{ gerbil_path }}/pkg"; fi
    {{ std_env }} gerbil {{ gerbil_runtime_opts }} deps --install

# Single-source parallel Metal shader header codegen (ADR-0071).
[group('build')]
generate-metal-shaders: prepare-store
    @set -euo pipefail; [ "$(uname -s)" = "Darwin" ] || exit 0; \
    root="{{ justfile_directory() }}"; gen="{{ native_runtime_dir }}/generated"; mkdir -p "$gen"; \
    common="$root/dev/codegen/metal-shader-gen.ss $root/std/ops/byte-codec-ops.ss $root/std/ops/binary-cursor-ops.ss $root/kernel/tile-pipeline/shader-bundle-core.ss $root/kernel/tile-pipeline/msl-staging-core.ss $root/kernel/tile-pipeline/cross-backend-ast.ss $root/kernel/tile-pipeline/cross-backend-ast-kernels.ss $root/compiler/abi/gpu-dsl.ss $root/compiler/abi/c-ast.ss $root/compiler/abi/c/tree.ss"; \
    need=""; \
    check_grp() { local g="$1" s="$gen/.group-$1.stamp"; shift; \
      if [ ! -f "$s" ] || [ -n "$(find $common "$@" -newer "$s" 2>/dev/null | head -n 1)" ]; then need="${need}${g}"$'\n'; fi; }; \
    check_grp ptq1 $root/kernel/tile-pipeline/{shader-bundles-unary-quant,unary-quant-*,looped-depth-ast,ssm-ast*,hybrid-ssm-*,ternary-quant-tile-ast,msl-staging,msl-staging-fwht,qwen-hybrid-ops-ast}.ss; \
    check_grp core $root/kernel/tile-pipeline/{shader-bundles-core,stratum-tile,tile-algebra,gemm-core-ast,half-gemm-ast,decode-fast-ast,decode-stage-*,ternary-quant-core-*,spec-tree-ast,option-interact-ast,openjev-head-ast}.ss; \
    check_grp attn $root/kernel/tile-pipeline/{shader-bundles-attn,attn-core-ast,flash-gqa-*,lineage-gqa-*}.ss; \
    check_grp quant $root/kernel/tile-pipeline/{shader-bundles-quant,dequant-traits-ast,quant-ext-ast,fused-ext-ast,fused-decode-stage-ast}.ss; \
    check_grp mla $root/kernel/tile-pipeline/{shader-bundles-mla,mla-*,moe-*,qwen-moe-*,stratum-tile,tile-algebra}.ss; \
    check_grp vpt $root/kernel/tile-pipeline/shader-bundles-vpt.ss $root/kernel/tile-pipeline/vpt-shaders/*.ss; \
    need=$(printf '%s' "$need" | sed '/^$/d'); [ -n "$need" ] || exit 0; \
    if [ -x "{{ smp_gerbil_bin }}/gxi" ]; then \
      printf '%s\n' $need | xargs -P 6 -n 1 bash -c '{{ smp_env }} "{{ smp_gerbil_bin }}/gxi" "'"$root"'/dev/codegen/metal-shader-gen.ss" --group="$1" "'"$gen"'" && touch "'"$gen"'/.group-$1.stamp"' _; \
    else \
      printf '%s\n' $need | xargs -P 6 -n 1 bash -c '{{ std_env }} gxi "'"$root"'/dev/codegen/metal-shader-gen.ss" --group="$1" "'"$gen"'" && touch "'"$gen"'/.group-$1.stamp"' _; \
    fi

# Build the blind Apple Metal hardware actuator shared library on Darwin
# (strictly 1 Objective-C `.m` file, ZERO `.c` files; empty ABI stub on non-Darwin POSIX).
[private]
build-native-lib: generate-metal-shaders
    @set -euo pipefail; \
    root="{{ justfile_directory() }}"; rt="{{ native_runtime_dir }}"; lib="{{ native_lib_path }}"; jobs="{{ GERBIL_BUILD_CORES }}"; \
    obj_cache="$root/.cache/cc-obj"; mkdir -p "$obj_cache"; \
    cc_prefix=""; if command -v ccache >/dev/null 2>&1; then cc_prefix="ccache "; fi; \
    dep_stale() { \
      local src="$1" obj="$2" dep="$2.d"; \
      if [ ! -f "$obj" ] || [ "$src" -nt "$obj" ] || [ ! -f "$dep" ]; then return 0; fi; \
      local hdrs; hdrs=$(tr '\n' ' ' < "$dep" | sed 's/\\ / /g; s/^[^:]*://'); \
      for h in $hdrs; do \
        if [ ! -f "$h" ] || [ "$h" -nt "$obj" ]; then return 0; fi; \
      done; \
      return 1; \
    }; \
    if [ "$(uname -s)" = "Darwin" ]; then \
      m_srcs=$(find csrc/backends/metal -name '*.m' | sort); \
      need_m=""; objs=""; need_link=0; \
      for msrc in $m_srcs; do \
        rel="${msrc#csrc/}"; mobj="$rt/$(echo "${rel%.m}" | tr '/' '_').o"; objs="${objs} ${mobj}"; \
        if dep_stale "$root/$msrc" "$mobj"; then \
          need_m="${need_m}${msrc}"$'\n'; need_link=1; \
        elif [ ! -f "$lib" ] || [ "$mobj" -nt "$lib" ]; then need_link=1; fi; \
      done; \
      if [ -n "$(printf '%s' "$need_m" | sed '/^$/d')" ]; then \
        printf '%s' "$need_m" | sed '/^$/d' | {{ darwin_env }} xargs -P "$jobs" -n 1 bash -c ' \
          set -euo pipefail; msrc="$1"; rel="${msrc#csrc/}"; mobj="'"$rt"'/$(echo "${rel%.m}" | tr "/" "_").o"; dep="${mobj}.d"; cache="'"$obj_cache"'"; gen="'"$rt"'/generated"; \
          if [ -n "'"$cc_prefix"'" ]; then \
            ccache cc -O3 -fobjc-arc -Wall -Wextra -fPIC -MMD -MF "$dep" -c -I"$gen" -I"'"$root"'/csrc/include" -I"'"$root"'/csrc/backends/metal" -DKONT_ENABLE_METAL "'"$root"'/${msrc}" -o "$mobj"; \
          else \
            key=$( (printf "m:arc:O3\n"; cc -E -P -fobjc-arc -I"$gen" -I"'"$root"'/csrc/include" -I"'"$root"'/csrc/backends/metal" -DKONT_ENABLE_METAL "'"$root"'/${msrc}") | shasum -a 256 | awk "{print \$1}" ); \
            if [ -f "$cache/$key.o" ] && [ -f "$cache/$key.d" ]; then \
              cp -f "$cache/$key.o" "$mobj"; cp -f "$cache/$key.d" "$dep"; touch "$mobj" "$dep"; \
            else \
              cc -O3 -fobjc-arc -Wall -Wextra -fPIC -MMD -MF "$dep" -c -I"$gen" -I"'"$root"'/csrc/include" -I"'"$root"'/csrc/backends/metal" -DKONT_ENABLE_METAL "'"$root"'/${msrc}" -o "$mobj"; \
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
      rm -f "$rt/kontinuum-metal-eval-worker"; \
    else \
      if [ ! -f "$lib" ]; then \
        printf 'int kont_substrate_abi_version(void){return 13;}\n' | {{ darwin_env }} cc -x c -O2 -std=c11 -fPIC -shared - -o "$lib"; \
      fi; \
    fi

# Build the blind hardware actuator library & Gerbil FFI (strictly 13 GPU-only hardware bindings).
[group('build')]
build-substrate: build-native-lib
    {{ std_env }} gxi build.ss --ffi compile --cas

# Verify strictly portable POSIX C11 hardware/bounds headers (ZERO `.c` files in `csrc/`, ZERO Metal/Accelerate).
# Single unified gate invoked identically locally and from GitHub Actions CI.
[group('build')]
verify-portable-c11: prepare-store
    @set -euo pipefail; \
    root="{{ justfile_directory() }}"; pdir="{{ native_runtime_dir }}/portable-check"; \
    rm -rf "$pdir"; mkdir -p "$pdir"; \
    trap 'rm -rf "$pdir"' EXIT; \
    c_cnt=$(find "$root/csrc" -name '*.c' | wc -l | tr -d ' '); \
    test "$c_cnt" -eq 0; \
    for d in "$root/csrc"/*; do \
      if [ -d "$d" ]; then \
        bn=$(basename "$d"); \
        case "$bn" in backends|include) ;; *) echo "UNALLOWLISTED_CSRC_SUBDIR: $bn"; exit 1 ;; esac; \
      fi; \
    done; \
    for d in "$root/csrc/backends"/*; do \
      if [ -d "$d" ]; then \
        bn=$(basename "$d"); \
        case "$bn" in \
          metal) ;; \
          cuda|ascend|rocm|vulkan) \
            ph_native=$(find "$d" -type f \( -name '*.c' -o -name '*.h' -o -name '*.cu' -o -name '*.cuh' -o -name '*.cc' -o -name '*.cpp' -o -name '*.hpp' -o -name '*.m' \) | wc -l | tr -d ' '); \
            test "$ph_native" -eq 0 ;; \
          *) echo "UNALLOWLISTED_BACKEND_SUBDIR: $bn"; exit 1 ;; \
        esac; \
      fi; \
    done; \
    printf '%s\n' \
      '#include <assert.h>' \
      '#include <stdio.h>' \
      '#include "kont_gpu_device.h"' \
      '#include "kont_gpu_dispatch.h"' \
      '#include "kont_silicon_concurrency.h"' \
      '#include "kont_container_bounds.h"' \
      '#include "kont_hotpath_kernels.h"' \
      '_Static_assert(sizeof(kont_gpu_dispatch_t) == 256, "256B blind GPU dispatch tape");' \
      'int main(void) {' \
      '  assert(kont_gguf_cursor_can_advance(16, 64, 48) == 1);' \
      '  assert(kont_gguf_cursor_can_advance(16, 64, 49) == 0);' \
      '  assert(kont_m16_bpe_heap_cap_sufficient(32, 93) == 1);' \
      '  assert(kont_m16_bpe_heap_cap_sufficient(32, 10) == 0);' \
      '  puts("PORTABLE_C11_HEADERS_AND_BOUNDARY_OK (0 .c files in csrc/, 256B GPU tape & bounds verified)");' \
      '  return 0;' \
      '}' \
      | {{ darwin_env }} cc -x c {{ cpu_verify_cflags }} -I"$root/csrc/include" - -o "$pdir/verify_portable_headers"; \
    "$pdir/verify_portable_headers"

# Compile all Yuanxu domain mounts via native `gerbil build --cas` (parallel GERBIL_BUILD_CORES).
[group('build')]
build *args: build-substrate
    {{ std_env }} gerbil {{ gerbil_runtime_opts }} build --cas {{ args }}

[group('build')]
sync-gerbil-smp branch="smp":
    @set -euo pipefail; [ -d "{{ smp_upstream_worktree }}" ] || { echo "ERROR: upstream gerbil-smp not found"; exit 1; }; \
    rev=$(git -C "{{ smp_upstream_worktree }}" rev-parse "{{ branch }}"); head=$(git -C "{{ smp_upstream_worktree }}" rev-parse HEAD); \
    if [ ! -d "{{ smp_kontinuum_worktree }}" ]; then git -C "{{ smp_upstream_worktree }}" worktree add --detach "{{ smp_kontinuum_worktree }}" "$rev"; \
    elif [ "$(git -C "{{ smp_kontinuum_worktree }}" rev-parse HEAD)" != "$rev" ]; then git -C "{{ smp_kontinuum_worktree }}" checkout --detach "$rev"; fi; \
    stamp="{{ smp_kontinuum_worktree }}/build/.kontinuum-smp-rev"; \
    if [ -x "{{ smp_kontinuum_worktree }}/build/bin/gxi" ] && [ -f "$stamp" ] && [ "$(cat "$stamp")" = "$rev" ]; then exit 0; fi; \
    if [ "$head" = "$rev" ] && [ -x "{{ smp_upstream_worktree }}/build/bin/gxi" ]; then rm -rf "{{ smp_kontinuum_worktree }}/build"; \
      [ "$(uname -s)" = "Darwin" ] && /bin/cp -cR "{{ smp_upstream_worktree }}/build" "{{ smp_kontinuum_worktree }}/build" || cp -a "{{ smp_upstream_worktree }}/build" "{{ smp_kontinuum_worktree }}/build"; \
    else (cd "{{ smp_kontinuum_worktree }}" && ./build.sh); fi; \
    printf '%s\n' "$rev" > "$stamp"; echo "SYNC_GERBIL_SMP_OK rev=${rev:0:9}"

[private]
build-smp-ffi: build-native-lib build-smp-upstream
    @test -x "{{ smp_gerbil_bin }}/gxi" || { echo "ERROR: KONTINUUM_SMP_GERBIL_BIN not found"; exit 1; }
    @tc_sig="$("{{ smp_gsc_bin }}" -v 2>&1 | head -n 1)|$(cksum "{{ smp_gsc_bin }}" | awk '{print $1":"$2}')"; \
    stamp="{{ smp_lib_dir }}/.toolchain.stamp"; \
    if [ -f "{{ smp_lib_dir }}/tao3k/kontinuum/csrc/ffi-gpu-device.ssi" ] && { [ ! -f "$stamp" ] || [ "$(cat "$stamp")" != "$tc_sig" ]; }; then \
      rm -rf "{{ smp_lib_dir }}" "{{ smp_gerbil_path }}/smp-ffi-build-deps" "{{ smp_lib_dir }}/kontinuum-build-deps" "{{ smp_gerbil_path }}/kontinuum-build-deps"; mkdir -p "{{ smp_lib_dir }}"; fi; \
    printf '%s\n' "$tc_sig" > "$stamp"
    {{ smp_env }} "{{ smp_gerbil_bin }}/gxi" "-:p{{ GERBIL_BUILD_CORES }},max-heap=6G" build.ss --ffi --libdir "{{ smp_lib_dir }}" compile --cas

[private]
build-smp-upstream: prepare-store
    @test -x "{{ smp_gerbil_bin }}/gxc" || { echo "ERROR: KONTINUUM_SMP_GERBIL_BIN not found"; exit 1; }
    @out="{{ smp_gerbil_path }}/lib"; tc_sig="$("{{ smp_gsc_bin }}" -v 2>&1 | head -n 1)|$(cksum "{{ smp_gsc_bin }}" | awk '{print $1":"$2}')|opt=O1"; stamp="$out/.toolchain.stamp"; \
    if [ -f "$stamp" ] && [ "$(cat "$stamp")" = "$tc_sig" ] && [ -f "$out/tao3k/agentic-ai-lab/modules/ai-agentic-context/funs-epistemic-consolidation.ssi" ] && [ -f "$out/tao3k/agentic-ai-lab/modules/temporal-causality/time/func.ssi" ] && [ -f "$out/tao3k/agentic-ai-lab/modules/temporal-causality/truth-maintenance/func.ssi" ] && [ -f "$out/tao3k/agentic-ai-lab/modules/ai-agentic-context/prototypes.ssi" ] && [ -f "$out/tao3k/agentic-ai-lab/modules/funflow/durable-dag.ssi" ]; then exit 0; fi; \
    if [ -f "$out/clan/poo/object.ssi" ] && { [ ! -f "$stamp" ] || [ "$(cat "$stamp")" != "$tc_sig" ]; }; then rm -rf "$out"; mkdir -p "$out"; fi; \
    pkg="{{ gerbil_path }}/pkg/github.com/tao3k"; [ -d "$pkg/gerbil-poo" ] || pkg="{{ lab_cohort_root }}/pkg/github.com/tao3k"; \
    lab=""; for c in "$pkg/agentic-ai-lab" "{{ parent_directory(upstream_lab_root) }}" "{{ smp_gerbil_path }}/src/agentic-ai-lab"; do \
      [ -f "$c/modules/temporal-causality/time/func.ss" ] && [ -f "$c/modules/ai-agentic-context/prototypes.ss" ] && { lab="$c"; break; }; done; \
    [ -n "$lab" ] || { echo "ERROR: agentic-ai-lab@0ce15a63+ not found; run 'just deps'"; exit 1; }; \
    if [ ! -f "$out/clan/poo/object.ssi" ]; then \
      poo="$pkg/gerbil-poo"; \
      if ! GERBIL_HOME="{{ smp_gerbil_home }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib" "{{ smp_gerbil_bin }}/gxi" -e '(import (only-in :std/hash/misc hash-ref/default))' >/dev/null 2>&1 && grep -q 'hash-ref/default' "$poo/object.ss" 2>/dev/null; then \
        poo="{{ smp_gerbil_path }}/src/gerbil-poo"; rm -rf "$poo"; mkdir -p "$(dirname "$poo")"; cp -RL "$pkg/gerbil-poo" "$poo"; rm -rf "$poo/.git" "$poo/.gerbil" "$poo/t"; find "$poo" -name '*.ss' -exec perl -pi -e 's/\bhash-ref\/default\b/hash-ref\/else/g' {} +; fi; \
      (cd "$poo" && {{ smp_env }} GERBIL_LOADPATH="$out:{{ smp_lib_dir }}" "{{ smp_gerbil_bin }}/gxi" "-:p{{ GERBIL_BUILD_CORES }},max-heap=6G" "{{ justfile_directory() }}/dev/build-smp-poo.ss" "." "$out"); fi; \
    if [ ! -f "$out/tao3k/gebril-yuanxu/types/contracts.ssi" ] && [ ! -f "$out/tao3k/yuanxu/types/contracts.ssi" ]; then \
      (cd "$pkg/gebril-yuanxu" && {{ smp_env }} GERBIL_LOADPATH="$out:{{ smp_lib_dir }}" "{{ smp_gerbil_bin }}/gxi" "-:p{{ GERBIL_BUILD_CORES }},max-heap=6G" -e '(import :std/make "./core-spec.ss") (def mods (quote ("module-system/selection/init-syntax" "module-system/source/autoload-declarations" "module-system/source/module-binding" "prelude" "types/contracts" "composition/roles" "module-system/source/observations" "module-system/building/program-products" "module-system/source/compiled-role" "object/role-syntax" "object/syntax" "ops/types" "ops/progress" "ops/func" "ops/config" "ops/process-script" "module-system/source/objects" "module-system/source/publication" "module-system/schema/relations" "module-system/types" "module-system/config" "module-system/objects" "module-system/authoring/roles" "module-system/source/interface" "module-system/source/role-forms" "utilities/algorithms" "module-system/authoring/import-policy" "utilities/product-syntax" "utilities/final-projection-syntax" "module-system/observability/presentation" "module-system/authoring/admission" "module-system/source/imports" "module-system/selection/flags" "module-system/selection/objects" "module-system/source/init" "module-system/source/admission" "module-system/graph/funs" "utilities/functional" "module-system/feature/model" "module-system/feature/resolver" "module-system/feature/feature-manifest" "module-system/feature/composition" "module-system/convergence/types" "module-system/source/selection" "module-system/feature/scope" "module-system/building/products" "module-system/building/source-package" "module-system/source/types" "module-system/source/deferred-declaration" "module-system/bootstrap/body-inclusion" "module-system/source/config-prelude" "module-system/source/module-prelude" "graph/types-core" "graph/algorithms-list-support" "graph/algorithms" "profile-composition/module-prototype-syntax" "configuration/slot-origin" "admission/source" "configuration/json" "configuration/diagnostics" "types/ports" "module-system/source/build-binding" "module-system/building/interface" "module-system/selection/init-expansion" "module-system/building/program-publication" "module-system/interface" "module-system/source/static-inputs" "module-system/building/build-projection" "module-system/loader/load-path" "module-system/source/collection" "module-system/source/directory" "module-system/source/reader-evaluation" "module-system/source/reader-support" "module-system/source/import-provenance" "module-system/source/reader-session" "module-system/source/role-context" "module-system/source/reader-preparation" "module-system/source/reader-guards" "module-system/source/configuration-reader" "module-system/source/publication-reader" "module-system/source/reader" "module-system/building/configuration-source" "module-system/building/source-closure" "lang" "module-system/source/preparation" "module-system/source/link" "module-system/feature/capability-model" "module-system/building/package" "module-system/building/artifacts" "module-system/source/build" "ops/selected-packages" "ops/objects"))) (make (map (lambda (m) (list (quote gxc:) m "-cc-options" "-O1 -D___SINGLE_HOST_LIMIT=512")) (filter (lambda (m) (file-exists? (string-append m ".ss"))) mods)) srcdir: "." libdir: "'"$out"'" optimize: #t parallelize: #t)'); fi; \
    if [ ! -f "$out/gerbil-ascent/rules/interface.ssi" ]; then \
      (cd "$pkg/gerbil-ascent" && {{ smp_env }} GERBIL_LOADPATH="$out:{{ smp_lib_dir }}" "{{ smp_gerbil_bin }}/gxi" "-:p{{ GERBIL_BUILD_CORES }},max-heap=6G" -e '(import :std/make) (def (collect-ss d) (filter-map (lambda (f) (and (string-suffix? ".ss" f) (string-append d "/" (substring f 0 (- (string-length f) 3))))) (directory-files d))) (make (map (lambda (m) (list (quote gxc:) m "-cc-options" "-O1 -D___SINGLE_HOST_LIMIT=512")) (append (collect-ss "core") (collect-ss "table") (collect-ss "rules") (collect-ss "program"))) srcdir: "." libdir: "'"$out"'" optimize: #t parallelize: #t)'); fi; \
    rm -f "$out"/tao3k/agentic-ai-lab/modules/temporal-causality/*/funs.ssi "$out"/tao3k/agentic-ai-lab/modules/temporal-causality/*/funs*.scm; \
    (cd "$lab" && {{ smp_env }} GERBIL_LOADPATH="$out:{{ smp_lib_dir }}" "{{ smp_gerbil_bin }}/gxi" "-:p{{ GERBIL_BUILD_CORES }},max-heap=6G" -e '(import :std/make) (make (map (lambda (m) (list (quote gxc:) m "-cc-options" "-O1 -D___SINGLE_HOST_LIMIT=512")) (quote ("modules/temporal-causality/time/types" "modules/temporal-causality/time/func" "modules/temporal-causality/time/objects" "modules/temporal-causality/time/bitemporal-cone" "modules/temporal-causality/revisions/types" "modules/temporal-causality/revisions/func" "modules/temporal-causality/revisions/objects" "modules/temporal-causality/truth-maintenance/types" "modules/temporal-causality/truth-maintenance/func" "modules/temporal-causality/truth-maintenance/objects" "modules/temporal-causality/evidence/types" "modules/temporal-causality/evidence/func" "modules/temporal-causality/evidence/objects" "modules/temporal-causality/evidence/calibration" "modules/ai-agentic-context/types" "modules/ai-agentic-context/prototypes" "modules/ai-agentic-context/funs-scope" "modules/ai-agentic-context/funs-trust-lattice" "modules/ai-agentic-context/funs-epistemic-consolidation" "modules/funflow/durable-dag-effects" "modules/funflow/durable-dag"))) srcdir: "." libdir: "'"$out"'" optimize: #t parallelize: #t)'); \
    printf '%s\n' "$tc_sig" > "$stamp"

[private]
build-smp-libs: build-smp-ffi
    {{ smp_env }} "{{ smp_gerbil_bin }}/gxi" "-:p{{ GERBIL_BUILD_CORES }},max-heap={{ gerbil_max_heap }}" -e '(import :std/make) (make (map (lambda (m) (list (quote gxc:) m "-cc-options" "-I{{ justfile_directory() }}/csrc/include -D___SINGLE_HOST_LIMIT=512" "-ld-options" "-L{{ native_runtime_dir }} -lkontinuum_substrate")) (quote ("benchmarks/lib/common" "benchmarks/lib/adaptive-scheduler" "benchmarks/lib/compare-tree-workloads" "benchmarks/lib/compare-agent-workloads" "benchmarks/lib/metal-mvp0-workloads" "benchmarks/lib/smp-fork-baselines"))) srcdir: "{{ justfile_directory() }}" libdir: "{{ smp_lib_dir }}" build-deps: "{{ smp_gerbil_path }}/smp-bench-libs-deps" optimize: #t parallelize: #t)'

# Stage III: Package self-contained relocatable multi-agent workstation bundle (`dist/kontinuum-workstation-<os>-<arch>/` + `.tar.gz`).
[group('build')]
package-workstation out_dir="dist": build-serve
    bash "{{ justfile_directory() }}/dev/package-workstation.sh" "{{ out_dir }}"

[group('build')]
clean:
    if [ -d "{{ gerbil_path }}" ]; then {{ std_env }} gerbil {{ gerbil_runtime_opts }} clean || true; fi
    rm -rf "{{ gerbil_path }}/lib/tao3k/kontinuum" "{{ gerbil_path }}/lib/static/tao3k__kontinuum__"* "{{ smp_lib_dir }}" "{{ native_runtime_dir }}" "{{ gerbil_path }}/bin/kontinuum-"*
