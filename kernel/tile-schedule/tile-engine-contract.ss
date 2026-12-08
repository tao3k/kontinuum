;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified POO Tile Engine Contracts & Symbolic Domain Algebra
;;; (`kernel/tile-schedule/tile-engine-contract.ss`).
;;;
;;; Architectural Principle:
;;;   - Every capability carries a formal canonical Feature Name and
;;;     Implementation / Algorithm Name inside its POO `ObjectContract.`.
;;;   - ZERO raw C enum numbers (`2`, `8`, `12`, `14`, `23`, `143`), ZERO
;;;     hand-typed SRAM byte magic constants, and ZERO model-specific default
;;;     dimensions inside the Tile Engine.
;;;   - A single thin wire-boundary codec (`ggml-wire-dtype->symbol`) translates
;;;     binary graph-header quant ids into canonical symbolic dtypes at entry.

(import (only-in :clan/poo/object .cc .o .@ object?)
        (only-in :clan/poo/type define-type Type. Symbol String Bool Or Exactly)
        (only-in :clan/poo/number Integer)
        :clan/poo/types/object-contract)

(export
  ;; Canonical symbolic domain types (ZERO C integer enum leaks!)
  QuantDtypeSymbol
  TileOperatorSymbol
  TileFamilySymbol
  AccumulatorPrecisionSymbol
  BatchCoverageModeSymbol
  RecurrentCommitPolicySymbol
  ;; Single thin binary wire-boundary codec
  ggml-wire-dtype->symbol
  symbol->ggml-wire-dtype
  ;; First-principles algebraic geometry & quant physics
  quant-dtype-block-spec
  quant-dtype-bytes-per-weight
  compute-tile-sram-bytes
  compute-live-mma-accumulators
  ;; Formal POO Contracts & Typed Plans
  TileKernelDescriptorContract
  TileEngineContract
  (struct-out tile-kernel-descriptor)
  (struct-out tile-dispatch-plan)
  make-algebraic-tile-descriptor)

;; -------------------------------------------------------------------------
;; 1. Canonical Symbolic Domain Types
;; -------------------------------------------------------------------------

