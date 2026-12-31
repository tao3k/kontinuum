;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Permanent Multi-Backend Structural Anti-Regression & Layer-Boundary Gate PBT
;;; (`t/yanxu/Kernel/simt-multi-backend-architecture-gate-pbt-test.ss`).
;;;
;;; Prevents silent agent regressions across BOTH Apple Silicon Metal and NVIDIA
;;; CUDA by certifying six architectural invariants at `gxtest` time:
;;;   1. 5-backend `TargetBackendBase.` symmetry & `STileLang.` unified firewall dispatch
;;;   2. Batch CST hardware-physics certification of ALL 12 production CUDA AST
;;;      modules (`runtime/inference-engine/features/cuda/ast/*.ss`) against tight
;;;      SM occupancy SRAM cliffs (`<= 12 KiB` / `<= 16 KiB`), `0-ULP`, and zero SMEM hazards
;;;   3. Red-team CUDA regression mutant rejection (`> 48 KiB` static SMEM,
;;;      `> 12 KiB` high-occ cliff, missing `__syncthreads()`, forbidden `__expf` /
;;;      FP16 accumulator, knowledge-ledger blocks) + 64-trial randomized dynamic
;;;      zero-hardcoding hardware-caps property tests
;;;   4. Cross-backend portable `s-tile-lang` primitive parity (`amx-attn-primitives.ss`
;;;      lowered identically to BOTH Metal and CUDA and certified by BOTH firewalls)
;;;   5. Source-level unidirectional layer-boundary, SSOT anti-drift, and zero
;;;      `kernel/s-tile-lang` internal-bypass audit across `kernel/`, `std/`,
;;;      `compiler/`, `models/`, `reasoning/`, `runtime/`, and `server/`
;;;   6. Yuanxu `60ad102e` native Gerbil sibling re-export & Feature contract hygiene
;;;      across ALL `kernel/`, `compiler/`, `models/`, `std/`, and
;;;      `runtime/inference-engine/` `interface.ss` modules, plus repo-wide
;;;      `**/features/*/interface.ss` compliance

(import :std/test
        (only-in :clan/poo/object .@ .call .o object?)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/compiler/abi/gpu-dsl
        :tao3k/kontinuum/kernel/s-tile-lang/interface
        :tao3k/kontinuum/kernel/s-tile-lang/syntax
        :tao3k/kontinuum/kernel/s-tile-lang/amx-attn-primitives
        (prefix-in :tao3k/kontinuum/kernel/s-tile-lang/features/metal/interface stl-metal.)
        (prefix-in :tao3k/kontinuum/kernel/s-tile-lang/features/cuda/interface stl-cuda.)
        (prefix-in :tao3k/kontinuum/kernel/s-tile-lang/features/ascend/interface stl-ascend.)
        (prefix-in :tao3k/kontinuum/kernel/s-tile-lang/features/rocm/interface stl-rocm.)
        (prefix-in :tao3k/kontinuum/kernel/s-tile-lang/features/vulkan/interface stl-vulkan.)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/silicon-probe probe.)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/prefix-adaptive-prefill prefill.)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/interface cuda-rt.)
        :tao3k/kontinuum/runtime/inference-engine/features/cuda/ast/dp4a-quant-kernels
        :tao3k/kontinuum/runtime/inference-engine/features/cuda/ast/shannon-ceiling-breaker
        :tao3k/kontinuum/runtime/inference-engine/features/cuda/ast/tensorcore-oopp
        :tao3k/kontinuum/runtime/inference-engine/features/cuda/ast/dp4a-moe-ops
        :tao3k/kontinuum/runtime/inference-engine/features/cuda/ast/whole-model-1cb-ops
        :tao3k/kontinuum/runtime/inference-engine/features/cuda/ast/whole-model-fused-ops
        :tao3k/kontinuum/runtime/inference-engine/features/cuda/ast/vce-exact-lmhead
        :tao3k/kontinuum/runtime/inference-engine/features/cuda/ast/vce2-batch-spec
        :tao3k/kontinuum/runtime/inference-engine/features/cuda/ast/spec-prefill-ops
        :tao3k/kontinuum/runtime/inference-engine/features/cuda/ast/hybrid-spec-tree-ops
        :tao3k/kontinuum/runtime/inference-engine/features/cuda/ast/paged-emmu-batch-ops
        :tao3k/kontinuum/runtime/inference-engine/features/cuda/ast/multisess-spec-ops
        :tao3k/kontinuum/runtime/inference-engine/features/cuda/ast/spec-moe-ops
        :tao3k/kontinuum/runtime/inference-engine/features/cuda/ast/grouped-moe-ops
        :tao3k/kontinuum/runtime/inference-engine/features/cuda/ast/q80-m8-batch-ops
        :tao3k/kontinuum/runtime/inference-engine/features/cuda/ast/m16-fused-batch-ops
        :tao3k/kontinuum/runtime/inference-engine/features/cuda/ast/qwen2-dense-ops)

(export simt-multi-backend-architecture-gate-pbt-test)

