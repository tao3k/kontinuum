;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Foundational Quaternary Right-Affine State Manifold & Transactional
;;; Test-Time Plasticity POO Algebra (`std/contracts/right-affine-state-manifold.ss`).
;;;
;;; Bound 1-to-1 with RFC-0008 (`01.08`) and
;;; `dev/proofs/lean/EpistemicStateManifold/QuaternaryRightAffineAndPlasticitySafety.lean`:
;;;   1. Open POO prototypes (`RightAffineStateStratumMixin.`,
;;;      `ProductStateManifoldMixin.`, `QuaternaryStateManifoldMixin.`) unifying
;;;      linear/Delta fast weights, local `Short-Conv1D + mHC` shift rings,
;;;      measure-conserving `EMUU` anchors, and MVCC low-rank test-time plasticity.
;;;   2. Non-chronological causal surgery (`quaternary-surgery-admissible?`,
;;;      `quaternary-restitch-conv-seam-fvec`, `quaternary-surgical-refold-fvec`)
;;;      preserving IEEE-754 `0-ULP` float bitwise identity vs clean replay.
;;;   3. Spectral/Frobenius trust-region projection and fail-closed quiescent
;;;      `SkillCartridge` commit gate (`ASCENT` consistency + `<= 105 mnats`).
;;;
;;; Strictly ZERO upward imports, ZERO C/FFI, ZERO raw mutexes, ZERO `Any`,
;;; and ZERO ASCII digits in exported `Std.Contracts` symbols.

(import (only-in :clan/poo/object .def .o .@ .mix object?)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/type define-type Record Symbol Bool List element?)
        (only-in :clan/poo/mop .defmethod prototype)
        "types.ss"
        "protocols.ss")

(export
  RightAffineStratumContract
  QuaternaryManifoldContract
  RightAffineStateStratumMixin.
  ProductStateManifoldMixin.
  QuaternaryStateManifoldMixin.
  right-affine-op-compose
  right-affine-op-apply
  quaternary-surgery-admissible?
  quaternary-restitch-conv-seam-fvec
  quaternary-surgical-refold-fvec
  quaternary-project-plasticity-trust-ball
  quaternary-quiescent-plasticity-commit-admissible?)

(declare (block) (standard-bindings) (extended-bindings))

;; ── 1. Composable POO Contracts (ZERO `Any`, ZERO Digits in Exports) ───────

(define-type RightAffineStratumContract
  (.mix (Record stratum-id:             [Symbol]
                obligation-bit-mask:    [PositiveInt]
                max-wy-rank-ceiling:    [PositiveInt]
                immutable-shared-base?: [Bool])
        EngineProtocolContract))

(define-type QuaternaryManifoldContract
  (.mix (Record strata-ids:               [(List Symbol)]
                full-obligation-mask:     [PositiveInt]
                plasticity-bit-mask:      [PositiveInt]
                conv-seam-prefix-taps:    [PositiveInt]
                max-low-rank-plasticity:  [PositiveInt]
                trust-radius-sq-ceiling:  [PositiveInt]
                tau-cert-mnats-ceiling:   [PositiveInt]
                immutable-shared-base?:   [Bool])
        EngineProtocolContract))

