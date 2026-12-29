;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/features/cluster-gateway/weave-epistemic-gateway
;;; Module:    Server.IdwrMesh (WEAVE x Server Zero-Trust Closed-Loop Epistemic Gateway)
;;;
;;; Unifies Top-Level `Router` (`EndogenousSubstrate`, `ReasoningLifecycle`,
;;; `WeaveFabric`, `KernelSuperwave`) with `Runtime.Edvm` (`SpeculativeEpistemicTree`,
;;; `OnlineJepaEpistemicPlasticity`) inside the `Server` plane (`< 400 LOC`,
;;; zero C/FFI, zero raw OS mutexes, zero hardcoded `expert-hints`).

(import (only-in :clan/poo/object .def .@ force-object)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defmethod prototype)
        :tao3k/kontinuum/std/contracts/protocols
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel
                 ShannonSourceChannelContractMixin. shannon-source-channel-contract-valid?)
        (only-in :tao3k/kontinuum/std/contracts/thermodynamic-hierarchy ThermodynamicContinuumMixin.)
        (only-in :tao3k/kontinuum/std/contracts/epistemic-federation-envelope EpistemicEnvelopeContractMixin.)
        (only-in :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
                 formal-proof-kernel-pending-mask formal-proof-kernel-close-pending-mask)
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/jepa/types
        :tao3k/kontinuum/runtime/jepa/quotient-manifold
        :tao3k/kontinuum/runtime/jepa/duplex-provenance
        :tao3k/kontinuum/runtime/edvm/intent-moe-residency
        :tao3k/kontinuum/runtime/edvm/physical-elastic-moe-slab
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/edvm/speculative-epistemic-tree
        :tao3k/kontinuum/runtime/edvm/online-jepa-epistemic-plasticity
        :tao3k/kontinuum/router/endogenous-substrate/objects
        :tao3k/kontinuum/router/reasoning-lifecycle/types
        :tao3k/kontinuum/router/reasoning-lifecycle/objects
        :tao3k/kontinuum/router/weave-fabric/objects
        :tao3k/kontinuum/router/kernel-superwave/objects)

(export
  WeaveEpistemicGatewayProto. default-weave-epistemic-gateway-telemetry-sink
  weave-epistemic-gateway-metrics reset-weave-epistemic-gateway-metrics!
  (struct-out weave-gateway-subgoal-crystal) (struct-out weave-epistemic-gateway)
  (struct-out weave-closed-loop-turn-receipt)
  create-weave-epistemic-gateway weave-gateway-register-or-update-worker!
  weave-gateway-quarantine-byzantine-worker! weave-gateway-admissible-workers
  weave-gateway-calibrator-prune-tree weave-gateway-execute-closed-loop-turn!
  weave-gateway-retract-premise-dred! weave-gateway-recertify-policy!)

(declare (block) (standard-bindings) (extended-bindings))

(.def (WeaveEpistemicGatewayProto. self
        [ShannonSourceChannelContractMixin. ThermodynamicContinuumMixin. EpistemicEnvelopeContractMixin.])
  feature-name: 'weave-server-zero-trust-epistemic-gateway
  implementation-name: 'byzantine-isolated-self-sharpening-closed-loop-gateway
  zero-ulp-exact?: #t default-confirm-turns: 2 default-calibrated-fe-cap-milli: 450
  zero-wave-crystal-bytes: 64 proof-full-mask: #b11111 proof-gateway-touch: #b00001)

(without-observation
  (lambda ()
    (.defmethod (engine-contract-admissible? (m (prototype WeaveEpistemicGatewayProto.)) _ctx)
      (qualifier (contract-and))
      (and (shannon-source-channel-contract-valid? m)
           (fx>= (:- (.@ m default-confirm-turns) :fixnum) 2)
           (fx>  (:- (.@ m default-calibrated-fe-cap-milli) :fixnum) 0)
           (fx>  (:- (.@ m zero-wave-crystal-bytes) :fixnum) 0)))
    (.defmethod (engine-capabilities (m (prototype WeaveEpistemicGatewayProto.)))
      (qualifier (policy-append))
      '(zero-trust-multitenant-weave-and-instant-byzantine-quarantine
        speech-act-endogenous-router-residency-freeze
        online-jepa-calibrated-speculative-tree-self-sharpening
        bellman-zero-wave-l0-crystal-and-non-lifo-dred-cascade))))

