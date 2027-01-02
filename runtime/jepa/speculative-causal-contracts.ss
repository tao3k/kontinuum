;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/jepa/speculative-causal-contracts
;;; Module:    Runtime.Jepa (Self-Contained Speculative, Crystal & Causal-Pyramidal Contracts)
;;;
;;; Domain-native POO contracts owned directly by the independent `Runtime.Jepa`
;;; framework module (`< 400` LOC, `JEPA_SIBLING_RUNTIME_IMPORTS = 0`):
;;;   1. `JepaSpeculativeCascadeContract` & `JepaSpeculativeCascadeContractMixin.`:
;;;      fail-closed off-manifold draft pruning, multi-branch draft quotient coalescing,
;;;      and heterogeneous `0`-wave crystal federation adjudication.
;;;   2. `JepaCausalPyramidalMemoryContract` & `JepaCausalPyramidalMemoryContractMixin.`:
;;;      closed-world premise-gated causal-monoid rollout trichotomy (forbidding
;;;      spurious `UNKNOWN` under covered scope), contrastive `(failure, success)`
;;;      `SI-Plasticity` cone admissibility, exact 8-point `FWHT` bounding-box
;;;      lower bounds (`0` false negatives), and atomic AGM `DRed` tombstone fencing.
;;;
;;; Bound 1-to-1 with:
;;;   - `dev/proofs/lean/BeyondTransformerEdvm/JepaSpeculativeCascadeAndCrystalFederationLaw.lean`
;;;   - `dev/proofs/lean/BeyondTransformerEdvm/JepaCausalMonoidAndPyramidalLandmarkLaw.lean`

(import (only-in :clan/poo/object .def .@ .call .mix force-object)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/type define-type Record Bool PositiveInt element?)
        (only-in :clan/poo/mop .defmethod prototype)
        :tao3k/kontinuum/std/contracts/types
        :tao3k/kontinuum/std/contracts/protocols
        "./world-contracts.ss")

(export
  JepaSpeculativeCascadeContract
  JepaSpeculativeCascadeContractMixin.
  jepa-speculative-cascade-contract-valid?
  jepa-speculative-near-discontinuity-cliff?
  jepa-speculative-draft-step-off-manifold-prune?
  jepa-speculative-target-verify-rows
  blind-token-tree-target-verify-rows
  jepa-crystal-federation-adjudication-verdict
  jepa-crystal-federation-zero-wave-admissible?
  JepaCausalPyramidalMemoryContract
  JepaCausalPyramidalMemoryContractMixin.
  jepa-causal-pyramidal-memory-contract-valid?
  jepa-causal-closed-world-rollout-verdict
  jepa-causal-rollout-allows-unknown?
  jepa-contrastive-cone-update-admissible?
  jepa-fwht-lane-box-lower-bound
  jepa-fwht-box-lower-bound-distance
  jepa-fwht-box-may-contain-within-radius?
  jepa-landmark-dred-visible?)

(declare (block) (standard-bindings) (extended-bindings))

;; ── 1. Speculative Draft Quotient Cascade & Crystal Federation Contract ──────

(define-type JepaSpeculativeCascadeContract
  (.mix (Record draft-prune-energy-floor-milli:   [PositiveInt]
                draft-prune-energy-ceiling-milli: [PositiveInt]
                max-speculative-draft-window:     [PositiveInt]
                require-exact-target-verify?:     [Bool]
                cross-silicon-two-eps-hw-milli:   [PositiveInt])
        JointEmbeddingWorldContract))

