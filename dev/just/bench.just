# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

# Unified benchmark entrypoints (zero per-experiment copy-paste recipes).

# Build Yuanxu-managed LLM-task / Metal / E2E benchmarks on demand via `.make-spec-for`.
# Top-level production builds (`build.ss`) strictly exclude `Benchmarks` via `.make-spec-without`.
[group('benchmark')]
build-benchmarks:
    GERBIL_PATH="{{ gerbil_path }}" GERBIL_LOADPATH="{{ kontinuum_loadpath }}" {{ darwin_env }} \
      gxi {{ gerbil_runtime_opts }} build.ss --benchmarks compile

# Compile and run the AOT -O native hot-path benchmark executable (ADR-0002 proof).
[group('benchmark')]
bench-aot: build
    GERBIL_PATH="{{ gerbil_path }}" GERBIL_LOADPATH="{{ kontinuum_loadpath }}" {{ darwin_env }} \
      gxc {{ gerbil_runtime_opts }} -O -exe \
      -cc-options "-I{{ justfile_directory() }}/csrc/include" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}" \
      -o "{{ gerbil_path }}/bin/kontinuum-aot-bench" benchmarks/aot-hotpath-bench.ss
    "{{ gerbil_path }}/bin/kontinuum-aot-bench"

# Compile and run any True-SMP Scheme benchmark under benchmarks/ (single unified runner).
# Canonical real-model target (ADR-0073): Qwen/Qwen4-35B-A3B.
[group('benchmark')]
bench-smp script workers="8" model_dir=".cache/models/Qwen4-35B-A3B" dtype="q4_0" backend="auto": build-smp-libs
    @name=$(basename "{{ script }}" .ss); \
    out_bin="{{ gerbil_path }}/bin/kontinuum-${name}"; \
    GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" \
      DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib" GERBIL_LOADPATH="{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -exe \
      -cc-options "-I{{ justfile_directory() }}/csrc/include" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}" \
      -o "$out_bin" "{{ script }}"; \
    KONTINUUM_WORKERS="{{ workers }}" KONTINUUM_MODEL_DIR="{{ model_dir }}" \
      KONTINUUM_DTYPE="{{ dtype }}" KONTINUUM_BACKEND="{{ backend }}" \
      "$out_bin" "-:p{{ workers }},max-heap={{ gerbil_max_heap }}"

# Canonical scenario-driven pure-Scheme live HTTP/SSE benchmark suite (ADR-0013 Stage 3B; zero Python).
# Scenarios: all | single-req | spec-coexec | cpu-vs-metal | multi-choice | quant-tiled | tiering-13k.
[group('benchmark')]
bench-suite scenario="all" model="qwen4-35b-a3b" dtype="": build-serve
    GERBIL_PATH="{{ gerbil_path }}" GERBIL_LOADPATH="{{ kontinuum_loadpath }}" {{ darwin_env }} \
      gxi {{ gerbil_runtime_opts }} benchmarks/kontinuum-suite.ss "{{ scenario }}" "{{ model }}" "{{ dtype }}"

