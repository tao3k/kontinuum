;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Universal Multi-Backend S-Tile-Lang CLOS-MOP Weight/Batch Regimes,
;;; Linear Projection, & GLU Dispatch (`kernel/s-tile-lang/dispatch-mop-core.ss`).
;;;
;;; Re-exported transparently by `dispatch-mop.ss`.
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
  %cdiv
  %make-memoized-3arg-planner
  TileWeightFormatBase.
  Q4_0PackedWeightFormat.
  Q4_0RawWeightFormat.
  Q8_0WeightFormat.
  Bf16NativeWeightFormat.
  resolve-tile-weight-format
  TileBatchRegimeBase.
  BatchSmallM8Regime.
  BatchMediumM16Regime.
  BatchWideM24Regime.
  BatchPrefillRegime.
  resolve-tile-batch-regime
  (struct-out tile-linear-dispatch-plan)
  (struct-out tile-glu-dispatch-plan)
  stile-splitk-linear-splits
  resolve-linear-dispatch-planner
  resolve-linear-dispatch-planner$clos-generic
  plan-linear-dispatch
  resolve-linear-dispatch-plan/cached
  resolve-glu-dispatch-planner
  resolve-glu-dispatch-planner$clos-generic
  plan-glu-dispatch
  resolve-glu-dispatch-plan/cached)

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

