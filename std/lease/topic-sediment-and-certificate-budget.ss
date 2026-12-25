;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Engineering Rules & POO Policies `ND-13a..13d`: Cross-Session Signed
;;; Topic-Cluster Sediment & Temporal-Decay Evolution, Certificate-Stratified
;;; POO Residency Budgets & Triple-Accelerator Closed-Loop Parity, and Bounded
;;; Zero-Eviction Markov Next-Topic `MADV_WILLNEED` Prefetch
;;; (`std/lease/topic-sediment-and-certificate-budget.ss`).
;;;
;;; Formal Grounding:
;;;   - Pure Lean 4 (`LeanPoo.C4.VerifiedOrder` + `LeanPoo.Proof.Patch`):
;;;     `dev/proofs/lean/InferenceContextSystem/TopicSedimentDecayAndCertificateBudgetSafety.lean`
;;;   - Two-Layer `LeanPoo.Quint` (`IcsRegistry` 65/65, 8 mutants):
;;;     `dev/proofs/lean/QuintProjection/IcsTopicSedimentDecayAndCertificateBudgetSpec.lean`
;;;
;;; Strictly pure Tier-1 Std SSOT: ZERO `reasoning/*`, ZERO `runtime/*`,
;;; ZERO `models/*`, ZERO C/FFI, ZERO I/O, ZERO domain/model hardcodes.

(import (only-in :clan/poo/object .def .@ .has? .mix)
        :tao3k/kontinuum/std/lease/pre-mount-hydration-and-topic-lifecycle)

(export
  +nd13-topic-sediment-schema-ver+
  +nd13-q16-one+
  +nd13-zero-ulp-floor-q16+
  +nd13-argmax-floor-q16+
  +nd13-bounded-kl-floor-q16+
  +nd13-min-res-floor-q16+
  +nd13-default-max-topic-entries+
  +nd13-default-max-age-turns+
  +nd13-default-decay-half-life-turns+
  +nd13-default-min-decayed-score+
  +nd13-default-max-transitions+
  +nd13-default-max-topk-per-layer+
  +nd13-default-markov-min-trans+
  +nd13-default-markov-max-prefetch-per-layer+
  (struct-out nd13-sediment-config)
  (struct-out nd13-cert-residency-budget)
  TopicSedimentPolicy.
  ZeroUlpResidencyMixin.
  ArgmaxResidencyMixin.
  BoundedKlResidencyMixin.
  nd13-resolve-sediment-config
  nd13-topic-sediment-load-admissible?
  nd13-temporal-decay-shift
  nd13-decayed-score
  nd13-topic-entry-expired?
  nd13-topic-registry-evict-needed?
  nd13-effective-cert-rank
  nd13-select-cert-residency-mixin
  nd13-resolve-cert-residency-budget
  nd13-tri-accel-parity?
  nd13-markov-prefetch-admissible?)

(declare (block) (standard-bindings) (extended-bindings))

(def +nd13-topic-sediment-schema-ver+              1)
(def +nd13-q16-one+                            65536)
(def +nd13-zero-ulp-floor-q16+                 65536)
(def +nd13-argmax-floor-q16+                   52431) ;; 80.00%
(def +nd13-bounded-kl-floor-q16+               45431) ;; 69.32% (>= 60% floor)
(def +nd13-min-res-floor-q16+                  39322) ;; 60.00%
(def +nd13-default-max-topic-entries+             64)
(def +nd13-default-max-age-turns+                256)
(def +nd13-default-decay-half-life-turns+         32)
(def +nd13-default-min-decayed-score+              1)
(def +nd13-default-max-transitions+              128)
(def +nd13-default-max-topk-per-layer+            16)
(def +nd13-default-markov-min-trans+               1)
(def +nd13-default-markov-max-prefetch-per-layer+  4)

