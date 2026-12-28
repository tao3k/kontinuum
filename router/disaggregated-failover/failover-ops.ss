;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/router/disaggregated-failover/failover-ops
;;; Module:    Router.disaggregated-failover
;;;
;;; Composes down-dispatched `Kernel.bitplane-dma` (`+super32-scatter-gather`,
;;; `+cxl-ub-chained-dma`), `Runtime.emmu-kv` (`+dual-view-isolation`),
;;; `Runtime.oopp` (`+block-isolated-attention`) via explicit `prefix-in`,
;;; together with `Router.progressive-cut-failover` `Bucket-3` Ping-Pong snapshots:
;;;   1. Inactive Ping-Pong slot staging (`active_slot_torn_reads == 0`) coupled with
;;;      multi-hop optical CXL/UnifiedBus hash-chained `256B` `Super32` descriptors;
;;;   2. `SIGKILL` takeover verifying optical chain integrity, remote pool epochs,
;;;      `re_prefill_tokens == 0`, `tail_replay_tokens < 16`, and monotonic join of
;;;      post-eviction write-ahead causal tombstones (`tombstone_resurrection_leaks == 0`);
;;;   3. Selective `1/5` `LeanPoo` `closePending` policy recertification (`< 400 LOC`).

(import (only-in :clan/poo/object .def .@ force-object)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defmethod prototype)
        :tao3k/kontinuum/std/contracts/protocols
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel
                 ShannonSourceChannelContractMixin.
                 shannon-source-channel-contract-valid?)
        (only-in :tao3k/kontinuum/std/contracts/thermodynamic-hierarchy ThermodynamicContinuumMixin.)
        (only-in :tao3k/kontinuum/std/contracts/epistemic-federation-envelope EpistemicEnvelopeContractMixin.)
        (only-in :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
                 formal-proof-kernel-pending-mask
                 formal-proof-kernel-close-pending-mask)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/runtime/edvm/federation
        :tao3k/kontinuum/kernel/ring-buffer/objects
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/super32-scatter-gather/scatter-gather-dma kbdma.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/cxl-ub-chained-dma/chained-dma cxl.)
        (prefix-in :tao3k/kontinuum/runtime/emmu-kv/features/dual-view-isolation/dual-view-mask emuu-kv.)
        (prefix-in :tao3k/kontinuum/runtime/oopp/features/block-isolated-attention/attention oopp-attn.)
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/router/weave-fabric/types
        :tao3k/kontinuum/router/weave-handoff/types
        :tao3k/kontinuum/router/progressive-cut-failover/types
        :tao3k/kontinuum/router/progressive-cut-failover/objects
        "./types.ss")

(export
  RouterDisaggregatedFailoverProto.
  default-disaggregated-failover-telemetry-sink
  router-disaggregated-failover-metrics
  reset-router-disaggregated-failover-metrics!
  router-stage-bucket3-pingpong-disaggregated-cut!
  router-execute-bucket3-disaggregated-sigkill-failover!
  router-recertify-disaggregated-failover-policy!)

(declare (block) (standard-bindings) (extended-bindings))

(.def (RouterDisaggregatedFailoverProto. self
        [ShannonSourceChannelContractMixin.
         ThermodynamicContinuumMixin.
         EpistemicEnvelopeContractMixin.])
  feature-name:              'router-bucket3-disaggregated-cxl-ub-sigkill-failover
  implementation-name:       'pingpong-bucket3-quaternary-cut-with-optical-cxl-ub-chain
  zero-ulp-exact?:           #t
  max-tail-replay-tokens:    15
  default-stake-bond:        200
  proof-full-mask:           #b11111
  proof-failover-touch:      #b00010)

(without-observation
  (lambda ()
    (.defmethod (engine-contract-admissible? (m (prototype RouterDisaggregatedFailoverProto.)) _ctx)
      (qualifier (contract-and))
      (and (shannon-source-channel-contract-valid? m)
           (fx> (:- (.@ m max-tail-replay-tokens) :fixnum) 0)
           (fx<= (:- (.@ m max-tail-replay-tokens) :fixnum) 15)))))

(force-object RouterDisaggregatedFailoverProto.)

(def +rdf-tel-slots+
  '((bucket3-cuts-staged . 0) (optical-ber-fallbacks . 1)
    (sigkill-takeovers-admitted . 2) (optical-chain-or-pool-rejects . 3)
    (tail-or-tenant-rejects . 4) (tombstones-joined . 5)
    (tombstone-resurrection-leaks . 6) (selective-policy-recerts . 7)))