(force-object WeaveEpistemicGatewayProto.)

(def +wgw-tel-slots+
  '((closed-loop-turns . 0) (zero-wave-l0-hits . 1) (speculative-tree-waves . 2)
    (calibrated-jepa-prunes . 3) (online-jepa-calibrations . 4)
    (byzantine-quarantines . 5) (zero-trust-rejects . 6) (selective-policy-recerts . 7)))

(def default-weave-epistemic-gateway-telemetry-sink
  (make-still-telemetry-sink
    8 '(wgw-closed-loop-turns wgw-zero-wave-l0-hits wgw-spec-tree-waves wgw-cal-jepa-prunes
        wgw-online-jepa-cals wgw-byzantine-quarantines wgw-zero-trust-rejects wgw-selective-recerts)))

(def (%wgw-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! default-weave-epistemic-gateway-telemetry-sink slot delta)) (void))

(def (%wgw-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot default-weave-epistemic-gateway-telemetry-sink slot))) s))

(def (reset-weave-epistemic-gateway-metrics!) => :void
  (telemetry-sink-reset! default-weave-epistemic-gateway-telemetry-sink) (void))
(def (weave-epistemic-gateway-metrics) => :list
  (map (lambda (kv) (cons (car kv) (%wgw-tel-ref (cdr kv)))) +wgw-tel-slots+))

