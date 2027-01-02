;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed POO types & scope contract for `Kernel.STileLang` (`kernel/s-tile-lang/types.ss`).

(import (only-in :clan/poo/object .cc .@ .call .has? object? force-object)
        (only-in :clan/poo/type define-type Type. Function. Record Object Symbol String Bool List)
        (only-in :clan/poo/number Integer)
        (only-in "./features/ascend/memory.ss"
                 NpuMemSpaceSymbol NpuLayoutSymbol NpuPipeSymbol NpuTileDescriptorType)
        (only-in "./pipe-gantt.ss" NpuPipeGanttReceiptContract)
        (only-in "./geometry.ss"
                 tile-layout? tile-layout-rows tile-layout-cols tile-layout-pad
                 tile-layout-elem-bytes tile-layout-stride
                 coop-copy-plan? coop-copy-plan-threads coop-copy-plan-rows coop-copy-plan-cols
                 coop-copy-plan-vec-elems coop-copy-plan-threads-per-row coop-copy-plan-rows-per-pass
                 coop-copy-plan-pass-offsets coop-copy-plan-active-threads
                 mma-warp-grid? mma-warp-grid-bm mma-warp-grid-bn mma-warp-grid-bk
                 mma-warp-grid-mma-m mma-warp-grid-mma-n mma-warp-grid-mma-k
                 mma-warp-grid-warps mma-warp-grid-streams mma-warp-grid-eff-warps
                 mma-warp-grid-warps-m mma-warp-grid-warps-n
                 mma-warp-grid-tiles-m mma-warp-grid-tiles-n mma-warp-grid-live-acc-count
                 register-stream-plan? register-stream-plan-batch-m register-stream-plan-rows-per-tg
                 register-stream-plan-warps register-stream-plan-tg-threads
                 register-stream-plan-static-sram-bytes register-stream-plan-quant-dtype
                 online-attention-plan? online-attention-plan-br online-attention-plan-bc
                 online-attention-plan-head-dim online-attention-plan-bk online-attention-plan-warps
                 online-attention-plan-rows-per-warp online-attention-plan-chunks-d
                 online-attention-plan-o-acc-regs
                 chunk-recurrent-plan? chunk-recurrent-plan-head-dim chunk-recurrent-plan-chunk-size
                 chunk-recurrent-plan-unroll-float4s chunk-recurrent-plan-warps
                 chunk-recurrent-plan-tg-threads chunk-recurrent-plan-state-regs-lane
                 chunk-recurrent-plan-static-sram-bytes))

(export TileLoweringType
        SimtTileLoweringType
        BulkPipeTileLoweringType
        TargetPhysicsContract
        NpuPhysicsContract
        STileLangFacadeContract
        TileLayoutType
        CoopCopyPlanType
        MmaWarpGridType
        RegisterStreamPlanType
        OnlineAttentionPlanType
        ChunkRecurrentPlanType
        NpuMemSpaceSymbol
        NpuLayoutSymbol
        NpuPipeSymbol
        NpuTileDescriptorType
        STileLangScopeType
        tile-lowering-backend-id-valid?
        tile-layout-coherent?
        coop-copy-plan-coherent?
        mma-warp-grid-coherent?
        register-stream-plan-coherent?
        online-attention-plan-coherent?
        chunk-recurrent-plan-coherent?)

