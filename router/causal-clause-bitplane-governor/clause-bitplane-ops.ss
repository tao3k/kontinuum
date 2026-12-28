;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/router/causal-clause-bitplane-governor/clause-bitplane-ops
;;; Module:    Router.causal-clause-bitplane-governor
;;;
;;; Orchestrates WEAVE cluster routing directly over the down-dispatched features
;;; via `prefix-in`:
;;;   1. `(emmu-kv +dual-view-isolation)` (`emuu-kv.*`);
;;;   2. `(oopp +prefill)` (`oopp-prefill.*`);
;;;   3. `(oopp +block-isolated-attention)` (`oopp-attn.*`).

(import (only-in :clan/poo/object .def .@ .call force-object)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defmethod prototype)
        :tao3k/kontinuum/std/contracts/protocols
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel
                 ShannonSourceChannelContractMixin. shannon-source-channel-contract-valid?)
        (only-in :tao3k/kontinuum/std/contracts/vocab-quotient-manifold ConceptManifoldContractMixin.)
        (only-in :tao3k/kontinuum/std/contracts/thermodynamic-hierarchy ThermodynamicContinuumMixin.)
        (only-in :tao3k/kontinuum/std/contracts/epistemic-federation-envelope EpistemicEnvelopeContractMixin.)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/std/algorithms/sgpt-page-table
        :tao3k/kontinuum/runtime/edvm/canonical-cut-migration
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/edvm/thinking-session
        (prefix-in :tao3k/kontinuum/runtime/emmu-kv/features/dual-view-isolation/layout emuu-kv.)
        (prefix-in :tao3k/kontinuum/runtime/oopp/features/prefill/prefill oopp-prefill.)
        (prefix-in :tao3k/kontinuum/runtime/oopp/features/block-isolated-attention/attention oopp-attn.)
        :tao3k/kontinuum/router/weave-fabric/types
        :tao3k/kontinuum/router/weave-handoff/types
        "./types.ss")

(export
  (import: "./types.ss")
  RouterCausalClauseBitplaneGovernorProto.
  default-router-causal-clause-bitplane-telemetry-sink
  ccbg-record-telemetry!
  router-causal-clause-bitplane-governor-metrics
  reset-router-causal-clause-bitplane-governor-metrics!
  router-execute-causal-clause-filtered-cut!
  router-dispatch-oopp-super32-bitplane-prefetch!)

(declare (block) (standard-bindings) (extended-bindings))

(.def (RouterCausalClauseBitplaneGovernorProto. self
        [ShannonSourceChannelContractMixin.
         ConceptManifoldContractMixin.
         ThermodynamicContinuumMixin.
         EpistemicEnvelopeContractMixin.])
  feature-name:                'router-causal-clause-bitplane-and-counter-pareto-governor
  implementation-name:         'emuu-clause-cut-oopp-super32-and-counter-pareto-superwave
  zero-ulp-exact?:             #t
  default-cegar-margin-bp:     20000
  default-min-counter-samples: 2
  default-tau-cert-mnats:      105
  proof-full-mask:             #b11111
  proof-prefetch-touch:        #b00100)

(without-observation
  (lambda ()
    (.defmethod (engine-contract-admissible?
                  (m (prototype RouterCausalClauseBitplaneGovernorProto.)) _ctx)
      (qualifier (contract-and))
      (and (shannon-source-channel-contract-valid? m)
           (fx>= (:- (.@ m default-cegar-margin-bp) :fixnum) 20000)
           (fx>= (:- (.@ m default-min-counter-samples) :fixnum) 1)
           (fx<= (:- (.@ m default-tau-cert-mnats) :fixnum) 105)))
    (.defmethod (engine-capabilities
                  (m (prototype RouterCausalClauseBitplaneGovernorProto.)))
      (qualifier (policy-append))
      '(downward-emuu-kv-dual-view-clause-filtered-split-merkle-routing
        downward-oopp-prefill-and-block-isolated-super32-bitplane-attention
        closed-loop-hardware-counter-quiescent-pareto-superwave))))

(force-object RouterCausalClauseBitplaneGovernorProto.)

(def default-router-causal-clause-bitplane-telemetry-sink
  (make-still-telemetry-sink
    8 '(ccbg-clause-cuts ccbg-elided-tombstone-blocks ccbg-lossless-firewalls
        ccbg-cross-tenant-blocks ccbg-super32-prefetches ccbg-super32-lsb-escalations
        ccbg-counter-pareto-promotions ccbg-counter-circuit-trips)))

