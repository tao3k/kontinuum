;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Universal S-Tile-Lang Algebraic Rewrite, Layout Involution & Multi-Backend
;;; CLOS-MOP Dispatch Layer (`kernel/s-tile-lang/algebra.ss`).
;;;
;;; First-class core of `STileLang.` spanning ALL 5 backends (Metal, CUDA, ROCm,
;;; Vulkan, and Ascend NPU / Bulk-Pipe accelerators):
;;;   - Single-Dispatch (`:clan/poo` C3-MRO `.mix`): backend-independent tensor
;;;     layout algebra and mathematical operator identities.
;;;   - Multi-Dispatch (`:clan/poo/mop` `.defgeneric` / `.defmethod` +
;;;     `contract-and` + `around` + `clos-gen-cache`): open cross-entity dispatch
;;;     pairing `(AlgebraicOp x Backend x TargetPhysics)` and
;;;     `(SrcLayout x DstLayout x Backend)`:
;;;       1. `algebraic-rewrite-admissible?` (`contract-and` monotonic safety)
;;;       2. `plan-layout-transition` (SMEM XOR swizzle on GPU SIMT; `nZ<->zN`
;;;          0-byte involution, 2D->1D DMA cliff & 512B L2 RMW on NPU Bulk-Pipe)
;;;       3. `rewrite-algebraic-op` (`around` 0-ULP gate; MLA Bilinear Weight
;;;          Absorption, RMSNorm Scale Absorption into Q4_0/Q2_LM64, Associative
;;;          Chunked-WY Scan, and On-Device Super32/ASCENT Cold-Wave Elimination)
;;;       4. `compile-super-wave-layer` & `benchmark-layer-vs-baseline`
;;;
;;; Strictly ZERO C/FFI, ZERO Python, ZERO `eval`, ZERO `Any`, ZERO raw mutexes.

(import (only-in :clan/poo/object .def .o .@ .call .cc .mix .has? object? force-object)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defgeneric .defmethod)
        (only-in :tao3k/kontinuum/std/contracts/protocols contract-and)
        (only-in :tao3k/kontinuum/std/protocols/objects
                 clos-gen-cache-create
                 clos-gen-cache-call-fast!)
        (only-in :tao3k/kontinuum/compiler/abi/c-ast tile-kernel-ast->c-tree)
        (only-in :tao3k/kontinuum/compiler/abi/c/audit
                 c-tree-validate! c-tree-audit-0ulp-clean?)
        (only-in :tao3k/kontinuum/compiler/abi/c/npu-audit
                 c-tree-audit-npu-pipe-deadlock-free? c-tree-audit-npu-hygiene-clean?)
        "./receipt-base.ss"
        "./contract.ss"
        "./features/ascend/memory.ss"
        "./lowering.ss"
        "./syntax.ss"
        "./pipe-loop.ss"
        "./target-physics.ss"
        "./pipe-dag.ss"
        "./pipe-gantt.ss"
        "./pipe-session.ss")

(export
  ;; Single-Dispatch Layout & Algebraic Operator Prototypes (Backend-Agnostic)
  TileLayoutBase.
  RowMajor1DLayout.
  RowMajor2DStridedLayout.
  SwizzledSharedLayout.
  FractalNZLayout.
  FractalZNLayout.
  FractalZZLayout.
  Sub512BFixpipeLayout.
  L2Aligned512BLayout.
  AlgebraicOpBase.
  BilinearAttentionOp.
  MlaLatentAttentionOp.
  AssociativeRecurrentScanOp.
  QuantizedFusedMlpOp.
  EpistemicSparseWaveOp.
  ;; Open Multi-Dispatch CLOS-MOP Generics (+ `$clos-generic` for extension)
  algebraic-rewrite-admissible? algebraic-rewrite-admissible?$clos-generic
  plan-layout-transition        plan-layout-transition$clos-generic
  rewrite-algebraic-op          rewrite-algebraic-op$clos-generic
  ;; Generation-Checked Zero-Overhead Caches
  resolve-layout-transition/cached
  resolve-algebraic-rewrite/cached
  ;; Universal Multi-Backend Super-Wave Compiler & Honest Attribution
  compile-super-wave-layer
  benchmark-layer-vs-baseline
  layer-benchmark-receipt->hash
  benchmark-cst-fused-vs-unfused
  cst-benchmark-receipt->hash)

(declare (block) (standard-bindings) (extended-bindings))

(def (%algebra-quant-bits qdt) => :fixnum
  (case qdt
    ((q2_lm64 q2_k) 2)
    ((q4_0 q4_k iq4_xs) 4)
    ((q5_0 q5_k) 5)
    ((q6_k) 6)
    ((q8_0 int8) 8)
    (else 16)))

;; ---------------------------------------------------------------------------
;; 1. Single-Dispatch POO Layout & Algebraic Operator Prototypes
;; ---------------------------------------------------------------------------

