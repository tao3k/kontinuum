;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/features/cluster-gateway/weave-pareto-forest-governor
;;; Module:    Server.IdwrMesh (`WEAVE x Server` Multi-Agent Quotient Speculative Forest
;;;            Single-Flight Coalescer & Quiescent 4D Pareto Telemetry Self-Tuner)
;;;
;;; Composes `weave-epistemic-gateway`, `oestm-single-flight`, and
;;; `micro-quantum-pareto-governor` under `ShannonSourceChannelContractMixin.`
;;; (`< 400 LOC`, zero C/FFI, zero raw OS mutexes, zero hardcoded `expert-hints`):
;;;   1. Zero-trust `(weave-tenant-id, weave-domain-u64)` partitioning (`0` cross-tenant
;;;      coalescing leaks) + `SRFI-226` `OESTM` single-flight speculative-tree coalescing
;;;      across $K$ coherent agents (`leader_waves == 1`, `coalesced == K - 1`, `0-ULP`);
;;;   2. Live `still` telemetry -> turn-quiescent 4D Pareto (`wait_us`, `shannon_bytes`,
;;;      `energy_uj`, `conformal_risk_mnats`) in-process `LeanPoo.FFI` (`0` marshaled bytes,
;;;      `1/5` `closePending`) self-tuning of gateway `calibrated-fe-cap` & `confirm-turns`.

(import (only-in :clan/poo/object .def .@ .call force-object)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defmethod prototype)
        :tao3k/kontinuum/std/contracts/protocols
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel
                 ShannonSourceChannelContractMixin. shannon-source-channel-contract-valid?)
        (only-in :tao3k/kontinuum/std/contracts/thermodynamic-hierarchy ThermodynamicContinuumMixin.)
        (only-in :tao3k/kontinuum/std/contracts/epistemic-federation-envelope EpistemicEnvelopeContractMixin.)
        (only-in :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
                 formal-proof-kernel-attest-digest)
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/runtime/edvm/oestm-single-flight
        :tao3k/kontinuum/runtime/edvm/micro-quantum-pareto-governor
        "./weave-epistemic-gateway.ss")

(export
  WeaveParetoForestGovernorProto.
  default-weave-pareto-forest-telemetry-sink
  reset-weave-pareto-forest-metrics!
  weave-pareto-forest-metrics
  (struct-out weave-forest-agent-request)
  (struct-out weave-forest-batch-receipt)
  (struct-out weave-pareto-forest-governor)
  create-weave-pareto-forest-governor
  weave-forest-serve-multi-agent-batch!
  weave-pareto-propose-quiescent-self-tune!)

(declare (block) (standard-bindings) (extended-bindings))

(.def (WeaveParetoForestGovernorProto. self
        [ShannonSourceChannelContractMixin.
         ThermodynamicContinuumMixin.
         EpistemicEnvelopeContractMixin.])
  feature-name:           'weave-server-quotient-forest-and-quiescent-pareto-governor
  implementation-name:    'tenant-fenced-single-flight-speculative-forest-and-leanpoo-pareto-tuner
  zero-ulp-exact?:        #t
  default-dma-slots:      16
  default-slo-cap-us:     2500
  default-dram-cap-bytes: 16777216
  default-energy-cap-uj:  50000
  default-tau-cert-mnats: 100
  proof-full-mask:        #b11111
  proof-confirm-touch:    #b00100
  proof-fe-cap-touch:     #b01000)

(without-observation
  (lambda ()
    (.defmethod (engine-contract-admissible? (m (prototype WeaveParetoForestGovernorProto.)) _ctx)
      (qualifier (contract-and))
      (and (shannon-source-channel-contract-valid? m)
           (fx> (:- (.@ m default-dma-slots) :fixnum) 0)
           (fx> (:- (.@ m default-slo-cap-us) :fixnum) 0)
           (fx> (:- (.@ m default-tau-cert-mnats) :fixnum) 0)))
    (.defmethod (engine-capabilities (m (prototype WeaveParetoForestGovernorProto.)))
      (qualifier (policy-append))
      '(zero-trust-tenant-fenced-quotient-speculative-forest-coalescing
        linear-exact-once-dma-single-flight-srfi226
        in-process-leanpoo-quiescent-four-dim-pareto-self-tuning))))

(force-object WeaveParetoForestGovernorProto.)

(def default-weave-pareto-forest-telemetry-sink
  (make-still-telemetry-sink
    8 '(forest-batches-served forest-leader-superwaves forest-coalesced-agents
        cross-tenant-coalesce-blocks pareto-self-tune-commits pareto-regressions-blocked
        pareto-midwave-blocked pareto-toctou-blocked)))

