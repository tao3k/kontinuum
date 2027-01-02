;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified POO Public Entry for `Kernel.STileLang` — Scheme / S-Expression Tile
;;; Language (`kernel/s-tile-lang/objects.ss`):
;;; Single import facade converging ALL abstract S-Tile-Lang capabilities
;;; (Scheme/S-expr portable IR macros, SIMT & NPU Bulk-Pipe lowerings, orthogonal
;;; POO NPU schedule mixins, 5-tier NPU memory algebra, multi-SKU physics,
;;; verified geometry, contracts, static CST/NPU audits, and CST event-DAG
;;; Gantt/Pareto certification) under `:tao3k/kontinuum/kernel/s-tile-lang/objects`
;;; and the extensible `STileLang.` POO prototype.

(import (only-in :clan/poo/object .def .o .@ .cc force-object)
        "receipt-base.ss"
        "target-backend-base.ss"
        (prefix-in "./features/metal/objects.ss" metal.)
        (prefix-in "./features/cuda/objects.ss" cuda.)
        (prefix-in "./features/rocm/objects.ss" rocm.)
        (prefix-in "./features/vulkan/objects.ss" vulkan.)
        (prefix-in "./features/ascend/objects.ss" ascend.)
        "./features/ascend/memory.ss"
        "lowering.ss"
        "syntax.ss"
        "amx-attn-primitives.ss"
        "geometry.ss"
        "contract.ss"
        "no-c-escape-contract.ss"
        "portable-simt-tiles.ss"
        "portable-moe-tc-tiles.ss"
        "portable-lmhead-gdn-tiles.ss"
        "portable-tc-fast-tiles.ss"
        "portable-emmu-hetero-tiles.ss"
        "portable-corouter-tiles.ss"
        "portable-oopp-paged-tiles.ss"
        "pipe-loop.ss"
        "target-physics.ss"
        "pipe-gantt.ss"
        "simt-firewall.ss"
        "./features/ascend/shadow-firewall.ss"
        "./features/metal/firewall.ss"
        "./features/cuda/firewall.ss"
        "./features/cuda/physics.ss"
        "pipe-session.ss"
        "sram-lifetime.ss"
        "tail-split.ss"
        "./features/ascend/pareto.ss"
        "algebra.ss"
        "dispatch-mop.ss"
        "dispatch-mop-ssm.ss"
        "superwave-ssm.ss"
        "superwave-mla-moe.ss"
        "wave-compiler.ss"
        "layer-wave-graph.ss"
        "types.ss"
        (only-in :tao3k/kontinuum/compiler/abi/c-ast tile-kernel-ast->c-tree)
        (only-in :tao3k/kontinuum/compiler/abi/c/tree c-tree->string)
        :tao3k/kontinuum/compiler/abi/c/npu-audit
        :tao3k/kontinuum/compiler/abi/c/audit)

(export
  STileLang.
  TargetBackendBase.
  target-backend-valid?
  MetalBackend.
  CudaBackend.
  RocmBackend.
  VulkanBackend.
  AscendBackend.
  all-target-backends
  resolve-target-backend
  (import: "receipt-base.ss")
  (import: "./features/ascend/memory.ss")
  (import: "lowering.ss")
  (import: "syntax.ss")
  (import: "amx-attn-primitives.ss")
  (import: "geometry.ss")
  (import: "contract.ss")
  (import: "no-c-escape-contract.ss")
  (import: "portable-simt-tiles.ss")
  (import: "portable-moe-tc-tiles.ss")
  (import: "portable-lmhead-gdn-tiles.ss")
  (import: "portable-tc-fast-tiles.ss")
  (import: "portable-emmu-hetero-tiles.ss")
  (import: "portable-corouter-tiles.ss")
  (import: "portable-oopp-paged-tiles.ss")
  (import: "pipe-loop.ss")
  (import: "target-physics.ss")
  (import: "pipe-gantt.ss")
  (import: "simt-firewall.ss")
  (import: "./features/ascend/shadow-firewall.ss")
  (import: "./features/metal/firewall.ss")
  (import: "./features/cuda/firewall.ss")
  derive-cuda-physics-from-hw-caps
  (import: "pipe-session.ss")
  (import: "sram-lifetime.ss")
  (import: "tail-split.ss")
  (import: "./features/ascend/pareto.ss")
  (import: "algebra.ss")
  (import: "dispatch-mop.ss")
  (import: "dispatch-mop-ssm.ss")
  (import: "superwave-ssm.ss")
  (import: "superwave-mla-moe.ss")
  (import: "wave-compiler.ss")
  (import: "layer-wave-graph.ss")
  (import: "types.ss")
  (import: :tao3k/kontinuum/compiler/abi/c/npu-audit)
  (struct-out c-tree-resource-report)
  tile-kernel-ast->c-tree
  c-tree->string
  c-tree-validate!
  c-tree-audit-0ulp-clean?
  c-tree-audit-0ulp-report
  analyze-c-tree-resources)

