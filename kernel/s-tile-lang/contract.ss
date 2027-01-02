;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified POO Tile Engine Contracts & Symbolic Domain Algebra
;;; (`kernel/s-tile-lang/contract.ss`).
;;; Private implementation layer of `:tao3k/kontinuum/kernel/s-tile-lang`; never import directly.
;;;
;;; Architectural Principle:
;;;   - Every capability carries a formal canonical Feature Name and
;;;     Implementation / Algorithm Name inside its POO `ObjectContract.`.
;;;   - ZERO raw C enum numbers (`2`, `8`, `12`, `14`, `23`, `143`), ZERO
;;;     hand-typed SRAM byte magic constants, and ZERO model-specific default
;;;     dimensions inside the Tile Engine.
;;;   - A single thin wire-boundary codec (`ggml-wire-dtype->symbol`) translates
;;;     binary graph-header quant ids into canonical symbolic dtypes at entry.

(import (only-in :clan/poo/object .cc .o .@ object? force-object)
        (only-in :clan/poo/type define-type Type. Record Object Symbol String Bool Or Exactly element?)
        (only-in :clan/poo/number Integer)
        :tao3k/kontinuum/std/contracts/types
        :tao3k/kontinuum/std/contracts/objects)

(export
  ;; Canonical symbolic domain types (ZERO C integer enum leaks!)
  QuantDtypeSymbol
  TileOperatorSymbol
  TileFamilySymbol
  AccumulatorPrecisionSymbol
  BatchCoverageModeSymbol
  RecurrentCommitPolicySymbol
  tile-operator-symbol?
  tile-family-symbol?
  batch-coverage-mode-symbol?
  recurrent-commit-policy-symbol?
  tile-sram-inputs-valid?
  tile-mma-inputs-valid?
  tile-kernel-descriptor-coherent?
  tile-dispatch-plan-coherent?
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
  make-algebraic-tile-descriptor
  make-checked-algebraic-tile-descriptor)

;; -------------------------------------------------------------------------
;; 1. Canonical Symbolic Domain Types
;;    (`QuantDtypeSymbol`, `AccumulatorPrecisionSymbol`, wire-dtype codec,
;;     and quant block physics inherited from `Std.Contracts`)
;; -------------------------------------------------------------------------

