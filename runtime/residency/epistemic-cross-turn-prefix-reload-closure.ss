;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/epistemic-cross-turn-prefix-reload-closure
;;;
;;; Constitutional Law 29 — Cross-Turn Global Longest-Prefix Discovery (`K..1`),
;;; GPU-Zero Async Cold-Reload Lookahead Pipelining, & Scan-Resistant
;;; Frequency-Protected Bounded Host-RAM Tiering Runtime Closure
;;; (`EpistemicCrossTurnPrefixReloadPipeline.`).
;;;
;;; Extends `EpistemicTopologyKvTieredEvictionPipeline.` via pure POO/CLOS-MOP;
;;; formally verified in
;;; `CrossTurnLongestPrefixAsyncReloadAndScanResistantTieringSafety.lean` and
;;; `IcsCrossTurnPrefixAsyncReloadTieringSpec.lean` (`41/41`, `0 sorry`, `0 axiom`).

(import :std/sync/atomic
        (only-in :clan/poo/object .def .@)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-clock-now-s)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multi-stratum-composition-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-radix-batch-tenant-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-async-spill-radix-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-cross-turn-prefix-reload-policy
        "epistemic-unified-pipeline.ss"
        "epistemic-direct-mount-slab-codec.ss"
        "epistemic-prefix-floor-disk-tier-closure.ss"
        "epistemic-direct-mount-fanout-closure.ss"
        "epistemic-multi-stratum-composition-closure.ss"
        "epistemic-radix-batch-tenant-closure.ss"
        "epistemic-async-spill-radix-closure.ss"
        "epistemic-topology-kv-tiered-eviction-closure.ss"
        "epistemic-cross-turn-async-reload-worker.ss")

(export
  (import: "epistemic-cross-turn-async-reload-worker.ss")
  (struct-out cross-turn-batch-receipt)
  unified-pipeline-cross-turn-execute-batch!
  unified-pipeline-cross-turn-defeat-tenant-entity!
  unified-pipeline-cross-turn-bump-tenant-epoch!
  unified-pipeline-cross-turn-hub-stats
  unified-pipeline-release-cross-turn-reload-hub!
  EpistemicCrossTurnPrefixReloadPipeline.)

(def (%now-ms) => :flonum (* 1000.0 (host-clock-now-s)))

