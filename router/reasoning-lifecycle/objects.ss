;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/router/reasoning-lifecycle/objects
;;; Module:    Router.reasoning-lifecycle (Top-Level Substrate-Native Router Plane)
;;;
;;; Composes Top-Level `Reasoning` (`SemanticRouterEngine.`, `DecisionHead`,
;;; `causal-lookahead-select-candidate`, `:gerbil-ascent` `think-deduction`) with
;;; `Router.endogenous-substrate` and `Runtime.Edvm` (`0` circular dependencies,
;;; `0` hardcoded `expert-hints`, `< 400 LOC`).

(import (only-in :clan/poo/object .def .@ force-object)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defmethod prototype)
        :tao3k/kontinuum/std/contracts/protocols
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel
                 ShannonSourceChannelContractMixin. shannon-source-channel-contract-valid?)
        (only-in :tao3k/kontinuum/std/contracts/thermodynamic-hierarchy ThermodynamicContinuumMixin.)
        (only-in :tao3k/kontinuum/std/contracts/epistemic-federation-envelope EpistemicEnvelopeContractMixin.)
        (only-in :tao3k/kontinuum/std/contracts/ascent-effect-capability
                 make-ascent-effect-dispatcher-capability)
        (only-in :tao3k/kontinuum/std/contracts/causal-expert-analyzer-capability
                 invoke-causal-expert-analyzer-cap!)
        (only-in :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
                 formal-proof-kernel-pending-mask formal-proof-kernel-close-pending-mask)
        :tao3k/kontinuum/std/cjk/objects
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/reasoning/evidence/semantic-speech-act-router
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-causal-lookahead-prefetch-policy
        :tao3k/kontinuum/runtime/edvm/intent-moe-residency
        :tao3k/kontinuum/runtime/edvm/physical-elastic-moe-slab
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/router/endogenous-substrate/objects
        "./types.ss")

(export
  (import: "./types.ss")
  ReasoningLifecycleRouterProto.
  default-reasoning-lifecycle-router-telemetry-sink
  reasoning-lifecycle-router-metrics
  reset-reasoning-lifecycle-router-metrics!
  router-route-utterance-turn!
  router-plan-and-prestage-think-subgoal!
  router-unload-think-clause-causal!
  router-make-ascent-think-effect-cap
  router-recertify-reasoning-lifecycle-policy!)

(declare (block) (standard-bindings) (extended-bindings))

(.def (ReasoningLifecycleRouterProto. self
        [ShannonSourceChannelContractMixin.
         ThermodynamicContinuumMixin.
         EpistemicEnvelopeContractMixin.])
  feature-name:                 'router-reasoning-pragmatic-and-think-lifecycle
  implementation-name:          'decision-head-speech-act-and-ascent-causal-expert-governor
  zero-ulp-exact?:              #t
  default-min-mutate-margin-bp: 1500
  default-max-uma-bytes:        67108864
  default-max-prefetch-bytes:   16777216
  proof-full-mask:              #b11111
  proof-lifecycle-touch:        #b00001)

(without-observation
  (lambda ()
    (.defmethod (engine-contract-admissible? (m (prototype ReasoningLifecycleRouterProto.)) _ctx)
      (qualifier (contract-and))
      (and (shannon-source-channel-contract-valid? m)
           (fx>= (:- (.@ m default-min-mutate-margin-bp) :fixnum) 500)
           (>    (:- (.@ m default-max-uma-bytes) :integer) 0)))
    (.defmethod (engine-capabilities (m (prototype ReasoningLifecycleRouterProto.)))
      (qualifier (policy-append))
      '(non-autoregressive-decision-head-speech-act-residency-freeze
        counterfactual-hypothesis-clause-scoped-staging
        causal-graph-depends-on-zero-gpu-expert-lookahead
        ascent-think-short-circuit-and-contradiction-surgical-unload))))

(force-object ReasoningLifecycleRouterProto.)

(def +rlc-tel-slots+
  '((turns-governed . 0) (residency-freeze-protections . 1) (counterfactual-clause-forks . 2)
    (binding-intent-commits . 3) (causal-subgoal-prestages . 4) (ascent-surgical-unloads . 5)
    (fail-closed-downgrades . 6) (selective-policy-recerts . 7)))

