;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Universal Multi-Backend S-Tile-Lang CLOS-MOP Linear Projection Dispatch
;;; (`kernel/s-tile-lang/dispatch-mop.ss`).
;;;
;;; Replaces hand-coded runtime `cond` ladders with open CLOS-MOP multi-dispatch
;;; over `(TileLoweringBase. x TileWeightFormatBase. x TileBatchRegimeBase.)`
;;; spanning all 5 backends (Metal 3, CUDA, ROCm, Vulkan, and Ascend NPU).
;;;
;;; Strictly `KERNEL_IMPORTS_HIGHER = 0`, ZERO C/FFI, ZERO `eval`, ZERO `Any`.

(import :std/sync/atomic
        (only-in :clan/poo/object .def .o .@ object?)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defgeneric .defmethod)
        (only-in :tao3k/kontinuum/std/protocols/objects
                 clos-gen-cache-create
                 clos-gen-cache-call-fast!)
        "./lowering.ss"
        "./dispatch-mop-core.ss")

(export
  (except-out (import: "./dispatch-mop-core.ss")
              %cdiv
              %make-memoized-3arg-planner)
  ;; Attention Topology & Split-Regime Prototypes
  TileAttnTopologyBase.
  BidirSwAttnTopology.
  BidirFullAttnTopology.
  TileAttnRegimeBase.
  AttnScalarRegime.
  AttnAmxSingleRegime.
  AttnAmxSplit2Regime.
  AttnAmxSplit4Regime.
  resolve-tile-attn-regime
  ;; LM-Head / FR-Spec / Top-K Mode Prototypes
  TileLmHeadModeBase.
  LmHeadFullCbnMode.
  LmHeadFrSpecQ4GpuMode.
  LmHeadFrSpecBlkMode.
  LmHeadFrSpecScalarMode.
  resolve-tile-lmhead-mode
  ;; Typed Dispatch Plan Records & Pure Split-K Geometry Laws
  (struct-out tile-attn-dispatch-plan)
  (struct-out tile-lmhead-dispatch-plan)
  stile-topk-splitk-count
  ;; Open Multi-Dispatch CLOS-MOP Generics + Generation-Checked Fast Caches
  resolve-attn-dispatch-planner
  resolve-attn-dispatch-planner$clos-generic
  plan-attn-dispatch
  resolve-attn-dispatch-plan/cached
  resolve-lmhead-dispatch-planner
  resolve-lmhead-dispatch-planner$clos-generic
  plan-lmhead-dispatch
  resolve-lmhead-dispatch-plan/cached)

(declare (block) (standard-bindings) (extended-bindings))

;; ---------------------------------------------------------------------------
;; 6. Multi-Backend CLOS-MOP Bidirectional Attention Dispatch
;;    (`Backend x TileAttnTopologyBase. x TileAttnRegimeBase.`)
;; ---------------------------------------------------------------------------

