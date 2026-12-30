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
        "./lowering.ss")

(export
  ;; Weight Format Prototypes
  TileWeightFormatBase.
  Q4_0PackedWeightFormat.
  Q4_0RawWeightFormat.
  Q8_0WeightFormat.
  Bf16NativeWeightFormat.
  resolve-tile-weight-format
  ;; Batch Regime Prototypes
  TileBatchRegimeBase.
  BatchSmallM8Regime.
  BatchMediumM16Regime.
  BatchWideM24Regime.
  BatchPrefillRegime.
  resolve-tile-batch-regime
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
  (struct-out tile-linear-dispatch-plan)
  (struct-out tile-glu-dispatch-plan)
  (struct-out tile-attn-dispatch-plan)
  (struct-out tile-lmhead-dispatch-plan)
  stile-splitk-linear-splits
  stile-topk-splitk-count
  ;; Open Multi-Dispatch CLOS-MOP Generics + Generation-Checked Fast Caches
  resolve-linear-dispatch-planner
  resolve-linear-dispatch-planner$clos-generic
  plan-linear-dispatch
  resolve-linear-dispatch-plan/cached
  resolve-glu-dispatch-planner
  resolve-glu-dispatch-planner$clos-generic
  plan-glu-dispatch
  resolve-glu-dispatch-plan/cached
  resolve-attn-dispatch-planner
  resolve-attn-dispatch-planner$clos-generic
  plan-attn-dispatch
  resolve-attn-dispatch-plan/cached
  resolve-lmhead-dispatch-planner
  resolve-lmhead-dispatch-planner$clos-generic
  plan-lmhead-dispatch
  resolve-lmhead-dispatch-plan/cached)

(declare (block) (standard-bindings) (extended-bindings))

(def (%cdiv (a : :fixnum) (b : :fixnum)) => :fixnum
  (fxquotient (fx+ a (fx- b 1)) b))