(def (ccbg-record-telemetry! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! default-router-causal-clause-bitplane-telemetry-sink slot delta))
  (void))

(def (%ccbg-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv)
                (telemetry-sink-read-slot default-router-causal-clause-bitplane-telemetry-sink slot)))
    s))

(def (reset-router-causal-clause-bitplane-governor-metrics!) => :void
  (telemetry-sink-reset! default-router-causal-clause-bitplane-telemetry-sink) (void))

(def (router-causal-clause-bitplane-governor-metrics) => :list
  (list (cons 'clause-filtered-cuts      (%ccbg-tel-ref 0))
        (cons 'elided-tombstone-blocks   (%ccbg-tel-ref 1))
        (cons 'lossless-firewall-turns   (%ccbg-tel-ref 2))
        (cons 'cross-tenant-blocks       (%ccbg-tel-ref 3))
        (cons 'super32-prefetches        (%ccbg-tel-ref 4))
        (cons 'super32-lsb-escalations   (%ccbg-tel-ref 5))
        (cons 'counter-pareto-promotions (%ccbg-tel-ref 6))
        (cons 'counter-circuit-trips     (%ccbg-tel-ref 7))))

(def (%stamp-range! (mf : edvm-seq-manifold) (lo : :fixnum) (hi : :fixnum)) => :void
  (let lp ((p lo))
    (when (fx< p hi)
      (edvm-stamp-token-clause! mf p)
      (lp (fx+ p 1))))
  (void))

(def (%count-resurrected-cids (dst-mf : :t) (refuted-cids : :list)) => :fixnum
  (if (not (edvm-seq-manifold? dst-mf)) 0
    (let lp ((xs refuted-cids) (bad 0))
      (if (null? xs) bad
        (lp (cdr xs)
            (if (and (fx> (car xs) 0)
                     (not (edvm-manifold-clause-retracted? dst-mf (car xs))))
              (fx+ bad 1) bad))))))

(def (router-execute-causal-clause-filtered-cut!
       (src-arena : emmu-slab-arena) (src-seq : emmu-seq)
       (peer-ep : weave-peer-handoff-endpoint)
       weave-tenant-id:             (tenant-id : :string := "tenant-default")
       weave-domain-u64:            (domain-u64 : :integer := 1)
       thinking-mode:               (tmode : :symbol := 'certified-shortcircuit)
       tokens-per-block:            (tpb : :fixnum := 4)
       prompt-tokens:               (prompt-toks : :fixnum := 4)
       isolated-fact-block-lens:    (fact-lens : :list := '(4))
       dead-branch-tokens:          (dead-toks : :fixnum := 4)
       live-think-tokens:           (think-toks : :fixnum := 8)
       answer-tokens:               (ans-toks : :fixnum := 4)
       min-think-budget:            (min-budget : :fixnum := 4)
       goal-certified-at-step:      (cert-step : :fixnum := 4)
       observed-coactive-experts:   (coact-experts : :list := '())
       model-epoch:                 (model-epoch : :fixnum := 1)
       plasticity-epoch:            (plasticity-epoch : :fixnum := 1)
       query-l2-norm:               (q-norm : :flonum := 1.0)
       observed-margin:             (margin : :flonum := 1.4)
       require-exact-0ulp?:         (exact-0ulp? : :boolean := #f)
       tombstone-retracted-clauses: (tomb-cids : :list := '())
       proto:                       (proto RouterCausalClauseBitplaneGovernorProto.))
  => router-causal-clause-cut-receipt
  (ccbg-record-telemetry! 0 1)
  (using (p peer-ep :- weave-peer-handoff-endpoint)
    (using (wn p.worker-node :- weave-worker-node)
      (if (or (not (string=? wn.weave-tenant-id tenant-id))
              (not (= wn.weave-domain-u64 domain-u64))
              (not (emmu-slab-arena? p.arena))
              (not (emuu-canonical-pool? p.canonical-pool)))
        (begin
          (ccbg-record-telemetry! 3 1)
          (make-router-causal-clause-cut-receipt
            #f 'fail-closed-cross-tenant 'none #f 'rejected
            0 0 0 0 0 #f #f 0 0 0 0 0 0 64 64 64 64 1.0 0 #f #f))
        (let* ((lossless? (eq? tmode 'exact-lossless))
               (fact-sum  (let lp ((xs fact-lens) (s 0))
                            (if (null? xs) s (lp (cdr xs) (fx+ s (fxmax 1 (car xs)))))))
               (tot-cap   (fx+ prompt-toks fact-sum dead-toks think-toks ans-toks 16))
               (mf        (or (seq-edvm-manifold src-seq)
                              (attach-edvm-manifold! src-seq (create-edvm-seq-manifold tot-cap 4))))
               (lay       (or (emuu-kv.seq-layout src-seq)
                              (let ((l (emuu-kv.create-layout prompt-toks fact-lens)))
                                (emuu-kv.attach-seq-layout! src-seq l) l)))
               (sched     (oopp-prefill.make-scheduler chunk-tokens: (fxmax 1 tpb)))
               (oopp-wvs  (oopp-attn.plan-isolated-fact-chunks lay sched))
               (pol       (create-edvm-thinking-policy
                            mode: (if lossless? 'exact-lossless 'certified-shortcircuit)
                            min-think-budget: (fxmax 1 min-budget)
                            ephemeral-fold?: (not lossless?)))
               (sess      (create-edvm-thinking-session mf policy: pol bi-layout: lay))
               (think-p0  (fx+ prompt-toks fact-sum)))
          (when lossless? (ccbg-record-telemetry! 2 1))
          (edvm-manifold-set-active-clause! mf 0 1)
          (%stamp-range! mf 0 think-p0)
          (let* ((root-tcid (edvm-thinking-enter-think! sess think-p0 predicted-experts: coact-experts))
                 (dead-cid  (if (fx> dead-toks 0)
                              (edvm-thinking-open-clause! sess root-tcid phase: 'thinking
                                                          predicted-experts: coact-experts)
                              -1))
                 (dead-end  (fx+ think-p0 (fxmax 0 dead-toks))))
            (when (fx> dead-cid 0)
              (%stamp-range! mf think-p0 dead-end)
              (edvm-thinking-refute-clause! sess dead-cid resume-clause: root-tcid)
              (emuu-kv.tombstone-branch-span! lay think-p0 dead-end))
            (let ((_live-cid (edvm-thinking-open-clause! sess root-tcid phase: 'thinking
                                                         predicted-experts: coact-experts)))
              (let lp ((step 0) (pos dead-end) (forced-reason #f))
                (if (or (fx>= step think-toks) forced-reason)
                  (let* ((think-end pos)
                         (creason   (or forced-reason (if lossless? 'lossless-full-horizon 'natural)))
                         (unloaded  (edvm-thinking-close-and-fold!
                                      sess think-end reason: creason
                                      retract-scratch?: (not lossless?)))
                         (ans-end   (fx+ think-end ans-toks)))
                    (%stamp-range! mf think-end ans-end)
                    (let* ((q-turn2  ans-end)
                           (z-bleed? (if lossless?
                                       (oopp-attn.allows-key? lay q-turn2 dead-end)
                                       (and (not (oopp-attn.allows-key? lay q-turn2 dead-end))
                                            (or (fx<= dead-toks 0)
                                                (not (oopp-attn.allows-key? lay q-turn2 think-p0)))
                                            (oopp-attn.allows-key? lay q-turn2 0)
                                            (or (fx<= ans-toks 0)
                                                (oopp-attn.allows-key? lay q-turn2 think-end)))))
                           (aud-ok?  (begin
                                       (edvm-thinking-set-audit-view! sess #t)
                                       (let ((vis (oopp-attn.allows-key? lay q-turn2 dead-end)))
                                         (edvm-thinking-set-audit-view! sess #f)
                                         vis)))
                           (pkt      (emuu-kv.build-clause-filtered-cut
                                       src-arena src-seq p.canonical-pool ans-end
                                       model-epoch: model-epoch plasticity-epoch: plasticity-epoch
                                       tokens-per-block: (fxmax 1 tpb)
                                       query-l2-norm: q-norm observed-margin: margin
                                       require-exact-0ulp?: exact-0ulp?
                                       extra-tombstoned-clauses: tomb-cids))
                           (dseq     (emmu-seq-create p.arena (emmu-seq-max-blocks src-seq)))
                           (dmf      (attach-edvm-manifold! dseq (edvm-manifold-fork mf)))
                           (hyd?     (emuu-kv.hydrate-clause-filtered-cut!
                                       p.arena dseq p.canonical-pool pkt
                                       dst-manifold: dmf
                                       extra-tombstoned-clauses: tomb-cids))
                           (all-ref  (append (edvm-thinking-session-refuted-clauses sess) tomb-cids))
                           (resurr   (%count-resurrected-cids dmf all-ref))
                           (elided   (emuu-kv.clause-filtered-cut-packet-elided-tombstone-blocks pkt))
                           (st       (edvm-thinking-session-stats sess)))
                      (when (fx> elided 0) (ccbg-record-telemetry! 1 elided))
                      (make-router-causal-clause-cut-receipt
                        (and hyd? (fx= resurr 0))
                        (if lossless? 'exact-lossless-unfiltered-cut 'clause-filtered-progressive-cut)
                        wn.worker-id
                        (if lossless? (and (not forced-reason) (fx= step think-toks)) #t)
                        creason
                        (cdr (assq 'think-tokens st))
                        (cdr (assq 'clauses-opened st))
                        (cdr (assq 'clauses-refuted st))
                        (cdr (assq 'moe-unloads-total st))
                        (length oopp-wvs)
                        z-bleed? aud-ok? 0
                        (emuu-kv.clause-filtered-cut-packet-total-blocks pkt)
                        (emuu-kv.clause-filtered-cut-packet-shared-merkle-blocks pkt)
                        elided
                        (emuu-kv.clause-filtered-cut-packet-cegar-msb-blocks pkt)
                        (emuu-kv.clause-filtered-cut-packet-cegar-lsb-blocks pkt)
                        (emuu-kv.clause-filtered-cut-packet-clause-filtered-wire-bytes pkt)
                        (emuu-kv.clause-filtered-cut-packet-unfiltered-progressive-wire-bytes pkt)
                        (emuu-kv.clause-filtered-cut-packet-split-merkle-full-wire-bytes pkt)
                        (emuu-kv.clause-filtered-cut-packet-monolithic-wire-bytes pkt)
                        (emuu-kv.clause-filtered-cut-packet-wire-shannon-gain pkt)
                        resurr dseq pkt)))
                  (begin
                    (edvm-stamp-token-clause! mf pos)
                    (let* ((tok-id (fx+ 10 (fxmodulo step 3)))
                           (goal?  (and (fx> cert-step 0) (fx>= (fx+ step 1) cert-step)))
                           (dec    (edvm-thinking-observe-step!
                                     sess tok-id goal-certified?: goal? sentence-boundary?: #t)))
                      (lp (fx+ step 1) (fx+ pos 1)
                          (if (edvm-thinking-step-decision-force-close? dec)
                            (edvm-thinking-step-decision-action dec)
                            #f)))))))))))))

(def (router-dispatch-oopp-super32-bitplane-prefetch!
       (sgpt-tbl : sgpt-page-table) (q : :f32vector) (page-keys-alist : :list)
       (tau-fault : :flonum) (fault-blocks-cap : :fixnum)
       weave-tenant-id:        (tenant-id : :string := "tenant-default")
       expected-tenant-id:     (expected-tenant : :string := "tenant-default")
       delayed-needle-page-id: (needle-id : :fixnum := -1))
  => oopp-attn.super32-bitplane-attention-receipt
  (if (not (string=? tenant-id expected-tenant))
    (begin
      (ccbg-record-telemetry! 3 1)
      (oopp-attn.make-super32-bitplane-attention-receipt
        #f 'fail-closed-cross-tenant '() #f #f 0 0 0 -1 -1 #f #f 0 1 1.0 0))
    (let ((rc (oopp-attn.resolve-super32-bitplane-attention!
                sgpt-tbl q page-keys-alist tau-fault fault-blocks-cap
                delayed-needle-page-id: needle-id)))
      (ccbg-record-telemetry! 4 1)
      (when (fx> (oopp-attn.super32-bitplane-attention-receipt-lsb-escalated-pages rc) 0)
        (ccbg-record-telemetry! 5 (oopp-attn.super32-bitplane-attention-receipt-lsb-escalated-pages rc)))
      rc)))
