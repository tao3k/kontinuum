;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Shannon Entropy-Weighted Non-Uniform Per-Layer Residency Quota Policy &
;;; Cross-Scope Intersection Adaptive `DefaultPersistentScope` Contract
;;; (`std/lease/entropy-weighted-layer-quota.ss`).
;;;
;;; Mirrors Lean 4 `EntropyWeightedLayerQuotaResidencySafety.lean` (ELQ-1..5,
;;; `RED-NEG-ELQ-1..8`) and `IcsEntropyWeightedLayerQuotaSpec.lean` 1:1:
;;;   - Inherits cleanly from `PercentageQuotaEnvelopePolicy.` via `:clan/poo`
;;;     prototype composition (all Org/GQL/Lineage/DRed C4 mixins preserved).
;;;   - Enforces sealed `:clan/poo/type` `Record` contracts fail-closed.
;;;   - Dispatches per-layer Shannon entropy computation, heterogeneous cap
;;;     allocation, shrink-before-grow admission, unified per-layer DefaultCore
;;;     floor sizing, and cross-scope intersection expert promotion via genuine
;;;     CLOS-MOP (`.defgeneric` / `.defmethod`).
;;;   - Strictly ZERO hardcoded layer indices, domain names, or model paths.
;;;   - Strictly `STD_IMPORTS_HIGHER = 0`.

(import (only-in :clan/poo/object .def .o .@ .cc .mix object?)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defgeneric .defmethod prototype)
        (only-in :clan/poo/type define-type Type. Record validate element?)
        (only-in :tao3k/kontinuum/std/contracts/objects trace-slot-dependencies)
        (only-in :tao3k/kontinuum/std/protocols/dispatch-guard
                 make-clos-revision-guard
                 clos-dispatch-guard-coherent?)
        "./temporal-scope-expert-quota.ss")

(export
  EntropyLayerQuotaPolicyContract
  EntropyWeightedLayerQuotaPolicy.
  derive-entropy-weighted-layer-quota-policy
  layer-quota-policy-shannon-entropy-q16 layer-quota-policy-shannon-entropy-q16$clos-generic
  layer-quota-policy-layer-weight layer-quota-policy-layer-weight$clos-generic
  layer-quota-policy-allocate-caps layer-quota-policy-allocate-caps$clos-generic
  layer-quota-policy-wired-bytes layer-quota-policy-wired-bytes$clos-generic
  layer-quota-policy-shrink-mid-caps layer-quota-policy-shrink-mid-caps$clos-generic
  layer-quota-policy-rebalance-admissible? layer-quota-policy-rebalance-admissible?$clos-generic
  layer-quota-policy-default-cap layer-quota-policy-default-cap$clos-generic
  layer-quota-policy-select-cross-scope-default-experts layer-quota-policy-select-cross-scope-default-experts$clos-generic
  layer-quota-policy-shannon-entropy-q16-guarded
  layer-quota-policy-layer-weight-guarded
  layer-quota-policy-allocate-caps-guarded
  layer-quota-policy-wired-bytes-guarded
  layer-quota-policy-shrink-mid-caps-guarded
  layer-quota-policy-rebalance-admissible-guarded?
  layer-quota-policy-default-cap-guarded
  layer-quota-policy-select-cross-scope-default-experts-guarded
  entropy-layer-quota-policy-slot-dependencies)

(declare (block) (standard-bindings) (extended-bindings))

(def +elq-q16-one+ 65536)
(def +elq-ln2+     0.6931471805599453)

;; ============================================================================
;; 1. Sealed `:clan/poo/type` `Record` Contract & Prototype Refinement
;; ============================================================================

(def (%pos-fixnum? x) (and (fixnum? x) (fx> x 0)))
(def (%nonneg-fixnum? x) (and (fixnum? x) (fx>= x 0)))
(def (%ratio-gt-one-q16? x) (and (fixnum? x) (fx> x +elq-q16-one+)))
(def (%gamma-q16? x) (and (fixnum? x) (fx>= x +elq-q16-one+) (fx<= x 262144)))

(define-type (PositiveFixnumType @ Type.) .element?: %pos-fixnum?)
(define-type (NonNegFixnumType @ Type.)   .element?: %nonneg-fixnum?)
(define-type (MaxRatioQ16Type @ Type.)    .element?: %ratio-gt-one-q16?)
(define-type (GammaQ16Type @ Type.)       .element?: %gamma-q16?)

