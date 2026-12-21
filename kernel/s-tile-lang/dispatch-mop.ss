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

(import (only-in :clan/poo/object .def .o .@ object?)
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
  Bf16NativeWeightFormat.
  resolve-tile-weight-format
  ;; Batch Regime Prototypes
  TileBatchRegimeBase.
  BatchSmallM8Regime.
  BatchMediumM16Regime.
  BatchPrefillRegime.
  resolve-tile-batch-regime
  ;; Typed Dispatch Plan Record & Pure Split-K Geometry Law
  (struct-out tile-linear-dispatch-plan)
  stile-splitk-linear-splits
  ;; Open Multi-Dispatch CLOS-MOP Generic + Generation-Checked Fast Cache
  resolve-linear-dispatch-planner
  resolve-linear-dispatch-planner$clos-generic
  plan-linear-dispatch
  resolve-linear-dispatch-plan/cached)

(declare (block) (standard-bindings) (extended-bindings))

(def (%cdiv (a : :fixnum) (b : :fixnum)) => :fixnum
  (fxquotient (fx+ a (fx- b 1)) b))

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

(def (resolve-tile-weight-format (fmt : :symbol))
  (case fmt
    ((q4_0-packed q4gpu) Q4_0PackedWeightFormat.)
    ((q4_0-raw q4_0)     Q4_0RawWeightFormat.)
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

(def (%simt-q4gpu-plan backend wfmt regime (bm : :fixnum)
                       (sk-sym : :symbol) (lin-sym : :symbol)
                       (N : :fixnum) (K : :fixnum) (g : :fixnum)
                       (splitk-ready? : :boolean) (scratch-bytes : :fixnum)) => tile-linear-dispatch-plan
  (let* ((S    (stile-splitk-linear-splits #t splitk-ready? scratch-bytes N K g))
         (bsym (.@ backend backend-sym))
         (fsym (.@ wfmt format-id))
         (rsym (.@ regime regime-id)))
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
      (lambda (N K g splitk-ready? scratch-bytes)
        (%simt-q4gpu-plan backend wfmt regime 8 'mg_qmm_q4gpu_sk_m8 'mg_qmm_q4gpu_m8
                          N K g splitk-ready? scratch-bytes)))

    ;; SIMT packed Q4_0_GPU for medium batch (`g in 9..16`, `BM = 16`)
    (.defmethod (resolve-linear-dispatch-planner (backend (prototype SimtTileLoweringBase.))
                                                 (wfmt    (prototype Q4_0PackedWeightFormat.))
                                                 (regime  (prototype BatchMediumM16Regime.)))
      (lambda (N K g splitk-ready? scratch-bytes)
        (%simt-q4gpu-plan backend wfmt regime 16 'mg_qmm_q4gpu_sk_m16 'mg_qmm_q4gpu_m16
                          N K g splitk-ready? scratch-bytes)))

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
      (lambda (backend wfmt regime)
        (resolve-linear-dispatch-planner backend wfmt regime)))))

(def (plan-linear-dispatch backend wfmt regime N K g splitk-ready? scratch-bytes)
  => tile-linear-dispatch-plan
  (:- ((resolve-linear-dispatch-planner backend wfmt regime) N K g splitk-ready? scratch-bytes)
      tile-linear-dispatch-plan))

(def (resolve-linear-dispatch-plan/cached backend wfmt regime N K g splitk-ready? scratch-bytes)
  => tile-linear-dispatch-plan
  (:- ((clos-gen-cache-call-fast! +linear-dispatch-cache+ backend wfmt regime)
       N K g splitk-ready? scratch-bytes)
      tile-linear-dispatch-plan))