;; Load-time immutable O(1) closed set of authorized TileLowering backend IDs.
(def +tile-lowering-backend-id-set+
  (let ((ht (make-hash-table)))
    (for-each (lambda (id) (hash-put! ht id #t))
              '("abstract" "metal" "cuda" "rocm" "ascend" "vulkan"))
    ht))

(def (tile-lowering-backend-id-valid? id) => :boolean
  (if (and (string? id) (hash-get +tile-lowering-backend-id-set+ id)) #t #f))

;; Zero-alloc O(1) fixnum conservation validators for all 6 tile geometry structs.
(def (tile-layout-coherent? x) => :boolean
  (if (and (tile-layout? x)
           (let ((rows (tile-layout-rows x))
                 (cols (tile-layout-cols x))
                 (pad  (tile-layout-pad x))
                 (eb   (tile-layout-elem-bytes x))
                 (strd (tile-layout-stride x)))
             (and (fx> rows 0) (fx> cols 0) (fx>= pad 0) (fx> eb 0)
                  (fx= strd (fx+ cols pad)))))
    #t #f))

(def (coop-copy-plan-coherent? x) => :boolean
  (if (and (coop-copy-plan? x)
           (let ((th   (coop-copy-plan-threads x))
                 (rows (coop-copy-plan-rows x))
                 (cols (coop-copy-plan-cols x))
                 (ve   (coop-copy-plan-vec-elems x))
                 (tpr  (coop-copy-plan-threads-per-row x))
                 (rpp  (coop-copy-plan-rows-per-pass x))
                 (act  (coop-copy-plan-active-threads x))
                 (offs (coop-copy-plan-pass-offsets x)))
             (and (fx> th 0) (fx> rows 0) (fx> cols 0) (fx> ve 0)
                  (fx> tpr 0) (fx> rpp 0)
                  (fx> act 0) (fx<= act th)
                  (fx= act (fx* rpp tpr))
                  (pair? offs))))
    #t #f))

(def (mma-warp-grid-coherent? x) => :boolean
  (if (and (mma-warp-grid? x)
           (let ((bm   (mma-warp-grid-bm x))
                 (bn   (mma-warp-grid-bn x))
                 (bk   (mma-warp-grid-bk x))
                 (mm   (mma-warp-grid-mma-m x))
                 (mn   (mma-warp-grid-mma-n x))
                 (mk   (mma-warp-grid-mma-k x))
                 (w    (mma-warp-grid-warps x))
                 (st   (mma-warp-grid-streams x))
                 (ew   (mma-warp-grid-eff-warps x))
                 (wm   (mma-warp-grid-warps-m x))
                 (wn   (mma-warp-grid-warps-n x))
                 (tm   (mma-warp-grid-tiles-m x))
                 (tn   (mma-warp-grid-tiles-n x))
                 (acc  (mma-warp-grid-live-acc-count x)))
             (and (fx> bm 0) (fx> bn 0) (fx> bk 0)
                  (fx> mm 0) (fx> mn 0) (fx> mk 0)
                  (fx> w 0) (or (fx= st 1) (fx= st 2))
                  (fx> ew 0) (fx= (fx* wm wn) ew)
                  (fx= (fx* wm (fx* tm mm)) bm)
                  (fx= (fx* wn (fx* tn mn)) bn)
                  (fx> acc 0))))
    #t #f))

(def (register-stream-plan-coherent? x) => :boolean
  (if (and (register-stream-plan? x)
           (let ((bm  (register-stream-plan-batch-m x))
                 (rtg (register-stream-plan-rows-per-tg x))
                 (w   (register-stream-plan-warps x))
                 (tgt (register-stream-plan-tg-threads x))
                 (srm (register-stream-plan-static-sram-bytes x))
                 (qdt (register-stream-plan-quant-dtype x)))
             (and (fx> bm 0) (fx> rtg 0)
                  (fx> w 0) (fx<= w 32)
                  (fx= tgt (fx* w 32))
                  (fx= srm 0)
                  (symbol? qdt) (fx> (string-length (symbol->string qdt)) 0))))
    #t #f))

(def (online-attention-plan-coherent? x) => :boolean
  (if (and (online-attention-plan? x)
           (let ((br   (online-attention-plan-br x))
                 (bc   (online-attention-plan-bc x))
                 (hd   (online-attention-plan-head-dim x))
                 (bk   (online-attention-plan-bk x))
                 (w    (online-attention-plan-warps x))
                 (rpw  (online-attention-plan-rows-per-warp x))
                 (cd   (online-attention-plan-chunks-d x))
                 (oreg (online-attention-plan-o-acc-regs x)))
             (and (fx> br 0) (fx> bc 0) (fx> hd 0) (fx> bk 0) (fx> w 0)
                  (fx= (fx* w rpw) br)
                  (fx= (fx* cd bk) hd)
                  (fx= oreg (fx* rpw (fx* 2 cd)))
                  (fx<= oreg 32))))
    #t #f))

(def (chunk-recurrent-plan-coherent? x) => :boolean
  (if (and (chunk-recurrent-plan? x)
           (let ((hd   (chunk-recurrent-plan-head-dim x))
                 (cs   (chunk-recurrent-plan-chunk-size x))
                 (uf4  (chunk-recurrent-plan-unroll-float4s x))
                 (w    (chunk-recurrent-plan-warps x))
                 (tgt  (chunk-recurrent-plan-tg-threads x))
                 (regs (chunk-recurrent-plan-state-regs-lane x))
                 (srm  (chunk-recurrent-plan-static-sram-bytes x)))
             (and (fx> hd 0) (fx> cs 0) (fx> uf4 0)
                  (fx> w 0) (fx<= w 32)
                  (fx= tgt (fx* w 32))
                  (fx= regs (fx* 4 uf4))
                  (fx<= regs 32) (fx<= regs hd)
                  (fx= srm 0))))
    #t #f))

;; Execution-model-isolated lowering contracts (Lean 4 Theorem 16d):
;;   - `SimtTileLoweringType`: requires power-of-2 `warp-size` & `warp-mask = warp-size - 1`.
;;   - `BulkPipeTileLoweringType`: requires `execution-model = 'npu-bulk-pipe`,
;;     `16x16x16` Cube fractal, 32B DMA / 512B fractal alignment, 5-pool SRAM, and
;;     ZERO SIMT `warp-size` leakage (`not warp-size`).
;;   - `TileLoweringType`: disjoint union of SIMT and Bulk-Pipe lowerings.
(define-type (SimtTileLoweringType @ Type.)
  .element?: (lambda (x)
               (if (and (object? x)
                        (.has? x backend-id)
                        (tile-lowering-backend-id-valid? (.@ x backend-id))
                        (or (not (.has? x execution-model))
                            (eq? (.@ x execution-model) 'simt-warp))
                        (.has? x warp-size)
                        (.has? x warp-mask)
                        (let ((ws (.@ x warp-size))
                              (wm (.@ x warp-mask)))
                          (and (fixnum? ws) (fx> ws 0)
                               (fx= (fxand ws (fx- ws 1)) 0)
                               (fixnum? wm) (fx= wm (fx- ws 1)))))
                 #t #f)))

(define-type (BulkPipeTileLoweringType @ Type.)
  .element?: (lambda (x)
               (if (and (object? x)
                        (.has? x backend-id)
                        (tile-lowering-backend-id-valid? (.@ x backend-id))
                        (.has? x execution-model)
                        (eq? (.@ x execution-model) 'npu-bulk-pipe)
                        (or (not (.has? x warp-size)) (not (.@ x warp-size)))
                        (.has? x cube-fractal-shape)
                        (equal? (.@ x cube-fractal-shape) '(16 16 16))
                        (.has? x dma-align-bytes)
                        (fixnum? (.@ x dma-align-bytes))
                        (fx>= (.@ x dma-align-bytes) 32)
                        (.has? x fractal-align-bytes)
                        (fixnum? (.@ x fractal-align-bytes))
                        (fx>= (.@ x fractal-align-bytes) 512)
                        (.has? x sram-pools-bytes)
                        (pair? (.@ x sram-pools-bytes)))
                 #t #f)))

(define-type (TileLoweringType @ Type.)
  .element?: (lambda (x)
               (if (or (.call SimtTileLoweringType .element? x)
                       (.call BulkPipeTileLoweringType .element? x))
                 #t #f)))

;; Universal Target Physics contract covering ALL 5 S-Tile-Lang backends.
(define-type (TargetPhysicsContract @ Type.)
  .element?: (lambda (x)
               (if (and (object? x)
                        (.has? x profile-id)    (symbol? (.@ x profile-id))
                        (.has? x device-class)  (symbol? (.@ x device-class))
                        (.has? x hbm-bw-gbps)   (real? (.@ x hbm-bw-gbps))   (> (.@ x hbm-bw-gbps) 0)
                        (.has? x matrix-tflops) (real? (.@ x matrix-tflops)) (> (.@ x matrix-tflops) 0)
                        (.has? x vec-tflops)    (real? (.@ x vec-tflops))    (> (.@ x vec-tflops) 0)
                        (.has? x sram-bytes)    (fixnum? (.@ x sram-bytes))  (fx> (.@ x sram-bytes) 0))
                 #t #f)))

;; Strong NPU Physics prototype contract (mirrors Lean 4 Theorem 16c `NpuPhysicsWellFormed`).
(define-type (NpuPhysicsContract @ Type.)
  .element?: (lambda (x)
               (if (and (object? x)
                        (.has? x profile-id)       (symbol? (.@ x profile-id))
                        (.has? x hbm-bw-gbps)      (real? (.@ x hbm-bw-gbps))   (> (.@ x hbm-bw-gbps) 0)
                        (.has? x l2-bw-gbps)       (real? (.@ x l2-bw-gbps))    (> (.@ x l2-bw-gbps) 0)
                        (.has? x l1-bw-gbps)       (real? (.@ x l1-bw-gbps))    (> (.@ x l1-bw-gbps) 0)
                        (.has? x ub-bw-gbps)       (real? (.@ x ub-bw-gbps))    (> (.@ x ub-bw-gbps) 0)
                        (.has? x cube-tflops)      (real? (.@ x cube-tflops))   (> (.@ x cube-tflops) 0)
                        (.has? x vec-tflops)       (real? (.@ x vec-tflops))    (> (.@ x vec-tflops) 0)
                        (.has? x aic-to-aiv-ratio) (fixnum? (.@ x aic-to-aiv-ratio)) (fx>= (.@ x aic-to-aiv-ratio) 1)
                        (.has? x sram-pools-bytes) (pair? (.@ x sram-pools-bytes)))
                 #t #f)))

;; Strong unified `STileLang.` facade contract.
(define-type STileLangFacadeContract
  (.cc (Record identity: [Symbol]
               backends: [(.cc (Record base:        [TileLoweringType]
                                       simt-base:   [SimtTileLoweringType]
                                       npu-base:    [BulkPipeTileLoweringType]
                                       metal:       [SimtTileLoweringType]
                                       cuda:        [SimtTileLoweringType]
                                       rocm:        [SimtTileLoweringType]
                                       ascend:      [SimtTileLoweringType]
                                       ascend-pipe: [BulkPipeTileLoweringType]
                                       vulkan:      [SimtTileLoweringType]))]
               physics:  [(.cc (Record base:        [TargetPhysicsContract]
                                       simt-base:   [TargetPhysicsContract]
                                       npu-base:    [NpuPhysicsContract]
                                       metal-apple: [TargetPhysicsContract]
                                       cuda-hopper: [TargetPhysicsContract]
                                       rocm-cdna:   [TargetPhysicsContract]
                                       vulkan:      [TargetPhysicsContract]
                                       ascend-910b: [NpuPhysicsContract]
                                       ascend-910c: [NpuPhysicsContract]
                                       tpu-v5e:     [NpuPhysicsContract]
                                       xdna2:       [NpuPhysicsContract]))]
               algebra:  [Object]
               schedules:[Object])
       identity: 's-tile-lang/facade))

(define-type (TileLayoutType @ Type.)
  .element?: tile-layout-coherent?)

(define-type (CoopCopyPlanType @ Type.)
  .element?: coop-copy-plan-coherent?)

(define-type (MmaWarpGridType @ Type.)
  .element?: mma-warp-grid-coherent?)

(define-type (RegisterStreamPlanType @ Type.)
  .element?: register-stream-plan-coherent?)

(define-type (OnlineAttentionPlanType @ Type.)
  .element?: online-attention-plan-coherent?)

(define-type (ChunkRecurrentPlanType @ Type.)
  .element?: chunk-recurrent-plan-coherent?)

;; Mirrors the converged POO `exports:` shape of `STileLang` in `interface.ss`.
(define-type STileLangScopeType
  (.cc (Record
         facade: [STileLangFacadeContract]
         targets:
         [(.cc (Record metal:  [Object]
                       cuda:   [Object]
                       rocm:   [Object]
                       vulkan: [Object]
                       ascend: [Object]))]
         prototypes:
         [(.cc (Record tile-lowering-base:        [TileLoweringType]
                       metal-tile-lowering:       [SimtTileLoweringType]
                       cuda-tile-lowering:        [SimtTileLoweringType]
                       rocm-tile-lowering:        [SimtTileLoweringType]
                       ascend-tile-lowering:      [SimtTileLoweringType]
                       ascend-pipe-tile-lowering: [BulkPipeTileLoweringType]
                       vulkan-tile-lowering:      [SimtTileLoweringType]
                       metal-apple-physics:       [TargetPhysicsContract]
                       cuda-hopper-physics:       [TargetPhysicsContract]
                       ascend-910b-physics:       [NpuPhysicsContract]))])
       identity: 's-tile-lang/scope
       sealed: #t))

(for-each force-object
          (list SimtTileLoweringType BulkPipeTileLoweringType TileLoweringType
                TargetPhysicsContract NpuPhysicsContract STileLangFacadeContract
                TileLayoutType CoopCopyPlanType MmaWarpGridType
                RegisterStreamPlanType OnlineAttentionPlanType ChunkRecurrentPlanType
                STileLangScopeType))
