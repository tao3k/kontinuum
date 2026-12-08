;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Standalone Build-Time Positive-Allowlist Boundary Gate
;;; (`dev/check-actuator-boundary.ss`, invoked by root `build.ss --server`).
;;;
;;; Enforces strictly what IS allowed to exist in `csrc/` (zero deleted-file
;;; graveyards):
;;;   - Exact positive allowlists for `csrc/*.ss`, `csrc/include/`, `csrc/core/`, `csrc/verify/`
;;;   - Strict monotonic ceiling `<= 252` explicit FFI bindings across `csrc/ffi*.ss`
;;;   - Strictly `<= 52` files & `0` hardcoded `kernel void` shaders in `csrc/backends/metal/`
;;;   - `std/` has `0` `csrc/ffi` imports; `runtime/emmu-kv/` allows only `profile-bundle.ss`
;;;   - 3 Anti-C-Escape Hard Boundaries (CPU_CAST_ESCAPE, GPU_CONTROL_PLANE_ESCAPE, VENDOR_SYNTAX_IN_PORTABLE_IR)

(export assert-pure-scheme-control-plane-boundary!
        assert-no-server-umbrella-ffi-imports!)

(def (%str-eq-at? (hay : :string) (off : :fixnum) (pat : :string)) => :boolean
  (let ((hn (string-length hay)) (pn (string-length pat)))
    (and (fx>= off 0)
         (fx<= (fx+ off pn) hn)
         (let lp ((i 0))
           (cond ((fx>= i pn) #t)
                 ((char=? (string-ref hay (fx+ off i)) (string-ref pat i)) (lp (fx+ i 1)))
                 (else #f))))))

(def (%sub-contains? (hay : :string) (needle : :string)) => :boolean
  (let ((hlen (string-length hay)) (nlen (string-length needle)))
    (if (or (fx= nlen 0) (fx> nlen hlen))
      #f
      (let ((limit (fx- hlen nlen)))
        (let lp ((i 0))
          (cond ((fx> i limit) #f)
                ((%str-eq-at? hay i needle) #t)
                (else (lp (fx+ i 1)))))))))

(def (%str-pfx? (pfx : :string) (s : :string)) => :boolean
  (%str-eq-at? s 0 pfx))

(def (%str-sfx? (sfx : :string) (s : :string)) => :boolean
  (string-suffix? sfx s))

(def (%strip-comment (ln : :string))
  (let ((n (string-length ln)))
    (let lp ((i 0) (in-s? #f) (esc? #f))
      (cond
        ((= i n) ln)
        (in-s?
         (let ((ch (string-ref ln i)))
           (cond (esc? (lp (+ i 1) #t #f))
                 ((char=? ch #\\) (lp (+ i 1) #t #t))
                 ((char=? ch #\") (lp (+ i 1) #f #f))
                 (else (lp (+ i 1) #t #f)))))
        ((char=? (string-ref ln i) #\") (lp (+ i 1) #t #f))
        ((char=? (string-ref ln i) #\;) (substring ln 0 i))
        (else (lp (+ i 1) #f #f))))))

(def (%for-each-ss (dir : :string) (rel-pfx : :string) proc)
  (when (file-exists? dir)
    (for-each
      (lambda (name)
        (let ((full (string-append dir "/" name))
              (rel  (string-append rel-pfx "/" name)))
          (when (file-exists? full)
            (cond
              ((eq? (file-type full) 'directory) (%for-each-ss full rel proc))
              ((%str-sfx? ".ss" name) (proc full rel))))))
      (directory-files dir))))

(def (%check-allowlist (dir : :string) (rel-pfx : :string) (allowed : :list)
                       (ext : :t) leaks)
  (if (not (file-exists? dir))
    leaks
    (let ((acc leaks))
      (for-each
        (lambda (name)
          (let ((full (string-append dir "/" name)))
            (when (and (file-exists? full)
                       (not (eq? (file-type full) 'directory))
                       (or (not ext) (%str-sfx? ext name)))
              (unless (member name allowed)
                (set! acc (cons (string-append "UNALLOWLISTED_CSRC_FILE: " rel-pfx "/" name) acc))))))
        (directory-files dir))
      acc)))

(def (assert-pure-scheme-control-plane-boundary! (srcdir : :string)) => :void
  (let ((allowed-ss
         '("build.ss" "ffi.ss" "ffi-syntax.ss" "ffi-engine.ss" "ffi-gpu-device.ss"
           "ffi-looped.ss" "ffi-model-props.ss" "ffi-platform.ss" "ffi-shm.ss"))
        (allowed-inc
         '("kont_abi.h" "kont_abi_eval_slice.h" "kont_activation_neon.h" "kont_backend.h"
           "kont_backend_defaults.h" "kont_bitset_neon.h" "kont_container_bounds.h"
           "kont_cpu_pool_sync.h" "kont_dag_desc.h" "kont_dag_flags_gen.h"
           "kont_dtype_matrix_gen.h" "kont_frontier_fusion.h" "kont_gemm_4b4r_neon.h"
           "kont_gpu_device.h" "kont_gpu_dispatch.h" "kont_gqa_group4_neon.h"
           "kont_hotpath_kernels.h" "kont_lazy_expert_overclock.h" "kont_linear_backend.h"
           "kont_metal_mmap_window.h" "kont_model_spec.h" "kont_plan_bytecode.h"
           "kont_profile_dispatch.h" "kont_provider_plugin.h" "kont_qwen4_engine.h"
           "kont_qwen4_loader.h" "kont_qwen4_moe.h" "kont_qwen4_qsa_neon.h"
           "kont_sampler.h" "kont_sampler_neon_exp.h" "kont_silicon_concurrency.h"
           "kont_tensor.h" "kont_weight_binding.h"))
        (allowed-core
         '("cpu_gqa_simd.h" "dag_desc.c" "dtype_traits.c" "engine_facade.c"
           "frontier_fusion_plan.c" "gpu_device_stubs.c" "hybrid_ssm.c" "hybrid_ssm_cpu.c"
           "hybrid_ssm_cpu_workers.h" "hybrid_ssm_tree_workers.h" "kont_internal.h"
           "kont_sha256.h" "layer_slice.c" "layer_slice_bounds.h" "lazy_expert_model.c"
           "lazy_expert_overclock.c" "lazy_expert_slab_xfer.c" "lazy_expert_telemetry.c"
           "lineage_cluster.c" "looped_depth.c" "looped_depth.h" "looped_depth_loader.c"
           "mla_moe.c" "mla_moe_fixtures.c" "mla_moe_scratch.h" "model.c" "model_spec.c"
           "moe_strata_cache.c" "moe_strata_cache.h" "plan_bytecode.c" "platform_catalog.c"
           "prim_attn_geglu.c" "prim_hc_ple_qsa.c" "profile_dispatch.c" "qwen35_ops.h"
           "qwen4_moe_ref_engine.c" "qwen4_moe_ref_exec.c" "registry.c" "sampler.c"
           "silicon_concurrency.c" "substrate_process_guard.c" "topology.c" "weight_binding.c"))
        (allowed-verify '("accel_ci_stubs.h" "cuda_vmm_ci_stub.h"))
        (metal-dir  (string-append srcdir "/csrc/backends/metal"))
        (max-files  52)
        (max-ffi    252)
        (leaks      '()))
    ;; 1. Positive directory allowlists for `csrc/`
    (set! leaks (%check-allowlist (string-append srcdir "/csrc") "csrc" allowed-ss ".ss" leaks))
    (set! leaks (%check-allowlist (string-append srcdir "/csrc/include") "csrc/include" allowed-inc #f leaks))
    (set! leaks (%check-allowlist (string-append srcdir "/csrc/core") "csrc/core" allowed-core #f leaks))
    (set! leaks (%check-allowlist (string-append srcdir "/csrc/verify") "csrc/verify" allowed-verify #f leaks))
    ;; 2. Monotonic ceiling on explicit FFI declarations across `csrc/ffi*.ss`
    (let ((ffi-cnt 0))
      (for-each
        (lambda (name)
          (when (and (%str-pfx? "ffi" name) (%str-sfx? ".ss" name))
            (let ((full (string-append srcdir "/csrc/" name)))
              (when (file-exists? full)
                (call-with-input-file full
                  (lambda (p)
                    (let lp ()
                      (let ((ln (read-line p)))
                        (unless (eof-object? ln)
                          (let ((cl (%strip-comment ln)))
                            (when (and (%str-pfx? "    (c-kont-" cl)
                                       (not (%sub-contains? cl "(def ")))
                              (set! ffi-cnt (+ ffi-cnt 1))))
                          (lp))))))))))
        allowed-ss)
      (when (> ffi-cnt max-ffi)
        (set! leaks (cons (string-append "EXPLICIT_FFI_CAP_EXCEEDED: "
                                         (number->string ffi-cnt) " > " (number->string max-ffi))
                          leaks))))
    ;; 3. Metal actuator directory cap & 0 hardcoded `kernel void` shaders
    (when (file-exists? metal-dir)
      (let ((n-files 0))
        (for-each
          (lambda (name)
            (let ((full (string-append metal-dir "/" name)))
              (when (and (file-exists? full) (not (eq? (file-type full) 'directory)))
                (set! n-files (+ n-files 1))
                (call-with-input-file full
                  (lambda (p)
                    (let lp ()
                      (let ((ln (read-line p)))
                        (unless (eof-object? ln)
                          (when (%sub-contains? ln "kernel void")
                            (set! leaks (cons (string-append "HARDCODED_C_SHADER: " name) leaks)))
                          (lp)))))))))
          (directory-files metal-dir))
        (when (> n-files max-files)
          (set! leaks (cons (string-append "METAL_DIR_FILE_CAP_EXCEEDED: "
                                           (number->string n-files) " > " (number->string max-files))
                            leaks)))))
    ;; 4. Pure c-ast + semantic naming gate
    (for-each
      (lambda (sub)
        (let ((dir (string-append srcdir "/" sub)))
          (when (file-exists? dir)
            (for-each
              (lambda (name)
                (let ((full (string-append dir "/" name)))
                  (when (and (file-exists? full) (not (eq? (file-type full) 'directory)))
                    (when (let has-digit? ((i 0))
                            (and (< i (string-length name))
                                 (let ((ch (string-ref name i)))
                                   (or (and (char>=? ch #\0) (char<=? ch #\9))
                                       (has-digit? (+ i 1))))))
                      (set! leaks (cons (string-append "NUMBERED_PIPELINE_FILENAME: " sub "/" name) leaks)))
                    (unless (string=? sub "kernel/tile-pipeline/profiles")
                      (call-with-input-file full
                        (lambda (p)
                          (let lp ()
                            (let ((ln (read-line p)))
                              (unless (eof-object? ln)
                                (when (%sub-contains? ln "kernel void")
                                  (set! leaks (cons (string-append "RAW_MSL_IN_SCHEME_AST: " sub "/" name) leaks)))
                                (lp))))))))))
              (directory-files dir)))))
      '("kernel/tile-pipeline/graph-ast"
        "kernel/tile-pipeline/vpt-shaders"
        "kernel/tile-pipeline/profiles"
        "runtime/decode/platforms"))
    ;; 5. Pure-Scheme boundary: `std/` has 0 `csrc/ffi` imports; `runtime/emmu-kv/` allows only `profile-bundle.ss`
    (%for-each-ss (string-append srcdir "/std") "std"
      (lambda (full rel)
        (call-with-input-file full
          (lambda (p)
            (let lp ()
              (let ((ln (read-line p)))
                (unless (eof-object? ln)
                  (when (%sub-contains? (%strip-comment ln) "csrc/ffi")
                    (set! leaks (cons (string-append "STD_FFI_BOUNDARY_VIOLATION: " rel) leaks)))
                  (lp))))))))
    (%for-each-ss (string-append srcdir "/runtime/emmu-kv") "runtime/emmu-kv"
      (lambda (full rel)
        (unless (string=? rel "runtime/emmu-kv/profile-bundle.ss")
          (call-with-input-file full
            (lambda (p)
              (let lp ()
                (let ((ln (read-line p)))
                  (unless (eof-object? ln)
                    (when (%sub-contains? (%strip-comment ln) "csrc/ffi")
                      (set! leaks (cons (string-append "EMMU_KV_FFI_BOUNDARY_VIOLATION: " rel) leaks)))
                    (lp)))))))))
    ;; 6. Three Mechanical Anti-C-Escape Hard Boundaries
    (for-each
      (lambda (sub)
        (%for-each-ss (string-append srcdir "/" sub) sub
          (lambda (full rel)
            (call-with-input-file full
              (lambda (p)
                (let lp ()
                  (let ((ln (read-line p)))
                    (unless (eof-object? ln)
                      (let ((cl (%strip-comment ln)))
                        (when (%sub-contains? cl "compiler/abi/")
                          (for-each
                            (lambda (imp)
                              (when (%sub-contains? cl imp)
                                (set! leaks (cons (string-append "CPU_CAST_ESCAPE: " rel " :: " imp) leaks))))
                            '("compiler/abi/c-ast" "compiler/abi/gpu-dsl"))))
                      (lp)))))))))
      '("std" "runtime/decode" "runtime/emmu-kv" "server/idwr-mesh"))
    (let ((forb-ctrl '("rollback_wave" "accept_reject" "lfu_evict" "lru_evict"
                       "engram_lookup" "bpe_merge" "utf8_decode" "tree_stage"
                       "kv_compact_policy" "c4_linearize")))
      (%for-each-ss (string-append srcdir "/kernel/tile-pipeline/graph-ast") "graph-ast"
        (lambda (full rel)
          (call-with-input-file full
            (lambda (p)
              (let lp ()
                (let ((ln (read-line p)))
                  (unless (eof-object? ln)
                    (let ((cl (%strip-comment ln)))
                      (for-each
                        (lambda (tok)
                          (when (%sub-contains? cl tok)
                            (set! leaks (cons (string-append "GPU_CONTROL_PLANE_ESCAPE: " rel " :: " tok) leaks))))
                        forb-ctrl))
                    (lp)))))))))
    (let ((forb-v '("device const" "simd_sum" "tg-array" "tg-barrier"
                    "simdgroup_float8x8" "simdgroup_multiply_accumulate"
                    "threadgroup_position_in_grid" "simdgroup_index_in_threadgroup"
                    "thread_index_in_simdgroup" "__shared__" "__syncthreads"
                    "__shfl_xor_sync" "blockIdx" "gl_WorkGroupID" "subgroupAdd")))
      (for-each
        (lambda (rel)
          (let ((full (string-append srcdir "/" rel)))
            (when (file-exists? full)
              (call-with-input-file full
                (lambda (p)
                  (let lp ()
                    (let ((ln (read-line p)))
                      (unless (eof-object? ln)
                        (let ((cl (%strip-comment ln)))
                          (for-each
                            (lambda (vt)
                              (when (%sub-contains? cl vt)
                                (set! leaks (cons (string-append "VENDOR_SYNTAX_IN_PORTABLE_IR: " rel " :: " vt) leaks))))
                            forb-v))
                        (lp)))))))))
        '("kernel/tile-pipeline/graph-ast/batch-mv-wide.ss"
          "kernel/tile-pipeline/graph-ast/spec-quant-formats.ss"
          "kernel/tile-pipeline/graph-ast/spec-quant-tiles.ss"
          "kernel/tile-pipeline/graph-ast/sxhalf-quant-formats.ss"
          "kernel/tile-pipeline/graph-ast/sxhalf-quant-tiles.ss"
          "kernel/tile-pipeline/graph-ast/coal-amx-tiles.ss"
          "kernel/tile-pipeline/graph-ast/compact-amx-tiles.ss"
          "kernel/tile-pipeline/graph-ast/compact-moe-amx-tiles.ss"
          "kernel/tile-pipeline/graph-ast/compact-hc-amx-tiles.ss"
          "kernel/tile-pipeline/graph-ast/cegar-surgical-tiles.ss"
          "kernel/tile-pipeline/graph-ast/exact-lmhead-pruning-tiles.ss"
          "kernel/tile-pipeline/graph-ast/ptq-tglut-tiles.ss")))
    ;; 7. Production Scheme planes MUST NOT carry redundant `smp` filenames (True-SMP is native).
    (for-each
      (lambda (sub)
        (%for-each-ss (string-append srcdir "/" sub) sub
          (lambda (_full rel)
            (when (%sub-contains? (string-downcase rel) "smp")
              (set! leaks (cons (string-append "REDUNDANT_SMP_PROD_FILENAME: " rel) leaks))))))
      '("std" "runtime" "server" "compiler" "kernel" "models"))
    (unless (null? leaks)
      (error "BUILD CONTRACT VIOLATION: Positive C-Actuator Allowlist breached!"
             (reverse leaks))))
  (void))

(def (assert-no-server-umbrella-ffi-imports! (raw-spec : :list)) => :void
  (let ((mods (filter-map (lambda (e)
                            (cond ((string? e) e)
                                  ((and (pair? e) (memq (car e) '(gxc gxc:))
                                        (pair? (cdr e)) (string? (cadr e)))
                                   (cadr e))
                                  (else #f)))
                          raw-spec)))
    (when (member "csrc/ffi" mods)
      (error "BUILD CONTRACT VIOLATION: Yuanxu Server __std-make-spec MUST NOT import umbrella :tao3k/kontinuum/csrc/ffi"))
    (let ((leaks (filter (lambda (m) (%str-pfx? "kernel/tile-pipeline/shader-bundle" m)) mods)))
      (unless (null? leaks)
        (error "BUILD CONTRACT VIOLATION: Yuanxu Server __std-make-spec MUST NOT pull build-time shader-bundle codegen modules"
               leaks)))))