(define-type EntropyLayerQuotaPolicyContract
  (.cc (Record min-layer-cap:              [PositiveFixnumType]
               max-layer-cap-ratio-q16:    [MaxRatioQ16Type]
               entropy-gamma-q16:          [GammaQ16Type]
               cold-miss-boost-q16:        [NonNegFixnumType]
               min-rebalance-samples:      [PositiveFixnumType]
               rebalance-hysteresis-slots: [PositiveFixnumType]
               cross-scope-min-support:    [PositiveFixnumType])
       identity: 'std/lease/entropy-layer-quota-policy-contract))

(.def (EntropyWeightedLayerQuotaPolicy. @ PercentageQuotaEnvelopePolicy.)
  policy-id:                  'entropy-weighted-heterogeneous-layer-quota-policy
  min-default-slots:          4
  min-layer-cap:              14
  max-layer-cap-ratio-q16:    117965 ;; ~1.80x uniform cap ceiling (bounded <= n-experts)
  entropy-gamma-q16:          196608 ;; 3.0x perplexity contrast within [min-layer-cap .. max-cap]
  cold-miss-boost-q16:        65536  ;; 1.00x weight on empirical cold-miss tail mass
  min-rebalance-samples:      512    ;; minimum router samples per layer before rebalancing
  rebalance-hysteresis-slots: 4      ;; avoid per-turn thrash; rebalance only on >= 4-slot shift
  cross-scope-min-support:    2)     ;; >= 2 distinct scopes required for universal DefaultCore

(def (derive-entropy-weighted-layer-quota-policy (overlay : :t := #f))
  (let* ((base   EntropyWeightedLayerQuotaPolicy.)
         (merged (if (and overlay (object? overlay) (not (eq? overlay base)))
                   (.mix overlay base)
                   base)))
    (validate PercentageQuotaPolicyContract merged)
    (validate EntropyLayerQuotaPolicyContract merged)
    merged))

;; ============================================================================
;; 2. Pure Mathematical Helpers (1:1 with Lean 4 `EntropyWeightedLayerQuotaResidencySafety`)
;; ============================================================================

(def (%elq-wired-bytes (caps : :vector) (strides : :vector)) => :integer
  (let ((n (fxmin (vector-length caps) (vector-length strides))))
    (let lp ((i 0) (acc 0))
      (if (fx>= i n)
        acc
        (lp (fx+ i 1) (+ acc (* (:- (vector-ref caps i) :fixnum)
                                (:- (vector-ref strides i) :integer))))))))

(def (%elq-log2 (x : :flonum)) => :flonum
  (if (fl<= x 0.0)
    0.0
    (let norm ((v x) (k 0))
      (cond
        ((fl>= v 2.0) (norm (fl* v 0.5) (fx+ k 1)))
        ((fl<  v 1.0) (norm (fl* v 2.0) (fx- k 1)))
        (else
         (let* ((t  (fl/ (fl- v 1.0) (fl+ v 1.0)))
                (t2 (fl* t t))
                (s  (fl+ 1.0
                         (fl* t2 (fl+ 0.3333333333333333
                                      (fl* t2 (fl+ 0.2
                                                   (fl* t2 (fl+ 0.14285714285714285
                                                                (fl* t2 0.1111111111111111)))))))))
                (lnv (fl* 2.0 (fl* t s))))
           (fl+ (exact->inexact k) (fl/ lnv +elq-ln2+))))))))

(def (%elq-exp2 (y : :flonum)) => :flonum
  (let* ((k  (inexact->exact (floor y)))
         (f  (fl- y (exact->inexact k)))
         (u  (fl* f +elq-ln2+))
         (p6 (fl+ 0.008333333333333333 (fl* u 0.001388888888888889)))
         (p5 (fl+ 0.041666666666666664 (fl* u p6)))
         (p4 (fl+ 0.16666666666666666 (fl* u p5)))
         (p3 (fl+ 0.5 (fl* u p4)))
         (p2 (fl+ 1.0 (fl* u p3)))
         (eu (fl+ 1.0 (fl* u p2))))
    (let scale ((v eu) (rem k))
      (cond
        ((fx> rem 0) (scale (fl* v 2.0) (fx- rem 1)))
        ((fx< rem 0) (scale (fl* v 0.5) (fx+ rem 1)))
        (else v)))))

(def (%elq-shannon-entropy-q16 (counts : :s32vector)) => :fixnum
  (let ((n (s32vector-length counts))
        (tot 0))
    (do ((i 0 (fx+ i 1))) ((fx>= i n))
      (let ((c (s32vector-ref counts i)))
        (when (fx> c 0) (set! tot (fx+ tot c)))))
    (if (fx<= tot 0)
      0
      (let ((ftot (exact->inexact tot))
            (h 0.0))
        (do ((i 0 (fx+ i 1))) ((fx>= i n))
          (let ((c (s32vector-ref counts i)))
            (when (fx> c 0)
              (let ((p (fl/ (exact->inexact c) ftot)))
                (set! h (fl- h (fl* p (%elq-log2 p))))))))
        (fxmax 0 (inexact->exact (floor (fl* h 65536.0))))))))

(def (%elq-layer-weight (counts : :s32vector) (cold-misses : :fixnum)
                        (gamma-q16 : :fixnum) (cold-boost-q16 : :fixnum)) => :fixnum
  (let* ((hq16 (%elq-shannon-entropy-q16 counts))
         (h-fl (fl/ (exact->inexact hq16) 65536.0))
         (g-fl (fl/ (exact->inexact (fxmax +elq-q16-one+ gamma-q16)) 65536.0))
         ;; Effective support / perplexity `2^(H(l) * gamma/2)` (zero libm dependency!).
         (neff (%elq-exp2 (fl* h-fl (fl* 0.5 g-fl))))
         (base-w (fxmax 1 (inexact->exact (floor (fl* neff 1024.0)))))
         (miss-w (if (and (fx> cold-misses 0) (fx> cold-boost-q16 0))
                   (quotient (* cold-misses 128 cold-boost-q16) +elq-q16-one+)
                   0)))
    (fxmax 1 (fxmin 100000000 (fx+ base-w (:- miss-w :fixnum))))))

;; Sort layer indices descending by `(weight, -index)` for deterministic remainder tie-break.
(def (%elq-sort-indices-desc (weights : :vector)) => :list
  (let ((n (vector-length weights)))
    (let lp ((i 0) (acc '()))
      (if (fx>= i n)
        acc
        (let ((wi (:- (vector-ref weights i) :fixnum)))
          (lp (fx+ i 1)
              (let ins ((ys acc))
                (if (or (null? ys)
                        (let ((wy (:- (vector-ref weights (car ys)) :fixnum)))
                          (or (fx> wi wy) (and (fx= wi wy) (fx< i (car ys))))))
                  (cons i ys)
                  (cons (car ys) (ins (cdr ys)))))))))))

(def (%elq-all-positive-strides? (strides : :vector)) => :boolean
  (let ((nl (vector-length strides)))
    (and (fx> nl 0)
         (let lp ((l 0))
           (cond
             ((fx>= l nl) #t)
             ((<= (:- (vector-ref strides l) :integer) 0) #f)
             (else (lp (fx+ l 1))))))))

;; Exact 1:1 implementation of Lean 4 `allocateEntropyLayerCaps`:
;;   1. Fail-closed to `#f` when envelope invalid (`top-k <= 0`, `cap-min < top-k`,
;;      `cap-max > n-experts`, `cap-min > cap-max`, any `stride <= 0`,
;;      `total-budget-bytes < 0`, or `baseBytes > totalBudgetBytes`).
;;   2. Seeds every layer at `cap-min`, runs proportional extra-slot pass guarded by
;;      `remBytes`, then runs 1-by-1 rounding remainder pass ordered by weight desc.
(def (%elq-allocate-caps
       (weights : :vector) (strides : :vector)
       (total-budget-bytes : :integer)
       (n-experts : :fixnum) (top-k : :fixnum)
       (cap-min : :fixnum) (cap-max : :fixnum))
  (let ((nl (vector-length weights)))
    (cond
      ((or (fx<= nl 0) (not (fx= nl (vector-length strides)))
           (< total-budget-bytes 0)
           (not (%elq-all-positive-strides? strides))
           (fx<= top-k 0) (fx< cap-min top-k)
           (fx> cap-max n-experts) (fx> cap-min cap-max))
       #f)
      (else
       (let* ((caps (make-vector nl cap-min))
              (base-b (%elq-wired-bytes caps strides)))
         (if (> base-b total-budget-bytes)
           #f
           (let* ((rem0 (- total-budget-bytes base-b))
                  (rem  rem0)
                  (tot-w (let lp ((l 0) (s 0))
                           (if (fx>= l nl) s
                             (lp (fx+ l 1) (+ s (fxmax 0 (:- (vector-ref weights l) :fixnum))))))))
             ;; Pass 1: unbiased proportional extra slots from immutable `rem0` (strictly byte-guarded!)
             (when (> tot-w 0)
               (do ((l 0 (fx+ l 1))) ((fx>= l nl))
                 (let* ((st (:- (vector-ref strides l) :integer))
                        (w  (fxmax 0 (:- (vector-ref weights l) :fixnum)))
                        (c  (:- (vector-ref caps l) :fixnum))
                        (hd (fx- cap-max c)))
                   (when (and (> st 0) (fx> hd 0) (> rem 0))
                     (let* ((ideal-b (quotient (* rem0 w) tot-w))
                            (ideal-s (quotient ideal-b st))
                            (max-aff (quotient rem st))
                            (add     (min hd (min ideal-s max-aff))))
                       (when (> add 0)
                         (vector-set! caps l (fx+ c (:- add :fixnum)))
                         (set! rem (- rem (* add st)))))))))
             ;; Pass 2: byte-guarded 1-by-1 sweep in descending weight order (multi-round until saturated)
             (let ((order (%elq-sort-indices-desc weights)))
               (let sweep ()
                 (let ((progressed? #f))
                   (for-each
                     (lambda (l)
                       (let* ((c  (:- (vector-ref caps l) :fixnum))
                              (st (:- (vector-ref strides l) :integer)))
                         (when (and (fx< c cap-max) (> st 0) (<= st rem))
                           (vector-set! caps l (fx+ c 1))
                           (set! rem (- rem st))
                           (set! progressed? #t))))
                     order)
                   (when progressed? (sweep)))))
             caps)))))))

;; Cross-Scope Intersection selector for `DefaultPersistentScope.` slots `[0 .. dcap - 1]`.
;; `scope-hists` is a list of `s32vector(E)` (one per distinct observed scope for layer `l`).
;; Returns sorted list of up to `dcap` expert IDs prioritizing universal cross-scope experts.
(def (%elq-select-cross-scope-defaults
       (scope-hists : :list) (fallback-scores : :t)
       (dcap : :fixnum) (n-experts : :fixnum) (min-support : :fixnum)) => :list
  (if (or (fx<= dcap 0) (fx<= n-experts 0))
    '()
    (let* ((n-scopes (length scope-hists))
           (req-supp (if (fx>= n-scopes min-support) min-support 1))
           (supp-v   (make-s32vector n-experts 0))
           (min-v    (make-s32vector n-experts 2147483647))
           (tot-v    (make-s32vector n-experts 0)))
      (for-each
        (lambda (hv)
          (when (s32vector? hv)
            (let ((m (fxmin n-experts (s32vector-length hv))))
              (do ((e 0 (fx+ e 1))) ((fx>= e m))
                (let ((sc (s32vector-ref hv e)))
                  (when (fx> sc 0)
                    (s32vector-set! supp-v e (fx+ (s32vector-ref supp-v e) 1))
                    (when (fx< sc (s32vector-ref min-v e))
                      (s32vector-set! min-v e sc))
                    (s32vector-set! tot-v e (fx+ (s32vector-ref tot-v e) sc))))))))
        scope-hists)
      (when (s32vector? fallback-scores)
        (let ((m (fxmin n-experts (s32vector-length fallback-scores))))
          (do ((e 0 (fx+ e 1))) ((fx>= e m))
            (let ((fs (s32vector-ref fallback-scores e)))
              (when (and (fx> fs 0) (fx= (s32vector-ref supp-v e) 0))
                (s32vector-set! min-v e fs)
                (s32vector-set! tot-v e fs))))))
      ;; Collect candidates with support >= req-supp first; pad with best remaining if < dcap.
      (let ((cands '()))
        (do ((e 0 (fx+ e 1))) ((fx>= e n-experts))
          (let* ((sp (s32vector-ref supp-v e))
                 (tt (s32vector-ref tot-v e))
                 (mn (if (fx> sp 0) (s32vector-ref min-v e) 0))
                 (tier (cond ((fx>= sp req-supp) 2)
                             ((fx> sp 0)         1)
                             ((fx> tt 0)         0)
                             (else              -1))))
            (when (fx>= tier 0)
              (set! cands (cons (vector e tier sp mn tt) cands)))))
        (let ((sorted
               (let lp ((r cands) (acc '()))
                 (if (null? r) acc
                   (lp (cdr r)
                       (let ins ((it (car r)) (ys acc))
                         (if (or (null? ys)
                                 (let ((a it) (b (car ys)))
                                   (or (fx> (vector-ref a 1) (vector-ref b 1))
                                       (and (fx= (vector-ref a 1) (vector-ref b 1))
                                            (or (fx> (vector-ref a 2) (vector-ref b 2))
                                                (and (fx= (vector-ref a 2) (vector-ref b 2))
                                                     (or (fx> (vector-ref a 3) (vector-ref b 3))
                                                         (and (fx= (vector-ref a 3) (vector-ref b 3))
                                                              (or (fx> (vector-ref a 4) (vector-ref b 4))
                                                                  (and (fx= (vector-ref a 4) (vector-ref b 4))
                                                                       (fx< (vector-ref a 0) (vector-ref b 0))))))))))))
                           (cons it ys)
                           (cons (car ys) (ins it (cdr ys))))))))))
          (let take ((xs sorted) (k dcap) (acc '()))
            (if (or (null? xs) (fx<= k 0))
              (reverse acc)
              (take (cdr xs) (fx- k 1) (cons (:- (vector-ref (car xs) 0) :fixnum) acc)))))))))

;; ============================================================================
;; 3. CLOS-MOP Generic Protocol (`.defgeneric` / `.defmethod`)
;; ============================================================================

(.defgeneric layer-quota-policy-shannon-entropy-q16 (policy counts-s32))
(.defgeneric layer-quota-policy-layer-weight (policy counts-s32 cold-misses))
(.defgeneric layer-quota-policy-allocate-caps
  (policy layer-weights-vec layer-strides-vec total-budget-bytes n-experts top-k))
(.defgeneric layer-quota-policy-wired-bytes (policy caps-vec strides-vec))
(.defgeneric layer-quota-policy-shrink-mid-caps (policy old-caps-vec new-caps-vec))
(.defgeneric layer-quota-policy-rebalance-admissible?
  (policy old-caps-vec new-caps-vec strides-vec total-budget-bytes submit-epoch comp-epoch))
(.defgeneric layer-quota-policy-default-cap (policy layer-cap))
(.defgeneric layer-quota-policy-select-cross-scope-default-experts
  (policy scope-hists fallback-scores default-cap n-experts))

(def (%elq-rebalance-admissible?
       old-caps-vec new-caps-vec strides-vec
       total-budget-bytes submit-epoch comp-epoch (hyst : :fixnum)) => :boolean
  (let ((nl (vector-length strides-vec)))
    (and (fx> nl 0)
         (vector? old-caps-vec) (vector? new-caps-vec)
         (fx= (vector-length old-caps-vec) nl)
         (fx= (vector-length new-caps-vec) nl)
         (>= total-budget-bytes 0)
         (%elq-all-positive-strides? strides-vec)
         (fx<= submit-epoch comp-epoch)
         (let lp ((l 0) (max-d 0) (wired 0))
           (if (fx>= l nl)
             (and (<= wired total-budget-bytes) (fx>= max-d hyst))
             (let ((oc (:- (vector-ref old-caps-vec l) :fixnum))
                   (nc (:- (vector-ref new-caps-vec l) :fixnum))
                   (st (:- (vector-ref strides-vec l) :integer)))
               (if (or (fx< oc 0) (fx< nc 1))
                 #f
                 (lp (fx+ l 1)
                     (fxmax max-d (fxabs (fx- nc oc)))
                     (+ wired (* nc st))))))))))

(without-observation
  (lambda ()
    (.defmethod (layer-quota-policy-shannon-entropy-q16
                  (_policy (prototype PercentageQuotaEnvelopePolicy.)) counts-s32)
      (%elq-shannon-entropy-q16 counts-s32))

    (.defmethod (layer-quota-policy-layer-weight
                  (_policy (prototype PercentageQuotaEnvelopePolicy.)) counts-s32 cold-misses)
      (%elq-layer-weight counts-s32 cold-misses 131072 32768))

    (.defmethod (layer-quota-policy-layer-weight
                  (policy (prototype EntropyWeightedLayerQuotaPolicy.)) counts-s32 cold-misses)
      (%elq-layer-weight
        counts-s32 cold-misses
        (:- (.@ policy entropy-gamma-q16) :fixnum)
        (:- (.@ policy cold-miss-boost-q16) :fixnum)))

    (.defmethod (layer-quota-policy-wired-bytes
                  (_policy (prototype PercentageQuotaEnvelopePolicy.)) caps-vec strides-vec)
      (%elq-wired-bytes caps-vec strides-vec))

    (.defmethod (layer-quota-policy-shrink-mid-caps
                  (_policy (prototype PercentageQuotaEnvelopePolicy.)) old-caps-vec new-caps-vec)
      (let* ((n (fxmin (vector-length old-caps-vec) (vector-length new-caps-vec)))
             (v (make-vector n 0)))
        (do ((i 0 (fx+ i 1))) ((fx>= i n) v)
          (vector-set! v i (fxmin (:- (vector-ref old-caps-vec i) :fixnum)
                                  (:- (vector-ref new-caps-vec i) :fixnum))))))

    ;; Base `PercentageQuotaEnvelopePolicy.` keeps uniform caps across all layers.
    (.defmethod (layer-quota-policy-allocate-caps
                  (_policy (prototype PercentageQuotaEnvelopePolicy.))
                  _layer-weights-vec layer-strides-vec
                  total-budget-bytes n-experts top-k)
      (let ((nl (vector-length layer-strides-vec)))
        (if (or (fx<= nl 0) (fx<= top-k 0) (< total-budget-bytes 0)
                (not (%elq-all-positive-strides? layer-strides-vec)))
          #f
          (let* ((sum-st (let lp ((l 0) (s 0))
                           (if (fx>= l nl) s (lp (fx+ l 1) (+ s (:- (vector-ref layer-strides-vec l) :integer))))))
                 (u-cap  (if (> sum-st 0) (min n-experts (quotient total-budget-bytes sum-st)) 0)))
            (if (< u-cap top-k)
              #f
              (make-vector nl (:- u-cap :fixnum)))))))

    ;; Specialized `EntropyWeightedLayerQuotaPolicy.` allocates heterogeneous per-layer caps
    ;; under exact global wired-byte conservation (`Σ cap[l] * stride[l] <= total-budget-bytes`).
    (.defmethod (layer-quota-policy-allocate-caps
                  (policy (prototype EntropyWeightedLayerQuotaPolicy.))
                  layer-weights-vec layer-strides-vec
                  total-budget-bytes n-experts top-k)
      (if (or (< total-budget-bytes 0)
              (not (%elq-all-positive-strides? layer-strides-vec)))
        #f
        (let* ((nl     (vector-length layer-strides-vec))
               (sum-st (let lp ((l 0) (s 0))
                         (if (fx>= l nl) s (lp (fx+ l 1) (+ s (:- (vector-ref layer-strides-vec l) :integer))))))
               (u-cap  (if (> sum-st 0) (min n-experts (quotient total-budget-bytes sum-st)) 0))
               (cmin   (fxmax top-k (fxmin (:- u-cap :fixnum) (:- (.@ policy min-layer-cap) :fixnum))))
               (rmax   (:- (quotient (* u-cap (:- (.@ policy max-layer-cap-ratio-q16) :fixnum)) +elq-q16-one+) :fixnum))
               (cmax   (fxmin n-experts (fxmax cmin rmax))))
          (%elq-allocate-caps
            layer-weights-vec layer-strides-vec total-budget-bytes
            n-experts top-k cmin cmax))))

    (.defmethod (layer-quota-policy-rebalance-admissible?
                  (_policy (prototype PercentageQuotaEnvelopePolicy.))
                  old-caps-vec new-caps-vec strides-vec
                  total-budget-bytes submit-epoch comp-epoch)
      (%elq-rebalance-admissible?
        old-caps-vec new-caps-vec strides-vec total-budget-bytes submit-epoch comp-epoch 2))

    (.defmethod (layer-quota-policy-rebalance-admissible?
                  (policy (prototype EntropyWeightedLayerQuotaPolicy.))
                  old-caps-vec new-caps-vec strides-vec
                  total-budget-bytes submit-epoch comp-epoch)
      (%elq-rebalance-admissible?
        old-caps-vec new-caps-vec strides-vec total-budget-bytes submit-epoch comp-epoch
        (:- (.@ policy rebalance-hysteresis-slots) :fixnum)))

    ;; Unified single-source per-layer `DefaultPersistentScope` cap (fixes `10` vs `9` discrepancy).
    (.defmethod (layer-quota-policy-default-cap
                  (policy (prototype PercentageQuotaEnvelopePolicy.)) layer-cap)
      (compute-default-scope-cap
        (:- layer-cap :fixnum)
        4
        (:- (.@ policy default-scope-pct-q16) :fixnum)))

    (.defmethod (layer-quota-policy-default-cap
                  (policy (prototype EntropyWeightedLayerQuotaPolicy.)) layer-cap)
      (compute-default-scope-cap
        (:- layer-cap :fixnum)
        (:- (.@ policy min-default-slots) :fixnum)
        (:- (.@ policy default-scope-pct-q16) :fixnum)))

    (.defmethod (layer-quota-policy-select-cross-scope-default-experts
                  (_policy (prototype PercentageQuotaEnvelopePolicy.))
                  scope-hists fallback-scores default-cap n-experts)
      (%elq-select-cross-scope-defaults
        scope-hists fallback-scores default-cap n-experts 2))

    (.defmethod (layer-quota-policy-select-cross-scope-default-experts
                  (policy (prototype EntropyWeightedLayerQuotaPolicy.))
                  scope-hists fallback-scores default-cap n-experts)
      (%elq-select-cross-scope-defaults
        scope-hists fallback-scores default-cap n-experts
        (:- (.@ policy cross-scope-min-support) :fixnum)))))

;; ============================================================================
;; 4. Revision-Guarded `Std.Protocols.DispatchGuard` Dispatchers (All 8 Generics)
;; ============================================================================

(def %elq-guard-entropy   (make-clos-revision-guard layer-quota-policy-shannon-entropy-q16$clos-generic))
(def %elq-guard-weight    (make-clos-revision-guard layer-quota-policy-layer-weight$clos-generic))
(def %elq-guard-alloc     (make-clos-revision-guard layer-quota-policy-allocate-caps$clos-generic))
(def %elq-guard-wired     (make-clos-revision-guard layer-quota-policy-wired-bytes$clos-generic))
(def %elq-guard-shrink    (make-clos-revision-guard layer-quota-policy-shrink-mid-caps$clos-generic))
(def %elq-guard-rebal     (make-clos-revision-guard layer-quota-policy-rebalance-admissible?$clos-generic))
(def %elq-guard-defcap    (make-clos-revision-guard layer-quota-policy-default-cap$clos-generic))
(def %elq-guard-cross     (make-clos-revision-guard layer-quota-policy-select-cross-scope-default-experts$clos-generic))

(def (%elq-default-policy? policy) => :boolean
  (eq? policy EntropyWeightedLayerQuotaPolicy.))

(def (%elq-base-policy? policy) => :boolean
  (eq? policy PercentageQuotaEnvelopePolicy.))

(def (layer-quota-policy-shannon-entropy-q16-guarded policy counts-s32)
  (if (and (or (%elq-default-policy? policy) (%elq-base-policy? policy))
           (clos-dispatch-guard-coherent? %elq-guard-entropy))
    (%elq-shannon-entropy-q16 counts-s32)
    (layer-quota-policy-shannon-entropy-q16 policy counts-s32)))

(def (layer-quota-policy-layer-weight-guarded policy counts-s32 cold-misses)
  (cond
    ((and (%elq-default-policy? policy) (clos-dispatch-guard-coherent? %elq-guard-weight))
     (%elq-layer-weight
       counts-s32 cold-misses
       (:- (.@ policy entropy-gamma-q16) :fixnum)
       (:- (.@ policy cold-miss-boost-q16) :fixnum)))
    ((and (%elq-base-policy? policy) (clos-dispatch-guard-coherent? %elq-guard-weight))
     (%elq-layer-weight counts-s32 cold-misses 131072 32768))
    (else
     (layer-quota-policy-layer-weight policy counts-s32 cold-misses))))

(def (layer-quota-policy-wired-bytes-guarded policy caps-vec strides-vec)
  (if (and (or (%elq-default-policy? policy) (%elq-base-policy? policy))
           (clos-dispatch-guard-coherent? %elq-guard-wired))
    (%elq-wired-bytes caps-vec strides-vec)
    (layer-quota-policy-wired-bytes policy caps-vec strides-vec)))

(def (layer-quota-policy-shrink-mid-caps-guarded policy old-caps-vec new-caps-vec)
  (if (and (or (%elq-default-policy? policy) (%elq-base-policy? policy))
           (clos-dispatch-guard-coherent? %elq-guard-shrink))
    (let* ((n (fxmin (vector-length old-caps-vec) (vector-length new-caps-vec)))
           (v (make-vector n 0)))
      (do ((i 0 (fx+ i 1))) ((fx>= i n) v)
        (vector-set! v i (fxmin (:- (vector-ref old-caps-vec i) :fixnum)
                                (:- (vector-ref new-caps-vec i) :fixnum)))))
    (layer-quota-policy-shrink-mid-caps policy old-caps-vec new-caps-vec)))

(def (layer-quota-policy-allocate-caps-guarded
       policy layer-weights-vec layer-strides-vec total-budget-bytes n-experts top-k)
  (cond
    ((and (%elq-default-policy? policy) (clos-dispatch-guard-coherent? %elq-guard-alloc))
     (if (or (< total-budget-bytes 0)
             (not (%elq-all-positive-strides? layer-strides-vec)))
       #f
       (let* ((nl     (vector-length layer-strides-vec))
              (sum-st (let lp ((l 0) (s 0))
                        (if (fx>= l nl) s (lp (fx+ l 1) (+ s (:- (vector-ref layer-strides-vec l) :integer))))))
              (u-cap  (if (> sum-st 0) (min n-experts (quotient total-budget-bytes sum-st)) 0))
              (cmin   (fxmax top-k (fxmin (:- u-cap :fixnum) (:- (.@ policy min-layer-cap) :fixnum))))
              (rmax   (:- (quotient (* u-cap (:- (.@ policy max-layer-cap-ratio-q16) :fixnum)) +elq-q16-one+) :fixnum))
              (cmax   (fxmin n-experts (fxmax cmin rmax))))
         (%elq-allocate-caps
           layer-weights-vec layer-strides-vec total-budget-bytes
           n-experts top-k cmin cmax))))
    ((and (%elq-base-policy? policy) (clos-dispatch-guard-coherent? %elq-guard-alloc))
     (let ((nl (vector-length layer-strides-vec)))
       (if (or (fx<= nl 0) (fx<= top-k 0) (< total-budget-bytes 0)
               (not (%elq-all-positive-strides? layer-strides-vec)))
         #f
         (let* ((sum-st (let lp ((l 0) (s 0))
                          (if (fx>= l nl) s (lp (fx+ l 1) (+ s (:- (vector-ref layer-strides-vec l) :integer))))))
                (u-cap  (if (> sum-st 0) (min n-experts (quotient total-budget-bytes sum-st)) 0)))
           (if (< u-cap top-k)
             #f
             (make-vector nl (:- u-cap :fixnum)))))))
    (else
     (layer-quota-policy-allocate-caps
       policy layer-weights-vec layer-strides-vec total-budget-bytes n-experts top-k))))

(def (layer-quota-policy-rebalance-admissible-guarded?
       policy old-caps-vec new-caps-vec strides-vec
       total-budget-bytes submit-epoch comp-epoch)
  (cond
    ((and (%elq-default-policy? policy) (clos-dispatch-guard-coherent? %elq-guard-rebal))
     (%elq-rebalance-admissible?
       old-caps-vec new-caps-vec strides-vec total-budget-bytes submit-epoch comp-epoch
       (:- (.@ policy rebalance-hysteresis-slots) :fixnum)))
    ((and (%elq-base-policy? policy) (clos-dispatch-guard-coherent? %elq-guard-rebal))
     (%elq-rebalance-admissible?
       old-caps-vec new-caps-vec strides-vec total-budget-bytes submit-epoch comp-epoch 2))
    (else
     (layer-quota-policy-rebalance-admissible?
       policy old-caps-vec new-caps-vec strides-vec total-budget-bytes submit-epoch comp-epoch))))

(def (layer-quota-policy-default-cap-guarded policy layer-cap)
  (cond
    ((and (%elq-default-policy? policy) (clos-dispatch-guard-coherent? %elq-guard-defcap))
     (compute-default-scope-cap
       (:- layer-cap :fixnum)
       (:- (.@ policy min-default-slots) :fixnum)
       (:- (.@ policy default-scope-pct-q16) :fixnum)))
    ((and (%elq-base-policy? policy) (clos-dispatch-guard-coherent? %elq-guard-defcap))
     (compute-default-scope-cap
       (:- layer-cap :fixnum)
       4
       (:- (.@ policy default-scope-pct-q16) :fixnum)))
    (else
     (layer-quota-policy-default-cap policy layer-cap))))

(def (layer-quota-policy-select-cross-scope-default-experts-guarded
       policy scope-hists fallback-scores default-cap n-experts)
  (cond
    ((and (%elq-default-policy? policy) (clos-dispatch-guard-coherent? %elq-guard-cross))
     (%elq-select-cross-scope-defaults
       scope-hists fallback-scores default-cap n-experts
       (:- (.@ policy cross-scope-min-support) :fixnum)))
    ((and (%elq-base-policy? policy) (clos-dispatch-guard-coherent? %elq-guard-cross))
     (%elq-select-cross-scope-defaults
       scope-hists fallback-scores default-cap n-experts 2))
    (else
     (layer-quota-policy-select-cross-scope-default-experts
       policy scope-hists fallback-scores default-cap n-experts))))

(def (entropy-layer-quota-policy-slot-dependencies
       (policy : :t := EntropyWeightedLayerQuotaPolicy.)) => :list
  (let-values (((_res deps)
                (trace-slot-dependencies
                  (lambda ()
                    (list (.@ policy policy-id)
                          (.@ policy min-layer-cap)
                          (.@ policy max-layer-cap-ratio-q16)
                          (.@ policy entropy-gamma-q16)
                          (.@ policy cold-miss-boost-q16)
                          (.@ policy min-rebalance-samples)
                          (.@ policy rebalance-hysteresis-slots)
                          (.@ policy cross-scope-min-support)
                          (.@ policy default-scope-pct-q16)
                          (.@ policy min-default-slots))))))
    deps))
