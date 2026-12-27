;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Foundational Joint-Embedding Continuation-Quotient, Causal Demand Elimination,
;;; Neuro-Symbolic Discontinuity Closure, and Duplex Provenance Firewall POO Contract
;;; (`std/contracts/joint-embedding-world.ss`).
;;;
;;; Realizes the JEPA paradigm natively inside Kontinuum's Continuation-Native
;;; Inference Engine by composing over `ShannonSourceChannelContractMixin.`,
;;; `ThermodynamicContinuumMixin.`, and `ConceptManifoldContractMixin.` via `:clan/poo`
;;; C4 linearization and CLOS-MOP `contract-and` / `policy-append`:
;;;   - Dual-Mode Predictor Realization: default zero-retrain Ordered-Spine +
;;;     cone-isolated `SI-Plasticity` quotient kernel (`'ordered-spine-plasticity-quotient`)
;;;     with an open pluggable `TrainedJepaCartridgeProto.` slot (`'trained-jepa-cartridge`).
;;;   - Mid-Air Continuation Quotient Coalescing (`O(U)` vs `Omega(K * L)` surface-prefix trees).
;;;   - Causal Perturbation Demand Elimination (`0` GPU rows inside certified JEPA-Ascent cones).
;;;   - Fail-Closed Neuro-Symbolic Discontinuity Gate (`0-ULP` soundness across logical cliffs).
;;;   - Duplex Differential Tile Ingress & Epistemic Provenance Actuation Firewall.
;;;
;;; Bound 1-to-1 with:
;;;   `dev/proofs/lean/BeyondTransformerEdvm/JointEmbeddingContinuationQuotientAndDuplexLaw.lean`
;;; Strictly Tier-1 pure Gerbil Scheme: ZERO upward imports, ZERO C/FFI, ZERO raw mutexes,
;;; ZERO `Any`, and ZERO ASCII digits in exported `Std.Contracts` symbols.

(import (only-in :clan/poo/object .def .o .@ .call .mix object? force-object)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/type define-type Record Symbol Bool PositiveInt NonNegativeInt element?)
        (only-in :clan/poo/mop .defmethod prototype)
        "types.ss"
        "protocols.ss"
        "shannon-channel.ss"
        "thermodynamic-hierarchy.ss"
        "vocab-quotient-manifold.ss")

(export
  JointEmbeddingWorldContract
  TrainedJepaCartridgeContract
  JointEmbeddingWorldContractMixin.
  TrainedJepaCartridgeProto.
  joint-embedding-world-contract-valid?
  trained-jepa-cartridge-valid?
  epistemic-provenance-valid?
  continuation-quotient-coalesce-admissible?
  continuation-quotient-dram-bytes
  radix-prefix-engine-dram-bytes
  causal-perturbation-demand-eliminated?
  causal-perturbation-recompute-rows
  neuro-symbolic-jepa-shortcut-admissible?
  neuro-symbolic-jepa-discharge-mode
  duplex-differential-tile-admit?
  duplex-provenance-actuation-verdict
  multi-horizon-jepa-step-admissible?
  multi-horizon-jepa-rollout-dram-bytes
  token-tree-mcts-rollout-dram-bytes
  jepa-variational-step-free-energy-milli
  hierarchical-jepa-two-scale-dram-bytes
  flat-single-scale-rollout-dram-bytes
  hierarchical-jepa-reanchored-peak-drift-milli
  flat-open-loop-peak-drift-milli
  cone-isolated-world-plasticity-admissible?
  universal-subgoal-capsule-admissible?)

(declare (block) (standard-bindings) (extended-bindings))

(define-type JointEmbeddingWorldContract
  (.mix (Record predictor-mode:                 [Symbol]
                quotient-energy-radius-milli:   [PositiveInt]
                quotient-energy-ceiling-milli:  [PositiveInt]
                lipschitz-error-bound-milli:    [NonNegativeInt]
                min-discontinuity-margin-milli: [PositiveInt]
                tile-fwht-dirty-floor:          [PositiveInt]
                preemption-quantum-cap-us:      [PositiveInt]
                interactive-preempt-slo-us:     [PositiveInt]
                require-provenance-firewall?:   [Bool])
        ShannonSourceChannelContract
        ThermodynamicContinuumContract))