(defstruct weave-gateway-subgoal-crystal
  ((subgoal-key : :symbol) (clause-id : :fixnum) (accepted-tokens : :list)
   (accepted-fnv64 : :list) (confirm-count : :fixnum) (crystallized? : :boolean))
  transparent: #t final: #t id: tao3k/kontinuum/server#weave-gateway-subgoal-crystal)

(defstruct weave-epistemic-gateway
  ((proto : :t) (substrate-router : endogenous-substrate-router)
   (online-jepa : online-jepa-epistemic-calibrator) (backend : :symbol)
   (confirm-turns : :fixnum) (calibrated-fe-cap : :fixnum)
   (workers : :list) (quarantined-workers : :list) (crystals : :list) (retracted-clauses : :list)
   (superwave-tape : :u8vector) (routed-to-quarantined : :fixnum)
   (cross-tenant-leaks : :fixnum) (stale-l0-hits : :fixnum))
  transparent: #t final: #t id: tao3k/kontinuum/server#weave-epistemic-gateway)

(defstruct weave-closed-loop-turn-receipt
  ((admitted? : :boolean) (phase : :symbol) (selected-worker-id : :symbol)
   (weave-transport-sort : :symbol) (speech-act : :symbol) (residency-frozen? : :boolean)
   (zero-wave-l0-hit? : :boolean) (accepted-tokens : :list) (accepted-logits-fnv64 : :list)
   (neural-superwaves : :fixnum) (calibrated-jepa-pruned : :fixnum) (surviving-tree-nodes : :fixnum)
   (superwave-compute-path : :symbol) (online-jepa-updated? : :boolean) (taint-quarantined? : :boolean)
   (pre-turn-jepa-mse : :flonum) (post-turn-jepa-mse : :flonum)
   (physical-shannon-bytes : :integer) (degenerate-baseline-bytes : :integer)
   (closed-loop-shannon-gain : :flonum))
  transparent: #t final: #t id: tao3k/kontinuum/server#weave-closed-loop-turn-receipt)

(def (create-weave-epistemic-gateway
       (rtr : endogenous-substrate-router) (cal : online-jepa-epistemic-calibrator)
       backend: (backend 'metal) confirm-turns: (ct-opt #f) calibrated-fe-cap: (fe-opt #f)
       proto: (proto WeaveEpistemicGatewayProto.)) => weave-epistemic-gateway
  (make-weave-epistemic-gateway
    proto rtr cal backend
    (fxmax 2 (or ct-opt (:- (.@ proto default-confirm-turns) :fixnum)))
    (fxmax 1 (or fe-opt (:- (.@ proto default-calibrated-fe-cap-milli) :fixnum)))
    '() '() '() '() (make-u8vector (* 16 256) 0) 0 0 0))

(def (weave-gateway-register-or-update-worker!
       (gw : weave-epistemic-gateway) (node : weave-worker-node)) => :void
  (using (g gw :- weave-epistemic-gateway)
    (let ((wid (weave-worker-node-worker-id node)))
      (set! g.workers
        (cons node (let lp ((xs g.workers) (ac '()))
                     (if (null? xs) (reverse ac)
                       (if (eq? (weave-worker-node-worker-id (car xs)) wid)
                         (lp (cdr xs) ac) (lp (cdr xs) (cons (car xs) ac))))))))) (void))

(def (weave-gateway-quarantine-byzantine-worker!
       (gw : weave-epistemic-gateway) (bad-worker-id : :symbol)) => :void
  (using (g gw :- weave-epistemic-gateway)
    (unless (memq bad-worker-id g.quarantined-workers)
      (set! g.quarantined-workers (cons bad-worker-id g.quarantined-workers))
      (%wgw-tel! 5 1))) (void))

(def (weave-gateway-admissible-workers (gw : weave-epistemic-gateway)) => :list
  (using (g gw :- weave-epistemic-gateway)
    (let lp ((xs g.workers) (ac '()))
      (if (null? xs) (reverse ac)
        (if (memq (weave-worker-node-worker-id (car xs)) g.quarantined-workers)
          (lp (cdr xs) ac) (lp (cdr xs) (cons (car xs) ac)))))))

(def (%clause-tainted-or-retracted? (gw : weave-epistemic-gateway) (mf-opt : :t) (cid : :fixnum))
  (using (g gw :- weave-epistemic-gateway)
    (using (c g.online-jepa :- online-jepa-epistemic-calibrator)
      (let* ((peng (jepa-world-runtime-provenance-engine c.jepa-rt))
             (tnt? (and (fx> cid 0) (jepa-ascent-provenance-engine? peng)
                        (jepa-ascent-clause-unendorsed-tainted? peng cid)))
             (ret? (and (fx> cid 0)
                        (or (memv cid g.retracted-clauses) (memv cid c.retracted-clauses)
                            (and (edvm-seq-manifold? mf-opt) (edvm-manifold-clause-retracted? mf-opt cid))
                            (and (jepa-ascent-provenance-engine? peng)
                                 (jepa-ascent-clause-dred-retracted? peng cid))))))
        (values tnt? ret?)))))

(def (%latent-mse-milli (a : :f32vector) (b : :f32vector)) => :fixnum
  (let ((d (fxmin (f32vector-length a) (f32vector-length b))))
    (let lp ((i 0) (s 0.0))
      (if (fx>= i d) (inexact->exact (flround (fl* 1000.0 (fl/ s (exact->inexact (fxmax 1 d))))))
        (let ((df (fl- (f32vector-ref a i) (f32vector-ref b i))))
          (lp (fx+ i 1) (fl+ s (fl* df df))))))))

(def (weave-gateway-calibrator-prune-tree
       (gw : weave-epistemic-gateway) (nodes : :list)
       seq-manifold: (mf #f) initial-latent: (z-init #f) goal-latent: (z-goal #f) fe-cap-milli: (fe-opt #f))
  (using (g gw :- weave-epistemic-gateway)
    (let* ((nvec (list->vector nodes)) (n (vector-length nvec))
           (fecap (fxmax 1 (or fe-opt g.calibrated-fe-cap)))
           (status (make-vector n 'pending)) (lats (make-vector n #f)))
      (vector-set! status 0 'admitted)
      (when (f32vector? z-init) (vector-set! lats 0 z-init))
      (let lp ((i 1) (cal-pruned 0))
        (if (fx>= i n)
          (let collect ((k 0) (acc '()) (remap (make-s32vector n -1)) (nid 0))
            (if (fx>= k n) (values (reverse acc) cal-pruned)
              (if (not (eq? (vector-ref status k) 'admitted))
                (collect (fx+ k 1) acc remap nid)
                (let* ((nd (:- (vector-ref nvec k) speculative-tree-node))
                       (np (if (fx= k 0) -1 (s32vector-ref remap (speculative-tree-node-parent-id nd)))))
                  (s32vector-set! remap k nid)
                  (collect (fx+ k 1)
                           (cons (make-speculative-tree-node
                                   nid np (speculative-tree-node-draft-token nd)
                                   (speculative-tree-node-action-code nd) (speculative-tree-node-clause-id nd)
                                   (speculative-tree-node-step-risk-mnats nd) (speculative-tree-node-grammar-mask nd))
                                 acc)
                           remap (fx+ nid 1))))))
          (let* ((nd (:- (vector-ref nvec i) speculative-tree-node))
                 (pid (speculative-tree-node-parent-id nd)) (cid (speculative-tree-node-clause-id nd)))
            (if (not (eq? (vector-ref status pid) 'admitted))
              (lp (fx+ i 1) (fx+ cal-pruned 1))
              (let-values (((tnt? ret?) (%clause-tainted-or-retracted? gw mf cid)))
                (if (or tnt? ret?)
                  (lp (fx+ i 1) (fx+ cal-pruned 1))
                  (let ((pz (vector-ref lats pid)))
                    (if (and (f32vector? pz) (f32vector? z-goal))
                      (let* ((zn (edvm-online-jepa-predict-next-latent
                                   g.online-jepa pz (speculative-tree-node-action-code nd)))
                             (fe (fx+ (%latent-mse-milli zn z-goal) (speculative-tree-node-step-risk-mnats nd))))
                        (vector-set! lats i zn)
                        (if (fx> fe fecap)
                          (lp (fx+ i 1) (fx+ cal-pruned 1))
                          (begin (vector-set! status i 'admitted) (lp (fx+ i 1) cal-pruned))))
                      (begin (vector-set! status i 'admitted) (lp (fx+ i 1) cal-pruned)))))))))))))

(def (%lookup-gateway-crystal (gw : weave-epistemic-gateway) (skey : :symbol))
  (let lp ((xs (weave-epistemic-gateway-crystals gw)))
    (if (null? xs) #f
      (if (eq? (weave-gateway-subgoal-crystal-subgoal-key (car xs)) skey) (car xs) (lp (cdr xs))))))

(def (%upsert-gateway-crystal! (gw : weave-epistemic-gateway) (skey : :symbol)
                               (cid : :fixnum) (toks : :list) (fnvs : :list)) => :void
  (using (g gw :- weave-epistemic-gateway)
    (let* ((prev (%lookup-gateway-crystal gw skey))
           (cnt  (if (and prev (fx= (weave-gateway-subgoal-crystal-clause-id prev) cid)
                          (equal? (weave-gateway-subgoal-crystal-accepted-tokens prev) toks))
                   (fx+ (weave-gateway-subgoal-crystal-confirm-count prev) 1) 1))
           (nc   (make-weave-gateway-subgoal-crystal skey cid toks fnvs cnt (fx>= cnt g.confirm-turns))))
      (set! g.crystals
        (cons nc (let lp ((xs g.crystals) (ac '()))
                   (if (null? xs) (reverse ac)
                     (if (eq? (weave-gateway-subgoal-crystal-subgoal-key (car xs)) skey)
                       (lp (cdr xs) ac) (lp (cdr xs) (cons (car xs) ac)))))))) (void)))

(def (weave-gateway-execute-closed-loop-turn!
       (gw : weave-epistemic-gateway) m (seq : emmu-seq) (base-pos : :fixnum)
       request-id: (req-id "weave-turn") weave-tenant-id: (tenant-id "tenant-default")
       weave-domain-u64: (domain-u64 1) source-arch-sort: (arch-sort 'hybrid-ssm-moe)
       model-epoch: (m-epoch 1) split-merkle-blks: (sm-blks '()) allow-e-univ-fallback?: (allow-e-univ? #t)
       subgoal-key: (skey 'epistemic-turn) clause-id: (cid 1) utterance-tokens: (utt-toks '())
       utterance-text: (utt-text "") visual-tile-fvecs: (vis-tiles '()) semantic-hidden: (sem-hidden #f)
       proposed-act: (prop-act 'binding-state-update) margin-bp: (margin-bp 2500) endorsed?: (endorsed? #t)
       speculative-tree: (tree-nodes '()) initial-latent: (z-init #f) goal-latent: (z-goal #f)
       verified-deep-latent: (z-deep #f) feedback-action-code: (fb-action 1))
  => weave-closed-loop-turn-receipt
  (using (g gw :- weave-epistemic-gateway)
    (using (r g.substrate-router :- endogenous-substrate-router)
      (%wgw-tel! 0 1)
      (let* ((mf      (seq-edvm-manifold seq))
             (rturn   (router-route-utterance-turn!
                        g.substrate-router m seq base-pos
                        intent-id: cid utterance-tokens: utt-toks utterance-text: utt-text
                        visual-tile-fvecs: vis-tiles semantic-hidden: sem-hidden
                        proposed-act: prop-act margin-bp: margin-bp endorsed?: endorsed? hypothesis-clause: cid))
             (s-act   (reasoning-router-turn-receipt-enforced-speech-act rturn))
             (froz?   (reasoning-router-turn-receipt-residency-frozen? rturn))
             (inf-vec (reasoning-router-turn-receipt-inferred-experts-by-lyr rturn))
             (hprobe  (if (f32vector? sem-hidden) sem-hidden (make-f32vector (model-hidden-dim m) 0.25)))
             (sig256  (router-compute-centered-spectral-sig256 hprobe))
             (wdec    (weave-route-cluster-request!
                        (make-weave-routing-request
                          req-id tenant-id domain-u64 arch-sort m-epoch sm-blks sig256 inf-vec allow-e-univ?)
                        (weave-gateway-admissible-workers gw))))
        (if (not (weave-route-decision-admitted? wdec))
          (begin
            (%wgw-tel! 6 1)
            (make-weave-closed-loop-turn-receipt
              #f 'fail-closed-zero-trust-or-quarantined 'none 'none s-act froz?
              #f '() '() 0 0 0 'none #f #f 0.0 0.0 0 64 1.0))
          (let-values (((tnt? ret?) (%clause-tainted-or-retracted? gw mf cid)))
            (let ((cryst (%lookup-gateway-crystal gw skey))
                  (wid   (weave-route-decision-selected-worker-id wdec))
                  (tsort (weave-route-decision-transport-sort wdec)))
              (when (memq wid g.quarantined-workers)
                (set! g.routed-to-quarantined (fx+ g.routed-to-quarantined 1)))
              (if (and cryst (weave-gateway-subgoal-crystal-crystallized? cryst)
                       (not tnt?) (not ret?) (fx= (weave-gateway-subgoal-crystal-clause-id cryst) cid))
                (let* ((ctoks (weave-gateway-subgoal-crystal-accepted-tokens cryst))
                       (cfnvs (weave-gateway-subgoal-crystal-accepted-fnv64 cryst))
                       (deg-b (max 4096 (* (max 1 (length ctoks)) (model-n-layers m)
                                           (max 1 (model-n-routed-experts m)) 4096)))
                       (phys  (:- (.@ g.proto zero-wave-crystal-bytes) :fixnum)))
                  (%wgw-tel! 1 1)
                  (make-weave-closed-loop-turn-receipt
                    #t 'zero-wave-l0-crystal-hit wid tsort s-act froz? #t ctoks cfnvs
                    0 0 0 'zero-wave-l0-short-circuit #f #f 0.0 0.0
                    phys deg-b (fl/ (exact->inexact deg-b) (exact->inexact phys))))
                (let-values (((pruned-tree cal-pruned)
                              (weave-gateway-calibrator-prune-tree
                                gw tree-nodes seq-manifold: mf initial-latent: z-init goal-latent: z-goal)))
                  (when (fx> cal-pruned 0) (%wgw-tel! 3 cal-pruned))
                  (let* ((trcpt  (edvm-verify-speculative-epistemic-tree! m seq base-pos pruned-tree exact-0ulp?: #t))
                         (_      (%wgw-tel! 2 1))
                         (pstore (intent-moe-bank-physical-slab-store r.moe-bank))
                         (l0-es  (let ((es (and (fx> (vector-length inf-vec) 0) (vector-ref inf-vec 0))))
                                   (if (pair? es) es '(0))))
                         (swpath (if (physical-elastic-moe-store? pstore)
                                   (router-kernel-superwave-receipt-compute-wave-path
                                     (router-co-schedule-kernel-superwave!
                                       pstore r.moe-bank 0 l0-es g.backend g.superwave-tape
                                       group-sizes: (map (lambda (_e)
                                                           (fxmax 1 (speculative-epistemic-tree-receipt-surviving-nodes trcpt)))
                                                         l0-es)
                                       grammar-constrained?: #t))
                                   'host-reference-0ulp))
                         (oj     (and (f32vector? z-init) (f32vector? z-deep)
                                      (edvm-online-jepa-observe-transition!
                                        g.online-jepa z-init fb-action z-deep
                                        clause-id: cid verified-deep-spine?: #t seq-manifold: mf)))
                         (oj-ok? (and oj (online-jepa-calibration-receipt-admitted? oj)))
                         (oj-tn? (and oj (online-jepa-calibration-receipt-taint-quarantined? oj)))
                         (pre-m  (if oj (online-jepa-calibration-receipt-pre-update-mse oj) 0.0))
                         (post-m (if oj (online-jepa-calibration-receipt-post-update-mse oj) 0.0))
                         (atoks  (speculative-epistemic-tree-receipt-accepted-tokens trcpt))
                         (afnvs  (speculative-epistemic-tree-receipt-accepted-logits-fnv64 trcpt))
                         (phys-b (max 64 (speculative-epistemic-tree-receipt-physical-shannon-expert-bytes trcpt)))
                         (deg-b  (max phys-b (speculative-epistemic-tree-receipt-naive-serial-expert-bytes trcpt))))
                    (when oj-ok? (%wgw-tel! 4 1))
                    (when (and (not tnt?) (not ret?) (pair? atoks))
                      (%upsert-gateway-crystal! gw skey cid atoks afnvs))
                    (make-weave-closed-loop-turn-receipt
                      #t 'speculative-tree-verified wid tsort s-act froz? #f atoks afnvs
                      (speculative-epistemic-tree-receipt-neural-superwaves trcpt) cal-pruned
                      (speculative-epistemic-tree-receipt-surviving-nodes trcpt) swpath
                      oj-ok? (or tnt? oj-tn?) pre-m post-m phys-b deg-b
                      (fl/ (exact->inexact deg-b) (exact->inexact phys-b)))))))))))))

(def (weave-gateway-retract-premise-dred!
       (gw : weave-epistemic-gateway) (dead-clause-id : :fixnum) seq-manifold: (mf-opt #f)) => :fixnum
  (using (g gw :- weave-epistemic-gateway)
    (if (fx<= dead-clause-id 0) 0
      (let ((kept '()) (excised 0))
        (unless (memv dead-clause-id g.retracted-clauses)
          (set! g.retracted-clauses (cons dead-clause-id g.retracted-clauses)))
        (for-each (lambda (c)
                    (if (fx= (weave-gateway-subgoal-crystal-clause-id c) dead-clause-id)
                      (set! excised (fx+ excised 1)) (set! kept (cons c kept))))
                  g.crystals)
        (set! g.crystals (reverse kept))
        (edvm-online-jepa-retract-clause-dred! g.online-jepa dead-clause-id seq-manifold: mf-opt)
        (router-unload-think-clause-causal!
          g.substrate-router dead-clause-id seq-manifold: mf-opt retract-dred?: #t)
        excised))))

(def (weave-gateway-recertify-policy!
       obl-table (new-confirm-turns : :fixnum) proto: (proto WeaveEpistemicGatewayProto.))
  (let* ((full-m  (:- (.@ proto proof-full-mask) :fixnum))
         (touch-m (:- (.@ proto proof-gateway-touch) :fixnum))
         (admit?  (and (fx>= new-confirm-turns 2) (fx<= new-confirm-turns 16)))
         (pend    (formal-proof-kernel-pending-mask obl-table touch-m))
         (cert    (formal-proof-kernel-close-pending-mask full-m full-m pend (if admit? pend 0)))
         (ok?     (and admit? (fx= pend touch-m) (fx= cert full-m))))
    (when ok? (%wgw-tel! 7 1))
    (values ok? pend cert)))