# The pinned PolyStrata checkout supplies the original Metal sampler and runtime.
[group('benchmark')]
bench-policy-panel-metal model=".cache/models/Qwen4-35B-A3B" mode="panel":
    #!/usr/bin/env bash
    set -euo pipefail
    poly=.data/PolyStrata
    test "$(git -C "$poly" rev-parse HEAD)" = 4106d1a7c1dc37db8c0dd4d51261699d2cb65f4e
    git -C "$poly" diff --quiet HEAD -- engine/metal
    test -r "{{model}}"
    build="$PWD/.cache/policy-panel"
    GERBIL_PATH="$build/native" just build-native-lib >&2
    rt="$build/native/runtime"
    src="$poly/engine/metal/src"
    sdk="$(/usr/bin/xcrun --sdk macosx --show-sdk-path)"
    /usr/bin/clang++ -isysroot "$sdk" -std=c++20 -O3 -fobjc-arc -DSTRATA_GGML_COMMON_DEFAULT='""' -DSTRATA_METAL_KERNELS_DEFAULT='""' -c "$src/mtl_rt.mm" -o "$build/mtl_rt.o"
    /usr/bin/clang++ -isysroot "$sdk" -std=c++20 -O3 -I"$src" -Icsrc/include benchmarks/policy-panel-metal.cpp "$build/mtl_rt.o" "$rt/libkontinuum_substrate.dylib" -Wl,-rpath,"$rt" -framework Foundation -framework Metal -o "$build/policy-panel"
    if [[ "{{mode}}" == delivery ]]; then
      export STRATA_METAL_KERNELS="$PWD/$poly/engine/metal/kernels"
      export GERBIL_HOME="{{smp_gerbil_home}}"
      export GERBIL_LOADPATH="{{smp_gerbil_path}}/lib:{{smp_lib_dir}}${GERBIL_LOADPATH:+:$GERBIL_LOADPATH}"
      exec "{{smp_gerbil_bin}}/gxi" -:p4 benchmarks/policy-panel-delivery.ss --delivery "$build/policy-panel" "{{model}}"
    fi
    args=("{{model}}")
    case "{{mode}}" in thresholds) args+=(thresholds) ;; panel) ;; *) exit 2 ;; esac
    STRATA_METAL_KERNELS="$PWD/$poly/engine/metal/kernels" "$build/policy-panel" "${args[@]}"

[group('benchmark')]
bench-conditional-labels-metal model=".cache/models/Qwen4-35B-A3B" tokenizer=".cache/models/Qwen4-35B-A3B/tokenizer.json" mode="fixed" ascent_dir=(ghq_root + "/github.com/tao3k/gerbil-ascent"):
    #!/usr/bin/env bash
    set -euo pipefail
    build="$PWD/.cache/policy-panel"
    GERBIL_PATH="$build/native" just build-native-lib >&2
    rt="$build/native/runtime"
    sdk="$(/usr/bin/xcrun --sdk macosx --show-sdk-path)"
    /usr/bin/clang -isysroot "$sdk" -O3 -fobjc-arc -DKONT_ENABLE_METAL -Icsrc/core -Icsrc/include -Icsrc/backends/metal -c benchmarks/conditional-labels-replay.m -o "$build/label-replay.o"
    /usr/bin/clang -isysroot "$sdk" -O3 -fobjc-arc -DKONT_ENABLE_METAL -Icsrc/core -Icsrc/include -Icsrc/backends/metal -c benchmarks/position-panel.m -o "$build/position-panel.o"
    /usr/bin/clang++ -isysroot "$sdk" -std=c++20 -O3 -Icsrc/core -Icsrc/include benchmarks/conditional-labels-metal.cpp benchmarks/position-panel.cpp benchmarks/first-layout.cpp benchmarks/layout-edits.cpp "$build/label-replay.o" "$build/position-panel.o" -framework Foundation -framework Metal "$rt/libkontinuum_substrate.dylib" -Wl,-rpath,"$rt" -o "$build/conditional-labels"
    plan_args=()
    if [[ "{{mode}}" == positions || "{{mode}}" == first-layout || "{{mode}}" == first-layout-switch || "{{mode}}" == layout-edits ]]; then plan_args+=(--positions); fi
    if [[ "{{mode}}" == teacher-rows ]]; then plan_args+=(--teacher-rows); fi
    GERBIL_LOADPATH="{{ascent_dir}}/.gerbil/lib${GERBIL_LOADPATH:+:$GERBIL_LOADPATH}" gxi dev/proofs/ascent/conditional-labels.ss --write-plan "$build/conditional-labels.plan" ${plan_args[@]+"${plan_args[@]}"}
    args=()
    case "{{mode}}" in fixed) ;; adaptive|global|global-edits|positions|first-layout|first-layout-switch|layout-edits|teacher-rows) args+=("{{mode}}") ;; *) exit 2 ;; esac
    "$build/conditional-labels" "{{model}}" "{{tokenizer}}" "$build/conditional-labels.plan" ${args[@]+"${args[@]}"}