(def default-disaggregated-failover-telemetry-sink
  (make-still-telemetry-sink
    8 '(rdf-staged rdf-ber-fb rdf-takeovers rdf-chain-rej
        rdf-tail-rej rdf-tomb-join rdf-tomb-leak rdf-recerts)))

(def (%rdf-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! default-disaggregated-failover-telemetry-sink slot delta))
  (void))

(def (%rdf-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot default-disaggregated-failover-telemetry-sink slot))) s))

(def (reset-router-disaggregated-failover-metrics!) => :void
  (telemetry-sink-reset! default-disaggregated-failover-telemetry-sink) (void))

(def (router-disaggregated-failover-metrics) => :list
  (map (lambda (kv) (cons (car kv) (%rdf-tel-ref (cdr kv)))) +rdf-tel-slots+))

(def (%default-optical-hops (retracted-cids : :list)) => :list
  (let ((has-ret? (pair? retracted-cids)))
    (list
      (cxl.make-optical-hop-spec 0 0 100 2 15 4
        (list (kbdma.make-page-request 0 #t #f 512 512 #t 0)
              (kbdma.make-page-request 1 #f #f 512 512 #t 1024)))
      (cxl.make-optical-hop-spec 1 1 201 5 14 5
        (list (kbdma.make-page-request 10 #f has-ret? 512 512 #t 2048)
              (kbdma.make-page-request 11 #f #f 512 512 #t 3072)
              (kbdma.make-page-request 12 #f #f 512 512 #f 4096)))
      (cxl.make-optical-hop-spec 2 2 305 9 14 6
        (list (kbdma.make-page-request 20 #f has-ret? 512 512 #t 5120)
              (kbdma.make-page-request 21 #f #f 512 512 #t 6144))))))

(def (router-stage-bucket3-pingpong-disaggregated-cut!
       (tx-fed : epistemic-federation-runtime)
       (src-arena : emmu-slab-arena)
       (src-seq : emmu-seq)
       (ring : command-ring)
       backend:                (backend : :symbol := 'ascend)
       peer-id:                (peer-id : :symbol := 'primary-worker)
       active-pingpong-slot:   (active-slot : :fixnum := 0)
       wave-domain:            (wave-domain : :fixnum := 1)
       dred-epoch:             (dred-epoch : :fixnum := 1)
       plasticity-epoch:       (plasticity-epoch : :fixnum := 1)
       active-m-rows:          (active-m-rows : :fixnum := 8)
       retracted-clause-ids:   (retracted-cids : :list := '())
       hop-specs:              (hop-specs-opt #f)
       total-context-pages-per-hop: (tot-pgs : :fixnum := 12)
       min-optical-ber-exp-neg: (min-ber-opt #f)
       risk-lcb-mnats:         (risk-mnats : :fixnum := 25)
       lineage-cone-mask:      (cone-mask : :fixnum := #b1111))
  => router-disaggregated-bucket3-ticket
  (let* ((inactive-slot (if (fx= (fxand active-slot 1) 0) 1 0))
         (hops          (if (and (list? hop-specs-opt) (pair? hop-specs-opt))
                          hop-specs-opt
                          (%default-optical-hops retracted-cids)))
         (chain-pk      (cxl.pack-chained-cxl-ub-descriptors!
                          ring backend wave-domain dred-epoch plasticity-epoch
                          active-m-rows hops
                          total-context-pages-per-hop: tot-pgs
                          min-optical-ber-exp-neg: min-ber-opt))
         (chain-ok?     (cxl.cxl-ub-chained-dma-pack-admitted? chain-pk))
         (ber-fb?       (cxl.cxl-ub-chained-dma-pack-fallback-local-s0-s1? chain-pk))
         (b3-tk         (if (or chain-ok? ber-fb?)
                          (router-snapshot-pingpong-quaternary-cut!
                            tx-fed src-arena src-seq
                            peer-id: peer-id peer-slot: inactive-slot
                            dred-epoch: dred-epoch retracted-clause-ids: retracted-cids
                            risk-lcb-mnats: risk-mnats lineage-cone-mask: cone-mask)
                          #f))
         (staged?       (and (router-pingpong-cut-ticket? b3-tk)
                             (router-pingpong-cut-ticket-committed? b3-tk)
                             (or chain-ok? ber-fb?))))
    (when staged? (%rdf-tel! 0 1))
    (when ber-fb? (%rdf-tel! 1 1))
    (make-router-disaggregated-bucket3-ticket
      staged? ber-fb?
      (cond
        ((not staged?) (cxl.cxl-ub-chained-dma-pack-verdict-tag chain-pk))
        (ber-fb?       'staged-bucket3-local-s0-s1-fallback)
        (else          'staged-bucket3-optical-cxl-ub-chained))
      active-slot inactive-slot 0
      b3-tk chain-pk wave-domain dred-epoch plasticity-epoch
      (cxl.cxl-ub-chained-dma-pack-terminal-chain-seal-u60 chain-pk)
      (cxl.cxl-ub-chained-dma-pack-dred-zombies-excluded chain-pk)
      (cxl.cxl-ub-chained-dma-pack-chained-sg-bytes chain-pk)
      (cxl.cxl-ub-chained-dma-pack-dense-remote-bytes chain-pk)
      (cxl.cxl-ub-chained-dma-pack-optical-chained-energy-pj chain-pk)
      (cxl.cxl-ub-chained-dma-pack-dense-remote-energy-pj chain-pk)
      (cxl.cxl-ub-chained-dma-pack-chained-shannon-gain chain-pk))))

(def (%count-tombstone-resurrection-leaks (dseq : :t) (eff-cids : :list)) => :fixnum
  (let ((mf (and (emmu-seq? dseq) (seq-edvm-manifold dseq))))
    (if (not (edvm-seq-manifold? mf))
      (length eff-cids)
      (let lp ((xs eff-cids) (leaks 0))
        (if (null? xs)
          leaks
          (let ((cid (car xs)))
            (if (and (fx> cid 0) (fx< cid 62) (not (edvm-manifold-clause-retracted? mf cid)))
              (lp (cdr xs) (fx+ leaks 1))
              (lp (cdr xs) leaks))))))))

(def (%verify-dual-view-and-oopp-isolation (dseq : :t) (eff-cids : :list))
  (if (not (emmu-seq? dseq))
    (values #f #f)
    (let* ((lay  (let ((cur (emuu-kv.seq-layout dseq)))
                   (if (emuu-kv.dual-view-layout? cur)
                     cur
                     (let ((nl (emuu-kv.create-layout 0 '(4 4 4 4))))
                       (emuu-kv.attach-seq-layout! dseq nl)
                       nl))))
           (blks (emmu-seq-block-count dseq)))
      ;; Mirror retracted clauses as dead-branch KV tombstones in EMUU-KV dual-view layout
      ;; and confirm OOPP block-isolated attention enforces 0-ULP active exclusion + audit recall.
      (when (and (pair? eff-cids) (fx> blks 0))
        (emuu-kv.tombstone-branch-span! lay 0 4))
      (let* ((dv-ok? (and (emuu-kv.dual-view-layout? lay)
                          (or (null? eff-cids)
                              (fx= blks 0)
                              (emuu-kv.dead-branch-retracted-at? lay 8 0))))
             (op-ok? (and (engine-contract-admissible? oopp-attn.BlockIsolatedAttentionProto. 'failover)
                          (or (null? eff-cids)
                              (fx= blks 0)
                              (begin
                                (emuu-kv.set-audit-view! lay #f)
                                (let ((act-blkd? (not (oopp-attn.allows-key? lay 8 0))))
                                  (emuu-kv.set-audit-view! lay #t)
                                  (let ((aud-ok? (oopp-attn.allows-key? lay 8 0)))
                                    (emuu-kv.set-audit-view! lay #f)
                                    (and act-blkd? aud-ok?))))))))
        (values dv-ok? op-ok?)))))

(def (router-execute-bucket3-disaggregated-sigkill-failover!
       (tx-fed : epistemic-federation-runtime)
       (rx-fed : epistemic-federation-runtime)
       (ticket : router-disaggregated-bucket3-ticket)
       (standby-ep : weave-peer-handoff-endpoint)
       (ring : command-ring)
       weave-tenant-id:             (tenant-id : :string := "tenant-default")
       weave-domain-u64:            (domain-u64 : :integer := 1)
       expected-wave-domain:        (exp-wdom-opt #f)
       tail-tokens:                 (tail-tokens : :fixnum := 4)
       stake-bond:                  (stake-bond : :fixnum := 200)
       tombstone-dred-epoch:        (tomb-epoch : :fixnum := 0)
       tombstone-retracted-clauses: (tomb-cids : :list := '())
       pool-epoch-alist:            (pool-epoch-alist : :list := '())
       n-layers:                    (n-layers : :fixnum := 2)
       src-arena-for-verify:        (v-arena #f)
       src-seq-for-verify:          (v-seq #f)
       proto:                       (proto RouterDisaggregatedFailoverProto.))
  => router-disaggregated-failover-receipt
  (using (tk ticket :- router-disaggregated-bucket3-ticket)
    (let* ((wn      (weave-peer-handoff-endpoint-worker-node standby-ep))
           (wid     (weave-worker-node-worker-id wn))
           (max-tl  (:- (.@ proto max-tail-replay-tokens) :fixnum))
           (exp-dom (if (fixnum? exp-wdom-opt) exp-wdom-opt tk.wave-domain))
           (cpack   tk.optical-chain-pack)
           (b3-tk   tk.bucket3-ticket)
           (ch-ok?  (and (cxl.cxl-ub-chained-dma-pack? cpack)
                         (if tk.fallback-local-s0-s1?
                           #t
                           (cxl.verify-chained-cxl-ub-pack
                             cpack ring exp-dom tk.dred-epoch pool-epoch-alist)))))
      (cond
        ((or (not tk.staged?) (not (router-pingpong-cut-ticket? b3-tk)))
         (%rdf-tel! 3 1)
         (make-router-disaggregated-failover-receipt
           #f 'rejected-unstaged-bucket3-ticket wid #f tk.fallback-local-s0-s1?
           0 0 0 0 (fxmax tk.dred-epoch tomb-epoch) tomb-cids 0 #f #f #f
           tk.chained-sg-bytes tk.dense-remote-bytes tk.chained-shannon-gain #f))
        ((or (fx< tail-tokens 0) (fx> tail-tokens max-tl))
         (%rdf-tel! 4 1)
         (make-router-disaggregated-failover-receipt
           #f 'rejected-tail-replay-bound-exceeded wid ch-ok? tk.fallback-local-s0-s1?
           0 0 0 tail-tokens (fxmax tk.dred-epoch tomb-epoch) tomb-cids 0 #f #f #f
           tk.chained-sg-bytes tk.dense-remote-bytes tk.chained-shannon-gain #f))
        ((not ch-ok?)
         (%rdf-tel! 3 1)
         (make-router-disaggregated-failover-receipt
           #f 'rejected-optical-chain-tamper-or-stale-pool wid #f tk.fallback-local-s0-s1?
           0 0 0 0 (fxmax tk.dred-epoch tomb-epoch) tomb-cids 0 #f #f #f
           tk.chained-sg-bytes tk.dense-remote-bytes tk.chained-shannon-gain #f))
        (else
         (let* ((b3-rc (router-execute-pingpong-sigkill-failover!
                         tx-fed rx-fed b3-tk standby-ep
                         weave-tenant-id: tenant-id weave-domain-u64: domain-u64
                         tail-tokens: tail-tokens stake-bond: stake-bond
                         tombstone-dred-epoch: tomb-epoch
                         tombstone-retracted-clauses: tomb-cids
                         n-layers: n-layers
                         src-arena-for-verify: v-arena src-seq-for-verify: v-seq)))
           (using (rc b3-rc :- router-pingpong-failover-receipt)
             (if (not rc.admitted?)
               (begin
                 (%rdf-tel! 4 1)
                 (make-router-disaggregated-failover-receipt
                   #f rc.verdict wid ch-ok? tk.fallback-local-s0-s1?
                   rc.next-pingpong-slot rc.next-pingpong-generation
                   rc.re-prefill-tokens rc.replayed-tail-tokens
                   rc.effective-dred-epoch rc.retracted-clause-ids 0 #f #f #f
                   tk.chained-sg-bytes tk.dense-remote-bytes tk.chained-shannon-gain #f))
               (let ((leaks (%count-tombstone-resurrection-leaks rc.recovered-seq rc.retracted-clause-ids)))
                 (let-values (((dv-ok? op-ok?)
                               (%verify-dual-view-and-oopp-isolation rc.recovered-seq rc.retracted-clause-ids)))
                   (let ((ok? (and (fx= rc.re-prefill-tokens 0)
                                   (fx<= rc.replayed-tail-tokens max-tl)
                                   (fx= leaks 0)
                                   dv-ok? op-ok?)))
                     (when (pair? rc.retracted-clause-ids) (%rdf-tel! 5 (length rc.retracted-clause-ids)))
                     (when (fx> leaks 0) (%rdf-tel! 6 leaks))
                     (when ok? (%rdf-tel! 2 1))
                     (make-router-disaggregated-failover-receipt
                       ok?
                       (cond
                         ((not ok?) 'rejected-tombstone-or-isolation-invariant)
                         (tk.fallback-local-s0-s1? 'mounted-bucket3-local-s0-s1-zero-reprefill)
                         (else 'mounted-bucket3-optical-cxl-ub-zero-reprefill))
                       rc.standby-worker-id ch-ok? tk.fallback-local-s0-s1?
                       rc.next-pingpong-slot rc.next-pingpong-generation
                       rc.re-prefill-tokens rc.replayed-tail-tokens
                       rc.effective-dred-epoch rc.retracted-clause-ids leaks
                       dv-ok? op-ok? rc.hydrated-bit-identical?
                       tk.chained-sg-bytes tk.dense-remote-bytes tk.chained-shannon-gain
                       rc.recovered-seq))))))))))))

(def (router-recertify-disaggregated-failover-policy!
       obl-table
       (tuned-max-tail-tokens : :fixnum)
       (proto RouterDisaggregatedFailoverProto.))
  (let* ((full-m  (:- (.@ proto proof-full-mask) :fixnum))
         (touch-m (:- (.@ proto proof-failover-touch) :fixnum))
         (valid?  (and (engine-contract-admissible? proto 'disaggregated-failover-recert)
                       (fx>= tuned-max-tail-tokens 1)
                       (fx<= tuned-max-tail-tokens 15)))
         (pend    (if valid? (formal-proof-kernel-pending-mask obl-table touch-m) full-m))
         (closed  (if valid? (formal-proof-kernel-close-pending-mask full-m full-m pend pend) 0))
         (cached  (if valid? (fx- 5 (bit-count pend)) 0)))
    (when (and valid? (= closed full-m)) (%rdf-tel! 7 1))
    (values (and valid? (= closed full-m)) pend closed cached)))
