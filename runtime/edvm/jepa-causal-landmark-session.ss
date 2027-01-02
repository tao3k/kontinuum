;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/edvm/jepa-causal-landmark-session
;;; Module:    Runtime.Edvm (Direct Consumer of `Runtime.Jepa`)
;;;
;;; Neuro-Algebraic Closed-World Premise-Gated Causal-Monoid `H-JEPA` Self-Accelerating
;;; Session, Contrastive `(Failure, Success)` Cone World Adaptation, Beyond-SWA
;;; Pyramidal Landmark Canonical `EMUU-KV` Hydration (`0-ULP` Parity), and Atomic
;;; AGM `DRed` Tombstone Closure Across Landmarks & `L0` Crystals (`< 400` LOC,
;;; zero C/FFI, zero OS mutexes).

(import (only-in :clan/poo/object .def .@ force-object)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defmethod prototype)
        :tao3k/kontinuum/std/contracts/protocols
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel
                 shannon-source-channel-contract-valid?)
        (only-in :tao3k/kontinuum/std/contracts/epistemic-federation-envelope
                 EpistemicEnvelopeContractMixin.)
        (only-in :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
                 formal-proof-kernel-pending-mask formal-proof-kernel-close-pending-mask)
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        (only-in :tao3k/kontinuum/std/algorithms/si-plasticity-morphism
                 si-plasticity-cone? si-plasticity-bank-epoch)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/runtime/jepa/speculative-causal-contracts
        :tao3k/kontinuum/runtime/jepa/types
        :tao3k/kontinuum/runtime/jepa/quotient-manifold
        :tao3k/kontinuum/runtime/jepa/duplex-provenance
        :tao3k/kontinuum/runtime/jepa/causal-premise-rollout
        :tao3k/kontinuum/runtime/jepa/pyramidal-landmark-tree
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-state-action-causal-monoid
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-closed-world-premise-verifier
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        "./canonical-cut-migration.ss"
        "./sgpt-plasticity.ss"
        "./manifold-state.ss"
        "./duplex-epistemic-director.ss"
        "./self-accelerating-session.ss")

(export
  EdvmJepaCausalLandmarkProto.
  jepa-causal-landmark-metrics
  reset-jepa-causal-landmark-metrics!
  (struct-out edvm-causal-transition-step)
  (struct-out edvm-causal-hjepa-turn-receipt)
  (struct-out edvm-landmark-kv-hydration-receipt)
  edvm-build-causal-plan-from-transitions
  edvm-step-causal-premise-hjepa-session!
  edvm-recall-pyramidal-landmark-and-hydrate-kv!
  edvm-retract-agm-dred-across-landmarks-and-crystals!
  edvm-recertify-jepa-causal-landmark-policy!)

(declare (block) (standard-bindings) (extended-bindings))

(.def (EdvmJepaCausalLandmarkProto. self
        [JepaCausalPyramidalMemoryContractMixin.
         EpistemicEnvelopeContractMixin.])
  feature-name:           'edvm-jepa-causal-monoid-and-pyramidal-landmark-session
  implementation-name:    'direct-premise-gated-hjepa-and-beyond-swa-canonical-kv
  zero-ulp-exact?:        #t
  default-fwht-radius:    280
  proof-full-mask:        #b11111
  proof-landmark-touch:   #b00001)

(without-observation
  (lambda ()
    (.defmethod (engine-contract-admissible? (m (prototype EdvmJepaCausalLandmarkProto.)) _ctx)
      (qualifier (contract-and))
      (and (shannon-source-channel-contract-valid? m)
           (jepa-causal-pyramidal-memory-contract-valid? m)))
    (.defmethod (engine-capabilities (m (prototype EdvmJepaCausalLandmarkProto.)))
      (qualifier (policy-append))
      '(closed-world-premise-refuted-zero-wake-hjepa-session
        beyond-swa-pyramidal-landmark-canonical-emuu-kv-hydration
        atomic-agm-dred-landmark-and-crystal-revocation))))

(force-object EdvmJepaCausalLandmarkProto.)

(def +jcl-tel-slots+
  '((causal-session-turns . 0) (premise-refuted-short-circuits . 1)
    (contrastive-cone-adaptations . 2) (canonical-landmarks-interned . 3)
    (pyramidal-kv-hydrations . 4) (agm-dred-atomic-revocations . 5)
    (selective-policy-recerts . 6)))