(def (%wpf-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! default-weave-pareto-forest-telemetry-sink slot delta))
  (void))

(def (%wpf-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv)
                (telemetry-sink-read-slot default-weave-pareto-forest-telemetry-sink slot)))
    s))

(def (reset-weave-pareto-forest-metrics!) => :void
  (telemetry-sink-reset! default-weave-pareto-forest-telemetry-sink)
  (void))

(def (weave-pareto-forest-metrics) => :list
  (list (cons 'forest-batches-served        (%wpf-tel-ref 0))
        (cons 'forest-leader-superwaves     (%wpf-tel-ref 1))
        (cons 'forest-coalesced-agents      (%wpf-tel-ref 2))
        (cons 'cross-tenant-coalesce-blocks (%wpf-tel-ref 3))
        (cons 'pareto-self-tune-commits     (%wpf-tel-ref 4))
        (cons 'pareto-regressions-blocked   (%wpf-tel-ref 5))
        (cons 'pareto-midwave-blocked       (%wpf-tel-ref 6))
        (cons 'pareto-toctou-blocked        (%wpf-tel-ref 7))))

(defstruct weave-forest-agent-request
  ((agent-id             : :symbol)
   (weave-tenant-id      : :string)
   (weave-domain-u64     : :integer)
   (spine-digest         : :fixnum)
   (plasticity-epoch     : :fixnum)
   (dred-epoch           : :fixnum)
   (subgoal-key          : :symbol)
   (clause-id            : :fixnum)
   (seq                  : emmu-seq)
   (base-pos             : :fixnum)
   (split-merkle-blks    : :list)
   (utterance-tokens     : :list)
   (utterance-text       : :string)
   (speculative-tree     : :list)
   (initial-latent       : :t)
   (goal-latent          : :t)
   (verified-deep-latent : :t)
   (feedback-action-code : :fixnum))
  transparent: #t final: #t id: tao3k/kontinuum/server#weave-forest-agent-request)

(defstruct weave-forest-batch-receipt
  ((admitted-agents           : :fixnum)
   (rejected-zero-trust       : :fixnum)
   (tenant-partitions         : :fixnum)
   (leader-superwaves         : :fixnum)
   (coalesced-follower-agents : :fixnum)
   (cross-tenant-leaks        : :fixnum)
   (cross-epoch-alias-faults  : :fixnum)
   (linear-dma-double-frees   : :fixnum)
   (physical-shannon-bytes    : :integer)
   (uncoalesced-herd-bytes    : :integer)
   (forest-shannon-gain       : :flonum)
   (agent-turn-receipts       : :list))
  transparent: #t final: #t id: tao3k/kontinuum/server#weave-forest-batch-receipt)

(defstruct weave-pareto-forest-governor
  ((proto               : :t)
   (gateway             : weave-epistemic-gateway)
   (dma-pool            : linear-dma-staging-pool)
   (pareto-gov          : open-pareto-governor)
   (c3-graph            : :t)
   (target-class        : :string)
   (obl-table           : :t)
   (cross-tenant-leaks  : :fixnum))
  transparent: #t final: #t id: tao3k/kontinuum/server#weave-pareto-forest-governor)

(def (%symbol-fnv-fixnum (sym : :symbol)) => :fixnum
  (let* ((s (symbol->string sym))
         (n (string-length s)))
    (let lp ((i 0) (h #x14650FB0739D03))
      (if (fx>= i n)
        (:- (bitwise-and h #x3ffffffffffffff) :fixnum)
        (lp (fx+ i 1)
            (:- (bitwise-and (* (bitwise-xor h (char->integer (string-ref s i))) 1099511628211)
                             #x3ffffffffffffff)
                :fixnum))))))

(def (create-weave-pareto-forest-governor
       (gw : weave-epistemic-gateway)
       c3-graph:         (c3-graph #f)
       target-class:     (target-class "WeaveParetoForestNode")
       obl-table:        (obl-table #f)
       dma-slots:        (dma-slots-opt #f)
       envelope:         (env-opt #f)
       initial-cost-vec: (init-vec-opt #f)
       proto:            (proto WeaveParetoForestGovernorProto.))
  => weave-pareto-forest-governor
  (let* ((slots (fxmax 2 (or dma-slots-opt (:- (.@ proto default-dma-slots) :fixnum))))
         (env   (or env-opt
                    (make-evolution-envelope
                      (:- (.@ proto default-slo-cap-us) :fixnum)
                      (:- (.@ proto default-dram-cap-bytes) :fixnum)
                      (:- (.@ proto default-energy-cap-uj) :fixnum)
                      (:- (.@ proto default-tau-cert-mnats) :fixnum))))
         (ivec  (or init-vec-opt
                    (make-evolution-cost-vector #t 1200 524288 18000 75)))
         (fmask (:- (.@ proto proof-full-mask) :fixnum))
         (pgov  (pareto-governor-create env 'weave-forest-gen-initial ivec fmask)))
    (make-weave-pareto-forest-governor
      proto gw (linear-dma-pool-create slots) pgov c3-graph target-class obl-table 0)))

;; Strictly partitions requests by `(weave-tenant-id, weave-domain-u64)` so cross-tenant
;; requests NEVER enter the same `single-flight-run-batch-srfi226!` flight table.
(def (%partition-by-tenant-and-domain (reqs : :list))
  (let lp ((xs reqs) (buckets '()) (cross-blocks 0))
    (if (null? xs)
      (values (reverse (map (lambda (b) (cons (car b) (reverse (cdr b)))) buckets)) cross-blocks)
      (let* ((r   (:- (car xs) weave-forest-agent-request))
             (tid (weave-forest-agent-request-weave-tenant-id r))
             (dom (weave-forest-agent-request-weave-domain-u64 r))
             (sgh (%symbol-fnv-fixnum (weave-forest-agent-request-subgoal-key r)))
             ;; Detect if another tenant already submitted the same subgoal/spine key
             (collision?
               (let clp ((bs buckets))
                 (if (null? bs) #f
                   (let* ((bk (caar bs))
                          (other-tid (car bk))
                          (other-dom (cdr bk)))
                     (if (and (string=? other-tid tid) (= other-dom dom))
                       (clp (cdr bs))
                       (let rlp ((rs (cdar bs)))
                         (cond
                           ((null? rs) (clp (cdr bs)))
                           ((fx= (%symbol-fnv-fixnum
                                   (weave-forest-agent-request-subgoal-key
                                     (:- (car rs) weave-forest-agent-request)))
                                 sgh)
                            #t)
                           (else (rlp (cdr rs)))))))))))
        (let find-b ((bs buckets) (acc '()))
          (if (null? bs)
            (lp (cdr xs)
                (cons (cons (cons tid dom) (list r)) (reverse acc))
                (if collision? (fx+ cross-blocks 1) cross-blocks))
            (let* ((b (car bs)) (bk (car b)))
              (if (and (string=? (car bk) tid) (= (cdr bk) dom))
                (lp (cdr xs)
                    (append (reverse acc) (cons (cons bk (cons r (cdr b))) (cdr bs)))
                    (if collision? (fx+ cross-blocks 1) cross-blocks))
                (find-b (cdr bs) (cons b acc))))))))))

(def (weave-forest-serve-multi-agent-batch!
       (fg : weave-pareto-forest-governor) m (requests : :list)
       estimated-wave-bytes: (est-wave-b 16384))
  => weave-forest-batch-receipt
  (using (g fg :- weave-pareto-forest-governor)
    (%wpf-tel! 0 1)
    (pareto-governor-enter-wave! g.pareto-gov)
    (unwind-protect
      (let-values (((parts xblocks) (%partition-by-tenant-and-domain requests)))
        (when (fx> xblocks 0) (%wpf-tel! 3 xblocks))
        (let plp ((ps parts)
                  (adm-n 0) (rej-n 0) (leaders 0) (followers 0)
                  (alias-f 0) (dfree-f 0) (phys-b 0) (herd-b 0) (out-rev '()))
          (if (null? ps)
            (let ((gain (exact->inexact
                          (.call g.proto shannon-compression-gain
                                 (max 1 herd-b) (max 1 phys-b)))))
              (when (fx> leaders 0) (%wpf-tel! 1 leaders))
              (when (fx> followers 0) (%wpf-tel! 2 followers))
              (make-weave-forest-batch-receipt
                adm-n rej-n (length parts) leaders followers
                g.cross-tenant-leaks alias-f dfree-f
                phys-b herd-b gain (reverse out-rev)))
            (let* ((part-reqs (cdar ps))
                   (leader-bytes-acc 0)
                   (sf-reqs
                     (map (lambda (ar)
                            (using (r (:- ar weave-forest-agent-request) :- weave-forest-agent-request)
                              (let ((pkey (make-epistemic-promise-key
                                            r.spine-digest r.plasticity-epoch r.dred-epoch
                                            (fx+ (fx* r.clause-id 131)
                                                 (%symbol-fnv-fixnum r.subgoal-key)))))
                                (make-single-flight-request
                                  r.agent-id pkey est-wave-b
                                  (lambda ()
                                    (let ((tr (weave-gateway-execute-closed-loop-turn!
                                                g.gateway m r.seq r.base-pos
                                                request-id: (symbol->string r.agent-id)
                                                weave-tenant-id: r.weave-tenant-id
                                                weave-domain-u64: r.weave-domain-u64
                                                split-merkle-blks: r.split-merkle-blks
                                                subgoal-key: r.subgoal-key clause-id: r.clause-id
                                                utterance-tokens: r.utterance-tokens
                                                utterance-text: r.utterance-text
                                                speculative-tree: r.speculative-tree
                                                initial-latent: r.initial-latent
                                                goal-latent: r.goal-latent
                                                verified-deep-latent: r.verified-deep-latent
                                                feedback-action-code: r.feedback-action-code)))
                                      (set! leader-bytes-acc
                                        (+ leader-bytes-acc
                                           (weave-closed-loop-turn-receipt-physical-shannon-bytes tr)))
                                      tr))))))
                          part-reqs))
                   (sfr (single-flight-run-batch-srfi226! g.dma-pool sf-reqs))
                   (res (single-flight-batch-receipt-agent-results sfr)))
              (let rlp ((rs res) (an adm-n) (rn rej-n) (hb herd-b) (acc out-rev))
                (if (null? rs)
                  (plp (cdr ps) an rn
                       (fx+ leaders (single-flight-batch-receipt-leader-waves sfr))
                       (fx+ followers (single-flight-batch-receipt-coalesced-followers sfr))
                       (fx+ alias-f (single-flight-batch-receipt-cross-epoch-alias-faults sfr))
                       (fx+ dfree-f (single-flight-batch-receipt-double-free-faults sfr))
                       (+ phys-b (max 64 leader-bytes-acc))
                       hb acc)
                  (let* ((pair (car rs))
                         (tr   (:- (cdr pair) weave-closed-loop-turn-receipt))
                         (ok?  (weave-closed-loop-turn-receipt-admitted? tr)))
                    (rlp (cdr rs)
                         (if ok? (fx+ an 1) an)
                         (if ok? rn (fx+ rn 1))
                         (+ hb (weave-closed-loop-turn-receipt-degenerate-baseline-bytes tr))
                         (cons pair acc)))))))))
      (pareto-governor-exit-wave! g.pareto-gov))))

(def (weave-pareto-propose-quiescent-self-tune!
       (fg : weave-pareto-forest-governor)
       (cand-tag : :symbol)
       (cand-cost-vec : evolution-cost-vector)
       new-calibrated-fe-cap: (new-fe-opt #f)
       new-confirm-turns:     (new-ct-opt #f)
       canonical-recipe:      (recipe-opt #f)
       claimed-digest:        (digest-opt #f)
       proof-marshaled-bytes: (marshaled-bytes 0))
  => pareto-evolution-verdict
  (using (g fg :- weave-pareto-forest-governor)
    (using (gw g.gateway :- weave-epistemic-gateway)
      (let* ((n-fe   (or new-fe-opt gw.calibrated-fe-cap))
             (n-ct   (or new-ct-opt gw.confirm-turns))
             (t-fe   (if (fx= n-fe gw.calibrated-fe-cap) 0 (:- (.@ g.proto proof-fe-cap-touch) :fixnum)))
             (t-ct   (if (fx= n-ct gw.confirm-turns) 0 (:- (.@ g.proto proof-confirm-touch) :fixnum)))
             (touch  (let ((tm (fxior t-fe t-ct)))
                       (if (fx= tm 0) (:- (.@ g.proto proof-fe-cap-touch) :fixnum) tm)))
             (dom-ok? (and (fx> n-fe 0) (fx<= n-fe 5000) (fx>= n-ct 2) (fx<= n-ct 16)))
             (disch  (if dom-ok? touch 0))
             (rec    (or recipe-opt
                         (string-append "kontinuum:weave-pareto-forest:"
                                        (symbol->string cand-tag)
                                        ":fe=" (number->string n-fe)
                                        ":ct=" (number->string n-ct))))
             (dig    (or digest-opt (formal-proof-kernel-attest-digest rec)))
             (verd   (pareto-governor-propose-evolution!
                       g.pareto-gov cand-tag cand-cost-vec rec dig
                       g.c3-graph g.target-class g.obl-table touch disch marshaled-bytes)))
        (cond
          ((pareto-evolution-verdict-admitted? verd)
           (set! gw.calibrated-fe-cap n-fe)
           (set! gw.confirm-turns n-ct)
           (%wpf-tel! 4 1))
          ((eq? (pareto-evolution-verdict-reason verd) 'midwave-non-quiescent-rejected)
           (%wpf-tel! 6 1))
          ((eq? (pareto-evolution-verdict-reason verd) 'toctou-or-ipc-rejected)
           (%wpf-tel! 7 1))
          (else
           (%wpf-tel! 5 1)))
        verd))))
