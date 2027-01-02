;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Domain Module: `Reasoning.evolution` — Hierarchical Prefix Directory
;;; Index & Global Speculative Routing Evolution
;;; (`reasoning/evolution/prefix-directory.ss`).
;;; Synchronized with `docs/10-19-users/12.01-disaggregated-cluster-and-lemma-topologies.org`
;;; and `docs/30-39-architecture/31.01-six-layer-pure-scheme-and-poo-mop-foundation.org`.
;;;
;;; Architecture:
;;;   1. Domain 11 (`EvolvablePrefixDirectoryPolicy.`):
;;;        Declares `(:: @ [PrefixDirectoryPolicy. Evolvable.])` exposing
;;;        tunable prefix-index & speculative routing genes
;;;        (`directory_fanout_limit`, `hotspot_replica_threshold`,
;;;        `speculative_route_bonus`, `prefix_ttl_ms`, `stale_evict_batch`)
;;;        while sealing ten zero-trust sovereignty, multi-tenant index
;;;        isolation & integrity invariants in `frozen_slots` via SRFI-226
;;;        `0`-byte rejection.
;;;   2. Two-Tier Hierarchical Prefix Directory (`Local Sub-Cluster Index` +
;;;      `Cross-Bridge Summary Digest`):
;;;        Eliminates O(N) broadcast scans by indexing prefix keys to hosting
;;;        Decode peer DIDs with hit counters, recency TTL, and sub-cluster
;;;        scope. Enforces GossipSub quarantine + UCAN revocation filtering,
;;;        strict per-tenant index isolation, and `defederated-sovereign`
;;;        `0`-byte foreign containment.
;;;   3. Hotspot Detection & Live Bit-31 Replica Pre-Staging:
;;;        Flags hot prefixes (`hit_count >= hotspot_replica_threshold`), guides
;;;        bounded-fanout speculative Decode routing, and pre-stages prefix
;;;        state slabs to cool standby peers over parallel encrypted mTLS 1.3
;;;        Bit-31 lanes (`disagg-handoff-state-slabs!`) with warm deduplication
;;;        and automatic directory registration (`zero_slab_loss = #t`).
;;;   4. Closed-Loop Domain 11 Evolution + Live mTLS Wire Sync:
;;;        Evolves `EvolvablePrefixDirectoryPolicy.` from live lookup, eviction,
;;;        and hotspot staging telemetry, commits the champion into
;;;        `LineageRegistry`, and propagates over live mTLS `IHave -> IWant -> Delta`.

(declare (block) (standard-bindings) (extended-bindings))

(export PrefixDirectoryPolicySpec
        PrefixDirectoryPolicy.
        EvolvablePrefixDirectoryPolicy.
        prefix-directory-sealed?
        PrefixDirectoryEntry
        PrefixLookupResult
        HotspotStageReport
        DirectoryEvolutionSummary
        evolution-evolve-prefix-directory-policy!
        make-prefix-directory
        prefix-directory?
        prefix-directory-policy
        prefix-directory-set-policy!
        prefix-directory-register-peer!
        prefix-directory-update-peer-load!
        prefix-directory-advertise!
        prefix-directory-entries
        prefix-directory-evict-stale!
        prefix-directory-lookup!
        prefix-directory-stage-hotspot!
        prefix-directory-stage-reports
        prefix-directory-quarantine-drops
        prefix-directory-cross-tenant-drops
        prefix-directory-defederated-drops
        prefix-directory-stale-evictions
        prefix-directory-lookup-hits
        prefix-directory-evolve-from-telemetry!)

(import (only-in :clan/poo/object .def .o .@ force-object)
        :tao3k/kontinuum/std/ops/completion-gate
        :tao3k/kontinuum/std/ops/runtime-paths
        :tao3k/kontinuum/std/ops/control-ops
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/reasoning/evolution/transport-interface
        :tao3k/kontinuum/reasoning/evolution/ascent-evolution-federation-oracle
        :tao3k/kontinuum/reasoning/lineage/declarative-engine
        :tao3k/kontinuum/reasoning/lineage/lineage-registry
        :tao3k/kontinuum/reasoning/lineage/federated-lineage
        :tao3k/kontinuum/reasoning/evolution/ensemble-federation
        :tao3k/kontinuum/reasoning/evolution/gossip-scoring
        :tao3k/kontinuum/reasoning/evolution/ensemble-wire
        :tao3k/kontinuum/reasoning/evolution/disagg-cluster
        "prefix-directory-policy.ss")

