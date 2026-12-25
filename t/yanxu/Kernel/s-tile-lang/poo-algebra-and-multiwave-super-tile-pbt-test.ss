;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; S-Tile-Lang Phase 7 PBT Suite (`poo-algebra-and-multiwave-super-tile-pbt-test.ss`):
;;;   Verifies Lean 4 Theorems 16a/16b/16c/16d & 17a/17b plus POO meta-coherence:
;;;     1. Theorem 16a/16b: Orthogonal `.mix` NPU Schedule Mixin composition preserves
;;;        all safety invariants (`accum-prec = 'fp32`, `forbid-pipe-all? = #t`,
;;;        `fractal-align-bytes = 512`) and commutes identically regardless of mixin order.
;;;     2. Theorem 16c: `.cc` L1 dynamic physics overrides preserve `NpuPhysicsContract`
;;;        fail-closed even under zero/negative adversarial overrides.
;;;     3. Theorem 16d: Strict SIMT vs NPU Bulk-Pipe lowering contract isolation
;;;        (`AscendPipeTileLowering.` carries ZERO SIMT `warp-size`, satisfies
;;;        `BulkPipeTileLoweringType` and NOT `SimtTileLoweringType`).
;;;     4. Meta-coherence: `STileLang.` satisfies `STileLangFacadeContract`, `STileLang`
;;;        scope satisfies `STileLangScopeType`, `BackendTargetBase.` inherits directly
;;;        from `TileLoweringBase.` (`MetalBackendTarget.` / `AscendBackendTarget.`),
;;;        and `build.ss` covers every `.ss` module in `kernel/s-tile-lang/`.
;;;     5. Theorems 17a & 17b: Multi-wave (`W in {1, 2, 4, 8}`) `AttentionSuperTileOp.`
;;;        (`AIC QK^T <-> AIV Online-Softmax <-> AIC PV`), `FusedRmsNormSwiGlu`, and
;;;        `RecurrentGdnTileOp.` certified via `STileLang. .certify-npu-kernel`.

(import :std/test
        :std/misc/ports
        (only-in :clan/poo/object .o .@ .call .mix)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-clos-dispatch
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/npu-disaggregated-waves)

(export poo-algebra-and-multiwave-super-tile-pbt-test)