;; Load-time immutable O(1) `eq?` symbol sets replace linear `Or`/`Exactly` chains.
(def (%make-eq-sym-set syms)
  (let ((ht (make-hash-table-eq)))
    (for-each (lambda (s) (hash-put! ht s #t)) syms)
    ht))

(def +tile-operator-set+
  (%make-eq-sym-set
    '(linear gated-linear-unit hyperconnection-down hyperconnection-up
      shared-expert-down lm-head moe-gate-up moe-down)))

(def +tile-family-set+
  (%make-eq-sym-set
    '(compact-sram-mma coalesced-narrow-mma coalesced-ktrans-notrans-mma
      bank-free-half-staging-simd zero-shift-hoisted-gemv
      register-specialized-gemv ternary-lut-simd)))

(def +batch-coverage-mode-set+
  (%make-eq-sym-set '(exact-single-pass multi-pass-tiled)))

(def +recurrent-commit-policy-set+
  (%make-eq-sym-set '(async-snapshot-zero-replay readonly-prefix-replay)))

(def (tile-operator-symbol? s) => :boolean
  (if (and (symbol? s) (hash-get +tile-operator-set+ s)) #t #f))

(def (tile-family-symbol? s) => :boolean
  (if (and (symbol? s) (hash-get +tile-family-set+ s)) #t #f))

(def (batch-coverage-mode-symbol? s) => :boolean
  (if (and (symbol? s) (hash-get +batch-coverage-mode-set+ s)) #t #f))

(def (recurrent-commit-policy-symbol? s) => :boolean
  (if (and (symbol? s) (hash-get +recurrent-commit-policy-set+ s)) #t #f))

(define-type (TileOperatorSymbol @ Type.)
  .element?: tile-operator-symbol?)

(define-type (TileFamilySymbol @ Type.)
  .element?: tile-family-symbol?)

(define-type (BatchCoverageModeSymbol @ Type.)
  .element?: batch-coverage-mode-symbol?)

(define-type (RecurrentCommitPolicySymbol @ Type.)
  .element?: recurrent-commit-policy-symbol?)

;; -------------------------------------------------------------------------
;; 2. First-Principles Algebraic Tile SRAM/Register Physics
;; -------------------------------------------------------------------------

(def (tile-sram-inputs-valid? family tile-m tile-n tile-k bank-pad staged-weights elem-bytes)
  => :boolean
  (if (and (tile-family-symbol? family)
           (fixnum? tile-m) (fx> tile-m 0)
           (fixnum? tile-n) (fx> tile-n 0)
           (fixnum? tile-k) (fx> tile-k 0)
           (fixnum? bank-pad) (fx>= bank-pad 0)
           (fixnum? staged-weights) (fx> staged-weights 0)
           (fixnum? elem-bytes) (fx> elem-bytes 0))
    #t #f))

(def (tile-mma-inputs-valid? family tile-m tile-n warps-per-tg staged-weights mma-m mma-n acc-prec)
  => :boolean
  (if (and (tile-family-symbol? family)
           (fixnum? tile-m) (fx> tile-m 0)
           (fixnum? tile-n) (fx> tile-n 0)
           (fixnum? warps-per-tg) (fx> warps-per-tg 0)
           (fixnum? staged-weights) (fx> staged-weights 0)
           (fixnum? mma-m) (fx> mma-m 0)
           (fixnum? mma-n) (fx> mma-n 0)
           (element? AccumulatorPrecisionSymbol acc-prec))
    #t #f))

;; Exact local shared-memory footprint (bytes/TG) derived algebraically from
;; tile dimensions, bank-conflict padding, staged weight operand count, and element width.
;; Fails closed to `0` on non-positive dimensions or negative bank padding.
(def (compute-tile-sram-bytes (family : :symbol)
                              (tile-m : :fixnum)
                              (tile-n : :fixnum)
                              (tile-k : :fixnum)
                              (bank-pad : :fixnum)
                              (staged-weights : :fixnum)
                              (elem-bytes : :fixnum := 2))
  => :fixnum
  (if (not (tile-sram-inputs-valid? family tile-m tile-n tile-k bank-pad staged-weights elem-bytes))
    0
    (let ((stride (fx+ tile-k bank-pad)))
      (cond
       ((or (eq? family 'compact-sram-mma) (eq? family 'coalesced-narrow-mma))
        ;; sA[tile-m][stride] + staged-weights * sB[tile-n][stride]
        (fx* (fx+ tile-m (fx* staged-weights tile-n)) (fx* stride elem-bytes)))
       ((eq? family 'coalesced-ktrans-notrans-mma)
        ;; K-major non-transposed: sA[tile-m][tile-k + pad] + staged-weights * sB[tile-k][tile-n + pad]
        (fx* (fx+ (fx* tile-m stride)
                  (fx* staged-weights (fx* tile-k (fx+ tile-n bank-pad))))
             elem-bytes))
       ((eq? family 'bank-free-half-staging-simd)
        ;; sX[tile-m][tile-k + bank-pad]
        (fx* tile-m (fx* stride elem-bytes)))
       ((eq? family 'ternary-lut-simd)
        ;; 1280-entry half LUT table in threadgroup SRAM (10 groups * 128 * 2B)
        (fx* 1280 elem-bytes))
       (else 0)))))

;; Exact simultaneously-live FP32-equivalent `8x8` matrix-accumulator register tiles
;; per warp, derived algebraically from tile geometry, warp count, staged weight
;; operand count, and accumulator precision (`fp16` occupies half the register-file
;; bits of `fp32`). Guards against division-by-zero when `warps-per-tg`/`mma-m`/`mma-n <= 0`.
(def (compute-live-mma-accumulators (family : :symbol)
                                    (tile-m : :fixnum)
                                    (tile-n : :fixnum)
                                    (warps-per-tg : :fixnum)
                                    (staged-weights : :fixnum)
                                    (mma-m : :fixnum := 8)
                                    (mma-n : :fixnum := 8)
                                    (acc-prec : :symbol := 'fp32-zero-ulp))
  => :fixnum
  (if (and (or (eq? family 'compact-sram-mma)
               (eq? family 'coalesced-narrow-mma)
               (eq? family 'coalesced-ktrans-notrans-mma))
           (tile-mma-inputs-valid? family tile-m tile-n warps-per-tg staged-weights mma-m mma-n acc-prec))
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

(define-type TileKernelDescriptorContract
  (.cc (Record feature-name: [Symbol]
               implementation-name: [Symbol]
               family: [TileFamilySymbol]
               op-kind: [TileOperatorSymbol]
               weight-dtype: [QuantDtypeSymbol]
               pso-name: [String]
               tile-m: [PositiveInt]
               tile-n: [PositiveInt]
               tile-k: [PositiveInt]
               tg-threads: [PositiveInt]
               sram-bytes: [NonNegativeInt]
               live-mma-accumulators: [NonNegativeInt]
               accumulator-precision: [AccumulatorPrecisionSymbol]
               batch-coverage-mode: [BatchCoverageModeSymbol])
       identity: 'kontinuum.kernel.tile-kernel-descriptor))

(define-type TileEngineContract
  (.cc (Record feature-name: [Symbol]
               implementation-name: [Symbol]
               dag-algorithm: [Symbol])
       identity: 'kontinuum.kernel.unified-tile-engine))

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

(def (tile-kernel-descriptor-coherent? d) => :boolean
  (if (and (tile-kernel-descriptor? d)
           (let ((fam  (tile-kernel-descriptor-family d))
                 (opk  (tile-kernel-descriptor-op-kind d))
                 (wdt  (tile-kernel-descriptor-weight-dtype d))
                 (pso  (tile-kernel-descriptor-pso-name d))
                 (tm   (tile-kernel-descriptor-tile-m d))
                 (tn   (tile-kernel-descriptor-tile-n d))
                 (sn   (tile-kernel-descriptor-stripe-n d))
                 (tk   (tile-kernel-descriptor-tile-k d))
                 (pad  (tile-kernel-descriptor-bank-pad d))
                 (sw   (tile-kernel-descriptor-staged-weights d))
                 (tgt  (tile-kernel-descriptor-tg-threads d))
                 (wpt  (tile-kernel-descriptor-warps-per-tg d))
                 (sram (tile-kernel-descriptor-sram-bytes d))
                 (live (tile-kernel-descriptor-live-mma-accumulators d))
                 (ap   (tile-kernel-descriptor-accumulator-precision d))
                 (ar   (tile-kernel-descriptor-operand-a-reuse d))
                 (cm   (tile-kernel-descriptor-batch-coverage-mode d))
                 (minb (tile-kernel-descriptor-min-batch d))
                 (maxb (tile-kernel-descriptor-max-batch d)))
             (and (tile-family-symbol? fam)
                  (tile-operator-symbol? opk)
                  (element? QuantDtypeSymbol wdt)
                  (string? pso) (fx> (string-length pso) 0)
                  (fx> tm 0) (fx> tn 0) (fx> sn 0) (fx<= sn tn)
                  (fx> tk 0) (fx>= pad 0) (fx> sw 0)
                  (fx> tgt 0) (fx> wpt 0) (fx> ar 0)
                  (fx>= minb 1) (fx<= minb maxb)
                  (element? AccumulatorPrecisionSymbol ap)
                  (batch-coverage-mode-symbol? cm)
                  (fx= sram (compute-tile-sram-bytes fam tm sn tk pad sw 2))
                  (fx= live (compute-live-mma-accumulators fam tm sn wpt sw 8 8 ap)))))
    #t #f))

(def (tile-dispatch-plan-coherent? p) => :boolean
  (if (and (tile-dispatch-plan? p)
           (let ((pso  (tile-dispatch-plan-pso-name p))
                 (rpt  (tile-dispatch-plan-rows-per-tg p))
                 (gy   (tile-dispatch-plan-grid-y p))
                 (tgt  (tile-dispatch-plan-tg-threads p))
                 (us   (tile-dispatch-plan-estimated-us p))
                 (tm   (tile-dispatch-plan-tile-m p))
                 (sram (tile-dispatch-plan-sram-bytes p))
                 (live (tile-dispatch-plan-live-mma-accumulators p)))
             (and (string? pso) (fx> (string-length pso) 0)
                  (fx> rpt 0) (fx> gy 0) (fx> tgt 0) (fx> tm 0)
                  (fx>= sram 0) (fx>= live 0)
                  (flonum? us) (flfinite? us) (fl>= us 0.0))))
    #t #f))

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
       max-batch: (max-b 4096)
       requires-half-staging?: (req-half? #f)
       uses-matrix-engine?: (mma? #f))
  (let* ((sram (compute-tile-sram-bytes family tile-m stripe-n tile-k bank-pad staged-weights 2))
         (live (compute-live-mma-accumulators family tile-m stripe-n warps-per-tg staged-weights 8 8 acc-prec)))
    (make-tile-kernel-descriptor
      feature-name implementation-name family op-kind weight-dtype pso-name
      tile-m tile-n stripe-n tile-k bank-pad staged-weights tg-threads warps-per-tg
      sram live acc-prec a-reuse cov-mode min-b max-b req-half? mma?)))

;; Fail-closed algebraic constructor enforcing full `tile-kernel-descriptor-coherent?`.
(def (make-checked-algebraic-tile-descriptor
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
       max-batch: (max-b 4096)
       requires-half-staging?: (req-half? #f)
       uses-matrix-engine?: (mma? #f))
  (let ((d (make-algebraic-tile-descriptor
             feature-name implementation-name family op-kind weight-dtype pso-name
             tile-m tile-n tile-k tg-threads
             stripe-n: stripe-n bank-pad: bank-pad staged-weights: staged-weights
             warps-per-tg: warps-per-tg accumulator-precision: acc-prec
             operand-a-reuse: a-reuse batch-coverage-mode: cov-mode
             min-batch: min-b max-batch: max-b
             requires-half-staging?: req-half? uses-matrix-engine?: mma?)))
    (unless (tile-kernel-descriptor-coherent? d)
      (error "tile-lang/contract: incoherent tile-kernel-descriptor" family op-kind pso-name))
    d))

(for-each force-object
          (list TileOperatorSymbol TileFamilySymbol BatchCoverageModeSymbol
                RecurrentCommitPolicySymbol NonNegativeInt PositiveInt
                TileKernelDescriptorContract TileEngineContract))
