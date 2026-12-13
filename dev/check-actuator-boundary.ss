;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Standalone Build-Time Positive-Allowlist Boundary Gate
;;; (`dev/check-actuator-boundary.ss`, invoked by root `build.ss --server`).
;;;
;;; Enforces strictly what IS allowed to exist in `csrc/` (zero deleted-file
;;; graveyards):
;;;   - Exact positive allowlists for `csrc/` subdirs (`backends`, `include`),
;;;     `csrc/backends/` subdirs (`metal` active + `cuda`/`ascend`/`rocm`/`vulkan` non-C placeholders),
;;;     `csrc/*.ss` (3), `csrc/include/` (5), `csrc/backends/metal/` (1)
;;;   - Strict monotonic ceiling `<= 13` explicit FFI bindings across `csrc/ffi*.ss`
;;;   - Strictly `<= 1` file & `0` hardcoded `kernel void` shaders in `csrc/backends/metal/`
;;;   - `std/` and `runtime/emmu-kv/` both have `0` `csrc/ffi` imports
;;;   - 3 Anti-C-Escape Hard Boundaries (CPU_CAST_ESCAPE, GPU_CONTROL_PLANE_ESCAPE, VENDOR_SYNTAX_IN_PORTABLE_IR)

(export assert-pure-scheme-control-plane-boundary!
        assert-no-server-umbrella-ffi-imports!)

