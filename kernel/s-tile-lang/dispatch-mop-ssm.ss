;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Universal 5-Backend S-Tile-Lang CLOS-MOP Dispatch for Hybrid-SSM/GDN
;;; Chunked-WY, Fused QK-RMSNorm+RoPE+SplitQG, and Sparse MoE Routing
;;; (`kernel/s-tile-lang/dispatch-mop-ssm.ss`).
;;;
;;; Extends `dispatch-mop.ss` cleanly while keeping every module strictly
;;; <= 800 LOC, `KERNEL_IMPORTS_HIGHER = 0`, ZERO C/FFI, ZERO `eval`, ZERO `Any`.
;;; Mechanically certified by `dev/proofs/lean/STileLang/SsmAndFusionDispatchMopSoundness.lean`.

(import (only-in :clan/poo/object .def .@ force-object)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defgeneric .defmethod)
        (only-in :tao3k/kontinuum/std/protocols/objects
                 clos-gen-cache-create
                 clos-gen-cache-call-fast!)
        "./lowering.ss"
        "./dispatch-mop.ss")

(export
  ;; 1. Hybrid-SSM / GDN Recurrent Scan Modes & Dispatch
  TileRecurrentModeBase.
  GdnDecodeSingleStepMode.
  GdnPrefillChunkWyMode.
  Mamba2SsdChunkMode.
  resolve-tile-recurrent-mode
  stile-recurrent-chunk-size
  stile-recurrent-num-chunks
  (struct-out tile-recurrent-dispatch-plan)
  resolve-recurrent-dispatch-planner
  resolve-recurrent-dispatch-planner$clos-generic
  plan-recurrent-dispatch
  resolve-recurrent-dispatch-plan/cached
  ;; 2. Fused QK-RMSNorm + RoPE + Split-QG Modes & Dispatch
  TileNormRopeModeBase.
  NormRopeUnfusedMode.
  NormRopeFused2WayMode.
  NormRopeSplitQgFused3WayMode.
  resolve-tile-norm-rope-mode
  stile-norm-rope-hbm-bytes
  (struct-out tile-norm-rope-dispatch-plan)
  resolve-norm-rope-dispatch-planner
  resolve-norm-rope-dispatch-planner$clos-generic
  plan-norm-rope-dispatch
  resolve-norm-rope-dispatch-plan/cached
  ;; 3. Sparse MoE Router + Grouped Dispatch Modes & Dispatch
  TileMoeRouteModeBase.
  MoeDecodeTokenParallelMode.
  MoePrefillGroupedAmxMode.
  resolve-tile-moe-route-mode
  (struct-out tile-moe-route-dispatch-plan)
  resolve-moe-route-dispatch-planner
  resolve-moe-route-dispatch-planner$clos-generic
  plan-moe-route-dispatch
  resolve-moe-route-dispatch-plan/cached)

(declare (block) (standard-bindings) (extended-bindings))

(def (%cdiv-ssm (a : :fixnum) (b : :fixnum)) => :fixnum
  (fxquotient (fx+ a (fx- b 1)) b))

;; ===========================================================================
;; 1. Hybrid-SSM / GDN Chunked-WY Recurrent Scan CLOS-MOP Dispatch
;; ===========================================================================