(def default-reasoning-lifecycle-router-telemetry-sink
  (make-still-telemetry-sink
    8 '(rlc-turns-governed rlc-freeze-protections rlc-counterfactual-forks rlc-binding-commits
        rlc-subgoal-prestages rlc-ascent-unloads rlc-fail-closed rlc-selective-recerts)))

(def (%rlc-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! default-reasoning-lifecycle-router-telemetry-sink slot delta))
  (void))

(def (%rlc-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot default-reasoning-lifecycle-router-telemetry-sink slot))) s))

(def (reset-reasoning-lifecycle-router-metrics!) => :void
  (telemetry-sink-reset! default-reasoning-lifecycle-router-telemetry-sink) (void))

(def (reasoning-lifecycle-router-metrics) => :list
  (map (lambda (kv) (cons (car kv) (%rlc-tel-ref (cdr kv)))) +rlc-tel-slots+))

(def (%count-evicted-previous-hot (before-by-lyr : :vector) (bank : intent-moe-bank)) => :fixnum
  (let ((nl (vector-length before-by-lyr)))
    (let llp ((l 0) (ev 0))
      (if (fx>= l nl) ev
        (let ((now-hot (intent-moe-layer-hot-experts bank l)))
          (let elp ((xs (vector-ref before-by-lyr l)) (acc ev))
            (if (null? xs) (llp (fx+ l 1) acc)
              (elp (cdr xs) (if (memv (car xs) now-hot) acc (fx+ acc 1))))))))))