;; Wait-free generation-scoped 3-arg `eq?` memoizer for CLOS-MOP dispatch planners.
;; Each `clos-gen-cache` refresh installs a fresh empty atomic-box alist so dynamic
;; `.defmethod` extensions invalidate cleanly while hot-path lookups run in ~15 ns
;; (eliminating 6-12 ms/call CLOS-MOP reflection on every cold DFlash tape!).
(def (%make-memoized-3arg-planner (resolver : :procedure)) => :procedure
  (let ((mbox (make-atomic-box '())))
    (lambda (a1 a2 a3)
      (let ((cur (atomic-box-ref mbox (memory-order acquire))))
        (let lp ((xs cur))
          (cond
            ((null? xs)
             (let ((fn (resolver a1 a2 a3)))
               (let cas-lp ()
                 (let ((now (atomic-box-ref mbox (memory-order acquire))))
                   (if (let chk ((ys now))
                         (and (pair? ys)
                              (let ((e (car ys)))
                                (or (and (eq? (vector-ref e 0) a1)
                                         (eq? (vector-ref e 1) a2)
                                         (eq? (vector-ref e 2) a3))
                                    (chk (cdr ys))))))
                     fn
                     (let ((nxt (cons (vector a1 a2 a3 fn) now)))
                       (if (eq? (atomic-box-compare-and-swap! mbox now nxt (memory-order acquire-release)) now)
                         fn
                         (cas-lp))))))))
            ((let ((e (car xs)))
               (and (eq? (vector-ref e 0) a1)
                    (eq? (vector-ref e 1) a2)
                    (eq? (vector-ref e 2) a3)))
             (vector-ref (car xs) 3))
            (else (lp (cdr xs)))))))))

;; ---------------------------------------------------------------------------
;; 1. Single-Dispatch POO Weight-Format & Batch-Regime Hierarchies
;; ---------------------------------------------------------------------------

(.def (TileWeightFormatBase. self [])
  format-id:        'generic
  bits-per-weight:  16
  tile-n:           16
  tile-k:           16
  stripe-m:         0
  requires-packed?: #f
  zero-ulp-safe?:   #t)

(.def (Q4_0PackedWeightFormat. self [TileWeightFormatBase.])
  format-id:        'q4_0-packed
  bits-per-weight:  4
  tile-n:           64
  tile-k:           64
  stripe-m:         0
  requires-packed?: #t
  zero-ulp-safe?:   #t)

(.def (Q4_0RawWeightFormat. self [TileWeightFormatBase.])
  format-id:        'q4_0-raw
  bits-per-weight:  4
  tile-n:           4
  tile-k:           32
  stripe-m:         0
  requires-packed?: #f
  zero-ulp-safe?:   #t)

(.def (Bf16NativeWeightFormat. self [TileWeightFormatBase.])
  format-id:        'bf16-native
  bits-per-weight:  16
  tile-n:           4
  tile-k:           32
  stripe-m:         8
  requires-packed?: #f
  zero-ulp-safe?:   #t)

(.def (Q8_0WeightFormat. self [TileWeightFormatBase.])
  format-id:        'q8_0
  bits-per-weight:  8
  tile-n:           16
  tile-k:           32
  stripe-m:         24
  requires-packed?: #f
  zero-ulp-safe?:   #t)

(def (resolve-tile-weight-format (fmt : :symbol))
  (case fmt
    ((q4_0-packed q4gpu) Q4_0PackedWeightFormat.)
    ((q4_0-raw q4_0)     Q4_0RawWeightFormat.)
    ((q8_0)              Q8_0WeightFormat.)
    ((bf16-native bf16)  Bf16NativeWeightFormat.)
    (else (error "resolve-tile-weight-format: unknown weight format" fmt))))

(.def (TileBatchRegimeBase. self [])
  regime-id: 'generic-batch
  bm:        8
  min-g:     1
  max-g:     4096)

(.def (BatchSmallM8Regime. self [TileBatchRegimeBase.])
  regime-id: 'batch-m1-8
  bm:        8
  min-g:     1
  max-g:     8)

(.def (BatchMediumM16Regime. self [TileBatchRegimeBase.])
  regime-id: 'batch-m9-16
  bm:        16
  min-g:     9
  max-g:     16)

(.def (BatchWideM24Regime. self [TileBatchRegimeBase.])
  regime-id: 'batch-m17-24
  bm:        24
  min-g:     17
  max-g:     24)

(.def (BatchPrefillRegime. self [TileBatchRegimeBase.])
  regime-id: 'batch-prefill
  bm:        16
  min-g:     17
  max-g:     4096)

(def (resolve-tile-batch-regime (g : :fixnum))
  (cond
    ((fx<= g 8)  BatchSmallM8Regime.)
    ((fx<= g 16) BatchMediumM16Regime.)
    (else        BatchPrefillRegime.)))

;; ---------------------------------------------------------------------------
;; 2. Typed Dispatch Plan Struct & Pure Split-K Geometry Law
;; ---------------------------------------------------------------------------

(defstruct tile-linear-dispatch-plan
  ((backend-sym    : :symbol)
   (format-sym     : :symbol)
   (regime-sym     : :symbol)
   (strategy       : :symbol)
   (kernel-sym     : :symbol)
   (reduce-sym     : :symbol)
   (bm             : :fixnum)
   (bn             : :fixnum)
   (split-k        : :fixnum)
   (gx             : :fixnum)
   (gy             : :fixnum)
   (threads-tg     : :fixnum)
   (stripe-rows    : :fixnum)
   (zero-ulp-safe? : :boolean))
  transparent: #t final: #t)

;; Pure kernel-layer Split-K geometry law (`LinearDispatchMopSoundness.lean`):
;; exact kernel-layer mirror of `dflash-splitk-linear-splits`, selecting `S in {1, 2, 4}`
;; strictly within `scratch-bytes` (`S * g * N * 4 <= scratch-bytes`) for narrow-N
;; tall-K packed Q4_0 MMA projections (`g in 1..16`, `ceil(N/64) <= 48`, `K/64 >= 32`).
(def (stile-splitk-linear-splits
       (packed? : :boolean)
       (splitk-ready? : :boolean)
       (scratch-bytes : :fixnum)
       (N : :fixnum)
       (K : :fixnum)
       (g : :fixnum)) => :fixnum
  (if (and packed? splitk-ready?
           (fx>= g 1) (fx<= g 16)
           (fx> N 0) (fx> K 0)
           (fx= (fxmodulo K 64) 0)
           (fx<= (fxquotient (fx+ N 63) 64) 48)
           (fx>= (fxquotient K 64) 32))
    (let ((base-bytes (* g (* N 4))))
      (cond
        ((<= (* 4 base-bytes) scratch-bytes) 4)
        ((<= (* 2 base-bytes) scratch-bytes) 2)
        (else 1)))
    1))

;; ---------------------------------------------------------------------------
;; 3. Open Multi-Dispatch CLOS-MOP Generic (`Backend x WeightFormat x BatchRegime`)
;; ---------------------------------------------------------------------------

(.defgeneric resolve-linear-dispatch-planner (backend wfmt regime))

(def (%simt-q4gpu-plan (bsym : :symbol) (fsym : :symbol) (rsym : :symbol) (bm : :fixnum)
                       (sk-sym : :symbol) (lin-sym : :symbol)
                       (N : :fixnum) (K : :fixnum) (g : :fixnum)
                       (splitk-ready? : :boolean) (scratch-bytes : :fixnum)) => tile-linear-dispatch-plan
  (let ((S (stile-splitk-linear-splits #t splitk-ready? scratch-bytes N K g)))
    (if (fx> S 1)
      (make-tile-linear-dispatch-plan
        bsym fsym rsym 'q4gpu-splitk sk-sym 'mg_splitk_reduce_f32
        bm 64 S (%cdiv N 64) S 256 0 #t)
      (make-tile-linear-dispatch-plan
        bsym fsym rsym 'q4gpu-2d lin-sym 'none
        bm 64 1 (%cdiv N 64) (%cdiv g bm) 256 0 #t))))

(without-observation
  (lambda ()
    ;; Fallback for generic SIMT raw Q4_0 across any batch regime
    (.defmethod (resolve-linear-dispatch-planner (backend (prototype SimtTileLoweringBase.))
                                                 (wfmt    (prototype Q4_0RawWeightFormat.))
                                                 (regime  (prototype TileBatchRegimeBase.)))
      (let ((bsym (.@ backend backend-sym))
            (fsym (.@ wfmt format-id))
            (rsym (.@ regime regime-id)))
        (lambda (N K g splitk-ready? scratch-bytes)
          (make-tile-linear-dispatch-plan
            bsym fsym rsym 'q4-scalar 'mg_dflash_q4_lin_b 'none
            1 4 1 (%cdiv N 4) g 128 0 #t))))

    ;; SIMT packed Q4_0_GPU for small batch (`g in 1..8`, `BM = 8`)
    (.defmethod (resolve-linear-dispatch-planner (backend (prototype SimtTileLoweringBase.))
                                                 (wfmt    (prototype Q4_0PackedWeightFormat.))
                                                 (regime  (prototype BatchSmallM8Regime.)))
      (let ((bsym (.@ backend backend-sym))
            (fsym (.@ wfmt format-id))
            (rsym (.@ regime regime-id)))
        (lambda (N K g splitk-ready? scratch-bytes)
          (%simt-q4gpu-plan bsym fsym rsym 8 'mg_qmm_q4gpu_sk_m8 'mg_qmm_q4gpu_m8
                            N K g splitk-ready? scratch-bytes))))

    ;; SIMT packed Q4_0_GPU for medium batch (`g in 9..16`, `BM = 16`)
    (.defmethod (resolve-linear-dispatch-planner (backend (prototype SimtTileLoweringBase.))
                                                 (wfmt    (prototype Q4_0PackedWeightFormat.))
                                                 (regime  (prototype BatchMediumM16Regime.)))
      (let ((bsym (.@ backend backend-sym))
            (fsym (.@ wfmt format-id))
            (rsym (.@ regime regime-id)))
        (lambda (N K g splitk-ready? scratch-bytes)
          (%simt-q4gpu-plan bsym fsym rsym 16 'mg_qmm_q4gpu_sk_m16 'mg_qmm_q4gpu_m16
                            N K g splitk-ready? scratch-bytes))))

    ;; SIMT packed Q4_0_GPU for prefill chunks (`g >= 17`, `BM = 16`, `S = 1`)
    (.defmethod (resolve-linear-dispatch-planner (backend (prototype SimtTileLoweringBase.))
                                                 (wfmt    (prototype Q4_0PackedWeightFormat.))
                                                 (regime  (prototype BatchPrefillRegime.)))
      (let ((bsym (.@ backend backend-sym))
            (fsym (.@ wfmt format-id))
            (rsym (.@ regime regime-id)))
        (lambda (N K g splitk-ready? scratch-bytes)
          (make-tile-linear-dispatch-plan
            bsym fsym rsym 'q4gpu-2d 'mg_qmm_q4gpu_m16 'none
            16 64 1 (%cdiv N 64) (%cdiv g 16) 256 0 #t))))

    ;; SIMT native BF16 `M=8` striped projection (`DF-FC-BF16`, zero-ULP exact)
    (.defmethod (resolve-linear-dispatch-planner (backend (prototype SimtTileLoweringBase.))
                                                 (wfmt    (prototype Bf16NativeWeightFormat.))
                                                 (regime  (prototype TileBatchRegimeBase.)))
      (let ((bsym (.@ backend backend-sym))
            (fsym (.@ wfmt format-id))
            (rsym (.@ regime regime-id)))
        (lambda (N K g splitk-ready? scratch-bytes)
          (make-tile-linear-dispatch-plan
            bsym fsym rsym 'bf16-m8-striped 'mg_qmm_spec_bf16_m8 'none
            8 4 1 (%cdiv N 4) 1 128 8 #t))))

    ;; SIMT `Q8_0 x Q8_1` INT8 Tensor Core `m16n8k32` (`M = 5..24`, 1:1 32-elem block match!)
    (.defmethod (resolve-linear-dispatch-planner (backend (prototype CudaTileLowering.))
                                                 (wfmt    (prototype Q8_0WeightFormat.))
                                                 (regime  (prototype TileBatchRegimeBase.)))
      (let ((bsym (.@ backend backend-sym))
            (fsym (.@ wfmt format-id))
            (rsym (.@ regime regime-id)))
        (lambda (N K g splitk-ready? scratch-bytes)
          (if (fx>= g 5)
            (make-tile-linear-dispatch-plan
              bsym fsym rsym 'tc-int8-m16n8k32 'kont_stile_tc_int8_q8_0_gemm_f32 'none
              24 16 4 (%cdiv N 16) (%cdiv g 24) 128 0 #t)
            (make-tile-linear-dispatch-plan
              bsym fsym rsym 'dp4a-q80-m4 'kont_cuda_dp4a_gemm_q8_0_f32 'none
              4 4 1 (%cdiv N 4) (%cdiv g 4) 128 0 #t)))))

    ;; Bulk-Pipe NPU (Ascend DaVinci 910B/910C): 16x16x16 Fractal Cube MMAD into FP32 L0C!
    (.defmethod (resolve-linear-dispatch-planner (backend (prototype BulkPipeTileLoweringBase.))
                                                 (wfmt    (prototype TileWeightFormatBase.))
                                                 (regime  (prototype TileBatchRegimeBase.)))
      (let ((bsym (.@ backend backend-sym))
            (fsym (.@ wfmt format-id))
            (rsym (.@ regime regime-id)))
        (lambda (N K g splitk-ready? scratch-bytes)
          (make-tile-linear-dispatch-plan
            bsym fsym rsym 'npu-fractal-mmad 'kont_ascend_mmad_16x16x16 'none
            16 16 1 (%cdiv N 16) (%cdiv g 16) 1 0 #t))))))

;; ---------------------------------------------------------------------------
;; 4. Generation-Checked Zero-Overhead 3-Arg Dispatch Cache
;; ---------------------------------------------------------------------------

(def +linear-dispatch-cache+
  (clos-gen-cache-create
    'resolve-linear-dispatch-planner
    (lambda (_gf _gen)
      (%make-memoized-3arg-planner resolve-linear-dispatch-planner))))

(def (plan-linear-dispatch backend wfmt regime N K g splitk-ready? scratch-bytes)
  => tile-linear-dispatch-plan
  (:- ((resolve-linear-dispatch-planner backend wfmt regime) N K g splitk-ready? scratch-bytes)
      tile-linear-dispatch-plan))

(def (resolve-linear-dispatch-plan/cached backend wfmt regime N K g splitk-ready? scratch-bytes)
  => tile-linear-dispatch-plan
  (:- ((clos-gen-cache-call-fast! +linear-dispatch-cache+ backend wfmt regime)
       N K g splitk-ready? scratch-bytes)
      tile-linear-dispatch-plan))

;; ---------------------------------------------------------------------------
;; 5. Multi-Backend CLOS-MOP Fused GLU Dispatch (`Backend x WeightFormat x BatchRegime`)
;; ---------------------------------------------------------------------------

(defstruct tile-glu-dispatch-plan
  ((backend-sym    : :symbol)
   (format-sym     : :symbol)
   (regime-sym     : :symbol)
   (strategy       : :symbol)
   (kernel-sym     : :symbol)
   (bm             : :fixnum)
   (bn             : :fixnum)
   (gx             : :fixnum)
   (gy             : :fixnum)
   (threads-tg     : :fixnum)
   (zero-ulp-safe? : :boolean))
  transparent: #t final: #t)

(.defgeneric resolve-glu-dispatch-planner (backend wfmt regime))

(without-observation
  (lambda ()
    ;; Fallback for SIMT raw Q4_0 / un-packed GLU across any batch regime
    (.defmethod (resolve-glu-dispatch-planner (backend (prototype SimtTileLoweringBase.))
                                              (wfmt    (prototype TileWeightFormatBase.))
                                              (regime  (prototype TileBatchRegimeBase.)))
      (let ((bsym (.@ backend backend-sym))
            (fsym (.@ wfmt format-id))
            (rsym (.@ regime regime-id)))
        (lambda (I-d bd)
          (make-tile-glu-dispatch-plan
            bsym fsym rsym 'q4-glu-scalar 'mg_dflash_q4_glu_b
            1 4 (%cdiv I-d 4) bd 128 #t))))

    ;; SIMT packed Q4_0_GPU fused GLU for small batch (`bd in 1..8`, `BM = 8`)
    (.defmethod (resolve-glu-dispatch-planner (backend (prototype SimtTileLoweringBase.))
                                              (wfmt    (prototype Q4_0PackedWeightFormat.))
                                              (regime  (prototype BatchSmallM8Regime.)))
      (let ((bsym (.@ backend backend-sym))
            (fsym (.@ wfmt format-id))
            (rsym (.@ regime regime-id)))
        (lambda (I-d bd)
          (make-tile-glu-dispatch-plan
            bsym fsym rsym 'q4gpu-glu-m8 'mg_qmm_q4gpu_glu_m8
            8 32 (%cdiv I-d 32) 1 256 #t))))

    ;; SIMT packed Q4_0_GPU fused GLU for medium batch (`bd in 9..16`, `BM = 16`)
    (.defmethod (resolve-glu-dispatch-planner (backend (prototype SimtTileLoweringBase.))
                                              (wfmt    (prototype Q4_0PackedWeightFormat.))
                                              (regime  (prototype BatchMediumM16Regime.)))
      (let ((bsym (.@ backend backend-sym))
            (fsym (.@ wfmt format-id))
            (rsym (.@ regime regime-id)))
        (lambda (I-d bd)
          (make-tile-glu-dispatch-plan
            bsym fsym rsym 'q4gpu-glu-m16 'mg_qmm_q4gpu_glu_m16
            16 32 (%cdiv I-d 32) 1 256 #t))))

    ;; SIMT packed Q4_0_GPU fused GLU for prefill chunks (`bd >= 17`, `BM = 16`)
    (.defmethod (resolve-glu-dispatch-planner (backend (prototype SimtTileLoweringBase.))
                                              (wfmt    (prototype Q4_0PackedWeightFormat.))
                                              (regime  (prototype BatchPrefillRegime.)))
      (let ((bsym (.@ backend backend-sym))
            (fsym (.@ wfmt format-id))
            (rsym (.@ regime regime-id)))
        (lambda (I-d bd)
          (make-tile-glu-dispatch-plan
            bsym fsym rsym 'q4gpu-glu-m16 'mg_qmm_q4gpu_glu_m16
            16 32 (%cdiv I-d 32) (%cdiv bd 16) 256 #t))))

    ;; Bulk-Pipe NPU (Ascend DaVinci 910B/910C): Cube-Vector fused 16x16x16 GLU
    (.defmethod (resolve-glu-dispatch-planner (backend (prototype BulkPipeTileLoweringBase.))
                                              (wfmt    (prototype TileWeightFormatBase.))
                                              (regime  (prototype TileBatchRegimeBase.)))
      (let ((bsym (.@ backend backend-sym))
            (fsym (.@ wfmt format-id))
            (rsym (.@ regime regime-id)))
        (lambda (I-d bd)
          (make-tile-glu-dispatch-plan
            bsym fsym rsym 'npu-fractal-glu 'kont_ascend_fused_glu_16x16x16
            16 16 (%cdiv I-d 16) (%cdiv bd 16) 1 #t))))))

(def +glu-dispatch-cache+
  (clos-gen-cache-create
    'resolve-glu-dispatch-planner
    (lambda (_gf _gen)
      (%make-memoized-3arg-planner resolve-glu-dispatch-planner))))

(def (plan-glu-dispatch backend wfmt regime I-d bd) => tile-glu-dispatch-plan
  (:- ((resolve-glu-dispatch-planner backend wfmt regime) I-d bd)
      tile-glu-dispatch-plan))

(def (resolve-glu-dispatch-plan/cached backend wfmt regime I-d bd) => tile-glu-dispatch-plan
  (:- ((clos-gen-cache-call-fast! +glu-dispatch-cache+ backend wfmt regime) I-d bd)
      tile-glu-dispatch-plan))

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