(def (%next-rng (s : :fixnum)) => :fixnum
  (bitwise-and (+ (* s 1103515245) 12345) #x7fffffff))

(def (%string-suffix? (suf : :string) (s : :string)) => :boolean
  (let ((n (string-length s)) (m (string-length suf)))
    (and (fx>= n m)
         (let lp ((i 0))
           (cond ((fx>= i m) #t)
                 ((char=? (string-ref s (fx+ (fx- n m) i)) (string-ref suf i)) (lp (fx+ i 1)))
                 (else #f))))))

(def (%string-contains? (s : :string) (sub : :string)) => :boolean
  (let ((n (string-length s)) (m (string-length sub)))
    (cond
      ((fx= m 0) #t)
      ((fx< n m) #f)
      (else
       (let ((lim (fx- n m))
             (c0  (string-ref sub 0))
             (cm1 (string-ref sub (fx- m 1)))
             (m-1 (fx- m 1)))
         (let lp ((i 0))
           (if (fx> i lim)
             #f
             (if (and (char=? (string-ref s i) c0)
                      (char=? (string-ref s (fx+ i m-1)) cm1))
               (let cmp ((j 1))
                 (cond ((fx>= j m-1) #t)
                       ((char=? (string-ref s (fx+ i j)) (string-ref sub j)) (cmp (fx+ j 1)))
                       (else (lp (fx+ i 1)))))
               (lp (fx+ i 1))))))))))

;; Recursively list all `.ss` source files under a directory without invoking shell tools.
(def (%list-ss-files (dir : :string)) => :list
  (let walk ((d dir) (acc '()))
    (if (not (file-exists? d))
      acc
      (let ((entries (directory-files d)))
        (let lp ((xs entries) (res acc))
          (if (null? xs)
            res
            (let* ((nm (car xs))
                   (p  (path-expand nm d)))
              (cond
                ((or (string=? nm ".") (string=? nm "..")
                     (and (fx> (string-length nm) 0) (char=? (string-ref nm 0) #\.)))
                 (lp (cdr xs) res))
                ((eq? (file-type p) 'directory)
                 (lp (cdr xs) (walk p res)))
                ((%string-suffix? ".ss" nm)
                 (lp (cdr xs) (cons p res)))
                (else
                 (lp (cdr xs) res))))))))))

(def (%comment-line? (line : :string)) => :boolean
  (let ((n (string-length line)))
    (let lp ((i 0))
      (cond
        ((fx>= i n) #t)
        ((or (char=? (string-ref line i) #\space) (char=? (string-ref line i) #\tab))
         (lp (fx+ i 1)))
        ((char=? (string-ref line i) #\;) #t)
        (else #f)))))

(def (%file-contains-any-substring? (path : :string) (needles : :list) (prefilter #f))
  (call-with-input-file path
    (lambda (port)
      (let lp ()
        (let ((line (read-line port)))
          (if (eof-object? line)
            #f
            (if (or (%comment-line? line)
                    (and prefilter (not (%string-contains? line prefilter))))
              (lp)
              (let check-ns ((ns needles))
                (cond
                  ((null? ns) (lp))
                  ((%string-contains? line (car ns)) (car ns))
                  (else (check-ns (cdr ns))))))))))))

(def (%scan-forbidden-imports (dir : :string) (forbidden-substrings : :list) (prefilter #f)) => :list
  (let lp ((files (%list-ss-files dir)) (hits '()))
    (if (null? files)
      (reverse hits)
      (let* ((f (car files))
             (m (%file-contains-any-substring? f forbidden-substrings prefilter)))
        (lp (cdr files)
            (if m (cons (list f m) hits) hits))))))

;; Portable `s-tile-lang` attention probe using shared `amx-attn-primitives.ss`.
(def (%build-portable-simt-attn-probe-ast L)
  (tile-kernel-1d-tid L 'portable_simt_attn_probe
    ((rw float Out 0) (const float theta 1))
    (local-array float sFreq 64)
    (local-array float sDiag 64)
    (local-array float sOut 256)
    (splice (emit-simt-rope-freq-table-init-stmts L 'sFreq 'theta 64))
    (barrier)
    (mma-acc o0)
    (mma-acc o1)
    (splice (emit-simt-amx-diag-rescale-stmts L '(u 1) 'sDiag '(o0 o1)))
    (splice (emit-simt-amx-warp-private-store-stmts L '(o0 o1) 'sOut 16 '(u 0)))
    (set! (ref Out tid) (+ (ref sFreq (bit-and tid (u 63))) (ref sOut tid)))))

(def simt-multi-backend-architecture-gate-pbt-test
  (test-suite "Multi-Backend SIMT Physics Firewall, CUDA Integration, & Layer-Boundary Gate"

    (test-case "Gate 1: 5-backend symmetry & unified STileLang firewall dispatch"
      (let ((backends (all-target-backends)))
        (check (length backends) => 5)
        (for-each (lambda (b) (check (target-backend-valid? b) => #t)) backends))
      (check (procedure? (.@ MetalBackend. certify-cst)) => #t)
      (check (procedure? (.@ MetalBackend. certify-ast)) => #t)
      (check (procedure? (.@ MetalBackend. knowledge-ledger)) => #t)
      (check (procedure? (.@ CudaBackend. certify-cst)) => #t)
      (check (procedure? (.@ CudaBackend. certify-ast)) => #t)
      (check (procedure? (.@ CudaBackend. knowledge-ledger)) => #t)
      (check (procedure? (.@ AscendBackend. knowledge-ledger)) => #t)
      ;; Feature-level symmetry across `stl-metal`, `stl-cuda`, and runtime `cuda-rt` interfaces
      (check (procedure? (.@ stl-metal.s-tile-lang-metal-feature certify-kernel-cst)) => #t)
      (check (procedure? (.@ stl-cuda.s-tile-lang-cuda-feature certify-kernel-cst)) => #t)
      (check (procedure? (.@ stl-cuda.s-tile-lang-cuda-feature derive-physics-from-hw-caps)) => #t)
      (check (procedure? (.@ cuda-rt.CudaFeatureExports certify-kernel-cst)) => #t)
      (check (procedure? (.@ cuda-rt.CudaFeatureExports resolve-knowledge-ledger)) => #t)
      ;; Unified `STileLang.` knowledge ledger checks
      (check (pair? (.call STileLang. .resolve-cuda-knowledge-ledger)) => #t)
      (check (.call STileLang. .cuda-knowledge-ledger-blocked? 'cuda-local-mem-spill-oopp) => #t)
      (check (.call STileLang. .cuda-knowledge-ledger-blocked? 'cuda-static-sram-over-48k) => #t)
      (check (.call STileLang. .cuda-knowledge-ledger-blocked? 'cuda-tc-mma-below-cc8) => #t)
      (check (.call STileLang. .cuda-knowledge-ledger-blocked? 'benign-tag) => #f))

    (test-case "Gate 2: All 17 production CUDA AST modules pass declarative CST physics catalog"
      (let* ((catalog
               (list
                 (cons (make-simt-kernel-contract-spec 'dp4a-quant-kernels      sram-tier: 'high-occ-cta max-barriers: 10)
                       (build-cuda-dp4a-quant-kernels-cst))
                 (cons (make-simt-kernel-contract-spec 'shannon-ceiling-breaker sram-tier: 'high-occ-cta max-barriers: 4)
                       (build-cuda-shannon-ceiling-breaker-cst))
                 (cons (make-simt-kernel-contract-spec 'tensorcore-oopp         sram-tier: 'tc-mma       max-barriers: 8)
                       (build-cuda-tensorcore-oopp-cst))
                 (cons (make-simt-kernel-contract-spec 'dp4a-moe-ops            sram-tier: 'high-occ-cta max-barriers: 12)
                       (build-cuda-dp4a-moe-and-ops-cst))
                 (cons (make-simt-kernel-contract-spec 'whole-model-1cb-ops     sram-tier: 'high-occ-cta max-barriers: 10)
                       (build-cuda-whole-model-1cb-ops-cst))
                 (cons (make-simt-kernel-contract-spec 'whole-model-fused-ops   sram-tier: 'high-occ-cta max-barriers: 12)
                       (build-cuda-whole-model-fused-ops-cst))
                 (cons (make-simt-kernel-contract-spec 'vce-exact-lmhead        sram-tier: 'high-occ-cta max-barriers: 8)
                       (build-cuda-vce-exact-lmhead-cst))
                 (cons (make-simt-kernel-contract-spec 'vce2-batch-spec         sram-tier: 'high-occ-cta max-barriers: 6)
                       (build-cuda-vce2-batch-spec-cst))
                 (cons (make-simt-kernel-contract-spec 'spec-prefill-ops        sram-tier: 'high-occ-cta max-barriers: 8)
                       (build-cuda-whole-model-spec-prefill-cst))
                 (cons (make-simt-kernel-contract-spec 'hybrid-spec-tree-ops    sram-tier: 'high-occ-cta max-barriers: 6)
                       (build-cuda-hybrid-spec-tree-cst))
                 (cons (make-simt-kernel-contract-spec 'paged-emmu-batch-ops    sram-tier: 'high-occ-cta max-barriers: 8)
                       (build-cuda-paged-emmu-batch-ops-cst))
                 (cons (make-simt-kernel-contract-spec 'multisess-spec-ops      sram-tier: 'high-occ-cta max-barriers: 4)
                       (build-cuda-multisess-spec-ops-cst))
                 (cons (make-simt-kernel-contract-spec 'spec-moe-ops            sram-tier: 'high-occ-cta max-barriers: 8)
                       (build-cuda-whole-model-spec-moe-cst))
                 (cons (make-simt-kernel-contract-spec 'grouped-moe-ops         sram-tier: 'high-occ-cta max-barriers: 10)
                       (build-cuda-grouped-moe-ops-cst))
                 (cons (make-simt-kernel-contract-spec 'q80-m8-batch-ops        sram-tier: 'high-occ-cta max-barriers: 6)
                       (build-cuda-q80-m8-batch-ops-cst))
                 (cons (make-simt-kernel-contract-spec 'm16-fused-batch-ops     sram-tier: 'high-occ-cta max-barriers: 10)
                       (build-cuda-m16-fused-batch-ops-cst))
                 (cons (make-simt-kernel-contract-spec 'qwen2-dense-ops         sram-tier: 'high-occ-cta max-barriers: 4)
                       (build-cuda-qwen2-dense-ops-cst))))
             (summary (.call STileLang. .assert-simt-cst-catalog-admitted!
                        catalog
                        certify-cuda-kernel-cst
                        CudaHopperPhysics.)))
        (check (.@ summary admitted?) => #t)
        (check (.@ summary checked-count) => 17)
        (check (.@ summary failure-count) => 0)
        ;; Also verify unified backend-dispatched `.certify-simt-cst` on `'cuda`
        (let ((r-tc (.call STileLang. .certify-simt-cst 'cuda (build-cuda-tensorcore-oopp-cst)
                      sram-tier: 'tc-mma max-barriers: 8)))
          (check (.@ r-tc admitted?) => #t)
          (check (eq? (.@ r-tc backend-sym) 'cuda) => #t)
          (check (fx<= (.@ r-tc sram-bytes) 16384) => #t))))

    (test-case "Gate 3: CUDA red-team mutants rejected & dynamic zero-hardcoding caps SSOT parity"
      ;; Mutant 1: Static __shared__ > 48 KiB (52 KiB = 13312 floats)
      (let* ((m1 (gpu-dsl-unit portable #t
                   (kernel mutant_cuda_sram_over_48k
                     (((device float*) Y (buffer 0))
                      (uint tid thread_index_in_threadgroup))
                     (tg-array float sBig 13312)
                     (set! (ref sBig tid) (f 1.0))
                     (tg-barrier)
                     (set! (ref Y tid) (ref sBig tid)))))
             (r1 (certify-cuda-kernel-cst m1 sram-tier: 'static-default)))
        (check (.@ r1 admitted?) => #f)
        (check (and (assq 'sram-cliff-exceeded (.@ r1 reasons)) #t) => #t))
      ;; Mutant 2: High-occ CTA SMEM > 12 KiB (16 KiB = 4096 floats)
      (let* ((m2 (gpu-dsl-unit portable #t
                   (kernel mutant_cuda_high_occ_over_12k
                     (((device float*) Y (buffer 0))
                      (uint tid thread_index_in_threadgroup))
                     (tg-array float sBuf 4096)
                     (set! (ref sBuf tid) (f 1.0))
                     (tg-barrier)
                     (set! (ref Y tid) (ref sBuf tid)))))
             (r2 (certify-cuda-kernel-cst m2 sram-tier: 'high-occ-cta)))
        (check (.@ r2 admitted?) => #f)
        (check (and (assq 'sram-cliff-exceeded (.@ r2 reasons)) #t) => #t))
      ;; Mutant 3: Missing __syncthreads() SMEM RAW hazard
      (let* ((m3 (gpu-dsl-unit portable #t
                   (kernel mutant_cuda_missing_barrier
                     (((device float*) Y (buffer 0))
                      (uint tid thread_index_in_threadgroup))
                     (tg-array float sBuf 256)
                     (set! (ref sBuf tid) (f 1.0))
                     (set! (ref Y tid) (ref sBuf (bit-and (+ tid (u 1)) (u 255)))))))
             (r3 (certify-cuda-kernel-cst m3 sram-tier: 'high-occ-cta)))
        (check (.@ r3 admitted?) => #f)
        (check (and (assq 'smem-hazards (.@ r3 reasons)) #t) => #t))
      ;; Mutant 4: Forbidden CUDA fast-math (`__expf`) violates 0-ULP
      (let* ((m4 (gpu-dsl-unit portable #t
                   (kernel mutant_cuda_fastmath_expf
                     (((device float*) Y (buffer 0))
                      (uint tid thread_index_in_threadgroup))
                     (set! (ref Y tid) (call __expf (f 1.0))))))
             (r4 (certify-cuda-kernel-cst m4 sram-tier: 'high-occ-cta)))
        (check (.@ r4 admitted?) => #f)
        (check (.@ r4 zero-ulp-ok?) => #f))
      ;; Mutant 5: Knowledge-ledger blocked pattern tag rejected even on valid CST
      (let* ((r5 (certify-cuda-kernel-cst (build-cuda-qwen2-dense-ops-cst)
                   sram-tier: 'high-occ-cta
                   pattern-tags: '(cuda-local-mem-spill-oopp))))
        (check (.@ r5 admitted?) => #f)
        (check (and (assq 'ledger-blocked (.@ r5 reasons)) #t) => #t))
      ;; Randomized 64-trial dynamic zero-hardcoding caps & SSOT parity across SM 7.0..10.0
      (let lp ((i 0) (st 20261231))
        (when (fx< i 64)
          (let* ((s1   (%next-rng st))
                 (cc   (fx+ 7 (fxmodulo s1 4)))
                 (cm   (fxmodulo (fxquotient s1 5) 10))
                 (sms  (fx+ 16 (fx* 8 (fxmodulo (fxquotient s1 11) 18))))
                 (opt  (vector-ref '#(49152 65536 98304 167936 232448) (fxmodulo (fxquotient s1 19) 5)))
                 (H    (fx* 512 (fx+ 2 (fxmodulo (fxquotient s1 29) 10))))
                 (M    (vector-ref '#(1 8 16 32 48 64 96 128) (fxmodulo (fxquotient s1 37) 8)))
                 (phys (derive-cuda-physics-from-hw-caps cc cm sms opt opt 32 1000))
                 (caps (probe.make-cuda-silicon-caps cc cm sms opt opt 4194304 32 24576 256 7000000 1800000 12040 0 0 0)))
            (check (object? phys) => #t)
            (check (fx<= (.@ phys high-occ-cta-sram-cap-bytes) 12288) => #t)
            (check (fx<= (.@ phys tc-mma-cta-sram-cap-bytes) 16384) => #t)
            (check (fx<= (.@ phys default-static-sram-cap-bytes) 49152) => #t)
            (check (eq? (cuda-caps-supports-tensorcore-mma? caps)
                        (cuda-tensorcore-mma-admissible? cc 32 phys)) => #t)
            (check (fx= (prefill.cuda-derive-adaptive-prefill-crossover caps H)
                        (cuda-adaptive-prefill-crossover cc 32 sms H phys)) => #t)
            (check (eq? (prefill.cuda-select-adaptive-prefill-path caps H M)
                        (cuda-select-adaptive-prefill-path-by-hw cc 32 sms H M phys)) => #t)
            ;; Dynamically derived physics certifies production TC-MMA CST cleanly
            (let ((rc (certify-cuda-kernel-cst (build-cuda-tensorcore-oopp-cst)
                        physics: phys sram-tier: 'tc-mma max-barriers: 8)))
              (check (.@ rc admitted?) => #t))
            (lp (fx+ i 1) s1)))))

    (test-case "Gate 4: Cross-backend portable s-tile-lang primitives pass BOTH Metal and CUDA firewalls"
      (let* ((ast-m (%build-portable-simt-attn-probe-ast MetalTileLowering.))
             (ast-c (%build-portable-simt-attn-probe-ast CudaTileLowering.))
             (rec-m (.call STileLang. .certify-simt-kernel 'metal ast-m sram-tier: 'dual-tg max-barriers: 2))
             (rec-c (.call STileLang. .certify-simt-kernel 'cuda  ast-c sram-tier: 'tc-mma  max-barriers: 2)))
        (check (.@ rec-m admitted?) => #t)
        (check (.@ rec-c admitted?) => #t)
        (check (.@ rec-m zero-ulp-ok?) => #t)
        (check (.@ rec-c zero-ulp-ok?) => #t)
        (check (.@ rec-m smem-hazards) => '())
        (check (.@ rec-c smem-hazards) => '())
        (check (fx= (.@ rec-m sram-bytes) (.@ rec-c sram-bytes)) => #t)
        (check (fx= (.@ rec-m barrier-count) (.@ rec-c barrier-count)) => #t)
        (check (.@ rec-m sram-bytes) => 1536)
        (check (.@ rec-m barrier-count) => 2)))

    (test-case "Gate 5: Unidirectional layer-boundary & SSOT anti-drift structural audit"
      ;; Layer 1 (`kernel/s-tile-lang/`) MUST NEVER import tile-pipeline, runtime, models, or server.
      (check (%scan-forbidden-imports "kernel/s-tile-lang"
               '(":tao3k/kontinuum/kernel/tile-pipeline/"
                 ":tao3k/kontinuum/runtime/"
                 ":tao3k/kontinuum/models/"
                 ":tao3k/kontinuum/server/"))
             => '())
      ;; Layer 2 (`kernel/tile-pipeline/`) MUST NEVER import runtime, models, or server.
      (check (%scan-forbidden-imports "kernel/tile-pipeline"
               '(":tao3k/kontinuum/runtime/"
                 ":tao3k/kontinuum/models/"
                 ":tao3k/kontinuum/server/"))
             => '())
      ;; Foundation (`std/`) MUST NEVER import kernel, runtime, models, or server.
      (check (%scan-forbidden-imports "std"
               '(":tao3k/kontinuum/kernel/"
                 ":tao3k/kontinuum/runtime/"
                 ":tao3k/kontinuum/models/"
                 ":tao3k/kontinuum/server/"))
             => '())
      ;; Runtime Metal & CUDA dispatchers MUST reference their `s-tile-lang` firewall SSOT
      ;; via the canonical `interface` entrypoint (no private `firewall`/`physics`/`objects` bypass).
      (check (and (%file-contains-any-substring? "runtime/wavefront/gpu-weight-arena.ss"
                    '("metal-splitk-wks-admissible?")) #t) => #t)
      (check (and (%file-contains-any-substring? "runtime/epistemic-collapse/dflash-engine-state.ss"
                    '("metal-splitk-wks-admissible?")) #t) => #t)
      (check (and (%file-contains-any-substring? "runtime/inference-engine/features/cuda/objects.ss"
                    '("kernel/s-tile-lang/features/cuda/interface")) #t) => #t)
      (check (and (%file-contains-any-substring? "runtime/inference-engine/features/cuda/ast/tensorcore-oopp.ss"
                    '("kernel/s-tile-lang/features/cuda/interface")) #t) => #t)
      (check (and (%file-contains-any-substring? "runtime/inference-engine/features/cuda/prefix-adaptive-prefill.ss"
                    '("kernel/s-tile-lang/features/cuda/interface")) #t) => #t)
      ;; Zero internal `kernel/s-tile-lang` bypass imports across all upper planes and sibling kernel modules.
      ;; Every caller outside `kernel/s-tile-lang/` and `kernel/tile-pipeline/features/` MUST enter via
      ;; `:tao3k/kontinuum/kernel/s-tile-lang/interface` or `:tao3k/kontinuum/kernel/s-tile-lang/features/<backend>/interface`.
      (let ((forbidden-stl-bypasses
              '(":tao3k/kontinuum/kernel/s-tile-lang/objects"
                ":tao3k/kontinuum/kernel/s-tile-lang/types"
                ":tao3k/kontinuum/kernel/s-tile-lang/features/metal/firewall"
                ":tao3k/kontinuum/kernel/s-tile-lang/features/metal/physics"
                ":tao3k/kontinuum/kernel/s-tile-lang/features/metal/lowering"
                ":tao3k/kontinuum/kernel/s-tile-lang/features/metal/objects"
                ":tao3k/kontinuum/kernel/s-tile-lang/features/metal/types"
                ":tao3k/kontinuum/kernel/s-tile-lang/features/cuda/firewall"
                ":tao3k/kontinuum/kernel/s-tile-lang/features/cuda/physics"
                ":tao3k/kontinuum/kernel/s-tile-lang/features/cuda/lowering"
                ":tao3k/kontinuum/kernel/s-tile-lang/features/cuda/objects"
                ":tao3k/kontinuum/kernel/s-tile-lang/features/cuda/types"
                ":tao3k/kontinuum/kernel/s-tile-lang/features/ascend/shadow-firewall"
                ":tao3k/kontinuum/kernel/s-tile-lang/features/ascend/physics"
                ":tao3k/kontinuum/kernel/s-tile-lang/features/ascend/lowering-simt"
                ":tao3k/kontinuum/kernel/s-tile-lang/features/ascend/lowering-pipe"
                ":tao3k/kontinuum/kernel/s-tile-lang/features/ascend/objects"
                ":tao3k/kontinuum/kernel/s-tile-lang/features/ascend/types"
                ":tao3k/kontinuum/kernel/s-tile-lang/features/rocm/physics"
                ":tao3k/kontinuum/kernel/s-tile-lang/features/rocm/lowering"
                ":tao3k/kontinuum/kernel/s-tile-lang/features/rocm/objects"
                ":tao3k/kontinuum/kernel/s-tile-lang/features/rocm/types"
                ":tao3k/kontinuum/kernel/s-tile-lang/features/vulkan/physics"
                ":tao3k/kontinuum/kernel/s-tile-lang/features/vulkan/lowering"
                ":tao3k/kontinuum/kernel/s-tile-lang/features/vulkan/objects"
                ":tao3k/kontinuum/kernel/s-tile-lang/features/vulkan/types")))
        (for-each
          (lambda (root)
            (check (%scan-forbidden-imports root forbidden-stl-bypasses
                     ":tao3k/kontinuum/kernel/s-tile-lang/")
                   => '()))
          '("runtime"
            "server"
            "compiler"
            "models"
            "reasoning"
            "std"
            "kernel/tile-schedule"
            "kernel/tile-crucible")))
      ;; Zero legacy third-party FlashInfer / cuBLASLt placeholders in CUDA specs or tile-pipeline
      (check (%file-contains-any-substring? "profiles/platforms/specs/cuda-ada.json"
               '("flashinfer" "cublaslt" "cuda_flash_gqa"))
             => #f)
      (check (%file-contains-any-substring? "profiles/platforms/specs/cuda-hopper.json"
               '("flashinfer" "cublaslt" "cuda_sm90_flash_gqa"))
             => #f)
      (check (%file-contains-any-substring? "kernel/tile-pipeline/objects.ss"
               '("flashinfer"))
             => #f))

    (test-case "Gate 6: Yuanxu 60ad102e sibling re-exports & Feature interface contract hygiene"
      ;; 1. Live POO contract validation strictly through `interface.ss` exports
      (let ((base-exports (.@ (.@ STileLang core) exports)))
        (check (element? STileLangScopeType base-exports) => #t)
        (for-each
          (lambda (feat)
            (let* ((refiner  (.@ feat refine))
                   (contract (.@ feat contract))
                   (refined  (refiner base-exports)))
              (check (element? contract refined) => #t)))
          (list stl-metal.Feature
                stl-cuda.Feature
                stl-ascend.Feature
                stl-rocm.Feature
                stl-vulkan.Feature)))
      ;; 2. 5-backend feature-interface sibling re-export parity (zero private-file bypass)
      (check (eq? (.@ stl-metal.MetalBackend. backend-sym) 'metal) => #t)
      (check (eq? (.@ stl-metal.MetalTileLowering. backend-sym) 'metal) => #t)
      (check (object? stl-metal.MetalAppleSiliconPhysics.) => #t)
      (check (procedure? stl-metal.certify-metal-kernel-ast) => #t)
      (check (eq? (.@ stl-cuda.CudaBackend. backend-sym) 'cuda) => #t)
      (check (eq? (.@ stl-cuda.CudaTileLowering. backend-sym) 'cuda) => #t)
      (check (object? stl-cuda.CudaHopperPhysics.) => #t)
      (check (procedure? stl-cuda.certify-cuda-kernel-ast) => #t)
      (check (procedure? stl-cuda.cuda-tensorcore-mma-admissible?) => #t)
      (check (eq? (.@ stl-ascend.AscendBackend. backend-sym) 'ascend) => #t)
      (check (eq? (.@ stl-ascend.AscendTileLowering. backend-sym) 'ascend) => #t)
      (check (eq? (.@ stl-ascend.AscendPipeTileLowering. backend-sym) 'ascend) => #t)
      (check (object? stl-ascend.Ascend910BPhysics.) => #t)
      (check (procedure? stl-ascend.admit-npu-shadow-candidate) => #t)
      (check (eq? (.@ stl-rocm.RocmBackend. backend-sym) 'rocm) => #t)
      (check (eq? (.@ stl-rocm.RocmTileLowering. backend-sym) 'rocm) => #t)
      (check (object? stl-rocm.RocmCdnaPhysics.) => #t)
      (check (eq? (.@ stl-vulkan.VulkanBackend. backend-sym) 'vulkan) => #t)
      (check (eq? (.@ stl-vulkan.VulkanTileLowering. backend-sym) 'vulkan) => #t)
      (check (object? stl-vulkan.VulkanSubgroupPhysics.) => #t)
      ;; Runtime CUDA feature interface re-exports both `types.ss` and `objects.ss`
      (check (object? cuda-rt.Feature) => #t)
      (check (object? cuda-rt.CudaFeatureContract) => #t)
      (check (procedure? cuda-rt.CudaFeatureIface?) => #t)
      (check (object? cuda-rt.CudaFeatureExports) => #t)
      ;; 3. Static S-exp audit matching `gerbil-yuanxu@60ad102e` `module-feature-interface?`
      (let* ((read-forms
               (lambda (path)
                 (call-with-input-file path
                   (lambda (p)
                     (let lp ((acc '()))
                       (let ((x (read p)))
                         (if (eof-object? x) (reverse acc) (lp (cons x acc)))))))))
             (norm-rel
               (lambda (s)
                 (and (string? s)
                      (if (and (fx>= (string-length s) 2)
                               (char=? (string-ref s 0) #\.)
                               (char=? (string-ref s 1) #\/))
                        (substring s 2 (string-length s))
                        s))))
             (imported-sibling?
               (lambda (file forms)
                 (let ((norm (norm-rel file)))
                   (and (string? norm)
                        (%string-suffix? ".ss" norm)
                        (not (string=? norm "interface.ss"))
                        (let lp ((fs forms))
                          (cond
                            ((null? fs) #f)
                            ((and (pair? (car fs)) (eq? (caar fs) 'import)
                                  (let sp ((xs (cdar fs)))
                                    (cond
                                      ((null? xs) #f)
                                      ((let ((sn (norm-rel (car xs))))
                                         (and sn (string=? sn norm)))
                                       #t)
                                      (else (sp (cdr xs))))))
                             #t)
                            (else (lp (cdr fs)))))))))
             (valid-export-import-spec?
               (lambda (spec forms)
                 (and (pair? spec)
                      (eq? (car spec) 'import:)
                      (pair? (cdr spec))
                      (let lp ((xs (cdr spec)))
                        (cond
                          ((null? xs) #t)
                          ((imported-sibling? (car xs) forms) (lp (cdr xs)))
                          (else #f))))))
             (has-import-reexport?
               (lambda (path)
                 (let ((forms (read-forms path)))
                   (let lp ((fs forms))
                     (cond
                       ((null? fs) #f)
                       ((and (pair? (car fs)) (eq? (caar fs) 'export))
                        (let sp ((xs (cdar fs)))
                          (cond
                            ((null? xs) #f)
                            ((valid-export-import-spec? (car xs) forms) #t)
                            (else (sp (cdr xs))))))
                       (else (lp (cdr fs))))))))
             (feature-interface-compliant?
               (lambda (path)
                 (let ((forms (read-forms path)))
                   (let lp ((fs forms) (saw-export? #f) (saw-def? #f))
                     (cond
                       ((null? fs) (and saw-export? saw-def?))
                       ((and (pair? (car fs)) (eq? (caar fs) 'export))
                        (let* ((specs (cdar fs))
                               (has-feat? (and (memq 'Feature specs) #t))
                               (all-ok?
                                 (let sp ((xs specs))
                                   (cond
                                     ((null? xs) #t)
                                     ((or (eq? (car xs) 'Feature)
                                          (valid-export-import-spec? (car xs) forms))
                                      (sp (cdr xs)))
                                     (else #f)))))
                          (and has-feat? all-ok? (lp (cdr fs) #t saw-def?))))
                       ((and (pair? (car fs)) (eq? (caar fs) '.def)
                             (pair? (cdar fs)) (eq? (cadar fs) 'Feature))
                        (lp (cdr fs) saw-export? #t))
                       (else (lp (cdr fs) saw-export? saw-def?)))))))
             (kernel-ifaces
               (filter (lambda (p) (%string-suffix? "/interface.ss" p))
                       (%list-ss-files "kernel")))
             (compiler-ifaces
               (filter (lambda (p) (%string-suffix? "/interface.ss" p))
                       (%list-ss-files "compiler")))
             (models-ifaces
               (filter (lambda (p) (%string-suffix? "/interface.ss" p))
                       (%list-ss-files "models")))
             (std-ifaces
               (filter (lambda (p) (%string-suffix? "/interface.ss" p))
                       (%list-ss-files "std")))
             (ie-ifaces
               (filter (lambda (p) (%string-suffix? "/interface.ss" p))
                       (%list-ss-files "runtime/inference-engine")))
             (reasoning-ifaces
               (filter (lambda (p) (%string-suffix? "/interface.ss" p))
                       (%list-ss-files "reasoning")))
             (server-ifaces
               (filter (lambda (p) (%string-suffix? "/interface.ss" p))
                       (%list-ss-files "server")))
             (wavefront-ifaces
               (filter (lambda (p) (%string-suffix? "/interface.ss" p))
                       (%list-ss-files "runtime/wavefront")))
             (wave-compiler-ifaces
               (filter (lambda (p) (%string-suffix? "/interface.ss" p))
                       (%list-ss-files "runtime/wave-compiler")))
             (continuation-ifaces
               (filter (lambda (p) (%string-suffix? "/interface.ss" p))
                       (%list-ss-files "runtime/continuation")))
             (concurrency-ifaces
               (filter (lambda (p) (%string-suffix? "/interface.ss" p))
                       (%list-ss-files "runtime/concurrency")))
             (epistemic-collapse-ifaces
               (filter (lambda (p)
                         (or (%string-suffix? "/interface.ss" p)
                             (%string-suffix? "/core-interface.ss" p)))
                       (%list-ss-files "runtime/epistemic-collapse")))
             (missing-kernel-reexport
               (filter (lambda (p) (not (has-import-reexport? p))) kernel-ifaces))
             (missing-compiler-reexport
               (filter (lambda (p) (not (has-import-reexport? p))) compiler-ifaces))
             (missing-models-reexport
               (filter (lambda (p) (not (has-import-reexport? p))) models-ifaces))
             (missing-std-reexport
               (filter (lambda (p) (not (has-import-reexport? p))) std-ifaces))
             (missing-ie-reexport
               (filter (lambda (p) (not (has-import-reexport? p))) ie-ifaces))
             (missing-reasoning-reexport
               (filter (lambda (p) (not (has-import-reexport? p))) reasoning-ifaces))
             (missing-server-reexport
               (filter (lambda (p) (not (has-import-reexport? p))) server-ifaces))
             (missing-wavefront-reexport
               (filter (lambda (p) (not (has-import-reexport? p))) wavefront-ifaces))
             (missing-wave-compiler-reexport
               (filter (lambda (p) (not (has-import-reexport? p))) wave-compiler-ifaces))
             (missing-continuation-reexport
               (filter (lambda (p) (not (has-import-reexport? p))) continuation-ifaces))
             (missing-concurrency-reexport
               (filter (lambda (p) (not (has-import-reexport? p))) concurrency-ifaces))
             (missing-epistemic-collapse-reexport
               (filter (lambda (p) (not (has-import-reexport? p))) epistemic-collapse-ifaces))
             (all-feature-ifaces
               (apply append
                 (map (lambda (root)
                        (filter (lambda (p)
                                  (and (%string-suffix? "/interface.ss" p)
                                       (%string-contains? p "/features/")))
                                (%list-ss-files root)))
                      '("kernel" "runtime" "std" "models" "compiler" "server" "reasoning"))))
             (bad-feature-ifaces
               (filter (lambda (p) (not (feature-interface-compliant? p))) all-feature-ifaces)))
        (check (fx>= (length kernel-ifaces) 32) => #t)
        (check missing-kernel-reexport => '())
        (check (fx>= (length compiler-ifaces) 9) => #t)
        (check missing-compiler-reexport => '())
        (check (fx>= (length models-ifaces) 11) => #t)
        (check missing-models-reexport => '())
        (check (fx>= (length std-ifaces) 67) => #t)
        (check missing-std-reexport => '())
        (check (fx>= (length ie-ifaces) 5) => #t)
        (check missing-ie-reexport => '())
        (check (fx>= (length reasoning-ifaces) 18) => #t)
        (check missing-reasoning-reexport => '())
        (check (fx>= (length server-ifaces) 39) => #t)
        (check missing-server-reexport => '())
        (check (fx>= (length wavefront-ifaces) 16) => #t)
        (check missing-wavefront-reexport => '())
        (check (fx>= (length wave-compiler-ifaces) 7) => #t)
        (check missing-wave-compiler-reexport => '())
        (check (fx>= (length continuation-ifaces) 7) => #t)
        (check missing-continuation-reexport => '())
        (check (fx>= (length concurrency-ifaces) 12) => #t)
        (check missing-concurrency-reexport => '())
        (check (fx>= (length epistemic-collapse-ifaces) 22) => #t)
        (check missing-epistemic-collapse-reexport => '())
        (check (fx>= (length all-feature-ifaces) 100) => #t)
        (check bad-feature-ifaces => '())))

    (test-case "Gate 7: Hard s-tile-lang anti-C-escape contract, monotonic legacy AST ratchet, & INT8 TC CLOS-MOP"
      ;; 7a. Monotonic ratchet: ZERO new raw `gpu-dsl` AST files permitted in `features/cuda/ast/` or `runtime/`
      (let ((r-cuda (audit-cuda-ast-legacy-ratchet))
            (r-rt   (audit-runtime-no-new-gpu-dsl-escape)))
        (check (no-c-escape-receipt-admitted? r-cuda) => #t)
        (check (no-c-escape-receipt-violations r-cuda) => '())
        (check (no-c-escape-receipt-admitted? r-rt) => #t)
        (check (no-c-escape-receipt-violations r-rt) => '()))
      ;; 7b. Portable `s-tile-lang` units (`q80-tc-int8`, `emmu-fp16-gdn`) certify ZERO raw C/vendor tokens + CUDA CST
      (let* ((src-ok (certify-source-no-c-escape "kernel/s-tile-lang/portable-simt-tiles.ss"))
             (ir-ok  (certify-portable-tile-ir-no-c-escape
                       '(tile-ir (mma-s8-m16n8k32 d0 d1 d2 d3 a0 a1 a2 a3 b0 b1 d0 d1 d2 d3))))
             (ir-bad (certify-portable-tile-ir-no-c-escape
                       '(tile-ir (cuda-global-kernel bad_esc ((const uint* x)) (call __dp4a a b c)))))
             (c-q80  (certify-cuda-kernel-cst (sexpr->c-tree (emit-portable-q80-tc-int8-unit CudaTileLowering.) #t)))
             (c-gdn  (certify-cuda-kernel-cst (sexpr->c-tree (emit-portable-emmu-fp16-gdn-unit CudaTileLowering.) #t))))
        (check (no-c-escape-receipt-admitted? src-ok) => #t)
        (check (no-c-escape-receipt-admitted? ir-ok) => #t)
        (check (no-c-escape-receipt-admitted? ir-bad) => #f)
        (check (pair? (no-c-escape-receipt-violations ir-bad)) => #t)
        (check (.@ c-q80 admitted?) => #t)
        (check (.@ c-q80 zero-ulp-ok?) => #t)
        (check (fx<= (.@ c-q80 sram-bytes) 12288) => #t)
        (check (.@ c-gdn admitted?) => #t)
        (check (.@ c-gdn zero-ulp-ok?) => #t)
        (check (fx<= (.@ c-gdn sram-bytes) 12288) => #t))
      ;; 7c. CLOS-MOP Q8_0 dispatch selects `dp4a-q80-m4` for B<=4 and `tc-int8-m16n8k32` for B=5..24
      (let ((p1  (resolve-linear-dispatch-plan/cached CudaTileLowering. Q8_0WeightFormat. BatchSmallM8Regime.  2048 2048 1  #f 0))
            (p12 (resolve-linear-dispatch-plan/cached CudaTileLowering. Q8_0WeightFormat. BatchMediumM16Regime. 2048 2048 12 #f 0))
            (p24 (resolve-linear-dispatch-plan/cached CudaTileLowering. Q8_0WeightFormat. BatchWideM24Regime.  2048 2048 24 #f 0)))
        (check (tile-linear-dispatch-plan-strategy p1)  => 'dp4a-q80-m4)
        (check (tile-linear-dispatch-plan-strategy p12) => 'tc-int8-m16n8k32)
        (check (tile-linear-dispatch-plan-kernel-sym p12) => 'kont_stile_tc_int8_q8_0_gemm_f32)
        (check (tile-linear-dispatch-plan-strategy p24) => 'tc-int8-m16n8k32)
        (check (pair? (stl-cuda.emit-cuda-portable-compat-prelude)) => #t)))))