(def %jcl-still-sink
  (make-still-telemetry-sink
    7 '(jcl-turns jcl-refuted jcl-contrastive jcl-landmarks
        jcl-hydrations jcl-dred-revokes jcl-recerts)))

(def (%jcl-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 7) (fx> delta 0))
    (telemetry-sink-record-slot! %jcl-still-sink slot delta))
  (void))

(def (%jcl-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot %jcl-still-sink slot))) s))

(def (reset-jepa-causal-landmark-metrics!) => :void
  (telemetry-sink-reset! %jcl-still-sink) (void))

(def (jepa-causal-landmark-metrics) => :list
  (map (lambda (kv) (cons (car kv) (%jcl-tel-ref (cdr kv)))) +jcl-tel-slots+))

(defstruct edvm-causal-transition-step
  ((action-code         : :fixnum)
   (action-proto        : :t)
   (prev-atoms          : :list)
   (curr-atoms          : :list)
   (scope-atoms         : :list)
   (required-predicates : :list)
   (covered-scopes      : :list)
   (observed-predicates : :list)
   (clause-id           : :fixnum)
   (step-risk-mnats     : :fixnum)
   (driver-provenance   : :symbol)
   (explicit-user-grant? : :boolean))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/edvm#edvm-causal-transition-step)

(defstruct edvm-causal-hjepa-turn-receipt
  ((rollout-receipt      : jepa-causal-rollout-receipt)
   (winning-verdict      : :t)
   (contrastive-receipt  : :t)
   (session-receipt      : :t)
   (updated-pyramid      : jepa-landmark-pyramid)
   (interned-slab-count  : :fixnum)
   (neural-layers-woken  : :fixnum)
   (allows-unknown?      : :boolean))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/edvm#edvm-causal-hjepa-turn-receipt)

(defstruct edvm-landmark-kv-hydration-receipt
  ((route-receipt        : jepa-landmark-route-receipt)
   (matched-landmark-id  : :t)
   (hydrated-blocks      : :fixnum)
   (winner-token         : :fixnum)
   (logits-fnv64         : :integer))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/edvm#edvm-landmark-kv-hydration-receipt)

;; Directly composes `CausalStateActionMonoid.` (`causal-state-diff`) and
;; `ClosedWorldPremiseVerifier.` (`epistemic-verify-closed-world-premise`)
;; into a `Runtime.Jepa` `jepa-causal-plan-spec`.
(def (edvm-build-causal-plan-from-transitions
       (plan-id : :symbol)
       (transition-steps : :list)
       plasticity-cone:     (cone #f)
       causal-support-mask: (cmask : :integer := #b01))
  => jepa-causal-plan-spec
  (let lp ((xs transition-steps) (idx 0) (acc '()))
    (if (null? xs)
      (make-jepa-causal-plan-spec plan-id cone cmask (reverse acc))
      (using (s (:- (car xs) edvm-causal-transition-step) :- edvm-causal-transition-step)
        (let* ((delta (causal-state-diff s.prev-atoms s.curr-atoms step-index: idx))
               (prcpt (epistemic-verify-closed-world-premise
                        s.scope-atoms s.required-predicates
                        s.covered-scopes s.observed-predicates))
               (sc?   (closed-world-premise-receipt-scope-covered? prcpt))
               (miss  (if sc? (closed-world-premise-receipt-missing-witnesses prcpt) '())))
          (lp (cdr xs) (fx+ idx 1)
              (cons (make-jepa-causal-step-spec
                      s.action-code s.action-proto s.driver-provenance s.explicit-user-grant?
                      s.clause-id s.step-risk-mnats sc? miss
                      (causal-transition-delta-sig-lo delta)
                      (causal-transition-delta-sig-hi delta)
                      (if (fx> s.clause-id 0) (list s.clause-id) '()))
                    acc)))))))

;; Executes a closed-world premise-gated causal-monoid `H-JEPA` turn:
;;   - Refuted / insufficient-scope / tainted counterfactual sets short-circuit at
;;     `0` neural layers woken (`allows-unknown? = #f` on `'premise-refuted-prune`!).
;;   - Optional contrastive `(failure, success)` `SI-Plasticity` cone adaptation.
;;   - Supported winning plan steps `self-accelerating-epistemic-session` (`0-ULP`
;;     spine -> `0`-wave `L0` crystal), interns Beyond-SWA canonical `EMUU-KV` slabs,
;;     and appends a persistent `jepa-subgoal-landmark` into `pyr`.
(def (edvm-step-causal-premise-hjepa-session!
       (sess : self-accelerating-epistemic-session)
       m (arena : emmu-slab-arena) (seq : emmu-seq)
       (pos : :fixnum) (tok : :fixnum) (route-key : :symbol)
       (initial-fvec : :f32vector) (goal-fvec : :f32vector)
       (causal-plans : :list)
       (pyr : jepa-landmark-pyramid)
       (cpool : emuu-canonical-pool)
       landmark-id:         (lmid : :string := "")
       premise-clause:      (premise-cid : :fixnum := 1)
       contrastive-cone:    (ccone #f)
       contrastive-action:  (cact : :fixnum := 0)
       contrastive-success: (csucc #f)
       contrastive-failure: (cfail #f)
       tokens-per-block:    (tpb : :fixnum := 4))
  => edvm-causal-hjepa-turn-receipt
  (using (s sess :- self-accelerating-epistemic-session)
    (using (d s.director :- duplex-epistemic-director)
      (%jcl-tel! 0 1)
      (let* ((jrt   d.jepa-rt)
             (crec  (if (and (si-plasticity-cone? ccone)
                             (f32vector? csucc) (f32vector? cfail))
                      (let ((r (jepa-adapt-contrastive-causal-cone!
                                 jrt ccone initial-fvec cact csucc cfail
                                 clause-id: premise-cid)))
                        (when (jepa-contrastive-plasticity-receipt-adapted? r)
                          (%jcl-tel! 2 1))
                        r)
                      #f))
             (rrcpt (jepa-plan-causal-premise-gated-actions!
                      jrt initial-fvec goal-fvec causal-plans))
             (winv  (jepa-causal-rollout-receipt-winning-verdict rrcpt)))
        (if (not (jepa-causal-plan-verdict? winv))
          (let* ((vs   (jepa-causal-rollout-receipt-plan-verdicts rrcpt))
                 (v0   (and (pair? vs) (:- (car vs) jepa-causal-plan-verdict)))
                 (unk? (if v0 (jepa-causal-plan-verdict-allows-unknown? v0) #f)))
            (%jcl-tel! 1 1)
            (make-edvm-causal-hjepa-turn-receipt
              rrcpt v0 crec #f pyr 0 0 unk?))
          (using (wv (:- winv jepa-causal-plan-verdict) :- jepa-causal-plan-verdict)
            (let* ((bpb   (emmu-slab-arena-bytes-per-block arena))
                   (p-ep  (si-plasticity-bank-epoch
                            (sgpt-plasticity-runtime-plasticity-bank s.sgpt-rt)))
                   (nb    (fxmin (emmu-seq-block-count seq)
                                 (fxquotient (fxmax 0 pos) (fxmax 1 tpb))))
                   (entries
                     (if (or (fx= (string-length lmid) 0) (fx<= nb 0))
                       '()
                       (let ((buf (make-u8vector bpb 0)))
                         (let blp ((bi 0) (acc '()))
                           (if (fx>= bi nb)
                             (reverse acc)
                             (begin
                               (emmu-slab-read-bytes! arena (emmu-seq-block-at seq bi) buf 0 bpb)
                               (blp (fx+ bi 1)
                                    (cons (emuu-canonical-pool-intern!
                                            cpool 1 p-ep (fx* bi tpb) buf)
                                          acc))))))))
                   (lanes (jepa-world-compute-universal-fwht-lanes wv.terminal-latent))
                   (srcpt (self-accelerating-session-step!
                            sess m seq pos tok route-key lanes
                            premise-clause: premise-cid))
                   (woken (self-accelerating-turn-receipt-neural-layers-woken srcpt))
                   (pyr1  (if (pair? entries)
                            (let ((lm (jepa-make-subgoal-landmark
                                        jrt lmid wv.terminal-latent
                                        clause-id: premise-cid
                                        sig-lo: wv.net-sig-lo sig-hi: wv.net-sig-hi
                                        payload: entries)))
                              (%jcl-tel! 3 1)
                              (jepa-landmark-pyramid-append pyr lm))
                            pyr)))
              (make-edvm-causal-hjepa-turn-receipt
                rrcpt wv crec srcpt pyr1 (length entries) woken #f))))))))

;; Recalls a Beyond-SWA canonical `EMUU-KV` prefix in `O(log_B N)` from a
;; zero-lexical-overlap paraphrased subgoal latent query, hydrates the canonical
;; blocks into `dst-seq` without re-prefilling, and steps `forward-row-step!` (`0-ULP`).
(def (edvm-recall-pyramidal-landmark-and-hydrate-kv!
       m (dst-arena : emmu-slab-arena) (dst-seq : emmu-seq)
       (jrt : jepa-world-runtime) (pyr : jepa-landmark-pyramid)
       (query-fvec : :f32vector) (decode-pos : :fixnum) (decode-tok : :fixnum)
       fwht-radius:  (fwht-rad : :fixnum := 280)
       want-logits?: (want-logits? : :boolean := #t))
  => edvm-landmark-kv-hydration-receipt
  (let* ((rrcpt (jepa-landmark-pyramid-route
                  jrt pyr query-fvec fwht-radius: fwht-rad top-k: 4))
         (hits  (jepa-landmark-route-receipt-matched-landmarks rrcpt)))
    (if (null? hits)
      (make-edvm-landmark-kv-hydration-receipt rrcpt #f 0 -1 0)
      (let* ((lm      (:- (caar hits) jepa-subgoal-landmark))
             (entries (jepa-subgoal-landmark-payload lm)))
        (let mlp ((es (if (list? entries) entries '())) (bi 0))
          (if (null? es)
            (let-values (((wt _lg fnv)
                          (forward-row-step!
                            m dst-seq decode-pos decode-tok 0 want-logits? 0 (model-n-layers m) #f)))
              (%jcl-tel! 4 1)
              (make-edvm-landmark-kv-hydration-receipt
                rrcpt (jepa-subgoal-landmark-landmark-id lm) bi wt fnv))
            (begin
              (emuu-mount-canonical-slab-into-seq!
                dst-arena dst-seq bi (:- (car es) emuu-canonical-slab-entry))
              (mlp (cdr es) (fx+ bi 1)))))))))

;; Atomically revokes an AGM `DRed` retracted premise across `:gerbil-ascent`,
;; `Runtime.Jepa`'s pyramidal subgoal landmark tree, and `Self-Accelerating` `L0` crystals!
(def (edvm-retract-agm-dred-across-landmarks-and-crystals!
       (sess : self-accelerating-epistemic-session)
       (pyr : jepa-landmark-pyramid)
       (clause-id : :fixnum)
       fact-id:     (fact-id : :fixnum := 0)
       landmark-id: (lmid : :string := ""))
  (using (s sess :- self-accelerating-epistemic-session)
    (using (d s.director :- duplex-epistemic-director)
      (let ((peng (jepa-world-runtime-provenance-engine d.jepa-rt)))
        (when (and (jepa-ascent-provenance-engine? peng) (fx> fact-id 0))
          (jepa-ascent-retract-fact! peng fact-id))
        (let* ((p1 (if (fx> (string-length lmid) 0)
                     (jepa-landmark-pyramid-tombstone pyr lmid)
                     pyr))
               (p2 (if (fx> clause-id 0)
                     (jepa-landmark-pyramid-tombstone p1 clause-id)
                     p1))
               (ov (self-accelerating-session-retract-premise! sess clause-id)))
          (%jcl-tel! 5 1)
          (values p2 ov))))))

(def (edvm-recertify-jepa-causal-landmark-policy!
       (obl-table-5 : :t) (new-fwht-radius : :fixnum)
       (proto EdvmJepaCausalLandmarkProto.))
  (let* ((full-m  (:- (.@ proto proof-full-mask) :fixnum))
         (touch-m (:- (.@ proto proof-landmark-touch) :fixnum))
         (floor-r (:- (.@ proto fwht-landmark-radius-floor) :fixnum))
         (ceil-r  (:- (.@ proto fwht-landmark-radius-ceiling) :fixnum))
         (pend-m  (formal-proof-kernel-pending-mask obl-table-5 touch-m))
         (disch   (if (and (fx>= new-fwht-radius floor-r) (fx<= new-fwht-radius ceil-r))
                    pend-m 0))
         (cert    (formal-proof-kernel-close-pending-mask full-m full-m pend-m disch))
         (ok?     (and (fx= pend-m touch-m) (fx= cert full-m))))
    (when ok? (%jcl-tel! 6 1))
    (values ok? pend-m cert)))