(defstruct cross-turn-batch-receipt
  ((async-receipt           : async-radix-batch-execution-receipt)
   (cross-turn-hits-delta   : :fixnum)
   (longer-intra-hits-delta : :fixnum)
   (bg-reload-hits-delta    : :fixnum)
   (bg-reloads-enq-delta    : :fixnum)
   (bg-reloads-com-delta    : :fixnum)
   (bg-reloads-can-delta    : :fixnum)
   (bg-reload-ms-delta      : :flonum)
   (prob-evicts-delta       : :fixnum)
   (prot-evicts-delta       : :fixnum)
   (sync-reloads-delta      : :fixnum)
   (sync-reload-bytes-delta : :integer)
   (tenant-host-bytes-after : :list)
   (tenant-peak-bytes       : :list)
   (all-tenants-within-cap? : :boolean))
  transparent: #t final: #t)

;; ============================================================================
;; 1. Batch-Aware Cross-Turn Pinning & GPU-Zero Lookahead Dispatch (`CT-1a..1b`)
;; ============================================================================

(def (%pinned-prefixes-for-remaining-steps
       (chub : cross-turn-prefix-reload-hub) (rem-steps : :list) (policy : :t)) => :list
  (let* ((thub (cross-turn-prefix-reload-hub-tiered-hub chub))
         (bhub (async-spill-radix-hub-base-hub (tiered-host-eviction-hub-async-hub thub)))
         (pins '()))
    (for-each
      (lambda (st-raw)
        (let ((st (:- st-raw radix-scheduled-step)))
          (when (and (eq? (radix-scheduled-step-step-kind st) 'query-execute)
                     (not (radix-scheduled-step-cross-tenant-hijack? st))
                     (not (radix-scheduled-step-cross-tenant-drafter-bleed? st)))
            (let* ((tid   (radix-scheduled-step-tenant-id st))
                   (inner (hash-get (multi-tenant-radix-hub-host-radix-cache-by-tenant bhub) tid))
                   (descs (cross-turn-enumerate-descending-prefixes
                            policy (radix-scheduled-step-ordered-ids st))))
              (when inner
                (let lp ((r descs))
                  (when (pair? r)
                    (if (hash-get inner (caar r))
                      (set! pins (cons (caar r) pins))
                      (lp (cdr r))))))))))
      rem-steps)
    pins))

;; `O(1)` zero-I/O probe for the longest descending prefix `K..1` of `oids` that is
;; already resident in `tid`'s Host-RAM cache (`0` disk I/O!).
(def (%longest-hot-prefix-len
       (chub : cross-turn-prefix-reload-hub) (tid : :string)
       (oids : :list) (policy : :t)) => :fixnum
  (let* ((thub  (cross-turn-prefix-reload-hub-tiered-hub chub))
         (bhub  (async-spill-radix-hub-base-hub (tiered-host-eviction-hub-async-hub thub)))
         (inner (hash-get (multi-tenant-radix-hub-host-radix-cache-by-tenant bhub) tid))
         (descs (cross-turn-enumerate-descending-prefixes policy oids)))
    (if (not inner) 0
      (let lp ((r descs))
        (cond ((null? r) 0)
              ((hash-get inner (caar r)) (length (cdar r)))
              (else (lp (cdr r))))))))

;; `O(1)` zero-I/O check whether `tid` has a longer known (previously materialized &
;; spilled) prefix in `composed-constituents` than what is currently hot in Host-RAM!
(def (%find-evicted-disk-prefix-ids
       (chub : cross-turn-prefix-reload-hub) (tid : :string)
       (oids : :list) (policy : :t))
  (let* ((thub  (cross-turn-prefix-reload-hub-tiered-hub chub))
         (bhub  (async-spill-radix-hub-base-hub (tiered-host-eviction-hub-async-hub thub)))
         (mws   (hash-get (multi-tenant-radix-hub-tenants-by-id bhub) tid))
         (inner (hash-get (multi-tenant-radix-hub-host-radix-cache-by-tenant bhub) tid))
         (descs (cross-turn-enumerate-descending-prefixes policy oids)))
    (if (not (multi-stratum-composition-workspace? mws)) #f
      (let ((cc (multi-stratum-composition-workspace-composed-constituents
                  (:- mws multi-stratum-composition-workspace))))
        (let lp ((r descs))
          (cond
            ((null? r) #f)
            ;; Stop as soon as we reach an already-hot Host-RAM prefix!
            ((and inner (hash-get inner (caar r))) #f)
            ;; Known previously composed & spilled cone/prefix not in Host-RAM -> reload it!
            ((hash-key? cc (caar r)) (cdar r))
            (else (lp (cdr r)))))))))

;; Hot-First Overlapped Scheduling (`CT-1b`): run steps whose longest prefix is
;; already hot in Host-RAM FIRST so evicted cold steps' `KONTSLB1` reads overlap
;; completely behind GPU decode on the GPU-zero background thread!
(def (%order-hot-steps-first
       (chub : cross-turn-prefix-reload-hub) (steps : :list) (policy : :t)) => :list
  (let lp ((r steps) (steiners '()) (hot-qs '()) (cold-qs '()))
    (if (null? r)
      (append (reverse steiners) (reverse hot-qs) (reverse cold-qs))
      (let ((st (:- (car r) radix-scheduled-step)))
        (cond
          ((eq? (radix-scheduled-step-step-kind st) 'steiner-root-materialize)
           (lp (cdr r) (cons st steiners) hot-qs cold-qs))
          ((or (radix-scheduled-step-cross-tenant-hijack? st)
               (radix-scheduled-step-cross-tenant-drafter-bleed? st))
           (lp (cdr r) steiners (cons st hot-qs) cold-qs))
          ((%find-evicted-disk-prefix-ids
             chub (radix-scheduled-step-tenant-id st)
             (radix-scheduled-step-ordered-ids st) policy)
           (lp (cdr r) steiners hot-qs (cons st cold-qs)))
          (else
           (lp (cdr r) steiners (cons st hot-qs) cold-qs)))))))

(def (%fire-lookahead-reloads-for-upcoming!
       (chub : cross-turn-prefix-reload-hub) (rem-steps : :list)
       (lookahead-hints : :list) (policy : :t)) => :void
  (for-each
    (lambda (st-raw)
      (let ((st (:- st-raw radix-scheduled-step)))
        (when (and (eq? (radix-scheduled-step-step-kind st) 'query-execute)
                   (not (radix-scheduled-step-cross-tenant-hijack? st))
                   (not (radix-scheduled-step-cross-tenant-drafter-bleed? st)))
          (let* ((tid  (radix-scheduled-step-tenant-id st))
                 (ev-p (%find-evicted-disk-prefix-ids
                         chub tid (radix-scheduled-step-ordered-ids st) policy)))
            (when (pair? ev-p)
              (unified-pipeline-cross-turn-enqueue-async-reload! chub tid ev-p policy: policy))))))
    rem-steps)
  (for-each
    (lambda (h)
      (when (and (pair? h) (string? (car h)) (pair? (cdr h)))
        (unified-pipeline-cross-turn-enqueue-async-reload!
          chub (:- (car h) :string) (cdr h) policy: policy)))
    lookahead-hints)
  (void))

(def (%reject-step-receipt (mw : multi-stratum-composition-workspace) (cid : :string)
                           (oids : :list) (rsn : :symbol) (elapsed-ms : :flonum))
  => multi-stratum-query-receipt
  (let* ((fw (multi-stratum-composition-workspace-fanout-ws mw))
         (ws (causal-fanout-workspace-base-ws fw))
         (sp (causal-fanout-workspace-stage-pool fw)))
    (make-multi-stratum-query-receipt
      cid oids '() 'reject-fail-closed rsn #f 0 0 0 0
      (multi-stratum-composition-workspace-total-corpus-tokens mw)
      1.0 0 0 0 0 0 0
      (emmu-kv-reusable-stage-pool-stage-cap-bytes sp)
      (emmu-kv-reusable-stage-pool-reuse-hits sp)
      (multi-stratum-composition-workspace-transitive-defeats mw)
      1 0 (three-tier-disk-uma-workspace-active-uma-bytes ws)
      (+ (three-tier-disk-uma-workspace-allocated-gpu-bytes ws)
         (emmu-kv-reusable-stage-pool-allocated-gpu-bytes sp))
      (+ (three-tier-disk-uma-workspace-freed-gpu-bytes ws)
         (emmu-kv-reusable-stage-pool-freed-gpu-bytes sp))
      0 elapsed-ms 0.0 0.0 0.0 0.0 0 0.0 "")))

;; ============================================================================
;; 2. Overlapped Cross-Turn Multi-Tenant Batch Executor (`CT-1a..1d`)
;; ============================================================================

(def (unified-pipeline-cross-turn-execute-batch!
       (chub : cross-turn-prefix-reload-hub) (pipe : epistemic-unified-pipeline)
       (query-specs : :list)
       certificate:         (cert-opt : :t := #f)
       evict-chatter?:      (evict-chatter? : :boolean := #t)
       drain-at-batch-end?: (drain? : :boolean := #t)
       lookahead-hints:     (hints : :list := '())
       policy:              (policy : :t := CrossTurnPrefixReloadPolicy.))
  => cross-turn-batch-receipt
  (let* ((thub  (cross-turn-prefix-reload-hub-tiered-hub chub))
         (ahub  (tiered-host-eviction-hub-async-hub thub))
         (bhub  (async-spill-radix-hub-base-hub ahub))
         (ws-ht (multi-tenant-radix-hub-tenants-by-id bhub))
         (specs-fn
           (lambda (tid entity-ids)
             (let ((mws (hash-get ws-ht tid)))
               (if (not (multi-stratum-composition-workspace? mws)) '()
                 (let* ((mw   (:- mws multi-stratum-composition-workspace))
                        (ws   (causal-fanout-workspace-base-ws (multi-stratum-composition-workspace-fanout-ws mw)))
                        (etht (three-tier-disk-uma-workspace-entity-tokens-by-id ws))
                        (r-ht (multi-stratum-composition-workspace-stratum-ranks mw))
                        (o-ht (multi-stratum-composition-workspace-stratum-offsets mw)))
                   (map (lambda (eid)
                          (let ((id (:- eid :string)))
                            (make-stratum-composition-spec
                              id (:- (hash-ref r-ht id 0) :fixnum)
                              (length (hash-ref etht id '()))
                              (:- (hash-ref o-ht id 0) :integer))))
                        entity-ids))))))
         (defs-fn
           (lambda (tid)
             (let ((mws (hash-get ws-ht tid)))
               (if (multi-stratum-composition-workspace? mws)
                 (three-tier-disk-uma-workspace-defeated-ids
                   (causal-fanout-workspace-base-ws
                     (multi-stratum-composition-workspace-fanout-ws
                       (:- mws multi-stratum-composition-workspace))))
                 '()))))
         (spine-fn
           (lambda (tid)
             (let ((mws (hash-get ws-ht tid)))
               (if (multi-stratum-composition-workspace? mws)
                 (length (three-tier-disk-uma-workspace-spine-tokens
                           (causal-fanout-workspace-base-ws
                             (multi-stratum-composition-workspace-fanout-ws
                               (:- mws multi-stratum-composition-workspace)))))
                 0))))
         (sched     (radix-schedule-multi-cone-batch policy query-specs specs-fn defs-fn spine-fn))
         (non-leafs (async-spill-identify-non-leaf-parents policy sched))
         (h0   (multi-tenant-radix-hub-host-radix-cache-hits bhub))
         (xr0  (multi-tenant-radix-hub-cross-tenant-rejects bhub))
         (pp0  (atomic-fxbox-ref (async-spill-radix-hub-parents-promoted-box ahub) (memory-order acquire)))
         (enq0 (atomic-fxbox-ref (async-spill-radix-hub-enqueued-count-box ahub) (memory-order acquire)))
         (com0 (atomic-fxbox-ref (async-spill-radix-hub-committed-count-box ahub) (memory-order acquire)))
         (cd0  (atomic-fxbox-ref (async-spill-radix-hub-cancelled-dred-box ahub) (memory-order acquire)))
         (ce0  (atomic-fxbox-ref (async-spill-radix-hub-cancelled-epoch-box ahub) (memory-order acquire)))
         (co0  (atomic-fxbox-ref (async-spill-radix-hub-cancelled-other-box ahub) (memory-order acquire)))
         (bgu0 (atomic-fxbox-ref (async-spill-radix-hub-bg-spill-us-box ahub) (memory-order acquire)))
         (ct0  (cross-turn-prefix-reload-hub-cross-turn-prefix-hits chub))
         (li0  (cross-turn-prefix-reload-hub-longer-than-intra-hits chub))
         (bh0  (cross-turn-prefix-reload-hub-bg-reload-hits chub))
         (re0  (atomic-fxbox-ref (cross-turn-prefix-reload-hub-enqueued-reloads-box chub) (memory-order acquire)))
         (rc0  (atomic-fxbox-ref (cross-turn-prefix-reload-hub-committed-reloads-box chub) (memory-order acquire)))
         (rd0  (atomic-fxbox-ref (cross-turn-prefix-reload-hub-cancelled-dred-box chub) (memory-order acquire)))
         (rp0  (atomic-fxbox-ref (cross-turn-prefix-reload-hub-cancelled-epoch-box chub) (memory-order acquire)))
         (ro0  (atomic-fxbox-ref (cross-turn-prefix-reload-hub-cancelled-other-box chub) (memory-order acquire)))
         (ru0  (atomic-fxbox-ref (cross-turn-prefix-reload-hub-bg-reload-us-box chub) (memory-order acquire)))
         (pe0  (cross-turn-prefix-reload-hub-probationary-evicts chub))
         (pr0  (cross-turn-prefix-reload-hub-protected-evicts chub))
         (sr0  (cross-turn-prefix-reload-hub-sync-cold-reloads chub))
         (sb0  (cross-turn-prefix-reload-hub-sync-cold-reload-bytes chub))
         (st-mat 0) (st-pf 0) (st-ms 0.0) (enq-fg-ms 0.0)
         (tot-pr 0) (tot-dp 0) (tot-cms 0.0) (tot-dms 0.0) (tot-fgb 0)
         (q-recs '()))
    (set! (multi-tenant-radix-hub-batches-scheduled bhub)
      (fx+ (multi-tenant-radix-hub-batches-scheduled bhub) 1))
    ;; Drain any already-completed reloads from prior turn only if needed by this batch;
    ;; otherwise park upcoming reloads cleanly in `ready-reloads-box` until their step starts!
    (let ((ordered-steps (%order-hot-steps-first chub (radix-batch-schedule-steps sched) policy)))
      ;; Immediately kick off GPU-zero async cold reloads for ALL evicted steps/hints
      ;; BEFORE the very first hot step starts Metal 3 GPU decode (`CT-1b`)!
      (%fire-lookahead-reloads-for-upcoming! chub ordered-steps hints policy)
      (let step-loop ((rem ordered-steps))
      (when (pair? rem)
        (let* ((st     (:- (car rem) radix-scheduled-step))
               (tail   (cdr rem))
               (kind   (radix-scheduled-step-step-kind st))
               (tid    (radix-scheduled-step-tenant-id st))
               (oids   (radix-scheduled-step-ordered-ids st))
               (cid    (radix-scheduled-step-cone-id st))
               (pinned (%pinned-prefixes-for-remaining-steps chub tail policy)))
          (cond
            ((eq? kind 'steiner-root-materialize)
             ;; Skip redundant Steiner root materialization if every upcoming query for `tid`
             ;; already has a strictly longer Hot-RAM or spilled NVMe prefix (`len > |oids|`)!
             (let* ((slen (length oids))
                    (need-steiner?
                      (let lp ((rs tail))
                        (if (null? rs) #f
                          (let ((s (:- (car rs) radix-scheduled-step)))
                            (if (and (eq? (radix-scheduled-step-step-kind s) 'query-execute)
                                     (string=? (radix-scheduled-step-tenant-id s) tid)
                                     (not (radix-scheduled-step-cross-tenant-hijack? s))
                                     (not (radix-scheduled-step-cross-tenant-drafter-bleed? s))
                                     (<= (%longest-hot-prefix-len chub tid (radix-scheduled-step-ordered-ids s) policy) slen)
                                     (let ((ep (%find-evicted-disk-prefix-ids chub tid (radix-scheduled-step-ordered-ids s) policy)))
                                       (or (not (pair? ep)) (<= (length ep) slen))))
                              #t
                              (lp (cdr rs))))))))
               (when need-steiner?
                 (let-values (((new? pfn ms ems)
                               (unified-pipeline-async-radix-materialize-steiner-root!
                                 ahub pipe tid oids policy: policy)))
                   (when new? (set! st-mat (fx+ st-mat 1)))
                   (set! st-pf (+ st-pf pfn))
                   (set! st-ms (fl+ st-ms ms))
                   (set! enq-fg-ms (fl+ enq-fg-ms ems))
                   (cross-turn-touch-meta! chub tid cid mark-non-leaf?: #t)))))
            (else
             (let ((mws (hash-get ws-ht tid)))
               (unless (multi-stratum-composition-workspace? mws)
                 (error "cross-turn-execute-batch: unregistered tenant" tid))
               (let ((mw (:- mws multi-stratum-composition-workspace))
                     (t0 (%now-ms)))
                 (cond
                   ((or (and (.@ policy forbid-cross-tenant-prefix-hijack?)
                             (radix-scheduled-step-cross-tenant-hijack? st))
                        (and (.@ policy forbid-cross-tenant-drafter-bleed?)
                             (radix-scheduled-step-cross-tenant-drafter-bleed? st)))
                    (set! (multi-tenant-radix-hub-cross-tenant-rejects bhub)
                      (fx+ (multi-tenant-radix-hub-cross-tenant-rejects bhub) 1))
                    (let ((rsn (if (radix-scheduled-step-cross-tenant-hijack? st)
                                 'reject-cross-tenant-prefix-hijack
                                 'reject-cross-tenant-drafter-bleed)))
                      (set! q-recs
                        (cons (cons (radix-scheduled-step-query-id st)
                                    (%reject-step-receipt mw cid oids rsn (flmax 0.0 (fl- (%now-ms) t0))))
                              q-recs))))
                   (else
                    (%fire-lookahead-reloads-for-upcoming! chub tail hints policy)
                    (let* ((intra-len (length (radix-scheduled-step-parent-prefix-ids st)))
                           (_res (unified-pipeline-cross-turn-discover-and-inject-prefix!
                                   chub mw oids intra-parent-len: intra-len
                                   pinned-cone-ids: pinned policy: policy))
                           (is-nl? (cross-turn-pair-key-member? tid cid non-leafs))
                           (hook
                             (lambda (mw-cb cone-cb oids-cb _toks-cb tsha-cb pay-cb)
                               (let ((te0 (%now-ms))
                                     (ws-cb (causal-fanout-workspace-base-ws
                                              (multi-stratum-composition-workspace-fanout-ws mw-cb))))
                                 (unified-pipeline-async-radix-enqueue-slab-spill!
                                   ahub ws-cb cone-cb oids-cb tsha-cb pay-cb
                                   promote-host-ram?: #f gpu-handles-held: 0 policy: policy)
                                 (unified-pipeline-cross-turn-promote-bounded!
                                   chub ws-cb cone-cb oids-cb tsha-cb pay-cb
                                   non-leaf-parent?: is-nl? pinned-cone-ids: pinned policy: policy)
                                 (set! enq-fg-ms (fl+ enq-fg-ms (flmax 0.0 (fl- (%now-ms) te0)))))))
                           (rc (unified-pipeline-multi-stratum-compose-query!
                                 pipe mw oids (radix-scheduled-step-query-text st)
                                 max-tokens: (radix-scheduled-step-max-tokens st)
                                 certificate: cert-opt evict-chatter?: evict-chatter?
                                 strict-reject-defeated?: (radix-scheduled-step-strict-reject-defeated? st)
                                 naive-raw-kv-concat?: (radix-scheduled-step-naive-raw-kv-concat? st)
                                 raw-gdn-splice?: (radix-scheduled-step-raw-gdn-splice? st)
                                 async-spill-hook: hook policy: policy)))
                      (when (> (multi-stratum-query-receipt-fg-disk-read-bytes rc) 0)
                        (set! (cross-turn-prefix-reload-hub-sync-cold-reloads chub)
                          (fx+ (cross-turn-prefix-reload-hub-sync-cold-reloads chub) 1))
                        (set! (cross-turn-prefix-reload-hub-sync-cold-reload-bytes chub)
                          (+ (cross-turn-prefix-reload-hub-sync-cold-reload-bytes chub)
                             (multi-stratum-query-receipt-fg-disk-read-bytes rc))))
                      (set! tot-pr  (+ tot-pr (multi-stratum-query-receipt-prefix-tokens-reused rc)))
                      (set! tot-dp  (+ tot-dp (multi-stratum-query-receipt-delta-prefill-tokens rc)))
                      (set! tot-cms (fl+ tot-cms (multi-stratum-query-receipt-compose-ms rc)))
                      (set! tot-dms (fl+ tot-dms (multi-stratum-query-receipt-decode-ms rc)))
                      (set! tot-fgb (+ tot-fgb (multi-stratum-query-receipt-fg-disk-read-bytes rc)))
                      (set! (multi-tenant-radix-hub-total-prefix-tokens-reused bhub)
                        (+ (multi-tenant-radix-hub-total-prefix-tokens-reused bhub)
                           (multi-stratum-query-receipt-prefix-tokens-reused rc)))
                      (set! (multi-tenant-radix-hub-total-delta-prefill-tokens bhub)
                        (+ (multi-tenant-radix-hub-total-delta-prefill-tokens bhub)
                           (multi-stratum-query-receipt-delta-prefill-tokens rc)))
                      (set! q-recs (cons (cons (radix-scheduled-step-query-id st) rc) q-recs)))))))))
          (step-loop tail)))))
    (when drain?
      (unified-pipeline-async-radix-flush-spills! ahub)
      ;; All flushed spills for resident Host-RAM entries are now durably committed on NVMe!
      (hash-for-each
        (lambda (tid inner)
          (hash-for-each (lambda (cid _e) (cross-turn-mark-disk-committed! chub tid cid)) inner))
        (multi-tenant-radix-hub-host-radix-cache-by-tenant bhub))
      (unified-pipeline-cross-turn-await-reloads! chub))
    (let* ((cd1   (atomic-fxbox-ref (async-spill-radix-hub-cancelled-dred-box ahub) (memory-order acquire)))
           (ce1   (atomic-fxbox-ref (async-spill-radix-hub-cancelled-epoch-box ahub) (memory-order acquire)))
           (co1   (atomic-fxbox-ref (async-spill-radix-hub-cancelled-other-box ahub) (memory-order acquire)))
           (bgu1  (atomic-fxbox-ref (async-spill-radix-hub-bg-spill-us-box ahub) (memory-order acquire)))
           (arec
             (make-async-radix-batch-execution-receipt
               sched (reverse q-recs) st-mat st-pf st-ms
               tot-pr (+ st-pf tot-dp) (fl+ st-ms tot-cms) tot-dms tot-fgb
               (atomic-fxbox-ref (async-spill-radix-hub-fg-sync-spill-bytes-box ahub) (memory-order acquire))
               (fx- (multi-tenant-radix-hub-host-radix-cache-hits bhub) h0)
               (fx- (atomic-fxbox-ref (async-spill-radix-hub-parents-promoted-box ahub) (memory-order acquire)) pp0)
               (fx- (atomic-fxbox-ref (async-spill-radix-hub-enqueued-count-box ahub) (memory-order acquire)) enq0)
               (fx- (atomic-fxbox-ref (async-spill-radix-hub-committed-count-box ahub) (memory-order acquire)) com0)
               (fx+ (fx- cd1 cd0) (fx+ (fx- ce1 ce0) (fx- co1 co0)))
               (fl/ (exact->inexact (fx- bgu1 bgu0)) 1000.0)
               enq-fg-ms
               (fx- (multi-tenant-radix-hub-cross-tenant-rejects bhub) xr0)
               (multi-tenant-radix-hub-cross-tenant-hits bhub)
               (multi-tenant-radix-hub-cross-tenant-drafter-bleed bhub)))
           (r-us  (fx- (atomic-fxbox-ref (cross-turn-prefix-reload-hub-bg-reload-us-box chub) (memory-order acquire)) ru0))
           (r-can (fx+ (fx- (atomic-fxbox-ref (cross-turn-prefix-reload-hub-cancelled-dred-box chub) (memory-order acquire)) rd0)
                       (fx+ (fx- (atomic-fxbox-ref (cross-turn-prefix-reload-hub-cancelled-epoch-box chub) (memory-order acquire)) rp0)
                            (fx- (atomic-fxbox-ref (cross-turn-prefix-reload-hub-cancelled-other-box chub) (memory-order acquire)) ro0))))
           (cur-al '()) (pk-al '()) (all-ok? #t)
           (cap    (tiered-host-eviction-hub-max-host-bytes-per-ten thub)))
      (hash-for-each
        (lambda (tid _mws)
          (let ((cb (cross-turn-tenant-host-bytes chub tid))
                (pb (hash-ref (tiered-host-eviction-hub-peak-host-bytes-by-ten thub) tid 0)))
            (when (> cb cap) (set! all-ok? #f))
            (set! cur-al (cons (cons tid cb) cur-al))
            (set! pk-al  (cons (cons tid pb) pk-al))))
        ws-ht)
      (make-cross-turn-batch-receipt
        arec
        (fx- (cross-turn-prefix-reload-hub-cross-turn-prefix-hits chub) ct0)
        (fx- (cross-turn-prefix-reload-hub-longer-than-intra-hits chub) li0)
        (fx- (cross-turn-prefix-reload-hub-bg-reload-hits chub) bh0)
        (fx- (atomic-fxbox-ref (cross-turn-prefix-reload-hub-enqueued-reloads-box chub) (memory-order acquire)) re0)
        (fx- (atomic-fxbox-ref (cross-turn-prefix-reload-hub-committed-reloads-box chub) (memory-order acquire)) rc0)
        r-can (fl/ (exact->inexact r-us) 1000.0)
        (fx- (cross-turn-prefix-reload-hub-probationary-evicts chub) pe0)
        (fx- (cross-turn-prefix-reload-hub-protected-evicts chub) pr0)
        (fx- (cross-turn-prefix-reload-hub-sync-cold-reloads chub) sr0)
        (- (cross-turn-prefix-reload-hub-sync-cold-reload-bytes chub) sb0)
        cur-al pk-al all-ok?))))

;; ============================================================================
;; 3. Tenant Invalidations, Stats, Zero-Leak Drain & POO Prototype
;; ============================================================================

(def (unified-pipeline-cross-turn-defeat-tenant-entity!
       (chub : cross-turn-prefix-reload-hub) (pipe : epistemic-unified-pipeline)
       (tenant-id : :string) (entity-id : :string)
       policy: (policy : :t := CrossTurnPrefixReloadPolicy.)) => :fixnum
  (let* ((thub (cross-turn-prefix-reload-hub-tiered-hub chub))
         (bhub (async-spill-radix-hub-base-hub (tiered-host-eviction-hub-async-hub thub)))
         (mws  (hash-get (multi-tenant-radix-hub-tenants-by-id bhub) tenant-id)))
    (when (multi-stratum-composition-workspace? mws)
      (let ((ws (causal-fanout-workspace-base-ws
                  (multi-stratum-composition-workspace-fanout-ws
                    (:- mws multi-stratum-composition-workspace)))))
        (cross-turn-sync-reload-tenant-fence!
          chub tenant-id (three-tier-disk-uma-workspace-graph-epoch ws)
          (cons entity-id (three-tier-disk-uma-workspace-defeated-ids ws)))))
    (let* ((ev    (unified-pipeline-tiered-host-defeat-tenant-entity!
                    thub pipe tenant-id entity-id policy: policy))
           (inner (hash-get (multi-tenant-radix-hub-host-radix-cache-by-tenant bhub) tenant-id))
           (mt    (cross-turn-tenant-meta-table chub tenant-id))
           (stale '()))
      (hash-for-each
        (lambda (cid _m) (unless (and inner (hash-get inner cid)) (set! stale (cons cid stale))))
        mt)
      (for-each (lambda (cid) (hash-remove! mt cid)) stale)
      (cross-turn-clear-tenant-disk-committed! chub tenant-id)
      ev)))

(def (unified-pipeline-cross-turn-bump-tenant-epoch!
       (chub : cross-turn-prefix-reload-hub) (pipe : epistemic-unified-pipeline)
       (tenant-id : :string)
       policy: (policy : :t := CrossTurnPrefixReloadPolicy.)) => :fixnum
  (let* ((thub (cross-turn-prefix-reload-hub-tiered-hub chub))
         (bhub (async-spill-radix-hub-base-hub (tiered-host-eviction-hub-async-hub thub)))
         (mws  (hash-get (multi-tenant-radix-hub-tenants-by-id bhub) tenant-id)))
    (when (multi-stratum-composition-workspace? mws)
      (let ((ws (causal-fanout-workspace-base-ws
                  (multi-stratum-composition-workspace-fanout-ws
                    (:- mws multi-stratum-composition-workspace)))))
        (cross-turn-sync-reload-tenant-fence!
          chub tenant-id (fx+ (three-tier-disk-uma-workspace-graph-epoch ws) 1)
          (three-tier-disk-uma-workspace-defeated-ids ws))))
    (hash-put! (cross-turn-prefix-reload-hub-meta-by-tenant chub) tenant-id (make-hash-table))
    (cross-turn-clear-tenant-disk-committed! chub tenant-id)
    (unified-pipeline-tiered-host-bump-tenant-epoch! thub pipe tenant-id policy: policy)))

(def (unified-pipeline-cross-turn-hub-stats (chub : cross-turn-prefix-reload-hub)) => :list
  (append
    (unified-pipeline-tiered-host-hub-stats (cross-turn-prefix-reload-hub-tiered-hub chub))
    `((cross-turn-prefix-hits . ,(cross-turn-prefix-reload-hub-cross-turn-prefix-hits chub))
      (longer-than-intra-hits . ,(cross-turn-prefix-reload-hub-longer-than-intra-hits chub))
      (bg-reload-hits . ,(cross-turn-prefix-reload-hub-bg-reload-hits chub))
      (bg-reloads-enqueued . ,(atomic-fxbox-ref (cross-turn-prefix-reload-hub-enqueued-reloads-box chub) (memory-order acquire)))
      (bg-reloads-committed . ,(atomic-fxbox-ref (cross-turn-prefix-reload-hub-committed-reloads-box chub) (memory-order acquire)))
      (bg-reloads-cancelled-dred . ,(atomic-fxbox-ref (cross-turn-prefix-reload-hub-cancelled-dred-box chub) (memory-order acquire)))
      (bg-reloads-cancelled-epoch . ,(atomic-fxbox-ref (cross-turn-prefix-reload-hub-cancelled-epoch-box chub) (memory-order acquire)))
      (bg-reloads-cancelled-other . ,(atomic-fxbox-ref (cross-turn-prefix-reload-hub-cancelled-other-box chub) (memory-order acquire)))
      (bg-reloads-inflight . ,(atomic-fxbox-ref (cross-turn-prefix-reload-hub-inflight-reloads-box chub) (memory-order acquire)))
      (probationary-evicts . ,(cross-turn-prefix-reload-hub-probationary-evicts chub))
      (protected-evicts . ,(cross-turn-prefix-reload-hub-protected-evicts chub))
      (sync-cold-reloads . ,(cross-turn-prefix-reload-hub-sync-cold-reloads chub))
      (sync-cold-reload-bytes . ,(cross-turn-prefix-reload-hub-sync-cold-reload-bytes chub))
      (reload-fence-rejects . ,(cross-turn-prefix-reload-hub-reload-fence-rejects chub))
      (reload-worker-faults . ,(cross-turn-reload-worker-fault-count)))))

(def (unified-pipeline-release-cross-turn-reload-hub!
       (chub : cross-turn-prefix-reload-hub) (pipe : epistemic-unified-pipeline)
       spill-before-release?: (spill? : :boolean := #f)) => :list
  (unified-pipeline-cross-turn-await-reloads! chub)
  (atomic-box-swap! (cross-turn-prefix-reload-hub-ready-reloads-box chub) '() (memory-order acquire-release))
  (let ((rel (unified-pipeline-release-tiered-host-eviction-hub!
               (cross-turn-prefix-reload-hub-tiered-hub chub) pipe
               spill-before-release?: spill?)))
    (hash-clear! (cross-turn-prefix-reload-hub-meta-by-tenant chub))
    (append
      rel
      `((cross-turn-prefix-hits . ,(cross-turn-prefix-reload-hub-cross-turn-prefix-hits chub))
        (longer-than-intra-hits . ,(cross-turn-prefix-reload-hub-longer-than-intra-hits chub))
        (bg-reload-hits . ,(cross-turn-prefix-reload-hub-bg-reload-hits chub))
        (bg-reloads-inflight . ,(atomic-fxbox-ref (cross-turn-prefix-reload-hub-inflight-reloads-box chub) (memory-order acquire)))
        (probationary-evicts . ,(cross-turn-prefix-reload-hub-probationary-evicts chub))
        (protected-evicts . ,(cross-turn-prefix-reload-hub-protected-evicts chub))
        (reload-worker-faults . ,(cross-turn-reload-worker-fault-count))))))

(.def (EpistemicCrossTurnPrefixReloadPipeline. @ EpistemicTopologyKvTieredEvictionPipeline.)
  feature-name:                  'constitutional-law-cross-turn-prefix-async-reload-tiering
  policy:                        CrossTurnPrefixReloadPolicy.
  cross-turn-longest-prefix?:    #t
  gpu-zero-async-cold-reload?:   #t
  scan-resistant-host-tiering?:  #t
  .create-cross-turn-hub:        unified-pipeline-create-cross-turn-reload-hub
  .register-cross-turn-tenant!:  unified-pipeline-cross-turn-register-tenant!
  .promote-scan-resistant!:      unified-pipeline-cross-turn-promote-bounded!
  .enqueue-async-cold-reload!:   unified-pipeline-cross-turn-enqueue-async-reload!
  .await-async-cold-reloads!:    unified-pipeline-cross-turn-await-reloads!
  .discover-cross-turn-prefix!:  unified-pipeline-cross-turn-discover-and-inject-prefix!
  .execute-cross-turn-batch!:    unified-pipeline-cross-turn-execute-batch!
  .cross-turn-hub-stats:         unified-pipeline-cross-turn-hub-stats
  .release-cross-turn-hub!:      unified-pipeline-release-cross-turn-reload-hub!)