(.def (TileAttnTopologyBase. self [])
  topology-id:     'generic-attn
  sliding-window?: #f)

(.def (BidirSwAttnTopology. self [TileAttnTopologyBase.])
  topology-id:     'bidir-sliding-window
  sliding-window?: #t)

(.def (BidirFullAttnTopology. self [TileAttnTopologyBase.])
  topology-id:     'bidir-full-legacy
  sliding-window?: #f)

(.def (TileAttnRegimeBase. self [])
  regime-id: 'attn-generic
  splits:    1)

(.def (AttnScalarRegime. self [TileAttnRegimeBase.])
  regime-id: 'attn-scalar
  splits:    1)

(.def (AttnAmxSingleRegime. self [TileAttnRegimeBase.])
  regime-id: 'attn-amx-single
  splits:    1)

(.def (AttnAmxSplit2Regime. self [TileAttnRegimeBase.])
  regime-id: 'attn-amx-split2
  splits:    2)

(.def (AttnAmxSplit4Regime. self [TileAttnRegimeBase.])
  regime-id: 'attn-amx-split4
  splits:    4)

(def (resolve-tile-attn-regime (amx-ok? : :boolean) (has-sk? : :boolean) (reg : :fixnum))
  (cond
    ((and has-sk? (fx>= reg 2)) AttnAmxSplit4Regime.)
    ((and has-sk? (fx= reg 1))  AttnAmxSplit2Regime.)
    (amx-ok?                    AttnAmxSingleRegime.)
    (else                       AttnScalarRegime.)))

(defstruct tile-attn-dispatch-plan
  ((backend-sym    : :symbol)
   (topology-sym   : :symbol)
   (regime-sym     : :symbol)
   (strategy       : :symbol)
   (kernel-sym     : :symbol)
   (reduce-sym     : :symbol)
   (splits         : :fixnum)
   (gx             : :fixnum)
   (gy             : :fixnum)
   (threads-tg     : :fixnum)
   (red-gx         : :fixnum)
   (red-gy         : :fixnum)
   (red-threads-tg : :fixnum)
   (zero-ulp-safe? : :boolean))
  transparent: #t final: #t)

(.defgeneric resolve-attn-dispatch-planner (backend topo regime))

(def (%simt-attn-sk-plan (bsym : :symbol) (tsym : :symbol) (rsym : :symbol)
                         (nsp : :fixnum) (n-q : :fixnum) (n-kv : :fixnum) (bd : :fixnum))
  => tile-attn-dispatch-plan
  (let ((ntot (fx* (fxquotient n-q n-kv) bd)))
    (make-tile-attn-dispatch-plan
      bsym tsym rsym 'bidir-sw-amx-splitk 'mg_dflash_bidir_sw_amx_sk 'mg_dflash_bidir_sw_sk_red
      nsp (fx* n-kv nsp) (%cdiv ntot 8) 256 n-kv ntot 128 #t)))

(without-observation
  (lambda ()
    ;; Legacy full bidirectional attention (no sliding-window multi-tap)
    (.defmethod (resolve-attn-dispatch-planner (backend (prototype SimtTileLoweringBase.))
                                               (topo    (prototype BidirFullAttnTopology.))
                                               (regime  (prototype TileAttnRegimeBase.)))
      (let ((bsym (.@ backend backend-sym))
            (tsym (.@ topo topology-id))
            (rsym (.@ regime regime-id)))
        (lambda (n-q n-kv bd)
          (make-tile-attn-dispatch-plan
            bsym tsym rsym 'bidir-legacy 'mg_dflash_bidir_attn 'none
            1 n-q bd 256 0 0 0 #t))))

    ;; SIMT scalar sliding-window bidirectional attention fallback
    (.defmethod (resolve-attn-dispatch-planner (backend (prototype SimtTileLoweringBase.))
                                               (topo    (prototype BidirSwAttnTopology.))
                                               (regime  (prototype AttnScalarRegime.)))
      (let ((bsym (.@ backend backend-sym))
            (tsym (.@ topo topology-id))
            (rsym (.@ regime regime-id)))
        (lambda (n-q n-kv bd)
          (make-tile-attn-dispatch-plan
            bsym tsym rsym 'bidir-sw-scalar 'mg_dflash_bidir_sw_attn 'none
            1 (%cdiv n-q 4) bd 128 0 0 0 #t))))

    ;; SIMT AMX single-split sliding-window bidirectional attention
    (.defmethod (resolve-attn-dispatch-planner (backend (prototype SimtTileLoweringBase.))
                                               (topo    (prototype BidirSwAttnTopology.))
                                               (regime  (prototype AttnAmxSingleRegime.)))
      (let ((bsym (.@ backend backend-sym))
            (tsym (.@ topo topology-id))
            (rsym (.@ regime regime-id)))
        (lambda (n-q n-kv bd)
          (let ((ntot (fx* (fxquotient n-q n-kv) bd)))
            (make-tile-attn-dispatch-plan
              bsym tsym rsym 'bidir-sw-amx 'mg_dflash_bidir_sw_amx 'none
              1 n-kv (%cdiv ntot 8) 256 0 0 0 #t)))))

    ;; SIMT AMX Split-K (2 splits) sliding-window bidirectional attention
    (.defmethod (resolve-attn-dispatch-planner (backend (prototype SimtTileLoweringBase.))
                                               (topo    (prototype BidirSwAttnTopology.))
                                               (regime  (prototype AttnAmxSplit2Regime.)))
      (let ((bsym (.@ backend backend-sym))
            (tsym (.@ topo topology-id))
            (rsym (.@ regime regime-id)))
        (lambda (n-q n-kv bd)
          (%simt-attn-sk-plan bsym tsym rsym 2 n-q n-kv bd))))

    ;; SIMT AMX Split-K (4 splits) sliding-window bidirectional attention
    (.defmethod (resolve-attn-dispatch-planner (backend (prototype SimtTileLoweringBase.))
                                               (topo    (prototype BidirSwAttnTopology.))
                                               (regime  (prototype AttnAmxSplit4Regime.)))
      (let ((bsym (.@ backend backend-sym))
            (tsym (.@ topo topology-id))
            (rsym (.@ regime regime-id)))
        (lambda (n-q n-kv bd)
          (%simt-attn-sk-plan bsym tsym rsym 4 n-q n-kv bd))))

    ;; Bulk-Pipe NPU (Ascend DaVinci 910B/910C): 1 AIC : 2 AIV disaggregated sliding-window attention
    (.defmethod (resolve-attn-dispatch-planner (backend (prototype BulkPipeTileLoweringBase.))
                                               (topo    (prototype TileAttnTopologyBase.))
                                               (regime  (prototype TileAttnRegimeBase.)))
      (let ((bsym (.@ backend backend-sym))
            (tsym (.@ topo topology-id))
            (rsym (.@ regime regime-id)))
        (lambda (n-q n-kv bd)
          (let* ((kv-safe (if (fx> n-kv 0) n-kv n-q))
                 (ntot    (fx* (fxquotient n-q kv-safe) bd)))
            (make-tile-attn-dispatch-plan
              bsym tsym rsym 'npu-aic-aiv-bidir-sw 'kont_ascend_bidir_sw_cube_vec 'none
              1 kv-safe (%cdiv ntot 16) 1 0 0 0 #t)))))))

(def +attn-dispatch-cache+
  (clos-gen-cache-create
    'resolve-attn-dispatch-planner
    (lambda (_gf _gen)
      (%make-memoized-3arg-planner resolve-attn-dispatch-planner))))

(def (plan-attn-dispatch backend topo regime n-q n-kv bd) => tile-attn-dispatch-plan
  (:- ((resolve-attn-dispatch-planner backend topo regime) n-q n-kv bd)
      tile-attn-dispatch-plan))

(def (resolve-attn-dispatch-plan/cached backend topo regime n-q n-kv bd) => tile-attn-dispatch-plan
  (:- ((clos-gen-cache-call-fast! +attn-dispatch-cache+ backend topo regime) n-q n-kv bd)
      tile-attn-dispatch-plan))

;; ---------------------------------------------------------------------------
;; 7. Universal Multi-Backend LM-Head / FR-Spec / Split-K Top-K CLOS-MOP Dispatch
;;    (`Backend x TileLmHeadModeBase. x TileBatchRegimeBase.`)
;; ---------------------------------------------------------------------------

(.def (TileLmHeadModeBase. self [])
  mode-id:          'generic-lmhead
  full-vocab?:      #f
  fused-topk?:      #f
  softcap-in-topk?: #f)

(.def (LmHeadFullCbnMode. self [TileLmHeadModeBase.])
  mode-id:          'full-vocab-cbn
  full-vocab?:      #t
  fused-topk?:      #t
  softcap-in-topk?: #f)

(.def (LmHeadFrSpecQ4GpuMode. self [TileLmHeadModeBase.])
  mode-id:          'frspec-q4gpu
  full-vocab?:      #f
  fused-topk?:      #f
  softcap-in-topk?: #t)

(.def (LmHeadFrSpecBlkMode. self [TileLmHeadModeBase.])
  mode-id:          'frspec-blk
  full-vocab?:      #f
  fused-topk?:      #f
  softcap-in-topk?: #f)

(.def (LmHeadFrSpecScalarMode. self [TileLmHeadModeBase.])
  mode-id:          'frspec-scalar
  full-vocab?:      #f
  fused-topk?:      #f
  softcap-in-topk?: #f)

(def (resolve-tile-lmhead-mode (cbn-ok? : :boolean) (q4gpu-ok? : :boolean) (blk-ok? : :boolean))
  (cond
    (cbn-ok?   LmHeadFullCbnMode.)
    (q4gpu-ok? LmHeadFrSpecQ4GpuMode.)
    (blk-ok?   LmHeadFrSpecBlkMode.)
    (else      LmHeadFrSpecScalarMode.)))

;; Pure Lean-bound adaptive Split-K Top-K chunk count (`topk_splitk_count_bounds_and_coverage`):
;; `S = clamp(cdiv(max(1, K_fr), 2048), 1, 32)`.
(def (stile-topk-splitk-count (k-fr : :fixnum)) => :fixnum
  (fxmax 1 (fxmin 32 (fxquotient (fx+ (fxmax 1 k-fr) 2047) 2048))))

(defstruct tile-lmhead-dispatch-plan
  ((backend-sym      : :symbol)
   (mode-sym         : :symbol)
   (regime-sym       : :symbol)
   (strategy         : :symbol)
   (proj-kernel-sym  : :symbol)
   (topk-strategy    : :symbol)
   (red-kernel-sym   : :symbol)
   (merge-kernel-sym : :symbol)
   (bn               : :fixnum)
   (proj-gx          : :fixnum)
   (proj-gy          : :fixnum)
   (proj-threads-tg  : :fixnum)
   (topk-splits      : :fixnum)
   (red-gx           : :fixnum)
   (red-gy           : :fixnum)
   (red-threads-tg   : :fixnum)
   (mg-gx            : :fixnum)
   (mg-gy            : :fixnum)
   (mg-threads-tg    : :fixnum)
   (softcap-in-topk? : :boolean)
   (zero-ulp-safe?   : :boolean))
  transparent: #t final: #t)

(.defgeneric resolve-lmhead-dispatch-planner (backend mode regime))

(def (%simt-frspec-lmhead-plan (bsym : :symbol) (msym : :symbol) (rsym : :symbol)
                               (strat : :symbol) (psym : :symbol)
                               (bn : :fixnum) (pgx : :fixnum) (pgy : :fixnum) (ptg : :fixnum)
                               (softcap? : :boolean) (k-fr : :fixnum) (bd : :fixnum) (sk-ready? : :boolean))
  => tile-lmhead-dispatch-plan
  (let ((n-sk (stile-topk-splitk-count k-fr)))
    (if (and sk-ready? (fx> n-sk 1))
      (make-tile-lmhead-dispatch-plan
        bsym msym rsym strat psym 'topk-splitk 'mg_dflash_topk_splitk 'mg_dflash_topk_merge
        bn pgx pgy ptg n-sk n-sk bd 256 bd 1 32 softcap? #t)
      (make-tile-lmhead-dispatch-plan
        bsym msym rsym strat psym 'topk-single 'mg_dflash_topk 'none
        bn pgx pgy ptg 1 bd 1 256 0 0 0 softcap? #t))))

(without-observation
  (lambda ()
    ;; SIMT Full-Vocab Fused CBN: small batch (`bd <= 8`) uses 128 threads/tg (`cbn-m8`)
    (.defmethod (resolve-lmhead-dispatch-planner (backend (prototype SimtTileLoweringBase.))
                                                 (mode    (prototype LmHeadFullCbnMode.))
                                                 (regime  (prototype BatchSmallM8Regime.)))
      (let ((bsym (.@ backend backend-sym)) (msym (.@ mode mode-id)) (rsym (.@ regime regime-id)))
        (lambda (_vocab cbn-n-blks bd _sk-ready?)
          (make-tile-lmhead-dispatch-plan
            bsym msym rsym 'cbn-m8 'mg_dflash_lm_cbn_m8 'cbn-reduce 'mg_dflash_lm_cbn_reduce 'none
            1 cbn-n-blks 1 128 1 bd 1 256 0 0 0 #f #t))))

    ;; SIMT Full-Vocab Fused CBN: medium/prefill batch (`bd > 8`) uses 256 threads/tg (`cbn-m16`)
    (.defmethod (resolve-lmhead-dispatch-planner (backend (prototype SimtTileLoweringBase.))
                                                 (mode    (prototype LmHeadFullCbnMode.))
                                                 (regime  (prototype TileBatchRegimeBase.)))
      (let ((bsym (.@ backend backend-sym)) (msym (.@ mode mode-id)) (rsym (.@ regime regime-id)))
        (lambda (_vocab cbn-n-blks bd _sk-ready?)
          (make-tile-lmhead-dispatch-plan
            bsym msym rsym 'cbn-m16 'mg_dflash_lm_cbn_m16 'cbn-reduce 'mg_dflash_lm_cbn_reduce 'none
            1 cbn-n-blks 1 256 1 bd 1 256 0 0 0 #f #t))))

    ;; SIMT FR-Spec Q4GPU Packed (`bd <= 8` -> `m8`)
    (.defmethod (resolve-lmhead-dispatch-planner (backend (prototype SimtTileLoweringBase.))
                                                 (mode    (prototype LmHeadFrSpecQ4GpuMode.))
                                                 (regime  (prototype BatchSmallM8Regime.)))
      (let ((bsym (.@ backend backend-sym)) (msym (.@ mode mode-id)) (rsym (.@ regime regime-id)))
        (lambda (k-fr _cbn bd sk-ready?)
          (%simt-frspec-lmhead-plan bsym msym rsym 'frspec-q4gpu-m8 'mg_qmm_q4gpu_m8
                                    64 (%cdiv k-fr 64) 1 256 #t k-fr bd sk-ready?))))

    ;; SIMT FR-Spec Q4GPU Packed (`bd > 8` -> `m16`)
    (.defmethod (resolve-lmhead-dispatch-planner (backend (prototype SimtTileLoweringBase.))
                                                 (mode    (prototype LmHeadFrSpecQ4GpuMode.))
                                                 (regime  (prototype TileBatchRegimeBase.)))
      (let ((bsym (.@ backend backend-sym)) (msym (.@ mode mode-id)) (rsym (.@ regime regime-id)))
        (lambda (k-fr _cbn bd sk-ready?)
          (%simt-frspec-lmhead-plan bsym msym rsym 'frspec-q4gpu-m16 'mg_qmm_q4gpu_m16
                                    64 (%cdiv k-fr 64) 1 256 #t k-fr bd sk-ready?))))

    ;; SIMT FR-Spec Block-Batched (`BN = 8`)
    (.defmethod (resolve-lmhead-dispatch-planner (backend (prototype SimtTileLoweringBase.))
                                                 (mode    (prototype LmHeadFrSpecBlkMode.))
                                                 (regime  (prototype TileBatchRegimeBase.)))
      (let ((bsym (.@ backend backend-sym)) (msym (.@ mode mode-id)) (rsym (.@ regime regime-id)))
        (lambda (k-fr _cbn bd sk-ready?)
          (%simt-frspec-lmhead-plan bsym msym rsym 'frspec-blk 'mg_dflash_frspec_blk
                                    8 (%cdiv k-fr 8) 1 256 #f k-fr bd sk-ready?))))

    ;; SIMT FR-Spec Scalar Fallback (`BN = 4`)
    (.defmethod (resolve-lmhead-dispatch-planner (backend (prototype SimtTileLoweringBase.))
                                                 (mode    (prototype LmHeadFrSpecScalarMode.))
                                                 (regime  (prototype TileBatchRegimeBase.)))
      (let ((bsym (.@ backend backend-sym)) (msym (.@ mode mode-id)) (rsym (.@ regime regime-id)))
        (lambda (k-fr _cbn bd sk-ready?)
          (%simt-frspec-lmhead-plan bsym msym rsym 'frspec-scalar 'mg_dflash_frspec
                                    4 (%cdiv k-fr 4) bd 128 #f k-fr bd sk-ready?))))

    ;; Bulk-Pipe NPU (Ascend DaVinci 910B/910C): 1 AIC : 2 AIV Full-Vocab CBN LM-Head
    (.defmethod (resolve-lmhead-dispatch-planner (backend (prototype BulkPipeTileLoweringBase.))
                                                 (mode    (prototype LmHeadFullCbnMode.))
                                                 (regime  (prototype TileBatchRegimeBase.)))
      (let ((bsym (.@ backend backend-sym)) (msym (.@ mode mode-id)) (rsym (.@ regime regime-id)))
        (lambda (vocab _cbn bd _sk-ready?)
          (make-tile-lmhead-dispatch-plan
            bsym msym rsym 'npu-cube-vec-cbn-lmhead 'kont_ascend_lm_cube_cbn
            'npu-vec-topk 'kont_ascend_lm_vec_topk 'none
            16 (%cdiv vocab 16) (%cdiv bd 16) 1 1 (%cdiv bd 16) 1 1 0 0 0 #f #t))))

    ;; Bulk-Pipe NPU (Ascend DaVinci 910B/910C): 1 AIC : 2 AIV FR-Spec Shortlist LM-Head
    (.defmethod (resolve-lmhead-dispatch-planner (backend (prototype BulkPipeTileLoweringBase.))
                                                 (mode    (prototype TileLmHeadModeBase.))
                                                 (regime  (prototype TileBatchRegimeBase.)))
      (let ((bsym (.@ backend backend-sym)) (msym (.@ mode mode-id)) (rsym (.@ regime regime-id)))
        (lambda (k-fr _cbn bd _sk-ready?)
          (make-tile-lmhead-dispatch-plan
            bsym msym rsym 'npu-cube-vec-frspec-lmhead 'kont_ascend_lm_cube_frspec
            'npu-vec-topk 'kont_ascend_lm_vec_topk 'none
            16 (%cdiv k-fr 16) (%cdiv bd 16) 1 1 (%cdiv bd 16) 1 1 0 0 0 #t #t))))))

(def +lmhead-dispatch-cache+
  (clos-gen-cache-create
    'resolve-lmhead-dispatch-planner
    (lambda (_gf _gen)
      (%make-memoized-3arg-planner resolve-lmhead-dispatch-planner))))

(def (plan-lmhead-dispatch backend mode regime vocab-or-kfr cbn-n-blks bd sk-ready?)
  => tile-lmhead-dispatch-plan
  (:- ((resolve-lmhead-dispatch-planner backend mode regime) vocab-or-kfr cbn-n-blks bd sk-ready?)
      tile-lmhead-dispatch-plan))

(def (resolve-lmhead-dispatch-plan/cached backend mode regime vocab-or-kfr cbn-n-blks bd sk-ready?)
  => tile-lmhead-dispatch-plan
  (:- ((clos-gen-cache-call-fast! +lmhead-dispatch-cache+ backend mode regime)
       vocab-or-kfr cbn-n-blks bd sk-ready?)
      tile-lmhead-dispatch-plan))