(.def (TileRecurrentModeBase. self [])
  mode-id:       'generic-recurrent
  chunked?:      #f
  uses-cube-wy?: #f)

(.def (GdnDecodeSingleStepMode. self [TileRecurrentModeBase.])
  mode-id:       'gdn-decode-single
  chunked?:      #f
  uses-cube-wy?: #f)

(.def (GdnPrefillChunkWyMode. self [TileRecurrentModeBase.])
  mode-id:       'gdn-prefill-chunk-wy
  chunked?:      #t
  uses-cube-wy?: #t)

(.def (Mamba2SsdChunkMode. self [TileRecurrentModeBase.])
  mode-id:       'mamba2-ssd-chunk
  chunked?:      #t
  uses-cube-wy?: #t)

(def (resolve-tile-recurrent-mode (seq-len : :fixnum) (mamba2? : :boolean))
  (cond
    (mamba2?          Mamba2SsdChunkMode.)
    ((fx> seq-len 8)  GdnPrefillChunkWyMode.)
    (else             GdnDecodeSingleStepMode.)))

;; Pure Lean-bound Chunked-WY / SSD chunk size law (`recurrent_chunk_size_fractal_safe`):
;; Always positive and a multiple of 16 (matching DaVinci 16x16x16 Cube fractals
;; and SIMT warp-coalesced tile dimensions).
(def (stile-recurrent-chunk-size backend (seq-len : :fixnum) (mamba2? : :boolean)) => :fixnum
  (let ((npu? (eq? (.@ backend execution-model) 'npu-bulk-pipe)))
    (cond
      ((fx>= seq-len 64) 64)
      ((fx>= seq-len 32) 32)
      ((or npu? mamba2?) 16)
      (else              16))))

(def (stile-recurrent-num-chunks (seq-len : :fixnum) (chunk-size : :fixnum)) => :fixnum
  (%cdiv-ssm (fxmax 1 seq-len) (fxmax 1 chunk-size)))

(defstruct tile-recurrent-dispatch-plan
  ((backend-sym    : :symbol)
   (mode-sym       : :symbol)
   (regime-sym     : :symbol)
   (strategy       : :symbol)
   (kernel-sym     : :symbol)
   (core-topology  : :symbol)
   (chunk-size     : :fixnum)
   (num-chunks     : :fixnum)
   (grid-x         : :fixnum)
   (grid-y         : :fixnum)
   (threads-tg     : :fixnum)
   (uses-cube-wy?  : :boolean)
   (zero-ulp-safe? : :boolean))
  transparent: #t final: #t)

(.defgeneric resolve-recurrent-dispatch-planner (backend mode regime))

(without-observation
  (lambda ()
    ;; SIMT GDN Decode Single-Step (1 warp per head, register-resident state)
    (.defmethod (resolve-recurrent-dispatch-planner (backend (prototype SimtTileLoweringBase.))
                                                    (mode    (prototype GdnDecodeSingleStepMode.))
                                                    (regime  (prototype TileBatchRegimeBase.)))
      (let ((bsym (.@ backend backend-sym)) (ws (.@ backend warp-size))
            (msym (.@ mode mode-id)) (rsym (.@ regime regime-id)))
        (lambda (batch seq-len n-heads _head-dim)
          (let ((b (fxmax 1 batch)) (s (fxmax 1 seq-len)) (nh (fxmax 1 n-heads)))
            (make-tile-recurrent-dispatch-plan
              bsym msym rsym 'simt-gdn-decode-step 'mg_gdn_decode_step
              'simt-single-tg 1 s nh b ws #f #t)))))

    ;; SIMT GDN Prefill Chunked-WY Associative Scan
    (.defmethod (resolve-recurrent-dispatch-planner (backend (prototype SimtTileLoweringBase.))
                                                    (mode    (prototype GdnPrefillChunkWyMode.))
                                                    (regime  (prototype TileBatchRegimeBase.)))
      (let ((bsym (.@ backend backend-sym))
            (msym (.@ mode mode-id)) (rsym (.@ regime regime-id)))
        (lambda (batch seq-len n-heads _head-dim)
          (let* ((b  (fxmax 1 batch))
                 (s  (fxmax 1 seq-len))
                 (nh (fxmax 1 n-heads))
                 (cs (stile-recurrent-chunk-size backend s #f))
                 (nc (stile-recurrent-num-chunks s cs)))
            (make-tile-recurrent-dispatch-plan
              bsym msym rsym 'simt-gdn-chunk-wy 'mg_gdn_prefill_chunk_wy
              'simt-single-tg cs nc nh (fx* b nc) 128 #t #t)))))

    ;; SIMT Mamba-2 Chunked SSD
    (.defmethod (resolve-recurrent-dispatch-planner (backend (prototype SimtTileLoweringBase.))
                                                    (mode    (prototype Mamba2SsdChunkMode.))
                                                    (regime  (prototype TileBatchRegimeBase.)))
      (let ((bsym (.@ backend backend-sym))
            (msym (.@ mode mode-id)) (rsym (.@ regime regime-id)))
        (lambda (batch seq-len n-heads _head-dim)
          (let* ((b  (fxmax 1 batch))
                 (s  (fxmax 1 seq-len))
                 (nh (fxmax 1 n-heads))
                 (cs (stile-recurrent-chunk-size backend s #t))
                 (nc (stile-recurrent-num-chunks s cs)))
            (make-tile-recurrent-dispatch-plan
              bsym msym rsym 'simt-mamba2-ssd-chunk 'mg_mamba2_ssd_chunk
              'simt-single-tg cs nc nh (fx* b nc) 128 #t #t)))))

    ;; Bulk-Pipe NPU (Ascend 910B/910C) GDN Decode Single-Step (AIV 256B Vector)
    (.defmethod (resolve-recurrent-dispatch-planner (backend (prototype BulkPipeTileLoweringBase.))
                                                    (mode    (prototype GdnDecodeSingleStepMode.))
                                                    (regime  (prototype TileBatchRegimeBase.)))
      (let ((bsym (.@ backend backend-sym))
            (msym (.@ mode mode-id)) (rsym (.@ regime regime-id)))
        (lambda (batch seq-len n-heads _head-dim)
          (let* ((b  (fxmax 1 batch))
                 (s  (fxmax 1 seq-len))
                 (nh (fxmax 1 n-heads)))
            (make-tile-recurrent-dispatch-plan
              bsym msym rsym 'npu-aiv-gdn-decode-step 'kont_ascend_gdn_aiv_decode_step
              'aiv-only 16 (stile-recurrent-num-chunks s 16) nh (%cdiv-ssm b 16) 1 #f #t)))))

    ;; Bulk-Pipe NPU (Ascend 910B/910C) GDN Prefill Chunked-WY (1 AIC : 2 AIV Cube-MIX)
    (.defmethod (resolve-recurrent-dispatch-planner (backend (prototype BulkPipeTileLoweringBase.))
                                                    (mode    (prototype GdnPrefillChunkWyMode.))
                                                    (regime  (prototype TileBatchRegimeBase.)))
      (let ((bsym (.@ backend backend-sym))
            (msym (.@ mode mode-id)) (rsym (.@ regime regime-id)))
        (lambda (batch seq-len n-heads _head-dim)
          (let* ((b  (fxmax 1 batch))
                 (s  (fxmax 1 seq-len))
                 (nh (fxmax 1 n-heads))
                 (cs (stile-recurrent-chunk-size backend s #f))
                 (nc (stile-recurrent-num-chunks s cs)))
            (make-tile-recurrent-dispatch-plan
              bsym msym rsym 'npu-cube-mix-gdn-chunk-wy 'kont_ascend_gdn_aic_aiv_chunk_wy
              'tri-core-1aic-2aiv cs nc nh (fx* b nc) 1 #t #t)))))

    ;; Bulk-Pipe NPU (Ascend 910B/910C) Mamba-2 SSD (1 AIC : 2 AIV Cube-MIX)
    (.defmethod (resolve-recurrent-dispatch-planner (backend (prototype BulkPipeTileLoweringBase.))
                                                    (mode    (prototype Mamba2SsdChunkMode.))
                                                    (regime  (prototype TileBatchRegimeBase.)))
      (let ((bsym (.@ backend backend-sym))
            (msym (.@ mode mode-id)) (rsym (.@ regime regime-id)))
        (lambda (batch seq-len n-heads _head-dim)
          (let* ((b  (fxmax 1 batch))
                 (s  (fxmax 1 seq-len))
                 (nh (fxmax 1 n-heads))
                 (cs (stile-recurrent-chunk-size backend s #t))
                 (nc (stile-recurrent-num-chunks s cs)))
            (make-tile-recurrent-dispatch-plan
              bsym msym rsym 'npu-cube-mix-mamba2-ssd 'kont_ascend_mamba2_aic_aiv_ssd
              'tri-core-1aic-2aiv cs nc nh (fx* b nc) 1 #t #t)))))))

(def +recurrent-dispatch-cache+
  (clos-gen-cache-create
    'resolve-recurrent-dispatch-planner
    (lambda (_gf _gen)
      (lambda (backend mode regime)
        (resolve-recurrent-dispatch-planner backend mode regime)))))

(def (plan-recurrent-dispatch backend mode regime batch seq-len n-heads head-dim)
  => tile-recurrent-dispatch-plan
  (:- ((resolve-recurrent-dispatch-planner backend mode regime) batch seq-len n-heads head-dim)
      tile-recurrent-dispatch-plan))

(def (resolve-recurrent-dispatch-plan/cached backend mode regime batch seq-len n-heads head-dim)
  => tile-recurrent-dispatch-plan
  (:- ((clos-gen-cache-call-fast! +recurrent-dispatch-cache+ backend mode regime)
       batch seq-len n-heads head-dim)
      tile-recurrent-dispatch-plan))

;; ===========================================================================
;; 2. Fused QK-RMSNorm + RoPE + Split-QG Prologue CLOS-MOP Dispatch
;; ===========================================================================

(.def (TileNormRopeModeBase. self [])
  mode-id:      'norm-rope-unfused
  fused-stages: 1
  hbm-passes:   6)

(.def (NormRopeUnfusedMode. self [TileNormRopeModeBase.])
  mode-id:      'norm-rope-unfused
  fused-stages: 1
  hbm-passes:   6)

(.def (NormRopeFused2WayMode. self [TileNormRopeModeBase.])
  mode-id:      'norm-rope-fused-2way
  fused-stages: 2
  hbm-passes:   4)

(.def (NormRopeSplitQgFused3WayMode. self [TileNormRopeModeBase.])
  mode-id:      'norm-rope-splitqg-fused-3way
  fused-stages: 3
  hbm-passes:   2)

(def (resolve-tile-norm-rope-mode (has-gate? : :boolean) (fuse-norm-rope? : :boolean))
  (cond
    ((and has-gate? fuse-norm-rope?) NormRopeSplitQgFused3WayMode.)
    (fuse-norm-rope?                 NormRopeFused2WayMode.)
    (else                            NormRopeUnfusedMode.)))

;; Pure Lean-bound HBM traffic law (`fused_3way_strictly_dominates_hbm`):
;;   unfused (SplitQG + QKNorm + RoPE)   = 6 * B * H * D * elem_bytes
;;   fused-2way (SplitQG + QKNormRoPE)   = 4 * B * H * D * elem_bytes
;;   fused-3way (SplitQG+QKNorm+RoPE)    = 2 * B * H * D * elem_bytes
(def (stile-norm-rope-hbm-bytes mode (batch : :fixnum) (n-heads : :fixnum)
                                (head-dim : :fixnum) (elem-bytes : :fixnum := 4))
  => :fixnum
  (fx* (.@ mode hbm-passes)
       (fx* (fxmax 1 batch)
            (fx* (fxmax 1 n-heads)
                 (fx* (fxmax 1 head-dim) (fxmax 1 elem-bytes))))))

(defstruct tile-norm-rope-dispatch-plan
  ((backend-sym    : :symbol)
   (mode-sym       : :symbol)
   (strategy       : :symbol)
   (kernel-sym     : :symbol)
   (fused-stages   : :fixnum)
   (hbm-bytes      : :fixnum)
   (grid-x         : :fixnum)
   (grid-y         : :fixnum)
   (threads-tg     : :fixnum)
   (zero-ulp-safe? : :boolean))
  transparent: #t final: #t)

(.defgeneric resolve-norm-rope-dispatch-planner (backend mode))

(without-observation
  (lambda ()
    ;; SIMT 3-Way Fused Split-QG + QK-RMSNorm + RoPE (1 HBM read, 1 HBM write)
    (.defmethod (resolve-norm-rope-dispatch-planner (backend (prototype SimtTileLoweringBase.))
                                                    (mode    (prototype NormRopeSplitQgFused3WayMode.)))
      (let ((bsym (.@ backend backend-sym)) (ws (.@ backend warp-size)))
        (lambda (batch n-heads head-dim elem-bytes)
          (let* ((b  (fxmax 1 batch))
                 (nh (fxmax 1 n-heads))
                 (hd (fxmax 1 head-dim))
                 (tg (fxmax ws (fxmin 256 (fxquotient (fx+ hd 1) 2)))))
            (make-tile-norm-rope-dispatch-plan
              bsym (.@ mode mode-id) 'simt-fused-3way 'kont_stile_fused_splitqg_norm_rope
              3 (stile-norm-rope-hbm-bytes mode b nh hd elem-bytes) nh b tg #t)))))

    ;; SIMT 2-Way Fused QK-RMSNorm + RoPE
    (.defmethod (resolve-norm-rope-dispatch-planner (backend (prototype SimtTileLoweringBase.))
                                                    (mode    (prototype NormRopeFused2WayMode.)))
      (let ((bsym (.@ backend backend-sym)) (ws (.@ backend warp-size)))
        (lambda (batch n-heads head-dim elem-bytes)
          (let* ((b  (fxmax 1 batch))
                 (nh (fxmax 1 n-heads))
                 (hd (fxmax 1 head-dim))
                 (tg (fxmax ws (fxmin 256 (fxquotient (fx+ hd 1) 2)))))
            (make-tile-norm-rope-dispatch-plan
              bsym (.@ mode mode-id) 'simt-fused-2way 'kont_stile_fused_norm_rope
              2 (stile-norm-rope-hbm-bytes mode b nh hd elem-bytes) nh b tg #t)))))

    ;; SIMT Unfused Baseline
    (.defmethod (resolve-norm-rope-dispatch-planner (backend (prototype SimtTileLoweringBase.))
                                                    (mode    (prototype TileNormRopeModeBase.)))
      (let ((bsym (.@ backend backend-sym)) (ws (.@ backend warp-size)))
        (lambda (batch n-heads head-dim elem-bytes)
          (let ((b (fxmax 1 batch)) (nh (fxmax 1 n-heads)) (hd (fxmax 1 head-dim)))
            (make-tile-norm-rope-dispatch-plan
              bsym (.@ mode mode-id) 'simt-unfused-norm-rope 'kont_stile_unfused_norm_rope
              1 (stile-norm-rope-hbm-bytes mode b nh hd elem-bytes) nh b ws #t)))))

    ;; Bulk-Pipe NPU (Ascend AIV 256B SIMD) 3-Way Fused Split-QG + QK-RMSNorm + RoPE
    (.defmethod (resolve-norm-rope-dispatch-planner (backend (prototype BulkPipeTileLoweringBase.))
                                                    (mode    (prototype NormRopeSplitQgFused3WayMode.)))
      (let ((bsym (.@ backend backend-sym)))
        (lambda (batch n-heads head-dim elem-bytes)
          (let ((b (fxmax 1 batch)) (nh (fxmax 1 n-heads)) (hd (fxmax 1 head-dim)))
            (make-tile-norm-rope-dispatch-plan
              bsym (.@ mode mode-id) 'npu-aiv-fused-3way 'kont_ascend_aiv_fused_splitqg_norm_rope
              3 (stile-norm-rope-hbm-bytes mode b nh hd elem-bytes) nh b 1 #t)))))

    ;; Bulk-Pipe NPU (Ascend AIV 256B SIMD) 2-Way / Unfused
    (.defmethod (resolve-norm-rope-dispatch-planner (backend (prototype BulkPipeTileLoweringBase.))
                                                    (mode    (prototype TileNormRopeModeBase.)))
      (let ((bsym (.@ backend backend-sym)))
        (lambda (batch n-heads head-dim elem-bytes)
          (let* ((b  (fxmax 1 batch))
                 (nh (fxmax 1 n-heads))
                 (hd (fxmax 1 head-dim))
                 (st (.@ mode fused-stages)))
            (make-tile-norm-rope-dispatch-plan
              bsym (.@ mode mode-id)
              (if (fx= st 2) 'npu-aiv-fused-2way 'npu-aiv-unfused)
              (if (fx= st 2) 'kont_ascend_aiv_fused_norm_rope 'kont_ascend_aiv_unfused_norm_rope)
              st (stile-norm-rope-hbm-bytes mode b nh hd elem-bytes) nh b 1 #t)))))))

(def +norm-rope-dispatch-cache+
  (clos-gen-cache-create
    'resolve-norm-rope-dispatch-planner
    (lambda (_gf _gen)
      (lambda (backend mode _tag)
        (resolve-norm-rope-dispatch-planner backend mode)))))

(def (plan-norm-rope-dispatch backend mode batch n-heads head-dim (elem-bytes : :fixnum := 4))
  => tile-norm-rope-dispatch-plan
  (:- ((resolve-norm-rope-dispatch-planner backend mode) batch n-heads head-dim elem-bytes)
      tile-norm-rope-dispatch-plan))

(def (resolve-norm-rope-dispatch-plan/cached backend mode batch n-heads head-dim (elem-bytes : :fixnum := 4))
  => tile-norm-rope-dispatch-plan
  (:- ((clos-gen-cache-call-fast! +norm-rope-dispatch-cache+ backend mode 'norm-rope)
       batch n-heads head-dim elem-bytes)
      tile-norm-rope-dispatch-plan))

;; ===========================================================================
;; 3. Sparse MoE Router + Grouped Execution CLOS-MOP Dispatch
;; ===========================================================================

(.def (TileMoeRouteModeBase. self [])
  mode-id:        'moe-decode-token-parallel
  grouped-gemm?:  #f)

(.def (MoeDecodeTokenParallelMode. self [TileMoeRouteModeBase.])
  mode-id:        'moe-decode-token-parallel
  grouped-gemm?:  #f)

(.def (MoePrefillGroupedAmxMode. self [TileMoeRouteModeBase.])
  mode-id:        'moe-prefill-grouped-amx
  grouped-gemm?:  #t)

(def (resolve-tile-moe-route-mode (batch : :fixnum) (n-experts : :fixnum))
  (if (and (fx> batch 8) (fx> n-experts 1))
    MoePrefillGroupedAmxMode.
    MoeDecodeTokenParallelMode.))

(defstruct tile-moe-route-dispatch-plan
  ((backend-sym       : :symbol)
   (mode-sym          : :symbol)
   (strategy          : :symbol)
   (router-kernel-sym : :symbol)
   (expert-kernel-sym : :symbol)
   (reduce-kernel-sym : :symbol)
   (tile-m            : :fixnum)
   (tile-n            : :fixnum)
   (router-gx         : :fixnum)
   (expert-gx         : :fixnum)
   (expert-gy         : :fixnum)
   (threads-tg        : :fixnum)
   (zero-ulp-safe?    : :boolean))
  transparent: #t final: #t)

(.defgeneric resolve-moe-route-dispatch-planner (backend mode))

(without-observation
  (lambda ()
    ;; SIMT Decode Token-Parallel Sparse MoE
    (.defmethod (resolve-moe-route-dispatch-planner (backend (prototype SimtTileLoweringBase.))
                                                    (mode    (prototype MoeDecodeTokenParallelMode.)))
      (let ((bsym (.@ backend backend-sym)) (ws (.@ backend warp-size)))
        (lambda (batch n-experts top-k out-dim)
          (let ((b (fxmax 1 batch)) (k (fxmax 1 top-k)) (n (fxmax 1 out-dim)))
            (make-tile-moe-route-dispatch-plan
              bsym (.@ mode mode-id) 'simt-moe-decode-token-parallel
              'kont_stile_moe_router_topk_0ulp
              'kont_stile_moe_ind_gemv_q4
              'kont_stile_moe_canonical_reduce_0ulp
              1 16 b (%cdiv-ssm n 16) (fx* b k) (fxmax ws 128) #t)))))

    ;; SIMT Prefill Grouped AMX / TensorCore MoE (`8x16` tiles)
    (.defmethod (resolve-moe-route-dispatch-planner (backend (prototype SimtTileLoweringBase.))
                                                    (mode    (prototype MoePrefillGroupedAmxMode.)))
      (let ((bsym (.@ backend backend-sym)))
        (lambda (batch n-experts top-k out-dim)
          (let ((b (fxmax 1 batch)) (e (fxmax 1 n-experts)) (k (fxmax 1 top-k)) (n (fxmax 1 out-dim)))
            (make-tile-moe-route-dispatch-plan
              bsym (.@ mode mode-id) 'simt-moe-prefill-grouped-amx
              'kont_stile_moe_router_topk_0ulp
              'kont_stile_moe_grouped_amx_8x16
              'kont_stile_moe_canonical_reduce_0ulp
              8 16 b (%cdiv-ssm n 16) (fxmax e (%cdiv-ssm (fx* b k) 8)) 128 #t)))))

    ;; Bulk-Pipe NPU (Ascend 910B/910C) Decode Sparse MoE (AIV Top-K + 16x16 Cube)
    (.defmethod (resolve-moe-route-dispatch-planner (backend (prototype BulkPipeTileLoweringBase.))
                                                    (mode    (prototype MoeDecodeTokenParallelMode.)))
      (let ((bsym (.@ backend backend-sym)))
        (lambda (batch n-experts top-k out-dim)
          (let ((b (fxmax 1 batch)) (k (fxmax 1 top-k)) (n (fxmax 1 out-dim)))
            (make-tile-moe-route-dispatch-plan
              bsym (.@ mode mode-id) 'npu-moe-decode-aiv-aic
              'kont_ascend_aiv_moe_router_topk_0ulp
              'kont_ascend_aic_moe_cube_16x16
              'kont_ascend_aiv_moe_canonical_reduce_0ulp
              16 16 b (%cdiv-ssm n 16) (fx* b k) 1 #t)))))

    ;; Bulk-Pipe NPU (Ascend 910B/910C) Prefill Grouped Cube MoE (`16x16` fractals)
    (.defmethod (resolve-moe-route-dispatch-planner (backend (prototype BulkPipeTileLoweringBase.))
                                                    (mode    (prototype MoePrefillGroupedAmxMode.)))
      (let ((bsym (.@ backend backend-sym)))
        (lambda (batch n-experts top-k out-dim)
          (let ((b (fxmax 1 batch)) (e (fxmax 1 n-experts)) (k (fxmax 1 top-k)) (n (fxmax 1 out-dim)))
            (make-tile-moe-route-dispatch-plan
              bsym (.@ mode mode-id) 'npu-moe-prefill-grouped-cube
              'kont_ascend_aiv_moe_router_topk_0ulp
              'kont_ascend_aic_moe_grouped_cube_16x16
              'kont_ascend_aiv_moe_canonical_reduce_0ulp
              16 16 b (%cdiv-ssm n 16) (fxmax e (%cdiv-ssm (fx* b k) 16)) 1 #t)))))))

(def +moe-route-dispatch-cache+
  (clos-gen-cache-create
    'resolve-moe-route-dispatch-planner
    (lambda (_gf _gen)
      (lambda (backend mode _tag)
        (resolve-moe-route-dispatch-planner backend mode)))))

(def (plan-moe-route-dispatch backend mode batch n-experts top-k out-dim)
  => tile-moe-route-dispatch-plan
  (:- ((resolve-moe-route-dispatch-planner backend mode) batch n-experts top-k out-dim)
      tile-moe-route-dispatch-plan))

(def (resolve-moe-route-dispatch-plan/cached backend mode batch n-experts top-k out-dim)
  => tile-moe-route-dispatch-plan
  (:- ((clos-gen-cache-call-fast! +moe-route-dispatch-cache+ backend mode 'moe-route)
       batch n-experts top-k out-dim)
      tile-moe-route-dispatch-plan))

(for-each force-object
          (list TileRecurrentModeBase. GdnDecodeSingleStepMode.
                GdnPrefillChunkWyMode. Mamba2SsdChunkMode.
                TileNormRopeModeBase. NormRopeUnfusedMode.
                NormRopeFused2WayMode. NormRopeSplitQgFused3WayMode.
                TileMoeRouteModeBase. MoeDecodeTokenParallelMode.
                MoePrefillGroupedAmxMode.))