[group('benchmark')]
bench-choice-prefix-metal model=".cache/models/Qwen4-35B-A3B" tokenizer=".cache/models/Qwen4-35B-A3B/tokenizer.json":
    #!/usr/bin/env bash
    set -euo pipefail
    build="$PWD/.cache/choice-prefix"
    GERBIL_PATH="$build/native" just build-native-lib >&2
    rt="$build/native/runtime"
    /usr/bin/clang++ -isysroot "$(/usr/bin/xcrun --sdk macosx --show-sdk-path)" -std=c++20 -O3 -Icsrc/include benchmarks/choice-prefix-metal.cpp "$rt/libkontinuum_substrate.dylib" -Wl,-rpath,"$rt" -o "$build/worker"
    gxi benchmarks/choice-prefix.ss --measure "$build/worker" "{{model}}" "{{tokenizer}}"

[group('benchmark')]
bench-image-page-maxsim data=".cache/page-maxsim" mode="main":
    #!/usr/bin/env bash
    set -euo pipefail
    args=()
    case "{{mode}}" in main) ;; control|owner|smoke|replacement) args+=("--{{mode}}");; streams) args+=(--control --streams);; *) exit 2;; esac
    uv run --no-project --python 3.11 --with pyarrow==26.0.1 --with numpy==2.4.6 --with mlx==0.32.5 python benchmarks/image-page-maxsim.py "{{data}}" ${args[@]+"${args[@]}"}

[group('benchmark')]
bench-image-page-frontier data=".cache/page-maxsim":
    uv run --no-project --python 3.11 --with pyarrow==26.0.1 --with numpy==2.4.6 --with mlx==0.32.5 python benchmarks/image-page-frontier.py "{{data}}"

[group('benchmark')]
bench-image-page-revision data=".cache/page-maxsim":
    uv run --no-project --python 3.11 --with pyarrow==26.0.1 --with numpy==2.4.6 --with mlx==0.32.5 python benchmarks/image-page-revision.py "{{data}}"

[group('benchmark')]
bench-vision-editions data=".cache/vision-editions" repo=".data/PolyStrata" poppler="/opt/homebrew/opt/poppler":
    #!/usr/bin/env bash
    set -euo pipefail
    run=(uv run --no-project --python 3.12 --with torch==2.14.0 --with torchvision==0.29.2 --with timm==1.0.22 --with pillow==13.0.0 --with safetensors==0.8.0 --with numpy==2.4.6 python)
    "${run[@]}" benchmarks/vision-editions-render.py "{{data}}" "{{repo}}" --pdftoppm "{{poppler}}/bin/pdftoppm"
    "${run[@]}" benchmarks/vision-editions.py "{{data}}"
    c++ -std=c++17 -Wall -Wextra -Werror -dynamiclib -I"{{poppler}}/include" -L"{{poppler}}/lib" -lpoppler-cpp benchmarks/vision-editions-poppler.cpp -o "{{data}}/poppler-view.dylib"
    "${run[@]}" benchmarks/vision-editions-slice.py "{{data}}"
    "${run[@]}" benchmarks/vision-editions-slice.py "{{data}}" --no-hinting
    "${run[@]}" benchmarks/vision-editions-joint.py "{{data}}"

[group('benchmark')]
bench-rank-history repo=".data/PolyStrata" mode="main":
    #!/usr/bin/env bash
    set -euo pipefail
    args=()
    if [[ "{{mode}}" == idle ]]; then
        exec python3.11 benchmarks/rank-history-idle.py "{{repo}}" dev/evidence/artifacts/rank-history-m2-pro.zip
    fi
    case "{{mode}}" in main) ;; fragments) args+=(--fragments);; *) exit 2;; esac
    python3.11 benchmarks/rank-history.py "{{repo}}" dev/evidence/artifacts/rank-history-m2-pro.zip ${args[@]+"${args[@]}"}