(def (jepa-speculative-cascade-contract-valid? obj) => :boolean
  (if (and (joint-embedding-world-contract-valid? obj)
           (element? JepaSpeculativeCascadeContract obj)
           (eq? (.@ obj require-exact-target-verify?) #t)
           (fx<= (:- (.@ obj quotient-energy-radius-milli) :fixnum)
                 (:- (.@ obj draft-prune-energy-floor-milli) :fixnum))
           (fx<= (:- (.@ obj draft-prune-energy-floor-milli) :fixnum)
                 (:- (.@ obj draft-prune-energy-ceiling-milli) :fixnum)))
    #t #f))

(def (jepa-speculative-near-discontinuity-cliff?
       (hard-grammar-forced? : :boolean)
       (cum-lipschitz-err-milli : :fixnum)
       (logit-margin-milli : :fixnum)) => :boolean
  (or hard-grammar-forced?
      (fx< logit-margin-milli (fx* 2 (fxmax 0 cum-lipschitz-err-milli)))))

(def (jepa-speculative-draft-step-off-manifold-prune?
       (energy-dist-milli : :fixnum) (prune-ceiling-milli : :fixnum)
       (hard-grammar-forced? : :boolean) (cum-lipschitz-err-milli : :fixnum)
       (logit-margin-milli : :fixnum) (cum-risk-mnats : :fixnum)
       (tau-cert-mnats : :fixnum) (ascent-tainted-or-retracted? : :boolean)) => :boolean
  (cond
    (ascent-tainted-or-retracted? #t)
    ((or (fx< cum-risk-mnats 0) (fx> cum-risk-mnats tau-cert-mnats)) #t)
    ((jepa-speculative-near-discontinuity-cliff?
       hard-grammar-forced? cum-lipschitz-err-milli logit-margin-milli) #f)
    (else (fx> energy-dist-milli prune-ceiling-milli))))

(def (blind-token-tree-target-verify-rows (raw-branches : :fixnum) (raw-draft-len : :fixnum)) => :fixnum
  (fx* (fxmax 0 raw-branches) (fx+ 1 (fxmax 0 raw-draft-len))))

(def (jepa-speculative-target-verify-rows
       (quotient-leaders : :fixnum) (raw-draft-len : :fixnum)
       (surviving-draft-len : :fixnum) (near-discontinuity-cliff? : :boolean)) => :fixnum
  (let ((eff-len (if near-discontinuity-cliff?
                   (fxmax 0 raw-draft-len)
                   (fxmin (fxmax 0 raw-draft-len) (fxmax 0 surviving-draft-len)))))
    (fx* (fxmax 0 quotient-leaders) (fx+ 1 eff-len))))

(def (jepa-crystal-federation-adjudication-verdict
       (capsule-wire-bytes : :fixnum) (bucket-ceiling-bytes : :fixnum)
       (observed-diff-milli : :fixnum) (certified-margin-milli : :fixnum)
       (two-eps-hw-milli : :fixnum) (conformal-risk-mnats : :fixnum)
       (tau-cert-mnats : :fixnum) (ascent-tainted? : :boolean)
       (dred-retracted? : :boolean)) => :symbol
  (cond
    ((not (universal-subgoal-capsule-admissible?
            capsule-wire-bytes bucket-ceiling-bytes ascent-tainted? dred-retracted?
            conformal-risk-mnats tau-cert-mnats))
     'block-ascent-or-dred)
    ((fx< (fx+ (fxmax 0 observed-diff-milli) (fxmax 0 two-eps-hw-milli))
          (fxmax 0 certified-margin-milli))
     'mount-zero-wave-crystal)
    ((fx<= (fxmax 0 observed-diff-milli)
           (fx+ (fxmax 0 certified-margin-milli) (fxmax 0 two-eps-hw-milli)))
     'tie-reanchor-one-wave)
    (else 'slash-byzantine-capsule)))

(def (jepa-crystal-federation-zero-wave-admissible?
       (capsule-wire-bytes : :fixnum) (bucket-ceiling-bytes : :fixnum)
       (observed-diff-milli : :fixnum) (certified-margin-milli : :fixnum)
       (two-eps-hw-milli : :fixnum) (conformal-risk-mnats : :fixnum)
       (tau-cert-mnats : :fixnum) (ascent-tainted? : :boolean)
       (dred-retracted? : :boolean)) => :boolean
  (eq? (jepa-crystal-federation-adjudication-verdict
         capsule-wire-bytes bucket-ceiling-bytes observed-diff-milli certified-margin-milli
         two-eps-hw-milli conformal-risk-mnats tau-cert-mnats ascent-tainted? dred-retracted?)
       'mount-zero-wave-crystal))

(.def (JepaSpeculativeCascadeContractMixin. self [JointEmbeddingWorldContractMixin.])
  feature-name:                     'jepa-speculative-draft-quotient-and-crystal-federation
  implementation-name:              'fail-closed-jepa-speculative-cascade-and-zero-wave-crystal-contract
  zero-ulp-exact?:                  #t
  draft-prune-energy-floor-milli:   90
  draft-prune-energy-ceiling-milli: 140
  max-speculative-draft-window:     15
  require-exact-target-verify?:     #t
  cross-silicon-two-eps-hw-milli:   16

  prune-draft-suffix?:
    (lambda ((energy-dist-milli : :fixnum) (hard-grammar-forced? : :boolean)
             (cum-lipschitz-err-milli : :fixnum) (logit-margin-milli : :fixnum)
             (cum-risk-mnats : :fixnum) (ascent-tainted-or-retracted? : :boolean))
      (jepa-speculative-draft-step-off-manifold-prune?
        energy-dist-milli (:- (.@ self draft-prune-energy-ceiling-milli) :fixnum)
        hard-grammar-forced? cum-lipschitz-err-milli logit-margin-milli
        cum-risk-mnats (:- (.@ self tau-cert-mnats-ceiling) :fixnum)
        ascent-tainted-or-retracted?))

  adjudicate-crystal-federation:
    (lambda ((capsule-wire-bytes : :fixnum) (bucket-ceiling-bytes : :fixnum)
             (observed-diff-milli : :fixnum) (certified-margin-milli : :fixnum)
             (conformal-risk-mnats : :fixnum) (ascent-tainted? : :boolean)
             (dred-retracted? : :boolean))
      (jepa-crystal-federation-adjudication-verdict
        capsule-wire-bytes bucket-ceiling-bytes observed-diff-milli certified-margin-milli
        (:- (.@ self cross-silicon-two-eps-hw-milli) :fixnum)
        conformal-risk-mnats (:- (.@ self tau-cert-mnats-ceiling) :fixnum)
        ascent-tainted? dred-retracted?))

  assert-jepa-speculative-cascade-contract!:
    (lambda ()
      (unless (jepa-speculative-cascade-contract-valid? self)
        (error "JepaSpeculativeCascadeContractMixin.: invalid JEPA speculative contract bounds" self))
      self))

;; ── 2. Causal-Monoid Rollout & `FWHT` Bounding-Box Pyramidal Memory Contract ─

(define-type JepaCausalPyramidalMemoryContract
  (.mix (Record fwht-landmark-radius-floor:      [PositiveInt]
                fwht-landmark-radius-ceiling:    [PositiveInt]
                pyramidal-branching-factor:      [PositiveInt]
                pyramidal-zero-fold-bpe-ceiling: [PositiveInt]
                forbid-spurious-unknown?:        [Bool]
                atomic-agm-dred-fenced?:         [Bool])
        JepaSpeculativeCascadeContract))

(def (jepa-causal-pyramidal-memory-contract-valid? obj) => :boolean
  (if (and (jepa-speculative-cascade-contract-valid? obj)
           (element? JepaCausalPyramidalMemoryContract obj)
           (eq? (.@ obj forbid-spurious-unknown?) #t)
           (eq? (.@ obj atomic-agm-dred-fenced?) #t)
           (fx>= (:- (.@ obj pyramidal-branching-factor) :fixnum) 2)
           (fx<= (:- (.@ obj pyramidal-zero-fold-bpe-ceiling) :fixnum) 640)
           (fx<= (:- (.@ obj fwht-landmark-radius-floor) :fixnum)
                 (:- (.@ obj fwht-landmark-radius-ceiling) :fixnum)))
    #t #f))

(def (jepa-causal-closed-world-rollout-verdict
       (scope-covered? : :boolean)
       (missing-required-count : :fixnum)
       (ascent-tainted-or-retracted? : :boolean)) => :symbol
  (cond
    (ascent-tainted-or-retracted? 'taint-blocked)
    ((not scope-covered?) 'insufficient-scope-probe)
    ((fx> missing-required-count 0) 'premise-refuted-prune)
    (else 'supported-execute)))

(def (jepa-causal-rollout-allows-unknown? (verdict : :symbol)) => :boolean
  (eq? verdict 'insufficient-scope-probe))

(def (jepa-contrastive-cone-update-admissible?
       (ascent-tainted-or-retracted? : :boolean) (next-norm-sq : :fixnum)
       (trust-radius-sq : :fixnum) (pre-success-err-milli : :fixnum)
       (post-success-err-milli : :fixnum) (pre-failure-margin-milli : :fixnum)
       (post-failure-margin-milli : :fixnum)) => :boolean
  (and (not ascent-tainted-or-retracted?)
       (fx>= next-norm-sq 0) (fx<= next-norm-sq trust-radius-sq)
       (fx< post-success-err-milli pre-success-err-milli)
       (fx<= pre-failure-margin-milli post-failure-margin-milli)))

(def (jepa-fwht-lane-box-lower-bound (q : :fixnum) (lo : :fixnum) (hi : :fixnum)) => :fixnum
  (cond ((fx< q lo) (fx- lo q))
        ((fx> q hi) (fx- q hi))
        (else 0)))

(def (jepa-fwht-box-lower-bound-distance
       (query-lanes : :vector) (min-lanes : :vector) (max-lanes : :vector)) => :fixnum
  (let ((n (fxmin (vector-length query-lanes)
                  (fxmin (vector-length min-lanes) (vector-length max-lanes)))))
    (let lp ((i 0) (acc 0))
      (if (fx>= i n) acc
          (lp (fx+ i 1)
              (fx+ acc (jepa-fwht-lane-box-lower-bound
                         (:- (vector-ref query-lanes i) :fixnum)
                         (:- (vector-ref min-lanes i) :fixnum)
                         (:- (vector-ref max-lanes i) :fixnum))))))))

(def (jepa-fwht-box-may-contain-within-radius?
       (query-lanes : :vector) (min-lanes : :vector) (max-lanes : :vector)
       (fwht-radius : :fixnum)) => :boolean
  (fx<= (jepa-fwht-box-lower-bound-distance query-lanes min-lanes max-lanes)
        (fxmax 0 fwht-radius)))

(def (jepa-landmark-dred-visible?
       (dred-tombstoned? : :boolean) (ascent-retracted? : :boolean)
       (leaf-dred-epoch : :fixnum) (active-dred-epoch : :fixnum)) => :boolean
  (and (not dred-tombstoned?) (not ascent-retracted?) (fx= leaf-dred-epoch active-dred-epoch)))

(.def (JepaCausalPyramidalMemoryContractMixin. self [JepaSpeculativeCascadeContractMixin.])
  feature-name:                    'jepa-causal-monoid-rollout-and-pyramidal-landmark-memory
  implementation-name:             'premise-gated-causal-jepa-and-fwht-box-pyramidal-dred-contract
  zero-ulp-exact?:                 #t
  fwht-landmark-radius-floor:      48
  fwht-landmark-radius-ceiling:    2048
  pyramidal-branching-factor:      4
  pyramidal-zero-fold-bpe-ceiling: 640
  forbid-spurious-unknown?:        #t
  atomic-agm-dred-fenced?:         #t

  adjudicate-causal-rollout:
    (lambda ((scope-covered? : :boolean)
             (missing-required-count : :fixnum)
             (ascent-tainted-or-retracted? : :boolean))
      (jepa-causal-closed-world-rollout-verdict
        scope-covered? missing-required-count ascent-tainted-or-retracted?))

  fwht-box-admissible?:
    (lambda ((query-lanes : :vector) (min-lanes : :vector) (max-lanes : :vector))
      (jepa-fwht-box-may-contain-within-radius?
        query-lanes min-lanes max-lanes
        (:- (.@ self fwht-landmark-radius-ceiling) :fixnum)))

  assert-jepa-causal-pyramidal-memory-contract!:
    (lambda ()
      (unless (jepa-causal-pyramidal-memory-contract-valid? self)
        (error "JepaCausalPyramidalMemoryContractMixin.: invalid contract bounds" self))
      self))

(without-observation
  (lambda ()
    (.defmethod (engine-contract-admissible? (m (prototype JepaSpeculativeCascadeContractMixin.)) _ctx)
      (qualifier (contract-and)) (jepa-speculative-cascade-contract-valid? m))
    (.defmethod (engine-capabilities (m (prototype JepaSpeculativeCascadeContractMixin.)))
      (qualifier (policy-append))
      '(jepa-speculative-off-manifold-draft-pruning
        jepa-multi-branch-speculative-draft-quotient-coalescing
        fail-closed-discontinuity-cliff-zero-ulp-target-verify
        heterogeneous-zero-wave-self-accelerating-crystal-federation))
    (.defmethod (engine-contract-admissible? (m (prototype JepaCausalPyramidalMemoryContractMixin.)) _ctx)
      (qualifier (contract-and)) (jepa-causal-pyramidal-memory-contract-valid? m))
    (.defmethod (engine-capabilities (m (prototype JepaCausalPyramidalMemoryContractMixin.)))
      (qualifier (policy-append))
      '(closed-world-premise-gated-causal-monoid-jepa-rollout
        contrastive-failure-success-cone-world-plasticity
        persistent-fwht-bounding-box-pyramidal-subgoal-landmarks
        atomic-agm-dred-tombstone-landmark-and-crystal-closure))))

(force-object JepaSpeculativeCascadeContractMixin.)
(.call JepaSpeculativeCascadeContractMixin. assert-jepa-speculative-cascade-contract!)
(force-object JepaCausalPyramidalMemoryContractMixin.)
(.call JepaCausalPyramidalMemoryContractMixin. assert-jepa-causal-pyramidal-memory-contract!)