(define-type TrainedJepaCartridgeContract
  (.mix (Record cartridge-id:                [Symbol]
                modality-domain:             [Symbol]
                latent-manifold-dim:         [PositiveInt]
                rollout-horizon-cap:         [PositiveInt]
                lipschitz-bound-milli:       [PositiveInt]
                quotient-radius-milli:       [PositiveInt])
        EngineProtocolContract))

(def (epistemic-provenance-valid? (prov : :symbol)) => :boolean
  (if (memq prov '(authenticated-user-intent
                   trusted-system-state
                   untrusted-screen-or-web-payload))
    #t #f))

(def (trained-jepa-cartridge-valid? obj) => :boolean
  (if (and (object? obj)
           (element? TrainedJepaCartridgeContract obj)
           (memq (.@ obj modality-domain) '(text-code-latent vision-language-latent desktop-world-latent))
           (procedure? (.@ obj project-latent-fn))
           (procedure? (.@ obj predict-next-latent-fn))
           (procedure? (.@ obj energy-distance-milli-fn)))
    #t #f))

(def (joint-embedding-world-contract-valid? obj) => :boolean
  (if (and (shannon-source-channel-contract-valid? obj)
           (element? JointEmbeddingWorldContract obj)
           (memq (.@ obj predictor-mode)
                 '(ordered-spine-plasticity-quotient trained-jepa-cartridge))
           (fx< (:- (.@ obj quotient-energy-radius-milli) :fixnum)
                (:- (.@ obj quotient-energy-ceiling-milli) :fixnum))
           (fx<= (fx* 2 (:- (.@ obj lipschitz-error-bound-milli) :fixnum))
                 (:- (.@ obj min-discontinuity-margin-milli) :fixnum))
           (fx< (:- (.@ obj preemption-quantum-cap-us) :fixnum)
                (:- (.@ obj interactive-preempt-slo-us) :fixnum))
           (or (eq? (.@ obj predictor-mode) 'ordered-spine-plasticity-quotient)
               (trained-jepa-cartridge-valid? (.@ obj attached-jepa-cartridge))))
    #t #f))

;; ── 1. Pure Lean-Bound Separation & Soundness Predicates ────────────────────

;; Mid-air continuation quotient coalescing admission: requires energy distance
;; within certified quotient ball, identical `:gerbil-ascent` causal support mask,
;; and matching `(plasticity-epoch, dred-epoch)` fences.
(def (continuation-quotient-coalesce-admissible?
       (energy-dist-milli : :fixnum)
       (quotient-radius-milli : :fixnum)
       (causal-mask-a : :integer)
       (causal-mask-b : :integer)
       (plasticity-ep-a : :fixnum)
       (plasticity-ep-b : :fixnum)
       (dred-ep-a : :fixnum)
       (dred-ep-b : :fixnum)) => :boolean
  (and (fx>= energy-dist-milli 0)
       (fx<= energy-dist-milli quotient-radius-milli)
       (= causal-mask-a causal-mask-b)
       (fx= plasticity-ep-a plasticity-ep-b)
       (fx= dred-ep-a dred-ep-b)))

(def (radix-prefix-engine-dram-bytes
       (concurrent-branches : :fixnum)
       (quotient-classes : :fixnum)
       (lexically-divergent-first-tok? : :boolean)
       (span-layers : :fixnum)
       (bytes-per-layer-wave : :fixnum)) => :fixnum
  (let ((active (if lexically-divergent-first-tok?
                  (fxmax 0 concurrent-branches)
                  (fxmax 0 quotient-classes))))
    (fx* active (fx* (fxmax 0 span-layers) (fxmax 0 bytes-per-layer-wave)))))

(def (continuation-quotient-dram-bytes
       (quotient-classes : :fixnum)
       (span-layers : :fixnum)
       (bytes-per-layer-wave : :fixnum)) => :fixnum
  (fx* (fxmax 0 quotient-classes)
       (fx* (fxmax 0 span-layers) (fxmax 0 bytes-per-layer-wave))))

;; Causal perturbation demand elimination (`0` GPU rows when perturbation stays
;; inside certified JEPA-Ascent equivalence cone or hits a graduated `L0` Morphism).
(def (causal-perturbation-demand-eliminated?
       (within-jepa-ascent-cone? : :boolean)
       (graduated-morphism-hit? : :boolean)) => :boolean
  (or within-jepa-ascent-cone? graduated-morphism-hit?))

(def (causal-perturbation-recompute-rows
       (within-jepa-ascent-cone? : :boolean)
       (graduated-morphism-hit? : :boolean)
       (affected-causal-clause-tokens : :fixnum)) => :fixnum
  (if (causal-perturbation-demand-eliminated? within-jepa-ascent-cone? graduated-morphism-hit?)
    0
    (fxmax 0 affected-causal-clause-tokens)))

;; Neuro-symbolic discontinuity fail-closed gate (bit-exact with Lean 4
;; `kontinuumNeuroSymbolicJepaAdmitShortcut`).
(def (neuro-symbolic-jepa-shortcut-admissible?
       (latent-dist-milli : :fixnum)
       (smooth-radius-milli : :fixnum)
       (ascent-constraint-flipped? : :boolean)
       (conformal-risk-mnats : :fixnum)
       (tau-cert-mnats : :fixnum)
       (lipschitz-error-milli : :fixnum)
       (logit-margin-milli : :fixnum)) => :boolean
  (and (fx>= latent-dist-milli 0)
       (fx<= latent-dist-milli smooth-radius-milli)
       (not ascent-constraint-flipped?)
       (fx>= conformal-risk-mnats 0)
       (fx<= conformal-risk-mnats tau-cert-mnats)
       (fx>= lipschitz-error-milli 0)
       (fx<= (fx* 2 lipschitz-error-milli) logit-margin-milli)))

;; Selective epistemic discharge router:
;;   - `'silent-latent-advance`: `0` surface tokens decoded when no external emission is required
;;     and neuro-symbolic JEPA shortcut holds.
;;   - `'coalesced-zero-lmhead`: `0` LM-Head sweeps when POO typed action/grammar DFA certifies
;;     zero conditional entropy (`zero-entropy-span-certified?`) and shortcut holds.
;;   - `'fail-closed-maxwell-demon-exact`: falls back to exact `0-ULP` Maxwell's Demon vocabulary
;;     quotient argmax (`ZeroUlpExact` & `ArgmaxInvariant`) at phase discontinuities or open prose.
(def (neuro-symbolic-jepa-discharge-mode
       (requires-surface-emission? : :boolean)
       (span-tokens : :fixnum)
       (dfa-unique-continuation? : :boolean)
       (conditional-entropy-mbits : :fixnum)
       (latent-dist-milli : :fixnum)
       (smooth-radius-milli : :fixnum)
       (ascent-constraint-flipped? : :boolean)
       (conformal-risk-mnats : :fixnum)
       (tau-cert-mnats : :fixnum)
       (lipschitz-error-milli : :fixnum)
       (logit-margin-milli : :fixnum)) => :symbol
  (let ((shortcut-ok? (neuro-symbolic-jepa-shortcut-admissible?
                        latent-dist-milli smooth-radius-milli ascent-constraint-flipped?
                        conformal-risk-mnats tau-cert-mnats
                        lipschitz-error-milli logit-margin-milli)))
    (cond
      ((and (not requires-surface-emission?) shortcut-ok?)
       'silent-latent-advance)
      ((and shortcut-ok?
            (zero-entropy-span-certified?
              span-tokens dfa-unique-continuation? conditional-entropy-mbits))
       'coalesced-zero-lmhead)
      (else
       'fail-closed-maxwell-demon-exact))))

;; Differential `FWHT` screen/stream tile filter: stationary tiles below
;; `dirty-floor` emit `0` visual tokens and trigger `0` GPU wakeups.
(def (duplex-differential-tile-admit?
       (tile-fwht-delta : :fixnum)
       (dirty-floor : :fixnum)) => :boolean
  (and (fx> dirty-floor 0) (fx>= tile-fwht-delta dirty-floor)))

;; Epistemic provenance firewall (bit-exact with Lean 4 `kontinuumEvaluateDuplexActuation`).
(def (duplex-provenance-actuation-verdict
       (driver-provenance : :symbol)
       (explicit-user-grant? : :boolean)
       (side-effect-rank : :fixnum)
       (conformal-risk-mnats : :fixnum)
       (tau-cert-mnats : :fixnum)) => :symbol
  (cond
    ((not (epistemic-provenance-valid? driver-provenance))
     'reject-invalid-provenance)
    ((or (fx< conformal-risk-mnats 0) (fx> conformal-risk-mnats tau-cert-mnats))
     'reject-conformal-risk-breach)
    ((and (eq? driver-provenance 'untrusted-screen-or-web-payload)
          (fx> side-effect-rank 0)
          (not explicit-user-grant?))
     'suspend-for-user-approval)
    (else
     'admit-zero-lmhead-dfa-actuation)))

;; Multi-horizon action-conditioned JEPA step admissibility fence (bit-exact with
;; Lean 4 `stepHorizonCertified` in `MultiHorizonJepaRolloutAndServingLaw.lean`).
(def (multi-horizon-jepa-step-admissible?
       (cum-lipschitz-err-milli : :fixnum)
       (logit-margin-milli : :fixnum)
       (cum-risk-mnats : :fixnum)
       (tau-cert-mnats : :fixnum)
       (ascent-causal-consistent? : :boolean)) => :boolean
  (and ascent-causal-consistent?
       (fx>= cum-risk-mnats 0)
       (fx<= cum-risk-mnats tau-cert-mnats)
       (fx>= cum-lipschitz-err-milli 0)
       (fx<= (fx* 2 cum-lipschitz-err-milli) logit-margin-milli)))

(def (multi-horizon-jepa-rollout-dram-bytes
       (certified-steps : :fixnum)
       (latent-predictor-bytes : :fixnum)) => :fixnum
  (fx* (fxmax 0 certified-steps) (fxmax 0 latent-predictor-bytes)))

(def (token-tree-mcts-rollout-dram-bytes
       (candidate-plans : :fixnum)
       (horizon-steps : :fixnum)
       (tokens-per-action : :fixnum)
       (backbone-body-bytes : :fixnum)
       (lmhead-bytes : :fixnum)) => :fixnum
  (fx* (fxmax 0 candidate-plans)
       (fx* (fxmax 0 horizon-steps)
            (fx* (fxmax 0 tokens-per-action)
                 (fx+ (fxmax 0 backbone-body-bytes) (fxmax 0 lmhead-bytes))))))

(def (jepa-variational-step-free-energy-milli
       (goal-dist-milli : :fixnum)
       (step-risk-mnats : :fixnum)
       (info-gain-milli : :fixnum)
       (risk-weight-milli : :fixnum)
       (info-weight-milli : :fixnum)) => :fixnum
  (fx- (fx+ (fxmax 0 goal-dist-milli)
            (fxquotient (fx* (fxmax 0 step-risk-mnats) (fxmax 0 risk-weight-milli)) 1000))
       (fxquotient (fx* (fxmax 0 info-gain-milli) (fxmax 0 info-weight-milli)) 1000)))

(def (hierarchical-jepa-two-scale-dram-bytes
       (macro-waves : :fixnum)
       (micro-waves : :fixnum)
       (macro-horizon : :fixnum)
       (micro-horizon : :fixnum)
       (predictor-bytes : :fixnum)) => :fixnum
  (fx* (fx+ (fx* (fxmax 0 macro-waves) (fxmax 0 macro-horizon))
            (fx* (fxmax 0 micro-waves) (fxmax 0 micro-horizon)))
       (fxmax 0 predictor-bytes)))

(def (flat-single-scale-rollout-dram-bytes
       (flat-waves : :fixnum)
       (macro-horizon : :fixnum)
       (micro-horizon : :fixnum)
       (predictor-bytes : :fixnum)) => :fixnum
  (fx* (fxmax 0 flat-waves)
       (fx* (fxmax 0 macro-horizon)
            (fx* (fxmax 0 micro-horizon) (fxmax 0 predictor-bytes)))))

(def (hierarchical-jepa-reanchored-peak-drift-milli
       (macro-horizon : :fixnum)
       (micro-horizon : :fixnum)
       (macro-lipschitz-milli : :fixnum)
       (micro-lipschitz-milli : :fixnum)) => :fixnum
  (fxmax (fx* (fxmax 0 macro-horizon) (fxmax 0 macro-lipschitz-milli))
         (fx* (fxmax 0 micro-horizon) (fxmax 0 micro-lipschitz-milli))))

(def (flat-open-loop-peak-drift-milli
       (macro-horizon : :fixnum)
       (micro-horizon : :fixnum)
       (micro-lipschitz-milli : :fixnum)) => :fixnum
  (fx* (fx* (fxmax 0 macro-horizon) (fxmax 0 micro-horizon))
       (fxmax 0 micro-lipschitz-milli)))

(def (cone-isolated-world-plasticity-admissible?
       (cone-active? : :boolean)
       (ascent-tainted? : :boolean)
       (step-risk-mnats : :fixnum)
       (tau-cert-mnats : :fixnum)
       (next-norm-sq : :fixnum)
       (trust-radius-sq : :fixnum)) => :boolean
  (and cone-active?
       (not ascent-tainted?)
       (fx>= step-risk-mnats 0)
       (fx<= step-risk-mnats tau-cert-mnats)
       (fx>= next-norm-sq 0)
       (fx<= next-norm-sq trust-radius-sq)))

(def (universal-subgoal-capsule-admissible?
       (capsule-bytes : :fixnum)
       (bucket-ceiling-bytes : :fixnum)
       (ascent-tainted? : :boolean)
       (dred-retracted? : :boolean)
       (risk-mnats : :fixnum)
       (tau-cert-mnats : :fixnum)) => :boolean
  (and (fx> capsule-bytes 0)
       (fx<= capsule-bytes bucket-ceiling-bytes)
       (not ascent-tainted?)
       (not dred-retracted?)
       (fx>= risk-mnats 0)
       (fx<= risk-mnats tau-cert-mnats)))

;; ── 2. Pluggable Trained JEPA Cartridge Prototype & Unified World Mixin ─────

(.def (TrainedJepaCartridgeProto. self [ContractProtocolMixin.])
  feature-name:           'pluggable-trained-jepa-predictor-cartridge
  implementation-name:    'poo-hot-mountable-jepa-predictor-cartridge
  zero-ulp-exact?:        #t
  cartridge-id:           'reference-bilinear-jepa-cartridge
  modality-domain:        'desktop-world-latent
  latent-manifold-dim:    32
  rollout-horizon-cap:    8
  lipschitz-bound-milli:  20
  quotient-radius-milli:  45
  project-latent-fn:
    (lambda (fvec) fvec)
  predict-next-latent-fn:
    (lambda (fvec action-code)
      (let* ((n   (f32vector-length fvec))
             (out (make-f32vector n 0.0))
             (rot (fl* 0.0025 (fixnum->flonum (fxand action-code #x1f)))))
        (let lp ((i 0))
          (if (fx>= i n)
            out
            (begin
              (f32vector-set! out i (fl+ (f32vector-ref fvec i) rot))
              (lp (fx+ i 1)))))))
  energy-distance-milli-fn:
    (lambda (a b)
      (let ((n (fxmin (f32vector-length a) (f32vector-length b))))
        (if (fx<= n 0)
          0
          (let lp ((i 0) (acc 0.0))
            (if (fx>= i n)
              (inexact->exact (flround (fl* 1000.0 (flsqrt (fl/ acc (fixnum->flonum n))))))
              (let ((d (fl- (f32vector-ref a i) (f32vector-ref b i))))
                (lp (fx+ i 1) (fl+ acc (fl* d d))))))))))

(.def (JointEmbeddingWorldContractMixin. self
        [ShannonSourceChannelContractMixin.
         ThermodynamicContinuumMixin.
         ConceptManifoldContractMixin.])
  feature-name:                   'joint-embedding-continuation-quotient-and-duplex-world
  implementation-name:            'edvm-jepa-continuation-quotient-demand-elimination-contract
  zero-ulp-exact?:                #t
  predictor-mode:                 'ordered-spine-plasticity-quotient
  attached-jepa-cartridge:        #f
  quotient-energy-radius-milli:   45
  quotient-energy-ceiling-milli:  250
  lipschitz-error-bound-milli:    20
  min-discontinuity-margin-milli: 60
  tile-fwht-dirty-floor:          4
  preemption-quantum-cap-us:      4000
  interactive-preempt-slo-us:     8000
  require-provenance-firewall?:   #t

  coalesce-continuations?:
    (lambda ((energy-dist-milli : :fixnum)
             (causal-mask-a : :integer) (causal-mask-b : :integer)
             (plasticity-ep-a : :fixnum) (plasticity-ep-b : :fixnum)
             (dred-ep-a : :fixnum) (dred-ep-b : :fixnum))
      (continuation-quotient-coalesce-admissible?
        energy-dist-milli (:- (.@ self quotient-energy-radius-milli) :fixnum)
        causal-mask-a causal-mask-b
        plasticity-ep-a plasticity-ep-b
        dred-ep-a dred-ep-b))

  select-discharge-mode:
    (lambda ((requires-surface-emission? : :boolean)
             (span-tokens : :fixnum)
             (dfa-unique? : :boolean)
             (cond-entropy-mbits : :fixnum)
             (latent-dist-milli : :fixnum)
             (ascent-flipped? : :boolean)
             (conformal-risk-mnats : :fixnum)
             (logit-margin-milli : :fixnum))
      (neuro-symbolic-jepa-discharge-mode
        requires-surface-emission? span-tokens dfa-unique? cond-entropy-mbits
        latent-dist-milli (:- (.@ self quotient-energy-radius-milli) :fixnum)
        ascent-flipped? conformal-risk-mnats
        (:- (.@ self tau-cert-mnats-ceiling) :fixnum)
        (:- (.@ self lipschitz-error-bound-milli) :fixnum)
        logit-margin-milli))

  evaluate-actuation-firewall:
    (lambda ((driver-provenance : :symbol)
             (explicit-user-grant? : :boolean)
             (side-effect-rank : :fixnum)
             (conformal-risk-mnats : :fixnum))
      (duplex-provenance-actuation-verdict
        driver-provenance explicit-user-grant? side-effect-rank
        conformal-risk-mnats (:- (.@ self tau-cert-mnats-ceiling) :fixnum)))

  assert-joint-embedding-world-contract!:
    (lambda ()
      (unless (joint-embedding-world-contract-valid? self)
        (error "JointEmbeddingWorldContractMixin.: invalid JEPA world contract bounds" self))
      self))

(without-observation
  (lambda ()
    (.defmethod (engine-contract-admissible? (m (prototype TrainedJepaCartridgeProto.)) _ctx)
      (qualifier (contract-and))
      (trained-jepa-cartridge-valid? m))

    (.defmethod (engine-capabilities (m (prototype TrainedJepaCartridgeProto.)))
      (qualifier (policy-append))
      '(pluggable-trained-jepa-cartridge))

    (.defmethod (engine-contract-admissible? (m (prototype JointEmbeddingWorldContractMixin.)) _ctx)
      (qualifier (contract-and))
      (joint-embedding-world-contract-valid? m))

    (.defmethod (engine-capabilities (m (prototype JointEmbeddingWorldContractMixin.)))
      (qualifier (policy-append))
      '(mid-air-continuation-quotient-coalescing
        jepa-ascent-causal-demand-elimination
        neuro-symbolic-discontinuity-zero-ulp-closure
        duplex-fwht-differential-ingress
        srfi-preemptive-provenance-actuation-firewall
        dual-mode-spine-or-cartridge-jepa-kernel
        hierarchical-two-timescale-jepa-rollout
        cone-isolated-online-world-plasticity
        universal-fwht-subgoal-capsule-transfer))))

(force-object TrainedJepaCartridgeProto.)
(force-object JointEmbeddingWorldContractMixin.)
(.call JointEmbeddingWorldContractMixin. assert-joint-embedding-world-contract!)