;; End-to-End Utterance Turn Routing:
;; Optionally invokes `SemanticRouterEngine.` (`Reasoning.Evidence` via `SemanticScorerCap.`)
;; when `use-live-semantic-router?: #t`, enforces fail-closed `margin-bp` & `endorsed?` gate,
;; probes continuous hidden state (`0` hardcoded `expert-hints`), and governs MoE residency!
(def (router-route-utterance-turn!
       (rtr : endogenous-substrate-router)
       m (base-seq : emmu-seq) (base-pos : :fixnum)
       intent-id:                 (intent-id : :fixnum)
       utterance-tokens:          (utterance-tokens : :list := '())
       utterance-text:            (utt-text : :string := "")
       active-summary:            (act-summary : :string := "")
       visual-tile-fvecs:         (vis-tiles : :list := '())
       semantic-hidden:           (h-override #f)
       use-live-semantic-router?: (live-sem? : :boolean := #f)
       decision-head:             (dhead #f)
       decision-session:          (dsess #f)
       proposed-act:              (proposed-act : :symbol := 'binding-state-update)
       margin-bp:                 (margin-bp : :fixnum := 2500)
       endorsed?:                 (endorsed? : :boolean := #t)
       hypothesis-clause:         (hyp-cid : :fixnum := 1))
  => reasoning-router-turn-receipt
  (using (r rtr :- endogenous-substrate-router)
    (using (b r.moe-bank :- intent-moe-bank)
      (set! r.generation (fx+ r.generation 1))
      (set! r.turns-routed (fx+ r.turns-routed 1))
      (%rlc-tel! 0 1)
      (let ((before-hot (make-vector b.n-layers '())))
        (let snap ((l 0))
          (when (fx< l b.n-layers)
            (vector-set! before-hot l (intent-moe-layer-hot-experts b l))
            (snap (fx+ l 1))))
        (let-values (((eff-prop eff-marg eff-end)
                      (if live-sem?
                        (let ((dec (semantic-route-speech-act-live!
                                     SemanticRouterEngine. dhead dsess act-summary utt-text endorsed?)))
                          (values (semantic-route-decision-proposed-act dec)
                                  (semantic-route-decision-margin-bp dec)
                                  (semantic-route-decision-endorsed? dec)))
                        (values proposed-act margin-bp endorsed?)))
                     ((h-bar cjk? n-vis)
                      (if (f32vector? h-override)
                        (let ((fl (if (and (string? utt-text) (fx> (string-length utt-text) 0))
                                    (cjk-string-flags utt-text) 0)))
                          (values h-override
                                  (not (fx= (fxand fl (fxior +CJK-FLAG-IDEOGRAPH+ +CJK-FLAG-SENTENCE-END+)) 0))
                                  (length vis-tiles)))
                        (router-probe-shallow-multimodal-hidden!
                          rtr m base-seq base-pos utterance-tokens
                          utterance-text: utt-text visual-tile-fvecs: vis-tiles))))
          (let-values (((enforced-act failed-closed?)
                        (semantic-enforce-fail-closed-gate eff-prop eff-marg eff-end r.min-margin-bp))
                       ((inferred-v _sig hit? dist)
                        (router-infer-endogenous-experts rtr m h-bar)))
            (when failed-closed? (%rlc-tel! 6 1))
            (cond
              ((or (eq? enforced-act 'read-only-status-audit)
                   (eq? enforced-act 'orthogonal-unrelated-turn)
                   (eq? enforced-act 'retrospective-conflict-challenge))
               (set! r.freeze-protections (fx+ r.freeze-protections 1))
               (%rlc-tel! 1 1)
               (make-reasoning-router-turn-receipt
                 enforced-act failed-closed? #t hit? dist cjk? n-vis inferred-v 0 0 0 0 0))
              ((eq? enforced-act 'ephemeral-what-if-hypothesis)
               (%rlc-tel! 2 1)
               (let* ((cid      (fxmax 1 hyp-cid))
                      (reloaded (intent-moe-enter-reasoning-phase! b cid 'counterfactual-hypothesis inferred-v))
                      (evicted  (%count-evicted-previous-hot before-hot b)))
                 (hash-put! r.active-subgoal-map cid inferred-v)
                 (make-reasoning-router-turn-receipt
                   enforced-act failed-closed? #f hit? dist cjk? n-vis inferred-v reloaded evicted 0 0 0)))
              (else
               (%rlc-tel! 3 1)
               (let* ((all-e   (let lp ((e 0) (ac '())) (if (fx>= e b.n-experts) (reverse ac) (lp (fx+ e 1) (cons e ac)))))
                      (flr-e   (let lp ((e 0) (ac '())) (if (fx>= e b.base-core-cap) (reverse ac) (lp (fx+ e 1) (cons e ac)))))
                      (l0-seed (if (fx> (vector-length inferred-v) 0) (vector-ref inferred-v 0) '()))
                      (_crep   (invoke-causal-expert-analyzer-cap!
                                 all-e flr-e '() '() l0-seed '() l0-seed
                                 (lambda (_a _f _p _ce seeds _rs _hs) seeds)))
                      (reloaded (intent-moe-bind-user-intent!
                                  b intent-id enforced-act inferred-v unload-superseded?: #t))
                      (evicted  (%count-evicted-previous-hot before-hot b))
                      (prepacks (if (and (physical-elastic-moe-store? r.slab-store)
                                         (eq? b.coexist-regime 'nominal))
                                  (physical-elastic-moe-step-prewave-prepacks! r.slab-store 'nominal) 0)))
                 (make-reasoning-router-turn-receipt
                   enforced-act failed-closed? #f hit? dist cjk? n-vis inferred-v reloaded evicted prepacks 0 0))))))))))

;; `<think>` Causal-Graph Subgoal Lookahead Pre-Staging via `Reasoning.TemporalCausality`
;; (`causal-lookahead-select-candidate`, strictly `speculative-gpu-bytes = 0`).
(def (router-plan-and-prestage-think-subgoal!
       (rtr : endogenous-substrate-router)
       m (current-subgoal-id : :string)
       (causal-edges : :list)
       (resident-subgoals : :list)
       (defeated-subgoals : :list)
       (subgoal-size-alist : :list)
       (target-clause-id : :fixnum)
       (next-subgoal-hidden : :f32vector)
       proto: (proto ReasoningLifecycleRouterProto.))
  => reasoning-subgoal-lookahead-receipt
  (using (r rtr :- endogenous-substrate-router)
    (let* ((max-uma  (:- (.@ proto default-max-uma-bytes) :integer))
           (max-pref (:- (.@ proto default-max-prefetch-bytes) :integer))
           (plan     (causal-lookahead-select-candidate
                       current-subgoal-id causal-edges resident-subgoals
                       defeated-subgoals subgoal-size-alist max-uma max-pref 0)))
      (if (or (not (causal-lookahead-candidate-plan-launch? plan))
              (fx<= target-clause-id 0))
        (make-reasoning-subgoal-lookahead-receipt
          #f "" target-clause-id 0 (make-vector (intent-moe-bank-n-layers r.moe-bank) '())
          0 (causal-lookahead-candidate-plan-reason plan))
        (let-values (((inferred-v _sig _hit? _dist)
                      (router-infer-endogenous-experts rtr m next-subgoal-hidden)))
          (let ((reloaded (intent-moe-enter-reasoning-phase!
                            r.moe-bank target-clause-id 'causal-subgoal-lookahead inferred-v)))
            (hash-put! r.active-subgoal-map target-clause-id inferred-v)
            (%rlc-tel! 4 1)
            (make-reasoning-subgoal-lookahead-receipt
              #t (causal-lookahead-candidate-plan-candidate-entity-id plan)
              target-clause-id reloaded inferred-v
              (causal-lookahead-candidate-plan-speculative-gpu-bytes plan)
              (causal-lookahead-candidate-plan-reason plan))))))))

(def (router-unload-think-clause-causal!
       (rtr : endogenous-substrate-router) (clause-id : :fixnum)
       seq-manifold: (mf-opt #f) retract-dred?: (retract? #f)) => :fixnum
  (using (r rtr :- endogenous-substrate-router)
    (hash-remove! r.active-subgoal-map clause-id)
    (when (and retract? (edvm-seq-manifold? mf-opt) (fx> clause-id 0)
               (not (edvm-manifold-clause-retracted? mf-opt clause-id)))
      (edvm-manifold-dred-retract-clause! mf-opt clause-id))
    (let ((unloaded (intent-moe-unload-reasoning-clause! r.moe-bank clause-id)))
      (when (fx> unloaded 0)
        (set! r.causal-unloads (fx+ r.causal-unloads unloaded))
        (%rlc-tel! 5 unloaded))
      unloaded)))

(def (router-make-ascent-think-effect-cap
       (rtr : endogenous-substrate-router)
       active-clause-fn: (clause-fn : :procedure)
       seq-manifold:     (mf-opt #f))
  (make-ascent-effect-dispatcher-capability
    'router-ascent-think-lifecycle-governor
    (lambda (tag payload default-thunk)
      (let ((cid (clause-fn tag payload)))
        (cond
          ((and (eq? tag 'ascent-subgoal-solved) (fixnum? cid) (fx> cid 0))
           (router-unload-think-clause-causal! rtr cid seq-manifold: mf-opt retract-dred?: #f)
           (default-thunk))
          ((and (eq? tag 'ascent-contradiction) (fixnum? cid) (fx> cid 0))
           (router-unload-think-clause-causal! rtr cid seq-manifold: mf-opt retract-dred?: #t)
           (default-thunk))
          (else (default-thunk)))))))

(def (router-recertify-reasoning-lifecycle-policy!
       (obl-table-5 : :t) (new-min-margin-bp : :fixnum)
       (proto ReasoningLifecycleRouterProto.))
  (let* ((full-m  (:- (.@ proto proof-full-mask) :fixnum))
         (touch-m (:- (.@ proto proof-lifecycle-touch) :fixnum))
         (pend-m  (formal-proof-kernel-pending-mask obl-table-5 touch-m))
         (valid?  (and (fx>= new-min-margin-bp 500) (fx<= new-min-margin-bp 9500)))
         (cert    (formal-proof-kernel-close-pending-mask full-m full-m pend-m (if valid? pend-m 0)))
         (ok?     (and (fx= pend-m touch-m) (fx= cert full-m))))
    (when ok? (%rlc-tel! 7 1))
    (values ok? pend-m cert)))