(def MetalBackend.  metal.MetalBackend.)
(def CudaBackend.   cuda.CudaBackend.)
(def RocmBackend.   rocm.RocmBackend.)
(def VulkanBackend. vulkan.VulkanBackend.)
(def AscendBackend. ascend.AscendBackend.)

(def (all-target-backends)
  (list MetalBackend. CudaBackend. RocmBackend. VulkanBackend. AscendBackend.))

(def (resolve-target-backend backend-id)
  (let ((s (cond ((string? backend-id) backend-id)
                 ((symbol? backend-id) (symbol->string backend-id))
                 (else (error "resolve-target-backend: backend-id must be string or symbol" backend-id)))))
    (cond
      ((string=? s "metal")  MetalBackend.)
      ((string=? s "cuda")   CudaBackend.)
      ((string=? s "rocm")   RocmBackend.)
      ((string=? s "vulkan") VulkanBackend.)
      ((or (string=? s "ascend") (string=? s "ascend-pipe")
           (string=? s "ascend-910b") (string=? s "ascend-910c"))
       AscendBackend.)
      (else (error "resolve-target-backend: unsupported hardware backend" backend-id)))))

;; Convergent `:clan/poo`-style prototype facade: ONE extensible object exposing
;; symmetric 5-backend targets, multi-SKU physics, NPU memory algebra, ping-pong K-loops,
;; CST lowering, static audits, and CST event-DAG Gantt simulation.
(.def (STileLang. self)
  identity: 's-tile-lang
  targets:  (.o base:   TargetBackendBase.
                metal:  MetalBackend.
                cuda:   CudaBackend.
                rocm:   RocmBackend.
                vulkan: VulkanBackend.
                ascend: AscendBackend.)
  backends: (.o base:        TileLoweringBase.
                simt-base:   SimtTileLoweringBase.
                npu-base:    BulkPipeTileLoweringBase.
                metal:       MetalTileLowering.
                cuda:        CudaTileLowering.
                rocm:        RocmTileLowering.
                ascend:      AscendTileLowering.
                ascend-pipe: AscendPipeTileLowering.
                vulkan:      VulkanTileLowering.)
  physics:  (.o base:        TargetPhysicsBase.
                simt-base:   SimtPhysicsBase.
                npu-base:    NpuPhysicsBase.
                metal-apple: MetalAppleSiliconPhysics.
                cuda-hopper: CudaHopperPhysics.
                rocm-cdna:   RocmCdnaPhysics.
                vulkan:      VulkanSubgroupPhysics.
                ascend-910b: Ascend910BPhysics.
                ascend-910c: Ascend910CPhysics.
                tpu-v5e:     TpuV5ePhysics.
                xdna2:       Xdna2Physics.)
  algebra:  (.o layouts: (.o base:           TileLayoutBase.
                             row-major-1d:   RowMajor1DLayout.
                             row-major-2d:   RowMajor2DStridedLayout.
                             swizzled-smem:  SwizzledSharedLayout.
                             fractal-nz:     FractalNZLayout.
                             fractal-zn:     FractalZNLayout.
                             fractal-zz:     FractalZZLayout.
                             sub512-fixpipe: Sub512BFixpipeLayout.
                             l2-aligned-512: L2Aligned512BLayout.)
                ops:     (.o base:           AlgebraicOpBase.
                             bilinear-attn:  BilinearAttentionOp.
                             mla-attn:       MlaLatentAttentionOp.
                             chunked-wy-gdn: AssociativeRecurrentScanOp.
                             quant-mlp:      QuantizedFusedMlpOp.
                             epistemic-wave: EpistemicSparseWaveOp.)
                formats: (.o base:           TileWeightFormatBase.
                             q4-0-packed:    Q4_0PackedWeightFormat.
                             q4-0-raw:       Q4_0RawWeightFormat.
                             bf16-native:    Bf16NativeWeightFormat.)
                regimes: (.o base:           TileBatchRegimeBase.
                             small-m8:       BatchSmallM8Regime.
                             medium-m16:     BatchMediumM16Regime.
                             prefill:        BatchPrefillRegime.)
                attn-topologies: (.o base:      TileAttnTopologyBase.
                                     bidir-sw:  BidirSwAttnTopology.
                                     bidir-full: BidirFullAttnTopology.)
                attn-regimes:    (.o base:      TileAttnRegimeBase.
                                     scalar:    AttnScalarRegime.
                                     amx:       AttnAmxSingleRegime.
                                     amx-sk2:   AttnAmxSplit2Regime.
                                     amx-sk4:   AttnAmxSplit4Regime.)
                lmhead-modes:    (.o base:          TileLmHeadModeBase.
                                     full-cbn:      LmHeadFullCbnMode.
                                     frspec-q4gpu:  LmHeadFrSpecQ4GpuMode.
                                     frspec-blk:    LmHeadFrSpecBlkMode.
                                     frspec-scalar: LmHeadFrSpecScalarMode.)
                recurrent-modes: (.o base:          TileRecurrentModeBase.
                                     gdn-decode:    GdnDecodeSingleStepMode.
                                     gdn-chunk-wy:  GdnPrefillChunkWyMode.
                                     mamba2-ssd:    Mamba2SsdChunkMode.)
                norm-rope-modes: (.o base:          TileNormRopeModeBase.
                                     unfused:       NormRopeUnfusedMode.
                                     fused-2way:    NormRopeFused2WayMode.
                                     fused-3way:    NormRopeSplitQgFused3WayMode.)
                moe-route-modes: (.o base:          TileMoeRouteModeBase.
                                     decode-tp:     MoeDecodeTokenParallelMode.
                                     prefill-amx:   MoePrefillGroupedAmxMode.))
  schedules:(.o base:        NpuScheduleBase.
                db1:         SingleBuffer1Mixin.
                db2:         DoubleBuffer2Mixin.
                fused:       FusedCoreTopologyMixin.
                dual-core:   DualCoreDisaggTopologyMixin.
                tri-core:    TriCoreRingTopologyMixin.
                fp16:        Fp16PrologueMixin.
                q4-0:        Q4_0PrologueMixin.
                q2-lm64:     Q2Lm64PrologueMixin.
                no-epi:      NoEpilogueMixin.
                silu:        SiluEpilogueMixin.
                exp:         ExpEpilogueMixin.
                exp2-poly:    Exp2PolyEpilogueMixin.
                silu-vrec-nr: SiluVrecNrEpilogueMixin.)
  .compose-schedule:        compose-npu-schedule
  .resolve:           resolve-tile-lowering
  .resolve-npu:       resolve-npu-tile-lowering
  .resolve-physics:          resolve-npu-physics
  .resolve-target-physics:   resolve-target-physics
  .all-backends:             all-tile-lowerings
  .all-physics:              all-npu-physics-profiles
  .all-target-physics:       all-target-physics-profiles
  .tile-desc:         make-checked-npu-tile-desc
  .dma-pipe:          npu-pipe-for-route
  .emit-kloop:              emit-npu-pingpong-kloop-stmts
  .emit-kloop-kernel:       emit-npu-pingpong-gemm-kernel-ast
  .emit-3stage-ring:        emit-npu-3stage-quant-ring-stmts
  .emit-3stage-ring-kernel: emit-npu-3stage-quant-ring-kernel-ast
  .emit-chunked-vec:        emit-chunked-vec-op-stmts
  .emit-softmax-exp2-poly:  emit-softmax-exp2-poly-stmts
  .emit-silu-vrec-nr:       emit-silu-vrec-nr-stmts
  .emit-vnchwconv-pingpong: emit-vnchwconv-pingpong-stmts
  .emit-staggered-ub-decls: emit-staggered-ub-decls
  .extract-cst-metrics:     extract-c-tree-cst-metrics
  .benchmark-cst-fused:     benchmark-cst-fused-vs-unfused
  .lower-cst:               tile-kernel-ast->c-tree
  .render-cst:        c-tree->string
  .validate-cst!:     c-tree-validate!
  .audit-0ulp?:       c-tree-audit-0ulp-clean?
  .audit-npu-pipe?:   c-tree-audit-npu-pipe-deadlock-free?
  .audit-npu-hygiene?: c-tree-audit-npu-hygiene-clean?
  .audit-sram-pools:  c-tree-audit-sram-pools
  .fractal-nz-offset: npu-fractal-nz-offset
  .fractal-zn-offset: npu-fractal-zn-offset
  .fractal-nz-zn-invariant?: npu-fractal-nz-zn-transpose-invariant?
  .evaluate-abba-gate: evaluate-npu-abba-gate
  .resolve-knowledge-ledger: resolve-npu-knowledge-ledger
  .admit-npu-shadow-candidate: admit-npu-shadow-candidate
  .resolve-metal-knowledge-ledger: resolve-metal-knowledge-ledger
  .metal-knowledge-ledger-blocked?: metal-knowledge-ledger-blocked?
  .metal-splitk-wks-admissible?: metal-splitk-wks-admissible?
  .certify-metal-cst:        certify-metal-kernel-cst
  .certify-metal-kernel:     certify-metal-kernel-ast
  .resolve-cuda-knowledge-ledger: resolve-cuda-knowledge-ledger
  .cuda-knowledge-ledger-blocked?: cuda-knowledge-ledger-blocked?
  .cuda-tensorcore-mma-admissible?: cuda-tensorcore-mma-admissible?
  .cuda-adaptive-prefill-crossover: cuda-adaptive-prefill-crossover
  .cuda-select-adaptive-prefill-path: cuda-select-adaptive-prefill-path-by-hw
  .cuda-select-multisess-q80-tile: cuda-select-multisess-q80-tile
  .cuda-select-moe-down-grouping: cuda-select-moe-down-grouping
  .cuda-multisess-spec-shannon-admit?: cuda-multisess-spec-shannon-admit?
  .derive-cuda-physics-from-hw-caps: derive-cuda-physics-from-hw-caps
  .certify-cuda-cst:         certify-cuda-kernel-cst
  .certify-cuda-kernel:      certify-cuda-kernel-ast
  .assert-cuda-cst-for-nvrtc!: assert-cuda-cst-admitted-for-nvrtc!
  .make-simt-kernel-contract: make-simt-kernel-contract-spec
  .certify-simt-cst-catalog: certify-simt-cst-catalog
  .assert-simt-cst-catalog-admitted!: assert-simt-cst-catalog-admitted!
  .certify-simt-cst:
    (lambda (backend-id tree . kw-args)
      (let* ((b  (resolve-target-backend backend-id))
             (fn (.@ b certify-cst)))
        (unless (procedure? fn)
          (error "STileLang.certify-simt-cst: backend has no CST firewall" backend-id))
        (apply fn tree kw-args)))
  .certify-simt-kernel:
    (lambda (backend-id ast . kw-args)
      (let* ((b  (resolve-target-backend backend-id))
             (fn (.@ b certify-ast)))
        (unless (procedure? fn)
          (error "STileLang.certify-simt-kernel: backend has no AST firewall" backend-id))
        (apply fn ast kw-args)))
  .emit-amx-diag-rescale:    emit-simt-amx-diag-rescale-stmts
  .emit-rope-freq-init:      emit-simt-rope-freq-table-init-stmts
  .emit-amx-warp-epilogue:   emit-simt-amx-warp-private-store-stmts
  .stagger-ub-offset:        npu-stagger-ub-offset
  .allocate-staggered-ub:    allocate-staggered-ub-layout
  .make-l1-nz-zn-alias:      make-l1-nz-zn-alias
  .uflag-safe?:              npu-uflag-safe?
  .l2-512b-aligned?:         npu-l2-fixpipe-line-aligned?
  .synthesize-pipe-session:  synthesize-pipe-session
  .plan-sram-lifetimes:      plan-sram-lifetimes
  .emit-sram-lifetime-decls: emit-sram-lifetime-decls
  .plan-dim-tail-split:      plan-dim-tail-split
  .plan-gemm-tail-split:     plan-gemm-tail-split
  .emit-tail-split-gemm:     emit-tail-split-gemm-kernel-ast
  .algebraic-admissible?:    algebraic-rewrite-admissible?
  .plan-layout-transition:   resolve-layout-transition/cached
  .rewrite-algebraic-op:     resolve-algebraic-rewrite/cached
  .plan-linear:              resolve-linear-dispatch-plan/cached
  .plan-glu:                 resolve-glu-dispatch-plan/cached
  .plan-attn:                resolve-attn-dispatch-plan/cached
  .plan-lmhead:              resolve-lmhead-dispatch-plan/cached
  .plan-recurrent:           resolve-recurrent-dispatch-plan/cached
  .plan-norm-rope:           resolve-norm-rope-dispatch-plan/cached
  .plan-moe-route:           resolve-moe-route-dispatch-plan/cached
  .emit-fused-norm-rope:     emit-fused-splitqg-norm-rope-ast
  .emit-gdn-chunk-wy:        emit-npu-gdn-chunk-wy-superwave-ast
  .benchmark-gdn-chunk-wy:   benchmark-cst-gdn-chunk-wy-vs-unfused
  .emit-mla-absorbed-score:  emit-mla-absorbed-score-ast
  .emit-moe-router-topk:     emit-moe-router-topk-0ulp-ast
  .emit-mla-absorbed-npu:    emit-npu-mla-absorbed-superwave-ast
  .benchmark-mla-absorbed:   benchmark-cst-mla-absorbed-vs-unfused
  .emit-moe-grouped-npu:     emit-npu-moe-grouped-cube-superwave-ast
  .benchmark-moe-grouped:    benchmark-cst-moe-grouped-vs-unfused
  .compile-super-wave-layer: compile-super-wave-layer
  .benchmark-layer:          benchmark-layer-vs-baseline
  .synthesize-superwave:     synthesize-certified-superwave
  .promote-superwave:        promote-certified-superwave-via-firewall
  .compare-superwave-skus:   compare-superwave-across-skus
  .compile-persistent-layer: compile-persistent-layer-superwave
  layers:                    (.o base:             LayerWaveBlueprintBase.
                                 hybrid-gdn-moe:   HybridGdnMoeLayerWave.
                                 deepseek-mla-moe: DeepSeekMlaMoeLayerWave.
                                 dense-gqa-swiglu: DenseGqaSwiGluLayerWave.)
  .audit-npu-cst:
    (lambda (tree (db 2) (budgets +c-npu-910b-sram-pools-bytes+))
      (analyze-c-tree-resources tree
        sram-pools-bytes: budgets
        double-buffer: db
        require-audit-0ulp?: #t
        require-npu-pipe-audit?: #t))
  .extract-cst-dag:    extract-c-tree-npu-event-dag
  .simulate-gantt:     simulate-npu-5pipe-gantt
  .simulate-cst-gantt: simulate-c-tree-npu-5pipe-gantt
  .analyze-bottleneck: analyze-cst-npu-bottleneck
  .auto-tune-npu:      auto-tune-npu-tile-schedule
  .certify-npu-cst:    certify-npu-cst
  .certify-npu-kernel:
    (lambda (ast (physics Ascend910BPhysics.) (db 2) (qdt 'fp16))
      (certify-npu-kernel-ast ast physics: physics double-buffer: db quant-dtype: qdt)))

(force-object STileLang.)