(.def (RightAffineStateStratumMixin. self [ContractProtocolMixin.])
  feature-name:           'right-affine-state-stratum
  implementation-name:    'poo-right-affine-monoid-stratum
  zero-ulp-exact?:        #t
  stratum-id:             'fast-linear-stratum
  obligation-bit-mask:    1
  max-wy-rank-ceiling:    16
  immutable-shared-base?: #t)

(.def (ProductStateManifoldMixin. self [ContractProtocolMixin.])
  feature-name:           'product-state-manifold
  implementation-name:    'poo-orthogonal-product-manifold
  zero-ulp-exact?:        #t
  strata-ids:             '(fast-linear local-conv-mhc emuu-hologram)
  full-obligation-mask:   7
  immutable-shared-base?: #t)

(.def (QuaternaryStateManifoldMixin. self [ProductStateManifoldMixin.])
  feature-name:             'quaternary-epistemic-state-manifold
  implementation-name:      'edvm-quaternary-right-affine-mvcc-manifold
  zero-ulp-exact?:          #t
  strata-ids:               '(fast-linear local-conv-mhc emuu-hologram low-rank-plasticity)
  full-obligation-mask:     #b1111
  plasticity-bit-mask:      #b1000
  obligation-dep-masks:     '(#b0001 #b0010 #b0100 #b1000)
  conv-seam-prefix-taps:    3
  max-low-rank-plasticity:  16
  trust-radius-sq-ceiling:  625
  tau-cert-mnats-ceiling:   105
  immutable-shared-base?:   #t)

(without-observation
  (lambda ()
    (.defmethod (engine-contract-admissible? (m (prototype RightAffineStateStratumMixin.)) _ctx)
      (qualifier (contract-and))
      (and (element? RightAffineStratumContract m)
           (.@ m immutable-shared-base?)
           (fx<= (:- (.@ m max-wy-rank-ceiling) :fixnum) 64)))

    (.defmethod (engine-contract-admissible? (m (prototype QuaternaryStateManifoldMixin.)) _ctx)
      (qualifier (contract-and))
      (and (element? QuaternaryManifoldContract m)
           (.@ m immutable-shared-base?)
           (fx= (length (.@ m strata-ids)) 4)
           (fx= (:- (.@ m full-obligation-mask) :fixnum) #b1111)
           (fx= (:- (.@ m plasticity-bit-mask) :fixnum) #b1000)
           (fx>= (:- (.@ m conv-seam-prefix-taps) :fixnum) 1)
           (fx<= (:- (.@ m max-low-rank-plasticity) :fixnum) 16)
           (fx<= (:- (.@ m tau-cert-mnats-ceiling) :fixnum) 105)))

    (.defmethod (engine-capabilities (m (prototype QuaternaryStateManifoldMixin.)))
      (qualifier (policy-append))
      '(quaternary-right-affine-semigroup
        non-chronological-causal-surgery
        conv-mhc-seam-restitch-zero-ulp
        transactional-acid-test-time-plasticity
        selective-close-pending-stratum-frame))))

;; ── 2. Pure Right-Affine Monoid Composition `(S, ⋊)` ───────────────────────

;; An affine summary operator is `(cons mul-a add-b)`.
;; `(s ⋊ u1) ⋊ u2 = s ⋊ (u2.a * u1.a, u2.a * u1.b + u2.b)`.
(def (right-affine-op-compose (u-first : :pair) (u-second : :pair)) => :pair
  (let ((a-one (car u-first))
        (b-one (cdr u-first))
        (a-two (car u-second))
        (b-two (cdr u-second)))
    (cons (* a-two a-one)
          (+ (* a-two b-one) b-two))))

(def (right-affine-op-apply state-val (u-op : :pair))
  (+ (* (car u-op) state-val) (cdr u-op)))

;; ── 3. Non-Chronological Causal Surgery & IEEE-754 `0-ULP` Seam Restitch ───

(def (quaternary-surgery-admissible?
       (emuu-cone-disjoint? : :boolean)
       (excised-mutated-plasticity? : :boolean)
       (suffix-reads-uncommitted-plasticity? : :boolean)
       (cut-pos : :fixnum)
       (irreversible-floor-pos : :fixnum)) => :boolean
  (and emuu-cone-disjoint?
       (not (and excised-mutated-plasticity?
                 suffix-reads-uncommitted-plasticity?))
       (fx>= cut-pos irreversible-floor-pos)))

;; Exact IEEE-754 single-precision (`f32vector`) 4-tap `Short-Conv1D + mHC`
;; boundary response over 3 incoming ring slots `r-local-fvec` (`len >= 3`)
;; and the first token vector `first-tok-fvec` (`len == d`), written into a
;; fresh `f32vector` so single-precision rounding matches clean replay at `0-ULP`.
(def (quaternary-restitch-conv-seam-fvec
       (r-taps-0 : :f32vector)
       (r-taps-1 : :f32vector)
       (r-taps-2 : :f32vector)
       (first-tok : :f32vector)
       (eff-theta-scale : :flonum)) => :f32vector
  (let* ((d   (f32vector-length first-tok))
         (out (make-f32vector d 0.0))
         (tmp (make-f32vector 1 0.0)))
    (let lp ((i 0))
      (if (fx>= i d)
        out
        (begin
          ;; Stepwise `f32` rounding matching C11 hardware float32 lane evaluation
          (f32vector-set! tmp 0 (* 0.25 (f32vector-ref r-taps-0 i)))
          (f32vector-set! tmp 0 (+ (f32vector-ref tmp 0) (* 0.25 (f32vector-ref r-taps-1 i))))
          (f32vector-set! tmp 0 (+ (f32vector-ref tmp 0) (* 0.25 (f32vector-ref r-taps-2 i))))
          (f32vector-set! tmp 0 (+ (f32vector-ref tmp 0) (* 0.25 (f32vector-ref first-tok i))))
          (f32vector-set! out i (* (f32vector-ref tmp 0) eff-theta-scale))
          (lp (fx+ i 1)))))))

;; Refold `S_fast` (`f32vector`) from base cut `c0` across retained subgoal `G2`
;; after restitching `G2`'s `(w_conv - 1) = 3`-tap `Short-Conv1D + mHC` seam
;; against `R_c0^local`. Returns `#f` fail-closed if surgery is inadmissible.
(def (quaternary-surgical-refold-fvec
       (emuu-cone-disjoint? : :boolean)
       (excised-mutated-plasticity? : :boolean)
       (suffix-reads-uncommitted-plasticity? : :boolean)
       (cut-pos : :fixnum)
       (irreversible-floor-pos : :fixnum)
       (s-fast-base : :f32vector)
       (r-base-0 : :f32vector)
       (r-base-1 : :f32vector)
       (r-base-2 : :f32vector)
       (decay-a : :flonum)
       (inject-b : :f32vector)
       (suffix-first-tok : :f32vector)
       (eff-theta-scale : :flonum))
  (if (not (quaternary-surgery-admissible?
             emuu-cone-disjoint?
             excised-mutated-plasticity?
             suffix-reads-uncommitted-plasticity?
             cut-pos
             irreversible-floor-pos))
    #f
    (let* ((d    (f32vector-length s-fast-base))
           (seam (quaternary-restitch-conv-seam-fvec
                   r-base-0 r-base-1 r-base-2 suffix-first-tok eff-theta-scale))
           (out  (make-f32vector d 0.0))
           (tmp  (make-f32vector 1 0.0)))
      (let lp ((i 0))
        (if (fx>= i d)
          out
          (begin
            (f32vector-set! tmp 0 (* decay-a (f32vector-ref s-fast-base i)))
            (f32vector-set! tmp 0 (+ (f32vector-ref tmp 0) (f32vector-ref inject-b i)))
            (f32vector-set! out i (+ (f32vector-ref tmp 0) (f32vector-ref seam i)))
            (lp (fx+ i 1))))))))

;; ── 4. Transactional ACID Test-Time Plasticity & Quiescent Commit Gate ─────

;; Project candidate low-rank delta norm onto the trust ball `[-trust-radius, +trust-radius]`.
(def (quaternary-project-plasticity-trust-ball
       (accumulated-q : :fixnum)
       (step-delta-q : :fixnum)
       (trust-radius-q : :fixnum)) => :fixnum
  (let ((cand (fx+ accumulated-q step-delta-q))
        (neg-r (fx- 0 trust-radius-q)))
    (cond
      ((fx> cand trust-radius-q) trust-radius-q)
      ((fx< cand neg-r) neg-r)
      (else cand))))

(def (quaternary-quiescent-plasticity-commit-admissible?
       (quiescent-epoch? : :boolean)
       (ascent-consistent? : :boolean)
       (shared-base-untouched? : :boolean)
       (risk-lcb-mnats : :fixnum)
       (tau-cert-mnats : :fixnum)
       (delta-norm-sq : :fixnum)
       (trust-radius-sq : :fixnum)
       (close-pending-cert-mask : :fixnum)
       (full-obligation-mask : :fixnum)) => :boolean
  (and quiescent-epoch?
       ascent-consistent?
       shared-base-untouched?
       (fx>= risk-lcb-mnats 0)
       (fx<= risk-lcb-mnats tau-cert-mnats)
       (fx>= delta-norm-sq 0)
       (fx<= delta-norm-sq trust-radius-sq)
       (fx= close-pending-cert-mask full-obligation-mask)))