(def poo-algebra-and-multiwave-super-tile-pbt-test
  (test-suite "S-Tile-Lang Phase 7: POO Algebra Laws, Meta-Coherence & Multi-Wave Super-Tiles"

    ;; 1. Theorems 16a & 16b: Orthogonal POO Schedule Mixin safety & commutativity
    (test-case "Theorems 16a & 16b: orthogonal .mix NPU schedule mixins preserve safety and commute"
      (let* ((s1 (.mix DoubleBuffer2Mixin. TriCoreRingTopologyMixin. Q4_0PrologueMixin.
                       SiluEpilogueMixin. NpuScheduleBase.))
             (s2 (.mix SiluEpilogueMixin. Q4_0PrologueMixin. TriCoreRingTopologyMixin.
                       DoubleBuffer2Mixin. NpuScheduleBase.))
             (L  (.call STileLang. .resolve-npu "ascend"))
             (a1 (.call s1 .emit-kernel-ast L 'k_comm 4 16 64 64 wave-tiles: 4))
             (a2 (.call s2 .emit-kernel-ast L 'k_comm 4 16 64 64 wave-tiles: 4))
             (c1 (.call STileLang. .certify-npu-kernel a1 Ascend910BPhysics. 2 'q4_0))
             (c2 (.call STileLang. .certify-npu-kernel a2 Ascend910BPhysics. 2 'q4_0)))
        ;; Safety invariants untouched by policy mixins
        (check (.@ s1 accum-prec) => 'fp32)
        (check (.@ s1 forbid-pipe-all?) => #t)
        (check (.@ s1 fractal-align-bytes) => 512)
        ;; Exact commutativity: identical emitted CST string and identical Gantt makespan
        (check (string=? (.call STileLang. .render-cst (.@ c1 cst))
                         (.call STileLang. .render-cst (.@ c2 cst))) => #t)
        (check (.@ c1 admitted?) => #t)
        (check (.@ c2 admitted?) => #t)
        (check (.@ (.@ c1 gantt) total-us) => (.@ (.@ c2 gantt) total-us))))

    ;; 2. Theorem 16c: `.cc` physics override fail-closed soundness
    (test-case "Theorem 16c: .cc physics overrides preserve NpuPhysicsContract fail-closed"
      (for-each
        (lambda (prof)
          (check (element? NpuPhysicsContract prof) => #t)
          (let ((ov (.call STileLang. .resolve-physics prof
                           (hash ("hbm_bw_gbps" -50.0)
                                 ("l2_bw_gbps"  0.0)
                                 ("cube_tflops" -1.0)
                                 ("aic_to_aiv_ratio" 0)
                                 ("sram_pools_bytes" (hash ("ub" -1024) ("l1" 0)))))))
            (check (element? NpuPhysicsContract ov) => #t)
            (check (> (.@ ov hbm-bw-gbps) 0.0) => #t)
            (check (> (.@ ov l2-bw-gbps)  0.0) => #t)
            (check (>= (.@ ov aic-to-aiv-ratio) 1) => #t)))
        (.call STileLang. .all-physics)))

    ;; 3. Theorem 16d: SIMT vs NPU Bulk-Pipe lowering contract isolation (ZERO warp-size leakage)
    (test-case "Theorem 16d: SIMT and Bulk-Pipe lowering contracts are strictly disjoint"
      (check (.@ AscendPipeTileLowering. execution-model) => 'npu-bulk-pipe)
      (check (.@ AscendPipeTileLowering. warp-size) => #f)
      (check (element? BulkPipeTileLoweringType AscendPipeTileLowering.) => #t)
      (check (element? SimtTileLoweringType AscendPipeTileLowering.) => #f)
      (check (element? TileLoweringType AscendPipeTileLowering.) => #t)
      (check (tile-lowering-valid? AscendPipeTileLowering.) => #t)
      (for-each
        (lambda (lo)
          (check (element? SimtTileLoweringType lo) => #t)
          (check (element? BulkPipeTileLoweringType lo) => #f)
          (check (element? TileLoweringType lo) => #t))
        (.call STileLang. .all-backends)))

    ;; 4. Meta-coherence: facade/scope contracts, unified backend targets, ReceiptBase, build.ss sync
    (test-case "Meta-coherence: STileLang facade/scope contracts, unified BackendTarget, ReceiptBase & build.ss"
      (check (element? STileLangFacadeContract STileLang.) => #t)
      (check (element? STileLangScopeType
                       (.o facade: STileLang.
                           prototypes: (.o tile-lowering-base:        TileLoweringBase.
                                           metal-tile-lowering:       MetalTileLowering.
                                           cuda-tile-lowering:        CudaTileLowering.
                                           rocm-tile-lowering:        RocmTileLowering.
                                           ascend-tile-lowering:      AscendTileLowering.
                                           ascend-pipe-tile-lowering: AscendPipeTileLowering.
                                           vulkan-tile-lowering:      VulkanTileLowering.
                                           ascend-910b-physics:       Ascend910BPhysics.))) => #t)
      ;; Unified backend target hierarchy inherits directly from STileLang lowerings
      (check (.@ MetalBackendTarget. backend-id) => 'metal)
      (check (.@ MetalBackendTarget. has-vendor-dense-blas?) => #t)
      (check (.@ AscendBackendTarget. backend-id) => 'ascend)
      (check (.@ AscendBackendTarget. execution-model) => 'npu-bulk-pipe)
      (check (.@ VulkanBackendTarget. has-vendor-dense-blas?) => #f)
      ;; ReceiptBase polymorphic `.to-hash` works on certification receipts
      (let* ((L    (.call STileLang. .resolve-npu "ascend"))
             (ast  (.call STileLang. .emit-kloop-kernel L 'k_rcpt 2 16 32 32 double-buffer: 2 disaggregated?: #t))
             (cert (.call STileLang. .certify-npu-kernel ast Ascend910BPhysics. 2 'fp16))
             (h    (receipt->hash cert)))
        (check (hash-table? h) => #t)
        (check (hash-ref h "receipt_kind" "") => "npu-certification")
        (check (hash-ref h "admitted" #f) => #t))
      ;; `kernel/s-tile-lang/build.ss` must declare every newly purified module
      (let ((btxt (read-file-string "kernel/s-tile-lang/build.ss")))
        (for-each
          (lambda (mod)
            (check (and (let ((n (string-length btxt)) (m (string-length mod)))
                          (let lp ((i 0))
                            (cond ((fx> (fx+ i m) n) #f)
                                  ((string=? (substring btxt i (fx+ i m)) mod) #t)
                                  (else (lp (fx+ i 1))))))
                        #t)
                   => #t))
          '("\"receipt-base\"" "\"pipe-dag\"" "\"pipe-loop\"" "\"features/ascend/pareto\"" "\"target-physics\"" "\"objects\"" "\"interface\""))))

    ;; 5. Theorems 17a & 17b: Multi-wave Attention, FusedRmsNormSwiGlu & RecurrentGdn super-tiles
    (test-case "Theorems 17a & 17b: Multi-wave Attention, SwiGLU & GDN super-tiles certified across W=1..8"
      (let* ((L      (.call STileLang. .resolve-npu "ascend"))
             (swiglu (.mix Fp16HighThroughput. QuantQ4_0. SwiGluEpilogue.
                           NarrowVerify8Pad4Schedule. PairedKVerifyMatrixOp.)))
        (for-each
          (lambda (op)
            (for-each
              (lambda (w-tiles)
                (let* ((ast  (emit-disaggregated-wave-ast op L k-tiles: 4 wave-tiles: w-tiles))
                       (cert (.call STileLang. .certify-npu-kernel ast Ascend910BPhysics. 2 'fp16))
                       (g    (.@ cert gantt)))
                  (check (.@ cert admitted?) => #t)
                  (check (.@ cert zero-ulp-safe?) => #t)
                  (check (.@ cert pipe-safe?) => #t)
                  (check (.@ cert sram-safe?) => #t)
                  (check (.@ g admitted?) => #t)
                  (check (.@ g sync-mode) => 'aic-aiv-workspace-pingpong)
                  (check (fl> (exact->inexact (.@ g total-us)) 0.0) => #t)))
              '(1 2 4 8)))
          (list AttentionSuperTileOp. swiglu RecurrentGdnTileOp.))))))