(define-type QuantDtypeSymbol
  (Or (Exactly 'q4_0)
      (Exactly 'q8_0)
      (Exactly 'q4_k)
      (Exactly 'q5_k)
      (Exactly 'q6_k)
      (Exactly 'iq4_xs)
      (Exactly 'bf16)
      (Exactly 'ptq1_0)
      (Exactly 'f32)))

(define-type TileOperatorSymbol
  (Or (Exactly 'linear)
      (Exactly 'gated-linear-unit)
      (Exactly 'hyperconnection-down)
      (Exactly 'hyperconnection-up)
      (Exactly 'shared-expert-down)
      (Exactly 'lm-head)
      (Exactly 'moe-gate-up)
      (Exactly 'moe-down)))

(define-type TileFamilySymbol
  (Or (Exactly 'compact-sram-mma)
      (Exactly 'bank-free-half-staging-simd)
      (Exactly 'register-specialized-gemv)
      (Exactly 'ternary-lut-simd)))

(define-type AccumulatorPrecisionSymbol
  (Or (Exactly 'fp32-zero-ulp)
      (Exactly 'fp16-high-throughput)))

(define-type BatchCoverageModeSymbol
  (Or (Exactly 'exact-single-pass)
      (Exactly 'multi-pass-tiled)))

(define-type RecurrentCommitPolicySymbol
  (Or (Exactly 'async-snapshot-zero-replay)
      (Exactly 'readonly-prefix-replay)))

;; -------------------------------------------------------------------------
;; 2. Thin Binary Wire-Boundary Codec (GGML u32 <-> Canonical Dtype Symbol)
;; -------------------------------------------------------------------------

(def +ggml-wire-dtype-table+
  '((0   . f32)
    (2   . q4_0)
    (8   . q8_0)
    (12  . q4_k)
    (13  . q5_k)
    (14  . q6_k)
    (23  . iq4_xs)
    (30  . bf16)
    (143 . ptq1_0)))

(def (ggml-wire-dtype->symbol wire-id)
  (cond
    ((symbol? wire-id) wire-id)
    ((assv wire-id +ggml-wire-dtype-table+) => cdr)
    (else 'f32)))

(def (symbol->ggml-wire-dtype dtype-sym)
  (let lp ((xs +ggml-wire-dtype-table+))
    (cond
      ((null? xs) 0)
      ((eq? (cdar xs) dtype-sym) (caar xs))
      (else (lp (cdr xs))))))

;; -------------------------------------------------------------------------
;; 3. First-Principles Algebraic Quant & Tile SRAM/Register Physics
;; -------------------------------------------------------------------------

;; Exact `(bytes-per-block . elems-per-block)` mathematical layout per quant format.
(def (quant-dtype-block-spec (dtype : :symbol))
  (case dtype
    ((q4_0)   '(18  . 32))
    ((q8_0)   '(34  . 32))
    ((q4_k)   '(144 . 256))
    ((q5_k)   '(176 . 256))
    ((q6_k)   '(210 . 256))
    ((iq4_xs) '(136 . 256))
    ((bf16)   '(2   . 1))
    ((ptq1_0) '(28  . 128))
    (else     '(4   . 1))))

(def (quant-dtype-bytes-per-weight (dtype : :symbol)) => :flonum
  (let ((spec (quant-dtype-block-spec dtype)))
    (/ (exact->inexact (car spec)) (exact->inexact (cdr spec)))))

;; Exact local shared-memory footprint (bytes/TG) derived algebraically from
;; tile dimensions, bank-conflict padding, staged weight operand count, and element width.
;; ZERO hand-typed SRAM byte magic numbers!
(def (compute-tile-sram-bytes (family : :symbol)
                              (tile-m : :fixnum)
                              (tile-n : :fixnum)
                              (tile-k : :fixnum)
                              (bank-pad : :fixnum)
                              (staged-weights : :fixnum)
                              (elem-bytes : :fixnum := 2))
  => :fixnum
  (let ((stride (fx+ tile-k bank-pad)))
    (case family
      ((compact-sram-mma)
       ;; sA[tile-m][stride] + staged-weights * sB[tile-n][stride]
       ;; Note: dual-stripe MoE GU reuses one sB[32][stride] pair sequentially -> stripe_n = tile-n
       (fx* (fx+ tile-m (fx* staged-weights tile-n)) (fx* stride elem-bytes)))
      ((bank-free-half-staging-simd)
       ;; sX[tile-m][tile-k + bank-pad]
       (fx* tile-m (fx* stride elem-bytes)))
      ((ternary-lut-simd)
       ;; 1280-entry half LUT table in threadgroup SRAM (10 groups * 128 * 2B)
       (fx* 1280 elem-bytes))
      (else 0))))

;; Exact simultaneously-live FP32-equivalent `8x8` matrix-accumulator register tiles
;; per warp, derived algebraically from tile geometry, warp count, staged weight
;; operand count, and accumulator precision (`fp16` occupies half the register-file
;; bits of `fp32`). Structurally prevents register spill (rejects 16 live FP32 tiles
;; on 32 KiB unified GPU cores with `max-live-mma-tiles = 8`, while admitting 16 FP16
;; tiles = 8 FP32-equivalent register tiles on single-layer terminal `lm-head`).
(def (compute-live-mma-accumulators (family : :symbol)
                                    (tile-m : :fixnum)
                                    (tile-n : :fixnum)
                                    (warps-per-tg : :fixnum)
                                    (staged-weights : :fixnum)
                                    (mma-m : :fixnum := 8)
                                    (mma-n : :fixnum := 8)
                                    (acc-prec : :symbol := 'fp32-zero-ulp))
  => :fixnum
  (if (eq? family 'compact-sram-mma)
    (let* ((m-tiles (fxmax 1 (fxquotient (fx+ tile-m (fx- mma-m 1)) mma-m)))
           (n-tiles (fxmax 1 (fxquotient (fx+ tile-n (fx- mma-n 1)) mma-n)))
           (tot-tiles (fx* m-tiles n-tiles))
           (raw-tiles (fx* staged-weights
                           (fxmax 1 (fxquotient (fx+ tot-tiles (fx- warps-per-tg 1)) warps-per-tg)))))
      (if (eq? acc-prec 'fp16-high-throughput)
        (fxquotient (fx+ raw-tiles 1) 2)
        raw-tiles))
    0))

;; -------------------------------------------------------------------------
;; 4. Formal POO Contracts & Typed Descriptor / Plan Structs
;; -------------------------------------------------------------------------

(define-type (NonNegativeInt @ Type.)
  .element?: (lambda (v) (and (exact-integer? v) (>= v 0))))

(define-type (PositiveInt @ Type.)
  .element?: (lambda (v) (and (exact-integer? v) (> v 0))))

(def TileKernelDescriptorContract
  (.cc ObjectContract.
       identity: 'kontinuum.kernel.tile-kernel-descriptor
       extra-fields: 'delegate
       responsibilities:
       (.o feature-name: Symbol
           implementation-name: Symbol
           family: TileFamilySymbol
           op-kind: TileOperatorSymbol
           weight-dtype: QuantDtypeSymbol
           pso-name: String
           tile-m: PositiveInt
           tile-n: PositiveInt
           tile-k: PositiveInt
           tg-threads: PositiveInt
           sram-bytes: NonNegativeInt
           live-mma-accumulators: NonNegativeInt
           accumulator-precision: AccumulatorPrecisionSymbol
           batch-coverage-mode: BatchCoverageModeSymbol)))

(def TileEngineContract
  (.cc ObjectContract.
       identity: 'kontinuum.kernel.unified-tile-engine
       extra-fields: 'delegate
       responsibilities:
       (.o feature-name: Symbol
           implementation-name: Symbol
           dag-algorithm: Symbol)))

;; Compact runtime struct mirroring `TileKernelDescriptorContract` for O(1) hot solving.
(defstruct tile-kernel-descriptor
  ((feature-name          : :symbol)
   (implementation-name   : :symbol)
   (family                : :symbol)
   (op-kind               : :symbol)
   (weight-dtype          : :symbol)
   (pso-name              : :string)
   (tile-m                : :fixnum)
   (tile-n                : :fixnum)   ;; Grid-X output rows covered per TG (`rpt`)
   (stripe-n              : :fixnum)   ;; Inner SRAM stripe rows (equals `tile-n` unless sequential 2-stripe)
   (tile-k                : :fixnum)
   (bank-pad              : :fixnum)
   (staged-weights        : :fixnum)
   (tg-threads            : :fixnum)
   (warps-per-tg          : :fixnum)
   (sram-bytes            : :fixnum)
   (live-mma-accumulators : :fixnum)
   (accumulator-precision : :symbol)
   (operand-a-reuse       : :fixnum)
   (batch-coverage-mode   : :symbol)
   (min-batch             : :fixnum)
   (max-batch             : :fixnum)
   (requires-half-staging? : :boolean)
   (uses-matrix-engine?   : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#tile-kernel-descriptor)

(defstruct tile-dispatch-plan
  ((feature-name          : :symbol)
   (implementation-name   : :symbol)
   (pso-name              : :string)
   (rows-per-tg           : :fixnum)
   (grid-y                : :fixnum)
   (tg-threads            : :fixnum)
   (estimated-us          : :flonum)
   (tile-m                : :fixnum)
   (sram-bytes            : :fixnum)
   (live-mma-accumulators : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#tile-dispatch-plan)

;; Algebraic smart constructor: computes `sram-bytes` & `live-mma-accumulators` automatically!
(def (make-algebraic-tile-descriptor
       feature-name implementation-name family op-kind weight-dtype pso-name
       tile-m tile-n tile-k tg-threads
       stripe-n: (stripe-n tile-n)
       bank-pad: (bank-pad 0)
       staged-weights: (staged-weights 1)
       warps-per-tg: (warps-per-tg 4)
       accumulator-precision: (acc-prec 'fp32-zero-ulp)
       operand-a-reuse: (a-reuse 1)
       batch-coverage-mode: (cov-mode 'multi-pass-tiled)
       min-batch: (min-b 1)
       max-batch: (max-b 64)
       requires-half-staging?: (req-half? #f)
       uses-matrix-engine?: (mma? #f))
  (let* ((sram (compute-tile-sram-bytes family tile-m stripe-n tile-k bank-pad staged-weights 2))
         (live (compute-live-mma-accumulators family tile-m stripe-n warps-per-tg staged-weights 8 8 acc-prec)))
    (make-tile-kernel-descriptor
      feature-name implementation-name family op-kind weight-dtype pso-name
      tile-m tile-n stripe-n tile-k bank-pad staged-weights tg-threads warps-per-tg
      sram live acc-prec a-reuse cov-mode min-b max-b req-half? mma?)))