(defstruct nd13-sediment-config
  ((max-topic-entries            : :fixnum)
   (max-age-turns                : :fixnum)
   (decay-half-life-turns        : :fixnum)
   (min-decayed-score            : :fixnum)
   (max-transitions              : :fixnum)
   (max-topk-per-layer           : :fixnum)
   (markov-min-trans-count       : :fixnum)
   (markov-max-prefetch-per-layer : :fixnum)
   (enable-topic-sediment-persist? : :boolean)
   (enable-markov-prefetch?      : :boolean))
  transparent: #t
  final: #t)

(defstruct nd13-cert-residency-budget
  ((eff-rank          : :fixnum)
   (res-mass-floor-q16 : :fixnum)
   (b1-prune-allowed? : :boolean)
   (promote-hyst      : :fixnum)
   (prefetch-k        : :fixnum)
   (reclaim-scale-q16 : :fixnum))
  transparent: #t
  final: #t)

;; ============================================================================
;; 1. Declarative POO Prototypes & Certificate-Stratified Residency Mixins
;; ============================================================================

(.def (TopicSedimentPolicy. @ TopicLifecyclePolicy.)
  max-topic-entries:             +nd13-default-max-topic-entries+
  max-age-turns:                 +nd13-default-max-age-turns+
  decay-half-life-turns:         +nd13-default-decay-half-life-turns+
  min-decayed-score:             +nd13-default-min-decayed-score+
  max-transitions:               +nd13-default-max-transitions+
  max-topk-per-layer:            +nd13-default-max-topk-per-layer+
  markov-min-trans-count:        +nd13-default-markov-min-trans+
  markov-max-prefetch-per-layer: +nd13-default-markov-max-prefetch-per-layer+
  enable-topic-sediment-persist?: #t
  enable-markov-prefetch?:       #t)

(.def ZeroUlpResidencyMixin.
  cert-rank:          2
  res-mass-floor-q16: +nd13-zero-ulp-floor-q16+
  b1-prune-allowed?:  #f
  promote-hyst:       2
  prefetch-k:         6
  reclaim-scale-q16:  +nd13-q16-one+)

(.def ArgmaxResidencyMixin.
  cert-rank:          1
  res-mass-floor-q16: +nd13-argmax-floor-q16+
  b1-prune-allowed?:  #f
  promote-hyst:       2
  prefetch-k:         4
  reclaim-scale-q16:  +nd13-q16-one+)

(.def BoundedKlResidencyMixin.
  cert-rank:          0
  res-mass-floor-q16: +nd13-bounded-kl-floor-q16+
  b1-prune-allowed?:  #t
  promote-hyst:       3
  prefetch-k:         3
  reclaim-scale-q16:  49152) ;; 75% dynamic reclaim churn reduction under calm BoundedKl

(def (nd13-resolve-sediment-config policy) => nd13-sediment-config
  (let* ((eff  (if (and policy (not (eq? policy TopicSedimentPolicy.)))
                 (.mix policy TopicSedimentPolicy.)
                 TopicSedimentPolicy.))
         (mte  (if (.has? eff max-topic-entries) (:- (.@ eff max-topic-entries) :fixnum) +nd13-default-max-topic-entries+))
         (mat  (if (.has? eff max-age-turns) (:- (.@ eff max-age-turns) :fixnum) +nd13-default-max-age-turns+))
         (hl   (if (.has? eff decay-half-life-turns) (:- (.@ eff decay-half-life-turns) :fixnum) +nd13-default-decay-half-life-turns+))
         (mds  (if (.has? eff min-decayed-score) (:- (.@ eff min-decayed-score) :fixnum) +nd13-default-min-decayed-score+))
         (mtr  (if (.has? eff max-transitions) (:- (.@ eff max-transitions) :fixnum) +nd13-default-max-transitions+))
         (mtk  (if (.has? eff max-topk-per-layer) (:- (.@ eff max-topk-per-layer) :fixnum) +nd13-default-max-topk-per-layer+))
         (mmt  (if (.has? eff markov-min-trans-count) (:- (.@ eff markov-min-trans-count) :fixnum) +nd13-default-markov-min-trans+))
         (mmp  (if (.has? eff markov-max-prefetch-per-layer) (:- (.@ eff markov-max-prefetch-per-layer) :fixnum) +nd13-default-markov-max-prefetch-per-layer+))
         (per? (if (.has? eff enable-topic-sediment-persist?) (and (.@ eff enable-topic-sediment-persist?) #t) #t))
         (mkv? (if (.has? eff enable-markov-prefetch?) (and (.@ eff enable-markov-prefetch?) #t) #t)))
    (make-nd13-sediment-config
      (fxmax 1 mte)
      (fxmax 1 mat)
      (fxmax 1 hl)
      (fxmax 0 mds)
      (fxmax 1 mtr)
      (fxmax 1 (fxmin 64 mtk))
      (fxmax 1 mmt)
      (fxmax 0 (fxmin 16 mmp))
      per? mkv?)))

;; ============================================================================
;; 2. Bit-Identical Lean 4 Guards (`ND-13a..13c`)
;; ============================================================================

;; `ND-13a`: Fail-closed signed topic-sediment load guard.
(def (nd13-topic-sediment-load-admissible?
       (file-ver : :fixnum)
       (file-model-digest : :integer)
       (req-model-digest : :integer)
       (file-layers : :fixnum)
       (req-layers : :fixnum)
       (file-experts : :fixnum)
       (req-experts : :fixnum)
       (file-tenant : :integer)
       (req-tenant : :integer)
       (file-slot : :fixnum)
       (req-slot : :fixnum)
       (file-epoch : :fixnum)
       (live-epoch : :fixnum)) => :boolean
  (and (fx= file-ver +nd13-topic-sediment-schema-ver+)
       (not (= req-model-digest 0))
       (= file-model-digest req-model-digest)
       (fx> req-layers 0)
       (fx= file-layers req-layers)
       (fx> req-experts 0)
       (fx= file-experts req-experts)
       (= file-tenant req-tenant)
       (fx= file-slot req-slot)
       (fx= file-epoch live-epoch)))

;; `ND-13a`: Deterministic temporal decay shift `min(16, floor(age / max(1, half-life)))`.
(def (nd13-temporal-decay-shift (age-turns : :fixnum) (half-life-turns : :fixnum)) => :fixnum
  (let ((a  (fxmax 0 age-turns))
        (hl (fxmax 1 half-life-turns)))
    (fxmin 16 (fxquotient a hl))))

;; `ND-13a`: Monotone non-increasing decayed footprint score (`0` beyond `max-age-turns`).
(def (nd13-decayed-score
       (raw-score : :fixnum)
       (age-turns : :fixnum)
       (half-life-turns : :fixnum)
       (max-age-turns : :fixnum)) => :fixnum
  (cond
    ((fx<= raw-score 0) 0)
    ((fx< age-turns 0) 0)
    ((fx> age-turns max-age-turns) 0)
    (else (fxarithmetic-shift-right raw-score (nd13-temporal-decay-shift age-turns half-life-turns)))))

;; `ND-13a`: Topic cluster expiry predicate (clock-skew, age overflow, or decayed mass below min).
(def (nd13-topic-entry-expired?
       (turns-now : :fixnum)
       (last-seen-turn : :fixnum)
       (max-age-turns : :fixnum)
       (peak-decayed-score : :fixnum)
       (min-decayed-score : :fixnum)) => :boolean
  (or (fx< turns-now last-seen-turn)
      (fx> (fx- turns-now last-seen-turn) max-age-turns)
      (fx< peak-decayed-score min-decayed-score)))

;; `ND-13a`: Bounded registry eviction check (`entry-count > max-entries`).
(def (nd13-topic-registry-evict-needed? (entry-count : :fixnum) (max-entries : :fixnum)) => :boolean
  (fx> entry-count max-entries))

;; `ND-13b`: Effective certificate rank (`min(2, max(caller-floor-rank, gov-rank))`).
(def (nd13-effective-cert-rank (caller-floor-rank : :fixnum) (gov-rank : :fixnum)) => :fixnum
  (fxmin 2 (fxmax 0 (fxmax caller-floor-rank gov-rank))))

;; `ND-13b`: Select certificate-stratified POO residency mixin for rank in `{0, 1, 2}`.
(def (nd13-select-cert-residency-mixin (cert-rank : :fixnum))
  (cond
    ((fx>= cert-rank 2) ZeroUlpResidencyMixin.)
    ((fx= cert-rank 1)  ArgmaxResidencyMixin.)
    (else               BoundedKlResidencyMixin.)))

;; `ND-13b`: Resolve certificate-stratified POO residency budget via `.mix` (zero self-mix!).
(def (nd13-resolve-cert-residency-budget base-policy (caller-floor-rank : :fixnum) (gov-rank : :fixnum))
  => nd13-cert-residency-budget
  (let* ((eff-r (nd13-effective-cert-rank caller-floor-rank gov-rank))
         (mx    (nd13-select-cert-residency-mixin eff-r))
         (comp  (if (and base-policy (not (eq? base-policy mx)))
                  (.mix mx base-policy)
                  mx))
         (flr   (:- (.@ comp res-mass-floor-q16) :fixnum))
         (b1?   (and (.@ comp b1-prune-allowed?) #t))
         (hyst  (:- (.@ comp promote-hyst) :fixnum))
         (pk    (:- (.@ comp prefetch-k) :fixnum))
         (rsc   (:- (.@ comp reclaim-scale-q16) :fixnum)))
    (make-nd13-cert-residency-budget
      eff-r
      (if (fx>= eff-r 2)
        +nd13-zero-ulp-floor-q16+
        (fxmax +nd13-min-res-floor-q16+ (fxmin +nd13-q16-one+ flr)))
      (and (fx= eff-r 0) b1?)
      (fxmax 1 hyst)
      (fxmax 1 (fxmin 16 pk))
      (fxmax 16384 (fxmin +nd13-q16-one+ rsc)))))

;; `ND-13b`: Triple-accelerator closed-loop certificate parity check.
(def (nd13-tri-accel-parity?
       (eff-rank : :fixnum)
       (cs32-rank : :fixnum)
       (holo-rank : :fixnum)
       (slab-rank : :fixnum)
       (cs32-attached? : :boolean)
       (holo-attached? : :boolean)
       (slab-attached? : :boolean)) => :boolean
  (and (or (not cs32-attached?) (fx= cs32-rank eff-rank))
       (or (not holo-attached?) (fx= holo-rank eff-rank))
       (or (not slab-attached?) (fx= slab-rank eff-rank))))

;; `ND-13c`: Post-turn next-topic Markov `MADV_WILLNEED` advisory guard (zero eviction!).
(def (nd13-markov-prefetch-admissible?
       (prev-topic-hash : :integer)
       (pred-topic-hash : :integer)
       (trans-count : :fixnum)
       (min-trans-count : :fixnum)
       (requested-slices : :fixnum)
       (max-prefetch-per-layer : :fixnum)
       (n-layers : :fixnum)
       (tenant-match? : :boolean)
       (slot-match? : :boolean)
       (epoch-match? : :boolean)
       (target-expired? : :boolean)) => :boolean
  (and tenant-match?
       slot-match?
       epoch-match?
       (not target-expired?)
       (not (= prev-topic-hash 0))
       (not (= pred-topic-hash 0))
       (not (= prev-topic-hash pred-topic-hash))
       (fx> min-trans-count 0)
       (fx>= trans-count min-trans-count)
       (fx>= requested-slices 0)
       (fx>= n-layers 0)
       (fx>= max-prefetch-per-layer 0)
       (fx<= requested-slices (fx* 2 (fx* n-layers max-prefetch-per-layer)))))