;; ============================================================================
;; 1. Two-Tier Hierarchical Prefix Directory State
;; ============================================================================

(defstruct %dir-peer
  (did subcluster role load max-batch-cap warm-keys rtt-ms)
  transparent: #t)

(defstruct %dir-entry
  (prefix-key content-digest tenant-id owner-did subcluster-id hit-count updated-ms)
  transparent: #t)

(defstruct %prefix-directory
  (mtx host worker wire-node overlay ledger dir-pol disagg-pol local-subcluster
   peers local-index bridge-index stage-reports
   quarantine-drops cross-tenant-drops defederated-drops stale-evictions lookup-hits)
  transparent: #t)

(def (prefix-directory? x) (%prefix-directory? x))

(def (make-prefix-directory host worker wire-node overlay ledger
                            directory-policy: (dpol EvolvablePrefixDirectoryPolicy.)
                            disagg-policy:    (dispol EvolvableDisaggClusterPolicy.)
                            local-subcluster: (lsubc #f))
  (let ((subc (or lsubc (.@ (ensemble-overlay-status overlay) subcluster_id))))
    (make-%prefix-directory
      (make-completion-fifo-gate 'prefix-directory)
      host worker wire-node overlay ledger dpol dispol subc
      (make-hash-table) (make-hash-table) (make-hash-table) '() 0 0 0 0 0)))

(def (%with-dir-lock dir thunk) (with-completion-fifo-gate (%prefix-directory-mtx dir) (thunk)))
(def (prefix-directory-policy dir) (%with-dir-lock dir (lambda () (%prefix-directory-dir-pol dir))))
(def (prefix-directory-set-policy! dir new-pol)
  (validate PrefixDirectoryPolicySpec new-pol)
  (%with-dir-lock dir (lambda () (set! (%prefix-directory-dir-pol dir) new-pol) new-pol)))
(def (prefix-directory-stage-reports dir) (%with-dir-lock dir (lambda () (reverse (%prefix-directory-stage-reports dir)))))
(def (prefix-directory-quarantine-drops dir) (%with-dir-lock dir (lambda () (%prefix-directory-quarantine-drops dir))))
(def (prefix-directory-cross-tenant-drops dir) (%with-dir-lock dir (lambda () (%prefix-directory-cross-tenant-drops dir))))
(def (prefix-directory-defederated-drops dir) (%with-dir-lock dir (lambda () (%prefix-directory-defederated-drops dir))))
(def (prefix-directory-stale-evictions dir) (%with-dir-lock dir (lambda () (%prefix-directory-stale-evictions dir))))
(def (prefix-directory-lookup-hits dir) (%with-dir-lock dir (lambda () (%prefix-directory-lookup-hits dir))))

;; ============================================================================
;; 6. Peer Registry & Two-Tier Prefix Advertisement / Eviction
;; ============================================================================

(def (prefix-directory-register-peer! dir peer-did subcluster
                                      role: (role "decode") load: (load 0)
                                      max-batch-cap: (cap 100) warm-keys: (wkeys '())
                                      rtt-ms: (rtt 5))
  (%with-dir-lock dir
    (lambda ()
      (hash-put! (%prefix-directory-peers dir) peer-did
                 (make-%dir-peer peer-did subcluster role load (max 1 cap) wkeys rtt))
      peer-did)))

(def (prefix-directory-update-peer-load! dir peer-did new-load warm-keys: (wkeys #f))
  (%with-dir-lock dir
    (lambda ()
      (let ((p (hash-get (%prefix-directory-peers dir) peer-did)))
        (when p
          (set! (%dir-peer-load p) (max 0 new-load))
          (when wkeys (set! (%dir-peer-warm-keys p) wkeys))))
      new-load)))

(def (%peer-admissible? dir peer-did)
  (and (gossip-peer-admitted? (%prefix-directory-ledger dir) peer-did)
       (not (ensemble-wire-did-revoked? (%prefix-directory-wire-node dir) peer-did))))

(def (%upsert-entry! tbl pkey dig tid odid subc now-ms)
  (let* ((cur (or (hash-get tbl pkey) '()))
         (found #f)
         (updated
           (map (lambda (e)
                  (if (and (string=? (%dir-entry-owner-did e) odid)
                           (string=? (%dir-entry-tenant-id e) tid))
                    (begin
                      (set! found #t)
                      (set! (%dir-entry-content-digest e) dig)
                      (set! (%dir-entry-subcluster-id e) subc)
                      (set! (%dir-entry-updated-ms e) now-ms)
                      e)
                    e))
                cur)))
    (hash-put! tbl pkey
               (if found
                 updated
                 (cons (make-%dir-entry pkey dig tid odid subc 0 now-ms)
                       updated)))))

(def (prefix-directory-advertise! dir prefix-key content-digest tenant-id
                                  owner-did subcluster-id
                                  timestamp-ms: (now-ms 1000))
  (let ((adv-tag (make-prompt-token 'prefix-directory-advertise)))
    (call-with-control-prompt adv-tag
      (lambda ()
        (when (not (and (%non-empty-str? prefix-key)
                        (%non-empty-str? content-digest)
                        (%non-empty-str? tenant-id)
                        (%non-empty-str? owner-did)
                        (%non-empty-str? subcluster-id)))
          (abort-to-control-prompt adv-tag
            (values #f "invalid-prefix-advertisement-fields")))
        (when (not (%peer-admissible? dir owner-did))
          (%bump-counter! dir %prefix-directory-quarantine-drops-set! %prefix-directory-quarantine-drops)
          (abort-to-control-prompt adv-tag
            (values #f "advertiser-quarantined-or-revoked")))
        (let* ((lsubc (%prefix-directory-local-subcluster dir))
               (same? (string=? subcluster-id lsubc))
               (st    (ensemble-overlay-status (%prefix-directory-overlay dir)))
               (life  (.@ st lifecycle_state))
               (brs   (.@ st bridged_clusters)))
          (when (and (not same?) (string=? life "defederated-sovereign"))
            (%bump-counter! dir %prefix-directory-defederated-drops-set! %prefix-directory-defederated-drops)
            (abort-to-control-prompt adv-tag
              (values #f "defederated-sovereign-export-blocked")))
          (when (and (not same?) (not (%list-has-str? brs subcluster-id)))
            (abort-to-control-prompt adv-tag
              (values #f "unbridged-subcluster-advertisement")))
          (%with-dir-lock dir
            (lambda ()
              (%upsert-entry! (if same? (%prefix-directory-local-index dir)
                                  (%prefix-directory-bridge-index dir))
                              prefix-key content-digest tenant-id owner-did subcluster-id now-ms)
              (let ((p (hash-get (%prefix-directory-peers dir) owner-did)))
                (when p
                  (set! (%dir-peer-warm-keys p)
                        (%union-strs (%dir-peer-warm-keys p) (list prefix-key)))))))
          (values #t (if same? "advertised-local" "advertised-bridge"))))
      (lambda (res) res))))

(def (prefix-directory-entries dir prefix-key now-ms: (now-ms 1000))
  (%with-dir-lock dir
    (lambda ()
      (let ((ttl (.@ (%prefix-directory-dir-pol dir) prefix_ttl_ms)))
        (map (lambda (e)
               (%make-dir-entry-record
                 (%dir-entry-prefix-key e) (%dir-entry-content-digest e)
                 (%dir-entry-tenant-id e) (%dir-entry-owner-did e)
                 (%dir-entry-subcluster-id e) (%dir-entry-hit-count e)
                 (%dir-entry-updated-ms e) (> (- now-ms (%dir-entry-updated-ms e)) ttl)))
             (%all-prefix-entries dir prefix-key))))))

(def (%evict-from-table! tbl now-ms ttl max-evict)
  (let ((keys (hash-keys tbl)))
    (let lp ((ks keys) (evicted 0))
      (if (or (null? ks) (>= evicted max-evict))
        evicted
        (let* ((k (car ks))
               (entries (or (hash-get tbl k) '())))
          (let elp ((es entries) (kept '()) (ev evicted))
            (if (null? es)
              (begin
                (if (null? kept)
                  (hash-remove! tbl k)
                  (hash-put! tbl k (reverse kept)))
                (lp (cdr ks) ev))
              (let ((e (car es)))
                (if (and (< ev max-evict)
                         (> (- now-ms (%dir-entry-updated-ms e)) ttl))
                  (elp (cdr es) kept (+ ev 1))
                  (elp (cdr es) (cons e kept) ev))))))))))

(def (%bump-counter! dir setter getter)
  (%with-dir-lock dir (lambda () (setter dir (+ (getter dir) 1)))))

(def (prefix-directory-evict-stale! dir now-ms)
  (%with-dir-lock dir
    (lambda ()
      (let* ((pol   (%prefix-directory-dir-pol dir))
             (ttl   (.@ pol prefix_ttl_ms))
             (batch (.@ pol stale_evict_batch))
             (ev-l  (%evict-from-table! (%prefix-directory-local-index dir) now-ms ttl batch))
             (rem   (max 0 (- batch ev-l)))
             (ev-b  (if (> rem 0)
                      (%evict-from-table! (%prefix-directory-bridge-index dir) now-ms ttl rem) 0))
             (tot   (+ ev-l ev-b)))
        (set! (%prefix-directory-stale-evictions dir)
              (+ (%prefix-directory-stale-evictions dir) tot))
        tot))))

;; ============================================================================
;; 7. O(1) Bounded-Fanout Speculative Lookup & Hotspot Detection
;; ============================================================================

(def (prefix-directory-lookup! dir prefix-key tenant-id now-ms: (now-ms 1000))
  (let ((lkp-tag (make-prompt-token 'prefix-directory-lookup)))
    (call-with-control-prompt lkp-tag
      (lambda ()
        (let-values (((abort? out)
                      (with-completion-fifo-gate (%prefix-directory-mtx dir)
                        (let* ((pol       (%prefix-directory-dir-pol dir))
                               (fanout    (.@ pol directory_fanout_limit))
                               (ttl       (.@ pol prefix_ttl_ms))
                               (hot-th    (.@ pol hotspot_replica_threshold))
                               (spec-bon  (.@ pol speculative_route_bonus))
                               (lsubc     (%prefix-directory-local-subcluster dir))
                               (st        (ensemble-overlay-status (%prefix-directory-overlay dir)))
                               (life      (.@ st lifecycle_state))
                               (brs       (.@ st bridged_clusters))
                               (loc       (or (hash-get (%prefix-directory-local-index dir) prefix-key) '()))
                               (br        (or (hash-get (%prefix-directory-bridge-index dir) prefix-key) '())))
                          ;; Zero-alloc two-tier scan: traverses `loc` then `br` without `(append loc br)`.
                          (let lp ((es loc) (rem-br br) (best #f) (best-sc -1000000) (best-br? #f)
                                   (probed 0) (cands 0) (xt? #f) (defed? #f) (quar? #f) (stale? #f))
                            (cond
                             ((and (null? es) (pair? rem-br) (< probed fanout))
                              (lp rem-br '() best best-sc best-br? probed cands xt? defed? quar? stale?))
                             ((or (null? es) (>= probed fanout))
                              (cond
                               (best
                                (set! (%dir-entry-hit-count best) (+ (%dir-entry-hit-count best) 1))
                                (set! (%prefix-directory-lookup-hits dir) (+ (%prefix-directory-lookup-hits dir) 1))
                                (let* ((hc (%dir-entry-hit-count best)) (hot? (>= hc hot-th)))
                                  (values #f
                                          (%make-lookup-result
                                            #t prefix-key tenant-id
                                            (%dir-entry-owner-did best) (%dir-entry-subcluster-id best)
                                            best-br? cands probed hot? 0
                                            (if hot? "prefix-hit-hotspot" "prefix-hit")))))
                               (xt?
                                (set! (%prefix-directory-cross-tenant-drops dir) (+ (%prefix-directory-cross-tenant-drops dir) 1))
                                (values #t (%make-lookup-result #f prefix-key tenant-id "" "" #f 0 probed #f 0 "cross-tenant-prefix-forbidden")))
                               (defed?
                                (set! (%prefix-directory-defederated-drops dir) (+ (%prefix-directory-defederated-drops dir) 1))
                                (values #t (%make-lookup-result #f prefix-key tenant-id "" "" #f 0 probed #f 0 "defederated-sovereign-lookup-blocked")))
                               (quar?
                                (set! (%prefix-directory-quarantine-drops dir) (+ (%prefix-directory-quarantine-drops dir) 1))
                                (values #t (%make-lookup-result #f prefix-key tenant-id "" "" #f 0 probed #f 0 "prefix-owners-quarantined")))
                               (else
                                (values #f (%make-lookup-result #f prefix-key tenant-id "" "" #f 0 probed #f 0
                                                                (if stale? "prefix-entries-stale" "prefix-miss"))))))
                             (else
                              (let* ((e     (car es))
                                     (etid  (%dir-entry-tenant-id e))
                                     (odid  (%dir-entry-owner-did e))
                                     (osubc (%dir-entry-subcluster-id e))
                                     (same? (string=? osubc lsubc)))
                                (cond
                                 ((not (string=? etid tenant-id))
                                  (lp (cdr es) rem-br best best-sc best-br? probed cands #t defed? quar? stale?))
                                 ((> (- now-ms (%dir-entry-updated-ms e)) ttl)
                                  (lp (cdr es) rem-br best best-sc best-br? probed cands xt? defed? quar? #t))
                                 ((not (%peer-admissible? dir odid))
                                  (lp (cdr es) rem-br best best-sc best-br? probed cands xt? defed? #t stale?))
                                 ((and (not same?) (string=? life "defederated-sovereign"))
                                  (lp (cdr es) rem-br best best-sc best-br? probed cands xt? #t quar? stale?))
                                 ((and (not same?) (not (%list-has-str? brs osubc)))
                                  (lp (cdr es) rem-br best best-sc best-br? probed cands xt? defed? quar? stale?))
                                 (else
                                  (let* ((p    (hash-get (%prefix-directory-peers dir) odid))
                                         (util (if p (%util-pct (%dir-peer-load p) (%dir-peer-max-batch-cap p)) 20))
                                         (rtt  (if p (%dir-peer-rtt-ms p) 5))
                                         (sc   (+ (if same? 50 0) spec-bon (- 100 util) (- rtt)))
                                         (prb+ (+ probed 1)) (cnd+ (+ cands 1)))
                                    (if (> sc best-sc)
                                      (lp (cdr es) rem-br e sc (not same?) prb+ cnd+ xt? defed? quar? stale?)
                                      (lp (cdr es) rem-br best best-sc best-br? prb+ cnd+ xt? defed? quar? stale?)))))))))))))
          (if abort?
            (abort-to-control-prompt lkp-tag out)
            out)))
      (lambda (aborted) aborted))))

;; ============================================================================
;; 8. Hotspot Replica Pre-Staging over Parallel mTLS Bit-31 Lanes
;; ============================================================================

(def (%all-prefix-entries dir prefix-key)
  (append (or (hash-get (%prefix-directory-local-index dir) prefix-key) '())
          (or (hash-get (%prefix-directory-bridge-index dir) prefix-key) '())))

(def (%entries-any? dir prefix-key pred)
  (let lp ((es (or (hash-get (%prefix-directory-local-index dir) prefix-key) '()))
           (br (or (hash-get (%prefix-directory-bridge-index dir) prefix-key) '())))
    (cond ((and (null? es) (null? br)) #f)
          ((null? es) (lp br '()))
          ((pred (car es)) #t)
          (else (lp (cdr es) br)))))

(def (%owner-hosts-prefix? dir prefix-key tenant-id owner-did)
  (%entries-any? dir prefix-key
    (lambda (e) (and (string=? (%dir-entry-owner-did e) owner-did)
                     (string=? (%dir-entry-tenant-id e) tenant-id)))))

(def (%prefix-owned-by-other-tenant? dir prefix-key tenant-id)
  (%entries-any? dir prefix-key
    (lambda (e) (not (string=? (%dir-entry-tenant-id e) tenant-id)))))

(def (%select-hotspot-replica-peer dir prefix-key tenant-id source-did)
  (let* ((snap  (%with-dir-lock dir
                  (lambda ()
                    (let* ((lsubc (%prefix-directory-local-subcluster dir))
                           (st    (ensemble-overlay-status (%prefix-directory-overlay dir)))
                           (life  (.@ st lifecycle_state))
                           (brs   (.@ st bridged_clusters))
                           (peers (hash-values (%prefix-directory-peers dir)))
                           (facts (map (lambda (p)
                                         (let* ((pdid  (%dir-peer-did p))
                                                (psubc (%dir-peer-subcluster p)))
                                           `((excluded?        . ,(or (string=? pdid source-did)
                                                                      (%owner-hosts-prefix? dir prefix-key tenant-id pdid)))
                                             (role-ok?         . ,(string=? (%dir-peer-role p) "decode"))
                                             (quarantined?     . ,(not (%peer-admissible? dir pdid)))
                                             (same-subcluster? . ,(string=? psubc lsubc))
                                             (bridged?         . ,(%list-has-str? brs psubc)))))
                                       peers)))
                      (list lsubc (string=? life "defederated-sovereign") peers facts)))))
         (lsubc (list-ref snap 0))
         (defed? (list-ref snap 1))
         (peers (list-ref snap 2))
         (ver   (ascent-verify-federation-peer-eligibility (list-ref snap 3) defederated-sovereign?: defed?))
         (eligs (cdr (assq 'eligible-indices ver)))
         (bdef? (cdr (assq 'defederated-blocked? ver))))
    (let lp ((ps peers) (idx 0) (best #f) (best-sc -1000000) (best-br? #f))
      (if (null? ps)
        (cond
         (best  (values best best-br? "replica-selected"))
         (bdef? (values #f #f "defederated-sovereign-stage-blocked"))
         (else  (values #f #f "no-eligible-standby-replica")))
        (if (not (ascent-federation-index-member? idx eligs))
          (lp (cdr ps) (fx+ idx 1) best best-sc best-br?)
          (let* ((p     (car ps))
                 (same? (string=? (%dir-peer-subcluster p) lsubc))
                 (util  (%util-pct (%dir-peer-load p) (%dir-peer-max-batch-cap p)))
                 (sc    (+ (if same? 50 0) (- 100 util) (- (%dir-peer-rtt-ms p)))))
            (if (> sc best-sc)
              (lp (cdr ps) (fx+ idx 1) p sc (not same?))
              (lp (cdr ps) (fx+ idx 1) best best-sc best-br?))))))))

(def (prefix-directory-stage-hotspot! dir prefix-key tenant-id stream-id
                                      source-did prefix-slabs
                                      content-digest: (digest "sha256:hotspot-slab")
                                      now-ms:         (now-ms 1000))
  (let ((stg-tag (make-prompt-token 'prefix-directory-stage-hotspot)))
    (call-with-control-prompt stg-tag
      (lambda ()
        (when (not (%peer-admissible? dir source-did))
          (%bump-counter! dir %prefix-directory-quarantine-drops-set! %prefix-directory-quarantine-drops)
          (abort-to-control-prompt stg-tag
            (%make-stage-report #f prefix-key tenant-id source-did "" "" #f
                                0 0 0 0 #t 0 "source-quarantined-or-revoked")))
        (let-values (((owned? other?)
                      (with-completion-fifo-gate (%prefix-directory-mtx dir)
                        (let ((own? (%owner-hosts-prefix? dir prefix-key tenant-id source-did))
                              (oth? (%prefix-owned-by-other-tenant? dir prefix-key tenant-id)))
                          (when (and (not own?) oth?)
                            (set! (%prefix-directory-cross-tenant-drops dir)
                                  (+ (%prefix-directory-cross-tenant-drops dir) 1)))
                          (values own? oth?)))))
          (when (not owned?)
            (abort-to-control-prompt stg-tag
              (%make-stage-report #f prefix-key tenant-id source-did "" "" #f
                                  0 0 0 0 #t 0
                                  (if other? "cross-tenant-hotspot-stage-forbidden"
                                      "source-does-not-host-prefix")))))
        (let-values (((dst-p cross-br? sel-reason)
                      (%select-hotspot-replica-peer dir prefix-key tenant-id source-did)))
          (when (not dst-p)
            (when (string=? sel-reason "defederated-sovereign-stage-blocked")
              (%bump-counter! dir %prefix-directory-defederated-drops-set! %prefix-directory-defederated-drops))
            (abort-to-control-prompt stg-tag
              (%make-stage-report #f prefix-key tenant-id source-did "" "" #f
                                  0 0 0 0 #t 0 sel-reason)))
          (let* ((dst-did  (%dir-peer-did dst-p))
                 (dst-subc (%dir-peer-subcluster dst-p))
                 (dst-warm (%dir-peer-warm-keys dst-p))
                 (handoff  (disagg-handoff-state-slabs!
                             (%prefix-directory-worker dir)
                             dst-did
                             stream-id
                             prefix-slabs
                             target-warm-keys: dst-warm
                             policy:           (%prefix-directory-disagg-pol dir)))
                 (ok?      (.@ handoff ok))
                 (stg-n    (.@ handoff slabs_sent))
                 (skip-n   (.@ handoff slabs_skipped))
                 (sent-b   (.@ handoff bytes_sent))
                 (saved-b  (.@ handoff bytes_saved))
                 (zloss?   (and ok? (= (+ stg-n skip-n) (length prefix-slabs)))))
            (when ok?
              (prefix-directory-advertise!
                dir prefix-key digest tenant-id dst-did dst-subc timestamp-ms: now-ms)
              (%with-dir-lock dir
                (lambda ()
                  (set! (%dir-peer-warm-keys dst-p)
                        (%union-strs (%dir-peer-warm-keys dst-p) (map car prefix-slabs))))))
            (let ((rep (%make-stage-report
                         ok? prefix-key tenant-id source-did dst-did dst-subc cross-br?
                         stg-n skip-n sent-b saved-b zloss? 0
                         (if ok? "hotspot-staged" (.@ handoff reason)))))
              (%with-dir-lock dir
                (lambda ()
                  (set! (%prefix-directory-stage-reports dir)
                        (cons rep (%prefix-directory-stage-reports dir)))))
              rep))))
      (lambda (aborted) aborted))))

;; ============================================================================
;; 9. Closed-Loop Domain 11 Evolution + Live mTLS Wire Propagation
;; ============================================================================

(def (prefix-directory-evolve-from-telemetry! dir dir-registry
                                              target-id:       (tid "prefix-directory-default")
                                              snapshot-path:   (snap-path (runtime-scratch-path "prefix_directory_live.json"))
                                              sync-wire-nodes: (sync-nodes '()))
  (let* ((reps       (prefix-directory-stage-reports dir))
         (hits       (prefix-directory-lookup-hits dir))
         (evicts     (prefix-directory-stale-evictions dir))
         (slabs-stg  (let lp ((xs reps) (n 0))
                       (if (null? xs) n (lp (cdr xs) (+ n (.@ (car xs) slabs_staged))))))
         (bytes-sav  (let lp ((xs reps) (n 0))
                       (if (null? xs) n (lp (cdr xs) (+ n (.@ (car xs) bytes_saved)))))))
    (let-values (((dsum dchamp _dhist)
                  (evolution-evolve-prefix-directory-policy!
                    snapshot-path: snap-path
                    lookup-hits:   hits
                    stale-evicts:  evicts
                    slabs-staged:  slabs-stg
                    bytes-saved:   bytes-sav)))
      (prefix-directory-set-policy! dir dchamp)
      (lineage-registry-record-promotion!
        dir-registry tid dchamp
        speedup-milli: (.@ dsum champion_speedup_milli)
        accept-pct:    (.@ dsum champion_accept_pct)
        parity-pct:    100
        drift-ppm:     0
        origin:        "prefix-directory-telemetry-evolve")
      ;; Propagate newly evolved Domain 11 champion over live mTLS wire sync
      (let* ((src-did  (EnsembleWireTransport-did
                         (cast EnsembleWireTransport (%prefix-directory-host dir))))
             (src-subc (%prefix-directory-local-subcluster dir))
             (prom-sum
               (let lp ((peers sync-nodes) (tot 0))
                 (if (null? peers)
                   tot
                   (let* ((peer-wn (car peers))
                          (srep    (ensemble-wire-sync-peer! peer-wn src-did src-subc)))
                     (lp (cdr peers) (+ tot (.@ srep envelopes_promoted))))))))
        (validate DirectoryEvolutionSummary
                  (.o ok:                      #t
                      directory_policy_name:   (.@ dchamp policy_name)
                      directory_speedup_milli: (.@ dsum champion_speedup_milli)
                      sealed_rejects:          (.@ dsum sealed_slot_rejects)
                      rollback_bytes:          (.@ dsum rollback_bytes)
                      wire_sync_promoted:      prom-sum
                      reason:                  "prefix-directory-evolved-and-synced"))))))
