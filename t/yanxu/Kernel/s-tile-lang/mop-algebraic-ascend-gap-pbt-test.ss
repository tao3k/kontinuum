;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Universal S-Tile-Lang Algebra & CLOS-MOP Multi-Dispatch Verification PBT
;;; (`t/yanxu/Kernel/s-tile-lang/mop-algebraic-ascend-gap-pbt-test.ss`).
;;;
;;; Verifies cross-backend Single-Dispatch POO + Multi-Dispatch CLOS-MOP across
;;; ALL 5 backends (Metal, CUDA, ROCm, Vulkan, Ascend 910B/910C), fail-closed
;;; `contract-and` + `around` safety monotonicity (Theorem 26), tile-op-lattice
;;; Ascend NPU dispatch profiles, and full-layer compounding speedups (Theorem 25).

(import :std/test
        (only-in :clan/poo/object .o .@ .call .cc)
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-mixins
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-clos-dispatch)

(export mop-algebraic-ascend-gap-pbt-test)

(def mop-algebraic-ascend-gap-pbt-test
  (test-suite "Universal S-Tile-Lang Algebra & CLOS-MOP Multi-Backend Dispatch"

    (test-case "1. Layout Transition Multi-Dispatch: GPU SIMT Swizzle vs NPU Involution & Cliffs"
      ;; GPU SIMT (Metal, CUDA, ROCm, Vulkan)
      (for-each
        (lambda (L)
          (let ((sw (.call STileLang. .plan-layout-transition
                           RowMajor2DStridedLayout. SwizzledSharedLayout. L)))
            (check (.@ sw admitted?) => #t)
            (check (.@ sw strategy) => 'xor-swizzle-zero-bank-conflict)
            (check (.@ sw extra-bytes) => 0)
            (check (> (.@ sw speedup-factor) 1.5) => #t)))
        (list MetalTileLowering. CudaTileLowering. RocmTileLowering. VulkanTileLowering.))
      ;; NPU Bulk-Pipe (Ascend): nZ <-> zN 0-byte involution, 2D->1D DMA, Sub-512B L2 RMW
      (let* ((nz->zn (.call STileLang. .plan-layout-transition
                            FractalNZLayout. FractalZNLayout. AscendPipeTileLowering.))
             (zn->nz (.call STileLang. .plan-layout-transition
                            FractalZNLayout. FractalNZLayout. AscendPipeTileLowering.))
             (dma1d  (.call STileLang. .plan-layout-transition
                            RowMajor2DStridedLayout. RowMajor1DLayout. AscendPipeTileLowering.))
             (l2512  (.call STileLang. .plan-layout-transition
                            Sub512BFixpipeLayout. L2Aligned512BLayout. AscendPipeTileLowering.)))
        (check (.@ nz->zn strategy) => 'zero-copy-nz-zn-transpose-alias)
        (check (.@ nz->zn extra-bytes) => 0)
        (check (.@ zn->nz strategy) => 'zero-copy-nz-zn-transpose-alias)
        (check (.@ dma1d strategy) => 'tile-halving-1d-contiguous-dma)
        (check (> (.@ dma1d speedup-factor) 3.5) => #t)
        (check (.@ l2512 strategy) => 'fixpipe-512b-line-align-or-l0c-pingpong)
        (check (> (.@ l2512 speedup-factor) 1.6) => #t)))

    (test-case "2. Algebraic Rewrite Multi-Dispatch Across All 5 Backends + contract-and Monotonicity"
      ;; Metal SIMT
      (let ((m-mla (.call STileLang. .rewrite-algebraic-op
                          MlaLatentAttentionOp. MetalTileLowering. MetalAppleSiliconPhysics.))
            (m-mlp (.call STileLang. .rewrite-algebraic-op
                          QuantizedFusedMlpOp. MetalTileLowering. MetalAppleSiliconPhysics.))
            (c-gdn (.call STileLang. .rewrite-algebraic-op
                          AssociativeRecurrentScanOp. CudaTileLowering. CudaHopperPhysics.))
            (r-epi (.call STileLang. .rewrite-algebraic-op
                          EpistemicSparseWaveOp. RocmTileLowering. RocmCdnaPhysics.)))
        (check (.@ m-mla rewrite-id) => 'mla-bilinear-weight-absorption+simt-swizzled-kv)
        (check (.@ m-mla hbm-traffic-reduction) => 8.0)
        (check (.@ m-mla zero-ulp-safe?) => #t)
        (check (.@ m-mlp rewrite-id) => 'rmsnorm-scale-absorption+register-bitplane-swiglu)
        (check (.@ c-gdn rewrite-id) => 'associative-chunked-wy-simt-tensor-mma)
        (check (.@ r-epi rewrite-id) => 'simt-swizzled+on-device-super32-wave-skip))
      ;; Ascend NPU Bulk-Pipe
      (let ((a-mla (.call STileLang. .rewrite-algebraic-op
                          MlaLatentAttentionOp. AscendPipeTileLowering. Ascend910CPhysics.))
            (a-gdn (.call STileLang. .rewrite-algebraic-op
                          AssociativeRecurrentScanOp. AscendPipeTileLowering. Ascend910CPhysics.))
            (a-mlp (.call STileLang. .rewrite-algebraic-op
                          QuantizedFusedMlpOp. AscendPipeTileLowering. Ascend910BPhysics.))
            (a-epi (.call STileLang. .rewrite-algebraic-op
                          EpistemicSparseWaveOp. AscendPipeTileLowering. Ascend910CPhysics.)))
        (check (.@ a-mla rewrite-id) => 'mla-bilinear-weight-absorption+staggered-nz-zn)
        (check (.@ a-mla execution-track) => 'ascend-bare-cce-super-wave)
        (check (.@ a-mla l1-nz-zn-reuse?) => #t)
        (check (.@ a-gdn rewrite-id) => 'associative-chunked-wy-aic-cube-mix)
        (check (>= (.@ a-gdn compute-acceleration) 4.0) => #t)
        (check (.@ a-mlp rewrite-id) => 'rmsnorm-scale-absorption+3stage-aiv0-aic-aiv1-ring)
        (check (.@ a-epi rewrite-id) => 'staggered-nz-zn+on-device-super32-wave-skip))
      ;; Fail-closed `contract-and` monotonicity (Theorem 26):
      ;; Non-16-aligned `d-model: 17` rejected on Ascend NPU, still legal on Metal SIMT!
      ;; Note: `(.o (:: @ Proto.) ...)` preserves prototype inheritance for CLOS-MOP!
      (let ((unaligned-op (.o (:: @ MlaLatentAttentionOp.) d-model: 17))
            (bad-skip-op  (.o (:: @ EpistemicSparseWaveOp.) epistemic-skip-ratio: 1.5)))
        (check (.call STileLang. .algebraic-admissible?
                      unaligned-op AscendPipeTileLowering. Ascend910CPhysics.) => #f)
        (check (.call STileLang. .algebraic-admissible?
                      unaligned-op MetalTileLowering. MetalAppleSiliconPhysics.) => #t)
        (check (.call STileLang. .algebraic-admissible?
                      bad-skip-op MetalTileLowering. MetalAppleSiliconPhysics.) => #f)
        (check-exception
          (.call STileLang. .rewrite-algebraic-op
                 unaligned-op AscendPipeTileLowering. Ascend910CPhysics.)
          true)))

    (test-case "3. Tile-Op Lattice CLOS-MOP Ascend NPU Profiles & Dual-Track Routing"
      (check (resolve-execution-track/cached
               AttentionSuperTileOp. AscendBackendTarget. Ascend910CProfile.)
             => 'ascend-bare-cce-super-wave)
      (check (resolve-execution-track/cached
               (.o (:: @ DenseFp16LinearOp.) bm: 16) AscendBackendTarget. Ascend910CProfile.)
             => 'ascend-bare-cce-super-wave)
      (check (resolve-execution-track/cached
               (.o (:: @ DenseFp16LinearOp.) bm: 64) AscendBackendTarget. Ascend910CProfile.)
             => 'vendor-blas-primitive)
      (check (resolve-tier-migration/cached ColdBitplaneTier. HotGpuTier. QuantQ4_0.)
             => 'emmu/stream-bitplane-unpack)
      (check (resolve-tier-migration/cached ColdBitplaneTier. HotGpuTier. QuantQ2Lm64.)
             => 'emmu/stream-bitplane-unpack))

    (test-case "4. Full-Layer Compounding Benchmarks Across Metal, CUDA & Ascend 910B/910C"
      (let* ((q2-mlp (.o (:: @ QuantizedFusedMlpOp.) quant-dtype: 'q2_lm64))
             (mla-layer (list MlaLatentAttentionOp. QuantizedFusedMlpOp.))
             (gdn-layer (list AssociativeRecurrentScanOp. QuantizedFusedMlpOp.))
             (epi-layer (list EpistemicSparseWaveOp. q2-mlp))
             (b-metal  (.call STileLang. .benchmark-layer mla-layer
                              backend: MetalTileLowering. physics: MetalAppleSiliconPhysics.))
             (b-cuda   (.call STileLang. .benchmark-layer mla-layer
                              backend: CudaTileLowering. physics: CudaHopperPhysics.))
             (b-910b   (.call STileLang. .benchmark-layer mla-layer
                              backend: AscendPipeTileLowering. physics: Ascend910BPhysics.))
             (b-910c-m (.call STileLang. .benchmark-layer mla-layer
                              backend: AscendPipeTileLowering. physics: Ascend910CPhysics.))
             (b-910c-g (.call STileLang. .benchmark-layer gdn-layer
                              backend: AscendPipeTileLowering. physics: Ascend910CPhysics.))
             (b-910c-e (.call STileLang. .benchmark-layer epi-layer
                              backend: AscendPipeTileLowering. physics: Ascend910CPhysics.)))
        (for-each
          (lambda (r)
            (check (.@ r admitted?) => #t)
            (check (< (.@ r kontinuum-total-us) (.@ r baseline-total-us)) => #t)
            (check (> (.@ r total-speedup) 3.5) => #t))
          (list b-metal b-cuda b-910b b-910c-m b-910c-g b-910c-e))
        ;; Ascend 910C compounds harder than SIMT because it also eliminates
        ;; TPipe launch floor + 512B L2 RMW + nZ==zN reload + Cube/Vec gap!
        (check (> (.@ b-910c-m total-speedup) (.@ b-metal total-speedup)) => #t)
        (check (> (.@ b-910c-g total-speedup) 5.5) => #t)
        (check (> (.@ b-910c-e total-speedup) 8.0) => #t)))))