(def (%sub-contains? (hay : :string) (needle : :string)) => :boolean
  (and (fx> (string-length needle) 0)
       (if (string-contains hay needle) #t #f)))

(def (%str-pfx? (pfx : :string) (s : :string)) => :boolean
  (string-prefix? pfx s))

(def (%str-sfx? (sfx : :string) (s : :string)) => :boolean
  (string-suffix? sfx s))

(def (%strip-comment (ln : :string))
  (if (not (string-index ln #\;))
    ln
    (let ((n (string-length ln)))
      (let lp ((i 0) (in-s? #f) (esc? #f))
        (cond
          ((fx= i n) ln)
          (in-s?
           (let ((ch (string-ref ln i)))
             (cond (esc? (lp (fx+ i 1) #t #f))
                   ((char=? ch #\\) (lp (fx+ i 1) #t #t))
                   ((char=? ch #\") (lp (fx+ i 1) #f #f))
                   (else (lp (fx+ i 1) #t #f)))))
          ((char=? (string-ref ln i) #\") (lp (fx+ i 1) #t #f))
          ((char=? (string-ref ln i) #\;) (substring ln 0 i))
          (else (lp (fx+ i 1) #f #f)))))))

;; External toolchain path segments that legitimately keep their upstream names.
(def +toolchain-path-segments+
  '("gerbil-smp" "gambit-SMP" "gambit-smp" "smp-lib" "smp-home" "SMPC"))

(def (%drop-all (hay : :string) (needle : :string)) => :string
  (let ((n (string-length needle)))
    (let lp ((i 0) (acc '()) (start 0))
      (cond
       ((> (+ i n) (string-length hay))
        (apply string-append (reverse (cons (substring hay start (string-length hay)) acc))))
       ((string=? (substring hay i (+ i n)) needle)
        (lp (+ i n) (cons (substring hay start i) acc) (+ i n)))
       (else (lp (+ i 1) acc start))))))

(def (%drop-toolchain-paths (ln : :string)) => :string
  (let lp ((xs +toolchain-path-segments+) (s ln))
    (if (null? xs) s (lp (cdr xs) (%drop-all s (car xs))))))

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

(def (%check-subdir-allowlist (dir : :string) (rel-pfx : :string) (allowed : :list) leaks)
  (if (not (file-exists? dir))
    leaks
    (let ((acc leaks))
      (for-each
        (lambda (name)
          (let ((full (string-append dir "/" name)))
            (when (and (file-exists? full) (eq? (file-type full) 'directory))
              (unless (member name allowed)
                (set! acc (cons (string-append "UNALLOWLISTED_CSRC_SUBDIR: " rel-pfx "/" name) acc))))))
        (directory-files dir))
      acc)))

(def (assert-pure-scheme-control-plane-boundary! (srcdir : :string)) => :void
  (let ((allowed-subdirs '("backends" "include"))
        (allowed-backend-subdirs '("metal" "cuda" "ascend" "rocm" "vulkan"))
        (allowed-placeholder-files '("README.org"))
        (allowed-ss
         '("build.ss" "ffi-syntax.ss" "ffi-gpu-device.ss"))
        (allowed-inc
         '("kont_container_bounds.h" "kont_gpu_device.h"
           "kont_gpu_dispatch.h" "kont_hotpath_kernels.h" "kont_silicon_concurrency.h"))
        (allowed-metal
         '("metal_device_actuator.m"))
        (metal-dir  (string-append srcdir "/csrc/backends/metal"))
        (max-files  1)
        (max-ffi    13)
        (leaks      '()))
    ;; 1. Positive directory & subdirectory allowlists for `csrc/`
    (set! leaks (%check-subdir-allowlist (string-append srcdir "/csrc") "csrc" allowed-subdirs leaks))
    (set! leaks (%check-subdir-allowlist (string-append srcdir "/csrc/backends") "csrc/backends" allowed-backend-subdirs leaks))
    (set! leaks (%check-allowlist (string-append srcdir "/csrc") "csrc" allowed-ss ".ss" leaks))
    (set! leaks (%check-allowlist (string-append srcdir "/csrc/include") "csrc/include" allowed-inc #f leaks))
    (set! leaks (%check-allowlist metal-dir "csrc/backends/metal" allowed-metal #f leaks))
    (for-each
      (lambda (sub)
        (unless (string=? sub "metal")
          (let ((bdir (string-append srcdir "/csrc/backends/" sub))
                (bpfx (string-append "csrc/backends/" sub)))
            (set! leaks (%check-subdir-allowlist bdir bpfx '() leaks))
            (set! leaks (%check-allowlist bdir bpfx allowed-placeholder-files #f leaks)))))
      allowed-backend-subdirs)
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
        "runtime/decode/platforms"
        "profiles/platforms/specs"))
    ;; 5. Pure-Scheme boundary: BOTH `std/` and `runtime/emmu-kv/` have 0 `csrc/ffi` imports
    (%for-each-ss (string-append srcdir "/std") "std"
      (lambda (full rel)
        (call-with-input-file full
          (lambda (p)
            (let lp ()
              (let ((ln (read-line p)))
                (unless (eof-object? ln)
                  (when (and (%sub-contains? ln "csrc/ffi")
                             (%sub-contains? (%strip-comment ln) "csrc/ffi"))
                    (set! leaks (cons (string-append "STD_FFI_BOUNDARY_VIOLATION: " rel) leaks)))
                  (lp))))))))
    (%for-each-ss (string-append srcdir "/runtime/emmu-kv") "runtime/emmu-kv"
      (lambda (full rel)
        (call-with-input-file full
          (lambda (p)
            (let lp ()
              (let ((ln (read-line p)))
                (unless (eof-object? ln)
                  (when (and (%sub-contains? ln "csrc/ffi")
                             (%sub-contains? (%strip-comment ln) "csrc/ffi"))
                    (set! leaks (cons (string-append "EMMU_KV_FFI_BOUNDARY_VIOLATION: " rel) leaks)))
                  (lp))))))))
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
                      (when (%sub-contains? ln "compiler/abi/")
                        (let ((cl (%strip-comment ln)))
                          (when (%sub-contains? cl "compiler/abi/")
                            (for-each
                              (lambda (imp)
                                (when (%sub-contains? cl imp)
                                  (set! leaks (cons (string-append "CPU_CAST_ESCAPE: " rel " :: " imp) leaks))))
                              '("compiler/abi/c-ast" "compiler/abi/gpu-dsl")))))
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
        '("kernel/tile-pipeline/tile-op-mixins.ss"
          "kernel/tile-pipeline/tile-op-prototypes.ss"
          "kernel/tile-pipeline/tile-op-spec-frontend.ss"
          "kernel/tile-pipeline/graph-ast/batch-mv-wide.ss"
          "kernel/tile-pipeline/graph-ast/spec-quant-formats.ss"
          "kernel/tile-pipeline/graph-ast/spec-quant-tiles.ss"
          "kernel/tile-pipeline/graph-ast/sxhalf-quant-formats.ss"
          "kernel/tile-pipeline/graph-ast/sxhalf-quant-tiles.ss"
          "kernel/tile-pipeline/graph-ast/compact-amx-tiles.ss"
          "kernel/tile-pipeline/graph-ast/paired-k-dequant-helpers.ss"
          "kernel/tile-pipeline/graph-ast/paired-k-amx-tiles.ss"
          "kernel/tile-pipeline/graph-ast/paired-k-verify-tiles.ss"
          "kernel/tile-pipeline/graph-ast/epistemic-super-attn-tiles.ss"
          "kernel/tile-pipeline/graph-ast/oopp-pyramid-conv-tiles.ss"
          "kernel/tile-pipeline/graph-ast/compact-moe-amx-tiles.ss"
          "kernel/tile-pipeline/graph-ast/compact-hc-amx-tiles.ss"
          "kernel/tile-pipeline/graph-ast/cegar-surgical-tiles.ss"
          "kernel/tile-pipeline/graph-ast/exact-lmhead-pruning-tiles.ss"
          "kernel/tile-pipeline/graph-ast/ptq-tglut-tiles.ss"
          "kernel/tile-pipeline/graph-ast/gpu-native-quant-tiles.ss"
          "kernel/tile-pipeline/graph-ast/eagle-draft-tiles.ss"
          "kernel/tile-pipeline/graph-ast/eagle-distill-tiles.ss"
          "kernel/tile-pipeline/graph-ast/grouped-verify-attn-tiles.ss"
          "kernel/tile-pipeline/graph-ast/narrow-quant-decode-tiles.ss"
          "kernel/tile-pipeline/graph-ast/moe-gdn-decode-tiles.ss"
          "kernel/tile-pipeline/graph-ast/moe-router-mass-tiles.ss"
          "kernel/tile-pipeline/graph-ast/moe-lookahead-confinement-tiles.ss"
          "kernel/tile-pipeline/graph-ast/coalesced-lmhead-mma-tiles.ss")))
    ;; 6b. Single-entry `kernel/tile-lang/objects` & strict 4-layer Kernel DAG mechanical guard:
    ;;     - Private layers under `kernel/tile-lang/` MUST ONLY be loaded via `:tao3k/kontinuum/kernel/tile-lang/objects`.
    ;;     - Strict acyclic DAG: `tile-lang < tile-pipeline < tile-schedule < tile-crucible`.
    (let ((private-tl '("kernel/tile-lang/lowering"
                        "kernel/tile-lang/syntax"
                        "kernel/tile-lang/geometry"
                        "kernel/tile-lang/geometry-"
                        "kernel/tile-lang/contract")))
      (for-each
        (lambda (sub)
          (%for-each-ss (string-append srcdir "/" sub) sub
            (lambda (full rel)
              (unless (%str-pfx? "kernel/tile-lang/" rel)
                (call-with-input-file full
                  (lambda (p)
                    (let lp ((line-no 1))
                      (let ((ln (read-line p)))
                        (unless (eof-object? ln)
                          (let ((cl (%strip-comment ln)))
                            (for-each
                              (lambda (priv)
                                (when (%sub-contains? cl priv)
                                  (set! leaks (cons (string-append "TILE_LANG_PRIVATE_IMPORT: " rel ":" (number->string line-no) " :: " priv) leaks))))
                              private-tl))
                          (lp (+ line-no 1)))))))))))
        '("std" "runtime" "server" "compiler" "kernel" "models" "profiles" "reasoning" "t")))
    (for-each
      (lambda (rule)
        (let ((dir (car rule)) (forb-list (cdr rule)))
          (%for-each-ss (string-append srcdir "/" dir) dir
            (lambda (full rel)
              (call-with-input-file full
                (lambda (p)
                  (let lp ((line-no 1))
                    (let ((ln (read-line p)))
                      (unless (eof-object? ln)
                        (let ((cl (%strip-comment ln)))
                          (for-each
                            (lambda (forb)
                              (when (%sub-contains? cl forb)
                                (set! leaks (cons (string-append "KERNEL_DAG_BACK_EDGE: " rel ":" (number->string line-no) " :: " forb) leaks))))
                            forb-list))
                        (lp (+ line-no 1)))))))))))
      '(("kernel/tile-lang"          "kernel/tile-pipeline" "kernel/tile-schedule" "kernel/tile-crucible" "runtime/" "server/" "csrc/ffi")
        ("kernel/tile-pipeline"      "kernel/tile-schedule" "kernel/tile-crucible" "profiles/platforms" ":tao3k/kontinuum/runtime/" ":tao3k/kontinuum/server/")
        ("kernel/tile-schedule"      "kernel/tile-crucible" "profiles/" ":tao3k/kontinuum/runtime/" ":tao3k/kontinuum/server/" "models/" "reasoning/")
        ("profiles/platforms"        "runtime/decode")
        ("compiler/contract-decoder" "runtime/substrate-bridge" "runtime/emmu-kv" "runtime/decode" "runtime/residency" ":tao3k/kontinuum/server/")
        ("runtime/concurrency"       "runtime/residency" "runtime/continuation" "runtime/decode" ":tao3k/kontinuum/server/")
        ("runtime"                   "kernel/tile-crucible")))
    ;; 7. Production Scheme planes MUST NOT carry redundant `smp` filenames.
    (for-each
      (lambda (sub)
        (%for-each-ss (string-append srcdir "/" sub) sub
          (lambda (_full rel)
            (when (%sub-contains? (string-downcase rel) "smp")
              (set! leaks (cons (string-append "REDUNDANT_SMP_PROD_FILENAME: " rel) leaks))))))
      '("std" "runtime" "server" "compiler" "kernel" "models"))
    ;; 7b. Production sources speak the actor/fan-out vocabulary only: the retired
    ;;     `smp` vocabulary may appear solely inside external toolchain paths.
    (for-each
      (lambda (sub)
        (%for-each-ss (string-append srcdir "/" sub) sub
          (lambda (full rel)
            (call-with-input-file full
              (lambda (p)
                (let lp ()
                  (let ((ln (read-line p)))
                    (unless (eof-object? ln)
                      (let ((clean (%drop-toolchain-paths ln)))
                        (when (or (%sub-contains? clean "smp")
                                  (%sub-contains? clean "Smp")
                                  (%sub-contains? clean "SMP"))
                          (set! leaks (cons (string-append "LEGACY_SMP_VOCABULARY: " rel) leaks))))
                      (lp)))))))))
      '("std" "runtime" "server" "compiler" "kernel" "models" "profiles" "reasoning"))
    ;; 8. HTTP serving plane MUST remain platform-agnostic (zero vendor-locked filenames).
    (%for-each-ss (string-append srcdir "/server/http-plane") "server/http-plane"
      (lambda (_full rel)
        (let ((lc (string-downcase rel)))
          (for-each
            (lambda (vendor)
              (when (%sub-contains? lc vendor)
                (set! leaks (cons (string-append "VENDOR_LOCKED_HTTP_PLANE_FILENAME: " rel) leaks))))
            '("metal" "cuda" "rocm" "vulkan" "ascend")))))
    ;; 9. Production Scheme planes MUST NOT carry legacy serving filenames or code symbols.
    (for-each
      (lambda (sub)
        (%for-each-ss (string-append srcdir "/" sub) sub
          (lambda (full rel)
            (when (%sub-contains? (string-downcase rel) "bandwidth")
              (set! leaks (cons (string-append "LEGACY_BANDWIDTH_PROD_FILENAME: " rel) leaks)))
            (call-with-input-file full
              (lambda (p)
                (let lp ((line-no 1))
                  (let ((ln (read-line p)))
                    (unless (eof-object? ln)
                      (let ((cl (string-downcase (%strip-comment ln))))
                        (when (or (%sub-contains? cl "post-bandwidth")
                                  (%sub-contains? cl "postbandwidth")
                                  (%sub-contains? cl "post_bandwidth"))
                          (set! leaks
                            (cons (string-append "LEGACY_BANDWIDTH_PROD_SYMBOL: "
                                                 rel ":" (number->string line-no))
                                  leaks))))
                      (lp (+ line-no 1))))))))))
      '("std" "runtime" "server" "compiler" "kernel" "models" "reasoning" "profiles"))
    ;; 10. Redundant `live` filenames banned in `server/` and `runtime/` (`REQ-DELC-65`).
    (for-each
      (lambda (sub)
        (%for-each-ss (string-append srcdir "/" sub) sub
          (lambda (_full rel)
            (let ((base (path-strip-directory (string-downcase rel))))
              (when (or (%str-pfx? "live-" base)
                        (%sub-contains? base "-live-")
                        (%str-sfx? "-live.ss" base))
                (set! leaks (cons (string-append "REDUNDANT_LIVE_PROD_FILENAME: " rel) leaks)))))))
      '("server" "runtime"))
    ;; 11. Portable plane sovereignty (`REQ-DELC-63/65/68`):
    ;;     - `server/http-plane/` MUST NOT import vendor/model-specific `models/qwen/` directly.
    ;;     - Portable `runtime/{decode,emmu-kv,residency,inference-engine,evolution}` and
    ;;       `server/idwr-mesh/features` MUST NOT carry vendor-locked filenames (outside `platforms/`).
    ;;     - `runtime/emmu` duplicate root MUST NOT exist (`runtime/emmu-kv` is the sole authoritative EMMU root).
    ;;     - `runtime/residency*` MUST NOT hardcode `36864` or `24576` wave-cap step cliffs.
    ;;     - `dev/proofs/`, `dev/sysml/`, `t/integration/server/fixtures/` MUST NOT carry `zero-legacy` filenames.
    (%for-each-ss (string-append srcdir "/server/http-plane") "server/http-plane"
      (lambda (full rel)
        (call-with-input-file full
          (lambda (p)
            (let lp ((line-no 1))
              (let ((ln (read-line p)))
                (unless (eof-object? ln)
                  (let ((cl (%strip-comment ln)))
                    (when (%sub-contains? cl "models/qwen/")
                      (set! leaks (cons (string-append "MODEL_LOCKED_HTTP_PLANE_IMPORT: " rel ":" (number->string line-no)) leaks))))
                  (lp (+ line-no 1)))))))))
    (for-each
      (lambda (sub)
        (%for-each-ss (string-append srcdir "/" sub) sub
          (lambda (_full rel)
            (let ((lc (string-downcase rel)))
              (unless (%sub-contains? lc "/platforms/")
                (for-each
                  (lambda (vendor)
                    (when (%sub-contains? lc vendor)
                      (set! leaks (cons (string-append "VENDOR_LOCKED_PORTABLE_FILENAME: " rel) leaks))))
                  '("metal" "cuda" "rocm" "vulkan" "ascend" "darwin")))))))
      '("runtime/decode" "runtime/emmu-kv" "runtime/residency" "runtime/inference-engine" "runtime/evolution"
        "server/idwr-mesh/features"))
    (for-each
      (lambda (retired)
        (when (file-exists? (string-append srcdir "/" retired))
          (set! leaks (cons (string-append "DUPLICATE_RUNTIME_ROOT_VIOLATION: " retired) leaks))))
      '("runtime/emmu"
        "runtime/residency-guard"
        "runtime/thread-scheduler"
        "runtime/fiber-scheduler"
        "runtime/wave-pipeline"))
    (for-each
      (lambda (retired-srv)
        (when (file-exists? (string-append srcdir "/" retired-srv))
          (set! leaks (cons (string-append "RETIRED_SERVER_MODULE_VIOLATION: " retired-srv) leaks))))
      '("server/delta-strata/dag-sealing.ss"
        "server/idwr-mesh/ascent-cluster-governance.ss"
        "server/idwr-mesh/ascent-tenant-health-governance.ss"
        "server/idwr-mesh/ascent-traffic-governance.ss"
        "server/actor-protocol/wire-frame-codec.ss"
        "server/actor-protocol/fast-rpc-wire.ss"
        "server/actor-protocol/fast-rpc-encode.ss"
        "server/actor-protocol/fast-rpc-decode.ss"
        "server/actor-protocol/fast-rpc-codec.ss"
        "server/idwr-mesh/plas-wavefront-actor.ss"
        "server/idwr-mesh/plas-epistemic-wavefront.ss"
        "server/idwr-mesh/mesh-runtime.ss"
        "server/actor-protocol/actor-dispatch-pool.ss"
        "server/actor-protocol/adaptive-actor-types.ss"
        "server/actor-protocol/adaptive-actor-supervisor.ss"
        "server/actor-protocol/serving-supervisor-runtime.ss"
        "server/actor-protocol/pd-slab-stage.ss"
        "server/idwr-mesh/packstore-ab-rotation.ss"
        "server/continuation-plane/continuation-demand-ascent.ss"
        "server/scheduler-plane/plane-roots.ss"
        "server/continuation-plane/effect-handlers.ss"
        "server/continuation-plane/effect-syntax.ss"
        "server/continuation-plane/oopp-effect-handlers.ss"
        "server/continuation-plane/oopp-hybrid-wave-effects.ss"
        "server/scheduler-plane/dual-slot-pipeline.ss"
        "server/scheduler-plane/pareto-kdt-governor.ss"
        "server/delta-strata/dag-effects.ss"
        "server/delta-strata/pressure-policy.ss"
        "server/idwr-mesh/protocol-registry.ss"
        "server/compute-plane/worker-io-lane.ss"
        "server/http-plane/emmu-certified-continuation-orchestrator.ss"
        "server/emmu-kv-tiering-plane/moe-strata-cache.ss"
        "server/speculative-plane/spec-tree-actors.ss"
        "server/continuation-plane/think-continuation-trap.ss"
        "server/delta-strata/sse-bridge.ss"
        "server/continuation-plane/hole-dag-effects.ss"
        "server/actor-protocol/mcone-hole-turn-exec.ss"
        "server/actor-protocol/mcone-hole-actor.ss"
        "server/continuation-plane/serving-effects.ss"
        "server/actor-protocol/span-serving-turn-exec.ss"
        "server/actor-protocol/span-serving-actor.ss"
        "server/epistemic-plane/bitplane-fastweight-mop.ss"
        "server/continuation-plane/bitplane-fastweight-effects.ss"
        "server/actor-protocol/bitplane-fastweight-turn-exec.ss"
        "server/actor-protocol/bitplane-fastweight-actor.ss"
        "server/emmu-kv-tiering-plane/memory-governor-policy.ss"
        "server/emmu-kv-tiering-plane/kv-scope.ss"
        "server/emmu-kv-tiering-plane/graph-kv-serve.ss"
        "server/emmu-kv-tiering-plane/checkpoint-protocol.ss"
        "server/scheduler-plane/serve-record-defs.ss"
        "server/scheduler-plane/serve-egress-mailbox.ss"
        "server/scheduler-plane/serve-ingress-lifecycle.ss"
        "server/scheduler-plane/serve-req-lifecycle.ss"
        "server/scheduler-plane/serve-types-records.ss"
        "server/scheduler-plane/serve-types.ss"
        "server/scheduler-plane/scheduler-credit.ss"
        "server/epistemic-plane/probationary-distiller.ss"
        "server/emmu-kv-tiering-plane/lineage-pool.ss"
        "server/emmu-kv-tiering-plane/prompt-prefix-cache.ss"
        "server/compute-plane/worker-pool.ss"
        "server/compute-plane/worker-continuation-lane.ss"
        "server/compute-plane/worker-executor.ss"
        "server/emmu-kv-tiering-plane/kv-slice-worker.ss"
        "server/emmu-kv-tiering-plane/kv-offload.ss"
        "server/emmu-kv-tiering-plane/kv-tiering.ss"
        "server/emmu-kv-tiering-plane/kv-disk-store.ss"
        "server/emmu-kv-tiering-plane/memory-governor.ss"
        "server/scheduler-plane/residency-wave-guard.ss"))
    (for-each
      (lambda (sub)
        (%for-each-ss (string-append srcdir "/" sub) sub
          (lambda (full rel)
            (call-with-input-file full
              (lambda (p)
                (let lp ((line-no 1))
                  (let ((ln (read-line p)))
                    (unless (eof-object? ln)
                      (let ((cl (%strip-comment ln)))
                        (when (or (%sub-contains? cl "36864")
                                  (and (%sub-contains? rel "adaptive-circuit-breaker.ss")
                                       (%sub-contains? cl "24576")))
                          (set! leaks (cons (string-append "HARDWARE_MAGIC_STEP_CLIFF: " rel ":" (number->string line-no)) leaks))))
                      (lp (+ line-no 1))))))))))
      '("runtime/residency"))
    (letrec ((scan-debt
              (lambda (dir rel-prefix)
                (when (and (file-exists? dir) (eq? (file-type dir) 'directory))
                  (for-each
                    (lambda (ent)
                      (let* ((full (string-append dir "/" ent))
                             (rel  (string-append rel-prefix "/" ent))
                             (lc   (string-downcase ent)))
                        (when (or (%sub-contains? lc "zero-legacy")
                                  (%sub-contains? lc "zero_legacy")
                                  (%sub-contains? lc "zerolegacy"))
                          (set! leaks (cons (string-append "REDUNDANT_ZERO_LEGACY_FILENAME: " rel) leaks)))
                        (when (eq? (file-type full) 'directory)
                          (scan-debt full rel))))
                    (directory-files dir))))))
      (scan-debt (string-append srcdir "/dev/proofs") "dev/proofs")
      (scan-debt (string-append srcdir "/dev/sysml") "dev/sysml")
      (scan-debt (string-append srcdir "/t/integration/server/fixtures") "t/integration/server/fixtures"))
    ;; REQ-DELC-70 / REQ-DELC-71: Zero real `thread-sleep!` in `reasoning/`,
    ;; zero redundant `live-` server test filenames, and clean SysML package names.
    (%for-each-ss (string-append srcdir "/reasoning") "reasoning"
      (lambda (full rel)
        (call-with-input-file full
          (lambda (p)
            (let lp ((line-no 1))
              (let ((ln (read-line p)))
                (unless (eof-object? ln)
                  (let ((cl (%strip-comment ln)))
                    (when (%sub-contains? cl "(thread-sleep!")
                      (set! leaks (cons (string-append "FORBIDDEN_REASONING_THREAD_SLEEP: " rel ":" (number->string line-no)) leaks))))
                  (lp (+ line-no 1)))))))))
    (for-each
      (lambda (sub)
        (%for-each-ss (string-append srcdir "/" sub) sub
          (lambda (_full rel)
            (let* ((parts (string-split rel #\/))
                   (base  (if (pair? parts) (car (reverse parts)) rel)))
              (when (%str-pfx? "live-" base)
                (set! leaks (cons (string-append "REDUNDANT_LIVE_TEST_FILENAME: " rel) leaks)))))))
      '("t/integration/server" "t/yanxu/Server"))
    (letrec ((scan-sysml
              (lambda (dir rel-prefix)
                (when (and (file-exists? dir) (eq? (file-type dir) 'directory))
                  (for-each
                    (lambda (ent)
                      (let* ((full (string-append dir "/" ent))
                             (rel  (string-append rel-prefix "/" ent)))
                        (cond
                          ((eq? (file-type full) 'directory) (scan-sysml full rel))
                          ((%str-sfx? ".sysml" ent)
                           (call-with-input-file full
                             (lambda (p)
                               (let lp ((line-no 1))
                                 (let ((ln (read-line p)))
                                   (unless (eof-object? ln)
                                     (when (and (%sub-contains? ln "package KontinuumDelc")
                                                (or (%sub-contains? ln "ZeroLegacy")
                                                    (%sub-contains? ln "DelcLive")
                                                    (%sub-contains? ln "DelcMetal")))
                                       (set! leaks (cons (string-append "STALE_SYSML_PACKAGE_NAME: " rel ":" (number->string line-no)) leaks)))
                                     (lp (+ line-no 1)))))))))))
                    (directory-files dir))))))
      (scan-sysml (string-append srcdir "/dev/sysml") "dev/sysml"))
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