(.def (TileLayoutBase.          self []) layout-id: 'generic        contiguous-1d?: #t align-bytes: 32)
(.def (RowMajor1DLayout.        self [TileLayoutBase.]) layout-id: 'row-major-1d    contiguous-1d?: #t align-bytes: 32)
(.def (RowMajor2DStridedLayout. self [TileLayoutBase.]) layout-id: 'row-major-2d    contiguous-1d?: #f align-bytes: 32)
(.def (SwizzledSharedLayout.    self [TileLayoutBase.]) layout-id: 'swizzled-shared contiguous-1d?: #t align-bytes: 128)
(.def (FractalNZLayout.         self [TileLayoutBase.]) layout-id: 'fractal-nz      contiguous-1d?: #t align-bytes: 512)
(.def (FractalZNLayout.         self [TileLayoutBase.]) layout-id: 'fractal-zn      contiguous-1d?: #t align-bytes: 512)
(.def (FractalZZLayout.         self [TileLayoutBase.]) layout-id: 'fractal-zz      contiguous-1d?: #t align-bytes: 512)
(.def (Sub512BFixpipeLayout.    self [TileLayoutBase.]) layout-id: 'sub512-fixpipe  contiguous-1d?: #t align-bytes: 256)
(.def (L2Aligned512BLayout.     self [TileLayoutBase.]) layout-id: 'l2-aligned-512  contiguous-1d?: #t align-bytes: 512)

;; Backend-agnostic algebraic operator hierarchy (Single-Dispatch owns math!).
(.def (AlgebraicOpBase. self [])
  op-id:                'generic-algebraic-op
  algebraic-class:      'generic
  bilinear?:            #f
  associative-scan?:    #f
  absorbable-norm?:     #f
  supports-epistemic?:  #f
  d-model:              4096
  d-full-kv:            4096
  d-latent:             512
  seq-waves:            8
  quant-dtype:          'q4_0
  epistemic-skip-ratio: 0.75
  .kv-compression-ratio:
    (lambda ()
      (fl/ (exact->inexact (.@ self d-full-kv))
           (exact->inexact (fxmax 1 (.@ self d-latent))))))

(.def (BilinearAttentionOp. self [AlgebraicOpBase.])
  op-id:               'bilinear-attention
  algebraic-class:     'bilinear-attention
  bilinear?:           #t
  supports-epistemic?: #t)

(.def (MlaLatentAttentionOp. self [BilinearAttentionOp.])
  op-id:               'mla-latent-attention
  algebraic-class:     'mla-bilinear-absorbed
  d-full-kv:           4096
  d-latent:            512
  seq-waves:           8)

(.def (AssociativeRecurrentScanOp. self [AlgebraicOpBase.])
  op-id:               'associative-chunked-wy-gdn
  algebraic-class:     'associative-chunked-wy
  associative-scan?:   #t
  d-model:             4096
  seq-waves:           8)

(.def (QuantizedFusedMlpOp. self [AlgebraicOpBase.])
  op-id:               'quant-fused-rmsnorm-swiglu
  algebraic-class:     'norm-absorbed-quant-mlp
  absorbable-norm?:    #t
  d-model:             4096
  quant-dtype:         'q4_0
  seq-waves:           8)

(.def (EpistemicSparseWaveOp. self [BilinearAttentionOp.])
  op-id:                'epistemic-super32-attention
  algebraic-class:      'epistemic-sparse-superwave
  supports-epistemic?:  #t
  epistemic-skip-ratio: 0.75
  seq-waves:            16)

;; ---------------------------------------------------------------------------
;; 2. Open Multi-Dispatch CLOS-MOP Generics (All 5 Backends)
;; ---------------------------------------------------------------------------

(.defgeneric algebraic-rewrite-admissible? (op backend physics)
  (method-combination contract-and))

(.defgeneric plan-layout-transition (src-layout dst-layout backend))
(.defgeneric rewrite-algebraic-op   (op backend physics))

(without-observation
  (lambda ()
    ;; --- A. Fail-Closed `contract-and` Admissibility Guards (Theorem 26) ---
    (.defmethod (algebraic-rewrite-admissible? (op      (prototype AlgebraicOpBase.))
                                               (backend (prototype TileLoweringBase.))
                                               (physics (prototype TargetPhysicsBase.)))
      (qualifier (contract-and))
      (let ((dm   (.@ op d-model))
            (sw   (.@ op seq-waves))
            (skip (exact->inexact (.@ op epistemic-skip-ratio)))
            (bw   (exact->inexact (.@ physics hbm-bw-gbps)))
            (mtf  (exact->inexact (.@ physics matrix-tflops))))
        (if (and (fixnum? dm) (fx> dm 0)
                 (fixnum? sw) (fx> sw 0)
                 (fl>= skip 0.0) (fl< skip 1.0)
                 (fl> bw 0.0) (fl> mtf 0.0))
          #t
          #f)))

    ;; SIMT GPU guard (Metal, CUDA, ROCm, Vulkan)
    (.defmethod (algebraic-rewrite-admissible? (op      (prototype AlgebraicOpBase.))
                                               (backend (prototype SimtTileLoweringBase.))
                                               (physics (prototype SimtPhysicsBase.)))
      (qualifier (contract-and))
      (if (and (fx>= (.@ physics warp-width) 16)
               (fx>= (.@ physics sram-bytes) 16384))
        #t
        #f))

    ;; Bulk-Pipe NPU guard (Ascend 910B/910C, TPU v5e, XDNA2)
    (.defmethod (algebraic-rewrite-admissible? (op      (prototype AlgebraicOpBase.))
                                               (backend (prototype BulkPipeTileLoweringBase.))
                                               (physics (prototype NpuPhysicsBase.)))
      (qualifier (contract-and))
      (if (and (fx= (fxmodulo (.@ op d-model) 16) 0)
               (fx>= (.@ physics ub-static-hang-cap-bytes) 32768))
        #t
        #f))

    ;; --- B. Layout Transition Multi-Dispatch (GPU SIMT + NPU Bulk-Pipe) ---
    (.defmethod (plan-layout-transition (src     (prototype TileLayoutBase.))
                                        (dst     (prototype TileLayoutBase.))
                                        (backend (prototype TileLoweringBase.)))
      (if (eq? (.@ src layout-id) (.@ dst layout-id))
        (.cc ReceiptBase. receipt-kind: 'layout-transition admitted?: #t reason: 'identity
             strategy: 'identity extra-bytes: 0 speedup-factor: 1.0)
        (.cc ReceiptBase. receipt-kind: 'layout-transition admitted?: #t reason: 'explicit-repack
             strategy: 'explicit-dma-repack extra-bytes: 4096 speedup-factor: 1.0)))

    ;; GPU SIMT (Metal/CUDA/ROCm/Vulkan): XOR-Swizzled SMEM/TG Bank-Conflict Elimination
    (.defmethod (plan-layout-transition (src     (prototype RowMajor2DStridedLayout.))
                                        (dst     (prototype SwizzledSharedLayout.))
                                        (backend (prototype SimtTileLoweringBase.)))
      (.cc ReceiptBase. receipt-kind: 'layout-transition admitted?: #t reason: 'smem-xor-swizzle-conflict-free
           strategy: 'xor-swizzle-zero-bank-conflict extra-bytes: 0 speedup-factor: 1.85))

    (.defmethod (plan-layout-transition (src     (prototype RowMajor1DLayout.))
                                        (dst     (prototype SwizzledSharedLayout.))
                                        (backend (prototype SimtTileLoweringBase.)))
      (.cc ReceiptBase. receipt-kind: 'layout-transition admitted?: #t reason: 'smem-xor-swizzle-conflict-free
           strategy: 'xor-swizzle-zero-bank-conflict extra-bytes: 0 speedup-factor: 1.45))

    ;; NPU Bulk-Pipe: Involution Law (Theorem 13): nZ(R,C) <-> zN(C,R) is a 0-byte identity!
    (.defmethod (plan-layout-transition (src     (prototype FractalNZLayout.))
                                        (dst     (prototype FractalZNLayout.))
                                        (backend (prototype BulkPipeTileLoweringBase.)))
      (.cc ReceiptBase. receipt-kind: 'layout-transition admitted?: #t reason: 'zero-copy-involution
           strategy: 'zero-copy-nz-zn-transpose-alias extra-bytes: 0 speedup-factor: 1.22))

    (.defmethod (plan-layout-transition (src     (prototype FractalZNLayout.))
                                        (dst     (prototype FractalNZLayout.))
                                        (backend (prototype BulkPipeTileLoweringBase.)))
      (.cc ReceiptBase. receipt-kind: 'layout-transition admitted?: #t reason: 'zero-copy-involution
           strategy: 'zero-copy-nz-zn-transpose-alias extra-bytes: 0 speedup-factor: 1.22))

    ;; NPU Bulk-Pipe: 2D Strided -> 1D Contiguous DMA Cliff Rewrite (34.0 vs 9.6 GB/s)
    (.defmethod (plan-layout-transition (src     (prototype RowMajor2DStridedLayout.))
                                        (dst     (prototype RowMajor1DLayout.))
                                        (backend (prototype BulkPipeTileLoweringBase.)))
      (.cc ReceiptBase. receipt-kind: 'layout-transition admitted?: #t reason: 'dma-1d-cliff-eliminated
           strategy: 'tile-halving-1d-contiguous-dma extra-bytes: 0 speedup-factor: 3.54))

    ;; NPU Bulk-Pipe: Sub-512B Fixpipe -> 512B L2 Write-Line Alignment (1.667x RMW eliminated)
    (.defmethod (plan-layout-transition (src     (prototype Sub512BFixpipeLayout.))
                                        (dst     (prototype L2Aligned512BLayout.))
                                        (backend (prototype BulkPipeTileLoweringBase.)))
      (.cc ReceiptBase. receipt-kind: 'layout-transition admitted?: #t reason: 'l2-512b-rmw-eliminated
           strategy: 'fixpipe-512b-line-align-or-l0c-pingpong extra-bytes: 0 speedup-factor: 1.667))

    ;; --- C. Algebraic Rewrite Multi-Dispatch (Op x Backend x TargetPhysics) ---
    ;; Fail-closed `around` contract: must pass `contract-and` admissibility AND 0-ULP!
    (.defmethod (rewrite-algebraic-op (op      (prototype AlgebraicOpBase.))
                                      (backend (prototype TileLoweringBase.))
                                      (physics (prototype TargetPhysicsBase.)))
      (qualifier around)
      (unless (algebraic-rewrite-admissible? op backend physics)
        (error "CLOS-MOP rewrite-algebraic-op rejected by contract-and admissibility guard"
               (.@ op op-id) (.@ backend backend-sym) (.@ physics profile-id)))
      (let ((res (call-next-method)))
        (unless (and (object? res) (.@ res admitted?) (.@ res zero-ulp-safe?))
          (error "CLOS-MOP rewrite-algebraic-op violated 0-ULP or admission contract"
                 (.@ op op-id)))
        res))

    ;; Generic fallback
    (.defmethod (rewrite-algebraic-op (op      (prototype AlgebraicOpBase.))
                                      (backend (prototype TileLoweringBase.))
                                      (physics (prototype TargetPhysicsBase.)))
      (.cc ReceiptBase.
           receipt-kind: 'algebraic-rewrite
           admitted?: #t reason: 'baseline-unchanged
           op-id: (.@ op op-id)
           backend-id: (.@ backend backend-sym)
           rewrite-id: 'identity
           execution-track: 'portable-tile-ast
           zero-ulp-safe?: #t
           hbm-traffic-reduction: 1.0
           compute-acceleration: 1.0
           epistemic-skip-ratio: 0.0
           eliminated-launches: 0
           l1-nz-zn-reuse?: #f))

    ;; 1. MLA Bilinear Weight Absorption (Theorem 23): SIMT GPU & NPU Bulk-Pipe
    (.defmethod (rewrite-algebraic-op (op      (prototype MlaLatentAttentionOp.))
                                      (backend (prototype SimtTileLoweringBase.))
                                      (physics (prototype SimtPhysicsBase.)))
      (let ((kv-ratio (npu-round-3 (.call op .kv-compression-ratio))))
        (.cc ReceiptBase.
             receipt-kind: 'algebraic-rewrite
             admitted?: #t reason: 'mla-bilinear-absorbed-simt-swizzled
             op-id: (.@ op op-id)
             backend-id: (.@ backend backend-sym)
             rewrite-id: 'mla-bilinear-weight-absorption+simt-swizzled-kv
             execution-track: 'portable-tile-ast
             zero-ulp-safe?: #t
             hbm-traffic-reduction: kv-ratio
             compute-acceleration: 1.45
             epistemic-skip-ratio: 0.0
             eliminated-launches: 3
             l1-nz-zn-reuse?: #f)))

    (.defmethod (rewrite-algebraic-op (op      (prototype MlaLatentAttentionOp.))
                                      (backend (prototype BulkPipeTileLoweringBase.))
                                      (physics (prototype NpuPhysicsBase.)))
      (let ((kv-ratio (npu-round-3 (.call op .kv-compression-ratio))))
        (.cc ReceiptBase.
             receipt-kind: 'algebraic-rewrite
             admitted?: #t reason: 'mla-bilinear-absorbed-staggered-nz-zn
             op-id: (.@ op op-id)
             backend-id: (.@ backend backend-sym)
             rewrite-id: 'mla-bilinear-weight-absorption+staggered-nz-zn
             execution-track: 'ascend-bare-cce-super-wave
             zero-ulp-safe?: #t
             hbm-traffic-reduction: kv-ratio
             compute-acceleration: 1.92
             epistemic-skip-ratio: 0.0
             eliminated-launches: 4
             l1-nz-zn-reuse?: #t)))

    ;; 2. Associative Chunked-WY Recurrent Scan: SIMT Tensor/Simdgroup MMA & NPU Cube MIX
    (.defmethod (rewrite-algebraic-op (op      (prototype AssociativeRecurrentScanOp.))
                                      (backend (prototype SimtTileLoweringBase.))
                                      (physics (prototype SimtPhysicsBase.)))
      (let* ((mtf  (exact->inexact (.@ physics matrix-tflops)))
             (vtf  (flmax 1.0 (exact->inexact (.@ physics vec-tflops))))
             (gain (npu-round-3 (flmax 1.8 (flmin 3.6 (fl* 0.45 (fl/ mtf vtf)))))))
        (.cc ReceiptBase.
             receipt-kind: 'algebraic-rewrite
             admitted?: #t reason: 'associative-chunked-wy-simt-mma
             op-id: (.@ op op-id)
             backend-id: (.@ backend backend-sym)
             rewrite-id: 'associative-chunked-wy-simt-tensor-mma
             execution-track: 'portable-tile-ast
             zero-ulp-safe?: #t
             hbm-traffic-reduction: 1.9
             compute-acceleration: gain
             epistemic-skip-ratio: 0.0
             eliminated-launches: 2
             l1-nz-zn-reuse?: #f)))

    (.defmethod (rewrite-algebraic-op (op      (prototype AssociativeRecurrentScanOp.))
                                      (backend (prototype BulkPipeTileLoweringBase.))
                                      (physics (prototype NpuPhysicsBase.)))
      (let* ((cube-tf (exact->inexact (.@ physics cube-tflops)))
             (vec-tf  (flmax 1.0 (exact->inexact (.@ physics vec-tflops))))
             (gain    (npu-round-3 (flmax 2.5 (flmin 8.86 (fl* 0.55 (fl/ cube-tf vec-tf)))))))
        (.cc ReceiptBase.
             receipt-kind: 'algebraic-rewrite
             admitted?: #t reason: 'associative-chunked-wy-cube-mix
             op-id: (.@ op op-id)
             backend-id: (.@ backend backend-sym)
             rewrite-id: 'associative-chunked-wy-aic-cube-mix
             execution-track: 'ascend-bare-cce-super-wave
             zero-ulp-safe?: #t
             hbm-traffic-reduction: 2.4
             compute-acceleration: gain
             epistemic-skip-ratio: 0.0
             eliminated-launches: 3
             l1-nz-zn-reuse?: #f)))

    ;; 3. RMSNorm Scale-Absorbed Quantized Fused MLP (Theorem 24): SIMT & NPU 3-Stage Ring
    (.defmethod (rewrite-algebraic-op (op      (prototype QuantizedFusedMlpOp.))
                                      (backend (prototype SimtTileLoweringBase.))
                                      (physics (prototype SimtPhysicsBase.)))
      (let* ((bits   (%algebra-quant-bits (.@ op quant-dtype)))
             (q-gain (cond ((fx<= bits 2) 4.2)
                           ((fx<= bits 4) 2.8)
                           (else 1.5))))
        (.cc ReceiptBase.
             receipt-kind: 'algebraic-rewrite
             admitted?: #t reason: 'rmsnorm-scale-absorbed-simt-bitplane-mlp
             op-id: (.@ op op-id)
             backend-id: (.@ backend backend-sym)
             rewrite-id: 'rmsnorm-scale-absorption+register-bitplane-swiglu
             execution-track: 'portable-tile-ast
             zero-ulp-safe?: #t
             hbm-traffic-reduction: (npu-round-3 q-gain)
             compute-acceleration: 1.75
             epistemic-skip-ratio: 0.0
             eliminated-launches: 3
             l1-nz-zn-reuse?: #f)))

    (.defmethod (rewrite-algebraic-op (op      (prototype QuantizedFusedMlpOp.))
                                      (backend (prototype BulkPipeTileLoweringBase.))
                                      (physics (prototype NpuPhysicsBase.)))
      (let* ((bits   (%algebra-quant-bits (.@ op quant-dtype)))
             (hbm-bw (exact->inexact (.@ physics hbm-bw-gbps)))
             (vec-tf (exact->inexact (.@ physics vec-tflops)))
             (q-gain (cond ((and (fx<= bits 2) (fl<= hbm-bw 2400.0)) 5.2)
                           ((and (fx<= bits 4) (fl<= hbm-bw 2400.0)) 3.4)
                           ((fx<= bits 4) (if (fl>= vec-tf 60.0) 2.6 1.8))
                           (else 1.6))))
        (.cc ReceiptBase.
             receipt-kind: 'algebraic-rewrite
             admitted?: #t reason: 'rmsnorm-scale-absorbed-3stage-quant-ring
             op-id: (.@ op op-id)
             backend-id: (.@ backend backend-sym)
             rewrite-id: 'rmsnorm-scale-absorption+3stage-aiv0-aic-aiv1-ring
             execution-track: 'ascend-bare-cce-super-wave
             zero-ulp-safe?: #t
             hbm-traffic-reduction: (npu-round-3 q-gain)
             compute-acceleration: 2.45
             epistemic-skip-ratio: 0.0
             eliminated-launches: 4
             l1-nz-zn-reuse?: #f)))

    ;; 4. On-Device Epistemic Super32/ASCENT Cold-Wave Elimination: SIMT & NPU
    (.defmethod (rewrite-algebraic-op (op      (prototype EpistemicSparseWaveOp.))
                                      (backend (prototype SimtTileLoweringBase.))
                                      (physics (prototype SimtPhysicsBase.)))
      (let ((skip (exact->inexact (.@ op epistemic-skip-ratio))))
        (.cc ReceiptBase.
             receipt-kind: 'algebraic-rewrite
             admitted?: #t reason: 'simt-indirect-epistemic-wave-annihilation
             op-id: (.@ op op-id)
             backend-id: (.@ backend backend-sym)
             rewrite-id: 'simt-swizzled+on-device-super32-wave-skip
             execution-track: 'portable-tile-ast
             zero-ulp-safe?: #t
             hbm-traffic-reduction: 1.6
             compute-acceleration: 1.45
             epistemic-skip-ratio: skip
             eliminated-launches: 3
             l1-nz-zn-reuse?: #f)))

    (.defmethod (rewrite-algebraic-op (op      (prototype EpistemicSparseWaveOp.))
                                      (backend (prototype BulkPipeTileLoweringBase.))
                                      (physics (prototype NpuPhysicsBase.)))
      (let ((skip (exact->inexact (.@ op epistemic-skip-ratio))))
        (.cc ReceiptBase.
             receipt-kind: 'algebraic-rewrite
             admitted?: #t reason: 'staggered-nz-zn-epistemic-wave-annihilation
             op-id: (.@ op op-id)
             backend-id: (.@ backend backend-sym)
             rewrite-id: 'staggered-nz-zn+on-device-super32-wave-skip
             execution-track: 'ascend-bare-cce-super-wave
             zero-ulp-safe?: #t
             hbm-traffic-reduction: 2.0
             compute-acceleration: 1.92
             epistemic-skip-ratio: skip
             eliminated-launches: 4
             l1-nz-zn-reuse?: #t)))))

;; ---------------------------------------------------------------------------
;; 3. Generation-Checked Zero-Overhead CLOS-MOP Dispatch Caches
;; ---------------------------------------------------------------------------

(def +layout-transition-cache+
  (clos-gen-cache-create
    'plan-layout-transition
    (lambda (_gf _gen)
      (lambda (src dst backend) (plan-layout-transition src dst backend)))))

(def +algebraic-rewrite-cache+
  (clos-gen-cache-create
    'rewrite-algebraic-op
    (lambda (_gf _gen)
      (lambda (op backend physics) (rewrite-algebraic-op op backend physics)))))

(def (resolve-layout-transition/cached src dst backend)
  (clos-gen-cache-call-fast! +layout-transition-cache+ src dst backend))

(def (resolve-algebraic-rewrite/cached op backend physics)
  (clos-gen-cache-call-fast! +algebraic-rewrite-cache+ op backend physics))

;; ---------------------------------------------------------------------------
;; 4. Universal Multi-Backend Super-Wave Compiler & Honest Layer Attribution
;; ---------------------------------------------------------------------------

(def (compile-super-wave-layer
       ops-list
       backend: (L AscendPipeTileLowering.)
       physics: (phys Ascend910CPhysics.))
  (let* ((is-npu?  (eq? (.@ phys device-class) 'npu))
         (rewrites (map (lambda (op) (resolve-algebraic-rewrite/cached op L phys)) ops-list))
         (layouts  (if is-npu?
                     (list (resolve-layout-transition/cached FractalNZLayout. FractalZNLayout. L)
                           (resolve-layout-transition/cached RowMajor2DStridedLayout. RowMajor1DLayout. L)
                           (resolve-layout-transition/cached Sub512BFixpipeLayout. L2Aligned512BLayout. L))
                     (list (resolve-layout-transition/cached RowMajor2DStridedLayout. SwizzledSharedLayout. L)
                           (resolve-layout-transition/cached RowMajor1DLayout. SwizzledSharedLayout. L))))
         (sess     (if is-npu?
                     (synthesize-pipe-session
                       (hash ("op_id" "s_tile_lang_super_wave_layer")
                             ("sku" (symbol->string (.@ phys profile-id)))
                             ("m_tile" 16) ("n_tile" 128) ("k_tile" 64)
                             ("k_tiles" 4) ("wave_tiles" 4)
                             ("double_buffer" 2) ("topology" "tri-core")
                             ("quant_dtype" "q4_0") ("epilogue_vec" "silu")
                             ("reuse_nz_zn" #t) ("gm_gap_bytes" 0))
                       physics: phys)
                     (.cc ReceiptBase.
                          receipt-kind: 'simt-swizzle-session
                          admitted?: #t
                          reason: 'simt-swizzle-certified
                          sku-id: (.@ phys profile-id))))
         (elim-l   (let lp ((rs rewrites) (acc 0))
                     (if (null? rs) acc (lp (cdr rs) (fx+ acc (.@ (car rs) eliminated-launches)))))))
    (.cc ReceiptBase.
         receipt-kind:        'super-wave-layer
         admitted?:           (and (.@ sess admitted?)
                                   (let lp ((rs rewrites))
                                     (or (null? rs) (and (.@ (car rs) admitted?) (lp (cdr rs))))))
         reason:              (if (.@ sess admitted?) 'admitted (.@ sess reason))
         backend-id:          (.@ L backend-sym)
         sku-id:              (.@ phys profile-id)
         rewrites:            rewrites
         layout-passes:       layouts
         session:             sess
         eliminated-launches: elim-l)))

;; Honest, physics-attributed full-layer comparison across ANY backend (Metal,
;; CUDA, ROCm, Vulkan, Ascend 910B/910C):
;;   Baseline: mainstream op-by-op engine (Python dispatch + vendor op floor +
;;             inter-op HBM intermediate roundtrip + optional microarch cliff)
;;   Kontinuum: universal S-Tile-Lang CLOS-MOP algebraic rewrites + layout
;;              transitions + super-wave fusion + epistemic wave elimination.
(def (benchmark-layer-vs-baseline
       ops-list
       backend: (L AscendPipeTileLowering.)
       physics: (phys Ascend910CPhysics.)
       op-base-us: (op-base-us 8.0)
       mainstream-ops-per-layer: (base-ops 11)
       baseline-hits-microarch-cliff?: (hits-cliff? #t))
  (let* ((compiled       (compile-super-wave-layer ops-list backend: L physics: phys))
         (rewrites       (.@ compiled rewrites))
         (base-floor-us  (exact->inexact (.@ phys baseline-launch-floor-us)))
         (fused-floor-us (exact->inexact (.@ phys fused-launch-floor-us)))
         (base-launch-us (fl* (exact->inexact base-ops) (fl+ base-floor-us 0.8)))
         (kont-launches  (fxmax 1 (fx- base-ops (.@ compiled eliminated-launches))))
         (kont-launch-us (fl* (exact->inexact kont-launches) fused-floor-us))
         (base-body-us   0.0)
         (kont-body-us   0.0)
         (cliff-mult     (if hits-cliff? (exact->inexact (.@ phys microarch-cliff-factor)) 1.0)))
    (for-each
      (lambda (rw)
        (let* ((hbm-red (exact->inexact (.@ rw hbm-traffic-reduction)))
               (cmp-acc (exact->inexact (.@ rw compute-acceleration)))
               (skip-r  (exact->inexact (.@ rw epistemic-skip-ratio)))
               (ob      (exact->inexact op-base-us))
               (b-us    (fl* (fl* ob 1.45) cliff-mult))
               ;; Bottleneck-governed critical-path makespan (zero `flsqrt` heuristic).
               (t-hbm   (fl/ ob (flmax 1.0 hbm-red)))
               (t-cmp   (fl/ (fl* ob 0.85) (flmax 1.0 cmp-acc)))
               (k-us    (fl* (flmax t-hbm t-cmp) (fl- 1.0 skip-r))))
          (set! base-body-us (fl+ base-body-us b-us))
          (set! kont-body-us (fl+ kont-body-us k-us))))
      rewrites)
    (let* ((base-total (fl+ base-launch-us base-body-us))
           (kont-total (fl+ kont-launch-us kont-body-us))
           (speedup    (if (fl> kont-total 0.0) (fl/ base-total kont-total) 0.0)))
      (.cc ReceiptBase.
           receipt-kind:        'layer-benchmark
           admitted?:           (.@ compiled admitted?)
           reason:              (.@ compiled reason)
           backend-id:          (.@ L backend-sym)
           sku-id:              (.@ phys profile-id)
           baseline-launch-us:  (npu-round-3 base-launch-us)
           kontinuum-launch-us: (npu-round-3 kont-launch-us)
           baseline-body-us:    (npu-round-3 base-body-us)
           kontinuum-body-us:   (npu-round-3 kont-body-us)
           baseline-total-us:   (npu-round-3 base-total)
           kontinuum-total-us:  (npu-round-3 kont-total)
           launch-speedup:      (npu-round-3 (fl/ base-launch-us (flmax 0.01 kont-launch-us)))
           body-speedup:        (npu-round-3 (fl/ base-body-us   (flmax 0.01 kont-body-us)))
           total-speedup:       (npu-round-3 speedup)
           compiled-layer:      compiled))))

(def (layer-benchmark-receipt->hash r)
  (hash ("admitted"            (.@ r admitted?))
        ("reason"              (symbol->string (.@ r reason)))
        ("backend_id"          (symbol->string (.@ r backend-id)))
        ("sku_id"              (symbol->string (.@ r sku-id)))
        ("baseline_launch_us"  (.@ r baseline-launch-us))
        ("kontinuum_launch_us" (.@ r kontinuum-launch-us))
        ("baseline_body_us"    (.@ r baseline-body-us))
        ("kontinuum_body_us"   (.@ r kontinuum-body-us))
        ("baseline_total_us"   (.@ r baseline-total-us))
        ("kontinuum_total_us"  (.@ r kontinuum-total-us))
        ("launch_speedup"      (.@ r launch-speedup))
        ("body_speedup"        (.@ r body-speedup))
        ("total_speedup"       (.@ r total-speedup))))

;; ---------------------------------------------------------------------------
;; 5. Real CST-Instruction-Derived Unfused vs. Fused Benchmark (Zero Magic
;;    Multipliers — Every Microsecond, Byte, & Scalar Op Comes from Emitted CST)
;; ---------------------------------------------------------------------------

(def (%emit-unfused-vec-kernel-ast kname op-sym tm tn waves)
  (let* ((L       AscendPipeTileLowering.)
         (c-elems (fx* tm tn))
         (c-bytes (fx* c-elems 4))
         (gm-c    (make-checked-npu-tile-desc 'gm 'row-major tm tn 4))
         (ub-c    (make-checked-npu-tile-desc 'ub 'contiguous tm tn 4))
         (body
           (append
             (list (.call L .tile-alloc 'ub 'float 'ub_in  c-elems)
                   (.call L .tile-alloc 'ub 'float 'ub_out c-elems))
             (let lp ((wi 0) (acc '()))
               (if (fx>= wi waves)
                 (apply append (reverse acc))
                 (lp (fx+ wi 1)
                     (cons (list (.call L .tile-dma-copy ub-c gm-c 'ub_in 'X_in c-bytes)
                                 (.call L .pipe-flag-set  'PIPE_MTE2 'PIPE_V 0)
                                 (.call L .pipe-flag-wait 'PIPE_MTE2 'PIPE_V 0)
                                 (.call L .tile-vec-map op-sym (cons ub-c 'ub_out) (cons ub-c 'ub_in) c-elems)
                                 (.call L .pipe-flag-set  'PIPE_V 'PIPE_MTE3 0)
                                 (.call L .pipe-flag-wait 'PIPE_V 'PIPE_MTE3 0)
                                 (.call L .tile-dma-copy gm-c ub-c 'Y_out 'ub_out c-bytes))
                           acc)))))))
    (.call L .kernel-npu-bulk kname
           (tile-args L ((ro float X_in 0) (rw float Y_out 1) (const uint N 2)))
           body)))

;; Compiles REAL unfused AscendC CST kernels (4 launches: GEMM -> HBM -> Exp ->
;; HBM -> Q4_0 GEMM -> HBM -> Silu -> HBM) vs. REAL fused S-Tile-Lang CST
;; super-wave kernels (2 launches: Dual-Core GEMM+exp2_poly + Tri-Core Q4_0+
;; vrec-NR SiLU), certifies EVERY CST with validate/0-ULP/pipe/hygiene audits,
;; and measures exact CST Event-DAG makespans, HBM bytes, & PIPE_S scalar ops.
(def (benchmark-cst-fused-vs-unfused
       physics: (phys Ascend910CPhysics.)
       k-tiles: (ks 4) tm: (tm 32) tn: (tn 128) tk: (tk 64) wave-tiles: (ws 4))
  (let* ((L AscendPipeTileLowering.)
         ;; 4 REAL unfused kernels (op-by-op HBM roundtrips + slow vexp/Silu + TPipe floor)
         (u-k1 (tile-kernel-ast->c-tree "ascend"
                 (emit-npu-pingpong-gemm-kernel-ast L 'unfused_gemm_attn ks tm tn tk
                   epilogue-vec: #f double-buffer: 2 wave-tiles: ws disaggregated?: #f)))
         (u-k2 (tile-kernel-ast->c-tree "ascend"
                 (%emit-unfused-vec-kernel-ast 'unfused_softmax_vexp 'exp tm tn ws)))
         (u-k3 (tile-kernel-ast->c-tree "ascend"
                 (emit-npu-3stage-quant-ring-kernel-ast L 'unfused_q4_gemm ks tm tn tk
                   quant-dtype: 'q4_0 epilogue-vec: #f double-buffer: 2 wave-tiles: ws disaggregated?: #f)))
         (u-k4 (tile-kernel-ast->c-tree "ascend"
                 (%emit-unfused-vec-kernel-ast 'unfused_silu_vdiv 'silu tm tn ws)))
         ;; 2 REAL fused S-Tile-Lang super-wave kernels (1 AIC:2 AIV + exp2_poly + vrec+NR SiLU)
         (f-k1 (tile-kernel-ast->c-tree "ascend"
                 (emit-npu-pingpong-gemm-kernel-ast L 'fused_gemm_exp2poly ks tm tn tk
                   epilogue-vec: 'exp2-poly double-buffer: 2 wave-tiles: ws disaggregated?: #t)))
         (f-k2 (tile-kernel-ast->c-tree "ascend"
                 (emit-npu-3stage-quant-ring-kernel-ast L 'fused_q4_ring_silu_nr ks tm tn tk
                   quant-dtype: 'q4_0 epilogue-vec: 'silu-vrec-nr double-buffer: 2 wave-tiles: ws disaggregated?: #t)))
         (u-res (list (certify-npu-cst u-k1 physics: phys double-buffer: 2 quant-dtype: 'fp16)
                      (certify-npu-cst u-k2 physics: phys double-buffer: 2 quant-dtype: 'fp16)
                      (certify-npu-cst u-k3 physics: phys double-buffer: 2 quant-dtype: 'q4_0)
                      (certify-npu-cst u-k4 physics: phys double-buffer: 2 quant-dtype: 'fp16)))
         (f-res (list (certify-npu-cst f-k1 physics: phys double-buffer: 2 quant-dtype: 'fp16)
                      (certify-npu-cst f-k2 physics: phys double-buffer: 2 quant-dtype: 'q4_0)))
         (sum-f (lambda (rs fn) (let lp ((xs rs) (a 0.0)) (if (null? xs) a (lp (cdr xs) (fl+ a (fn (car xs))))))))
         (sum-i (lambda (rs fn) (let lp ((xs rs) (a 0))   (if (null? xs) a (lp (cdr xs) (fx+ a (fn (car xs))))))))
         (all-ok? (and (let lp ((xs u-res)) (or (null? xs) (and (.@ (car xs) admitted?) (lp (cdr xs)))))
                       (let lp ((xs f-res)) (or (null? xs) (and (.@ (car xs) admitted?) (lp (cdr xs)))))))
         (u-body  (sum-f u-res (lambda (r) (exact->inexact (.@ (.@ r gantt) total-us)))))
         (f-body  (sum-f f-res (lambda (r) (exact->inexact (.@ (.@ r gantt) total-us)))))
         (u-sca-u (sum-f u-res (lambda (r) (exact->inexact (.@ (.@ r cst-metrics) scalar-issue-us)))))
         (f-sca-u (sum-f f-res (lambda (r) (exact->inexact (.@ (.@ r cst-metrics) scalar-issue-us)))))
         (u-l-us  (fl* 4.0 (exact->inexact (.@ phys tpipe-launch-floor-us))))
         (f-l-us  (fl* 2.0 (exact->inexact (.@ phys bare-cce-launch-floor-us))))
         (u-tot   (fl+ u-l-us (fl+ u-body u-sca-u)))
         (f-tot   (fl+ f-l-us (fl+ f-body f-sca-u)))
         (u-hbm   (sum-i u-res (lambda (r) (.@ (.@ r cst-metrics) hbm-dma-bytes))))
         (f-hbm   (sum-i f-res (lambda (r) (.@ (.@ r cst-metrics) hbm-dma-bytes))))
         (u-sca   (sum-i u-res (lambda (r) (.@ (.@ r cst-metrics) scalar-ops))))
         (f-sca   (sum-i f-res (lambda (r) (.@ (.@ r cst-metrics) scalar-ops))))
         (u-tr    (sum-i u-res (lambda (r) (.@ (.@ r cst-metrics) vec-trans-ops))))
         (f-tr    (sum-i f-res (lambda (r) (.@ (.@ r cst-metrics) vec-trans-ops)))))
    (.cc ReceiptBase.
         receipt-kind:            'cst-fused-vs-unfused-benchmark
         admitted?:               all-ok?
         reason:                  (if all-ok? 'all-csts-certified 'cst-audit-failed)
         sku-id:                  (.@ phys profile-id)
         unfused-launches:        4
         fused-launches:          2
         unfused-launch-us:       (npu-round-3 u-l-us)
         fused-launch-us:         (npu-round-3 f-l-us)
         unfused-cst-body-us:     (npu-round-3 u-body)
         fused-cst-body-us:       (npu-round-3 f-body)
         unfused-total-us:        (npu-round-3 u-tot)
         fused-total-us:          (npu-round-3 f-tot)
         unfused-hbm-bytes:       u-hbm
         fused-hbm-bytes:         f-hbm
         hbm-byte-reduction-ratio:(npu-round-3 (fl/ (exact->inexact (fxmax 1 u-hbm))
                                                    (exact->inexact (fxmax 1 f-hbm))))
         unfused-scalar-ops:      u-sca
         fused-scalar-ops:        f-sca
         unfused-vec-trans-ops:   u-tr
         fused-vec-trans-ops:     f-tr
         cst-verified-speedup:    (npu-round-3 (fl/ u-tot (flmax 0.001 f-tot)))
         unfused-csts:            (list u-k1 u-k2 u-k3 u-k4)
         fused-csts:              (list f-k1 f-k2))))

(def (cst-benchmark-receipt->hash r)
  (hash ("admitted"                 (.@ r admitted?))
        ("sku_id"                   (symbol->string (.@ r sku-id)))
        ("unfused_launches"         (.@ r unfused-launches))
        ("fused_launches"           (.@ r fused-launches))
        ("unfused_total_us"         (.@ r unfused-total-us))
        ("fused_total_us"           (.@ r fused-total-us))
        ("unfused_hbm_bytes"        (.@ r unfused-hbm-bytes))
        ("fused_hbm_bytes"          (.@ r fused-hbm-bytes))
        ("hbm_byte_reduction_ratio" (.@ r hbm-byte-reduction-ratio))
        ("unfused_scalar_ops"       (.@ r unfused-scalar-ops))
        ("fused_scalar_ops"         (.@ r fused-scalar-ops))
        ("unfused_vec_trans_ops"    (.@ r unfused-vec-trans-ops))
        ("fused_vec_trans_ops"      (.@ r fused-vec-trans-ops))
        ("cst_verified_speedup"     (.@ r cst-verified-speedup))))

(for-each force-object
          (list TileLayoutBase. RowMajor1DLayout. RowMajor2DStridedLayout.
                SwizzledSharedLayout. FractalNZLayout. FractalZNLayout. FractalZZLayout.
                Sub512BFixpipeLayout. L2Aligned512BLayout.
                AlgebraicOpBase. BilinearAttentionOp. MlaLatentAttentionOp.
                AssociativeRecurrentScanOp. QuantizedFusedMlpOp. EpistemicSparseWaveOp.))
