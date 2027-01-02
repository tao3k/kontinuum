;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 Pure Gerbil-Scheme Runtime Feature for ADR-0148 (purified in ADR-0153):
;;;   Table-Driven Distributed EMMU Control-Plane Route Manifest Convergence,
;;;   Merkle Prefix-Affinity Topology Rebalance & SLA-Prioritized Multi-Tenant
;;;   Evacuation (`Runtime.emmu +manifest-converged-topology`).
;;;
;;; 100% Pure Gerbil-Scheme runtime core (ADR-0153): ZERO `csrc/ffi-*` imports,
;;; ZERO hand-written C, ZERO bit-packed `uint64_t` shims, `:std/crypto/digest`
;;; SHA-256 topology seals, ZERO hardcoded model names, ZERO hidden env-var policy.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops hex-encode str-ct-equal?)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops u8-put-u32-be!)
        :tao3k/kontinuum/runtime/emmu-kv/audit-chain-policy-reload
        (only-in :tao3k/kontinuum/runtime/residency/serving-manifest-proto
                 proto-protocol-bridge-routes-for-buckets
                 proto-protocol-bridge-classify-path
                 proto-protocol-bridge-primary-route?)
        (only-in :tao3k/kontinuum/std/contracts/host-crypto-ensemble-port-capability host-crypto-sha256))

(export
  ;; Capabilities & declarative converged control-plane route manifest
  topology-governor-caps
  emmu-has-topology-governor?
  emmu-distributed-control-routes-manifest
  emmu-distributed-control-primary-route?
  emmu-distributed-control-path-group
  ;; Pure domain structs
  AffinityScoreRecord
  AffinityScoreRecord?
  AffinityScoreRecord-peer-id
  AffinityScoreRecord-admitted?
  AffinityScoreRecord-http-status
  AffinityScoreRecord-decision
  AffinityScoreRecord-score-bps
  AffinityScoreRecord-prefix-bps
  AffinityScoreRecord-reason-code
  SlaEvacuationPlanRecord
  SlaEvacuationPlanRecord?
  SlaEvacuationPlanRecord-plan-id
  SlaEvacuationPlanRecord-tenant-domain
  SlaEvacuationPlanRecord-http-status
  SlaEvacuationPlanRecord-critical-admitted
  SlaEvacuationPlanRecord-interactive-admitted
  SlaEvacuationPlanRecord-batch-admitted
  SlaEvacuationPlanRecord-total-deferred
  SlaEvacuationPlanRecord-assignments
  SlaEvacuationPlanRecord-deferred-sessions
  TopologyRebalanceRecord
  TopologyRebalanceRecord?
  TopologyRebalanceRecord-topology-epoch
  TopologyRebalanceRecord-action
  TopologyRebalanceRecord-http-status
  TopologyRebalanceRecord-skew-bps
  TopologyRebalanceRecord-planned-migrations
  TopologyRebalanceRecord-reason-code
  TopologyGovernorCoordinator
  TopologyGovernorCoordinator?
  TopologyGovernorCoordinator-cluster-id
  ;; Coordinator API
  make-topology-governor-coordinator
  topology-governor-compute-seal
  topology-governor-verify-seal
  topology-governor-score-peer!
  topology-governor-rank-peers!
  topology-governor-plan-sla-evacuation!
  topology-governor-evaluate-rebalance!
  topology-governor-last-epoch
  topology-governor-telemetry
  topology-governor-score-affinity-pure
  topology-governor-admit-sla-evac-pure
  topology-governor-eval-rebalance-pure)

(def +etg-caps-all+ 31)
(def +etg-max-score-bps+ 10000)
(def +etg-max-peers+ 16)
(def +etg-max-batch+ 64)
(def +etg-max-cap-per-peer+ 16)
(def +etg-max-migrations+ 32)
(def +etg-seal-domain+ (string->utf8 "KONT-ETG-TOPOLOGY-SEAL-V1"))

;;; -------------------------------------------------------------------------
;;; 1. Single-Source L1 `json-proto` EMMU Distributed Control-Plane Routes
;;;    Projects ADR-0143 (5 quorum), ADR-0145 (4 reconcile), ADR-0148
;;;    (4 topology governor), and ADR-0150 (4 Bloom inventory gossip) directly
;;;    from `DistributedProtocolBridgeProfile.` (17 primary routes total, zero
;;;    duplicated Scheme route literals) with zero-allocation O(1) hash-table
;;;    lookups (`ADR-0152`, `ADR-0155`, `REQ-JPROTO-44`, `REQ-JPROTO-47`).
;;;    Each entry: (method path seal-mode group adr-tag)
;;; -------------------------------------------------------------------------
(def +emmu-distributed-control-buckets+
  '(quorum reconcile topology inventory))

(def +emmu-distributed-control-routes+
  (proto-protocol-bridge-routes-for-buckets +emmu-distributed-control-buckets+))

(def (emmu-distributed-control-routes-manifest)
  +emmu-distributed-control-routes+)

(def (emmu-distributed-control-path-group path)
  (let ((b (proto-protocol-bridge-classify-path path)))
    (and b (memq b +emmu-distributed-control-buckets+) b)))

(def (emmu-distributed-control-primary-route? method path)
  (and (emmu-distributed-control-path-group path)
       (proto-protocol-bridge-primary-route? method path)))

;;; -------------------------------------------------------------------------
;;; 2. Capabilities & Pure Gerbil-Scheme Deterministic Contracts (ADR-0153)
;;; -------------------------------------------------------------------------
(def (topology-governor-caps)
  +etg-caps-all+)

(def (emmu-has-topology-governor?)
  (= (topology-governor-caps) +etg-caps-all+))

(def (topology-governor-score-affinity-pure
       td shared-pfx total-pfx free-kv min-kv active-s max-s
       healthy? draining? circuit-open? aff-w head-w)
  (cond
   ((<= td 0)
    (values #f 403 'rejected 0 0 1))
   ((or (< shared-pfx 0) (<= total-pfx 0) (> shared-pfx total-pfx)
        (< free-kv 0) (<= min-kv 0) (< active-s 0) (<= max-s 0) (> active-s max-s)
        (< aff-w 0) (< head-w 0)
        (> aff-w +etg-max-score-bps+) (> head-w +etg-max-score-bps+)
        (not (= (+ aff-w head-w) +etg-max-score-bps+)))
    (values #f 400 'rejected 0 0 2))
   ((or (not healthy?) draining? circuit-open?
        (< free-kv min-kv) (>= active-s max-s))
    (values #f 503 'unavailable 0 0 3))
   (else
    (let* ((p-bps (quotient (* shared-pfx +etg-max-score-bps+) total-pfx))
           (free-slots (- max-s active-s))
           (h-bps (quotient (* free-slots +etg-max-score-bps+) max-s))
           (score (quotient (+ (* p-bps aff-w) (* h-bps head-w)) +etg-max-score-bps+)))
      (values #t 200 'eligible score p-bps 0)))))

(def (topology-governor-admit-sla-evac-pure
       td crit-req inter-req batch-req healthy-peers total-peers cap-per-peer reserved-crit)
  (let ((total-req (+ crit-req inter-req batch-req)))
    (cond
     ((<= td 0)
      (values #f 403 0 0 0 0 1))
     ((or (< crit-req 0) (< inter-req 0) (< batch-req 0) (< healthy-peers 0) (< reserved-crit 0)
          (<= total-req 0) (> total-req +etg-max-batch+)
          (<= total-peers 0) (> total-peers +etg-max-peers+)
          (> healthy-peers total-peers)
          (<= cap-per-peer 0) (> cap-per-peer +etg-max-cap-per-peer+))
      (values #f 400 0 0 0 0 2))
     ((= healthy-peers 0)
      (values #f 503 0 0 0 total-req 4))
     (else
      (let* ((total-cap (* healthy-peers cap-per-peer))
             (eff-res   (min reserved-crit total-cap))
             (crit-adm  (min crit-req total-cap))
             (crit-flr  (max crit-adm eff-res))
             (non-crit  (if (> total-cap crit-flr) (- total-cap crit-flr) 0))
             (inter-adm (min inter-req non-crit))
             (batch-adm (min batch-req (- non-crit inter-adm)))
             (deferred  (- total-req (+ crit-adm inter-adm batch-adm))))
        (values #t 200 crit-adm inter-adm batch-adm deferred 0))))))

(def (topology-governor-eval-rebalance-pure
       td topo-ep last-ep max-l min-l skew-thresh
       now-ms last-ms cooldown-ms max-mig elig seal-ok?)
  (cond
   ((<= td 0)
    (values #f 403 'reject 0 0 1))
   ((not seal-ok?)
    (values #f 422 'reject 0 0 5))
   ((<= topo-ep last-ep)
    (values #f 409 'reject 0 0 6))
   ((or (< max-l 0) (< min-l 0) (> max-l +etg-max-score-bps+) (> min-l +etg-max-score-bps+)
        (> min-l max-l)
        (<= skew-thresh 0) (> skew-thresh +etg-max-score-bps+)
        (<= max-mig 0) (> max-mig +etg-max-migrations+)
        (< elig 0) (< now-ms 0) (< last-ms 0) (< cooldown-ms 0)
        (< now-ms last-ms))
    (values #f 400 'reject 0 0 2))
   (else
    (let ((skew (- max-l min-l))
          (elapsed (- now-ms last-ms)))
      (cond
       ((< skew skew-thresh)
        (values #t 200 'noop skew 0 7))
       ((< elapsed cooldown-ms)
        (values #t 200 'cooldown skew 0 8))
       (else
        (values #t 200 'rebalance skew (min elig max-mig) 0)))))))

(def (%clamp-u32 v)
  (if (and (exact-integer? v) (>= v 0) (<= v 4294967295)) v 0))

(def (%clamp-u64 v)
  (if (and (exact-integer? v) (>= v 0)) v 0))

(def (%alist-ref al key default)
  (let ((p (assoc key al)))
    (if p (cdr p) default)))

(def (%with-mtx mtx thunk)
  (with-completion-fifo-gate mtx
    (thunk)))

(def (%dedup-peer-alists peer-alists)
  (let ((by-id (make-hash-table))
        (order '()))
    (for-each
      (lambda (p)
        (let* ((pid (%alist-ref p 'peer-id "unknown"))
               (prev (hash-get by-id pid)))
          (if (not prev)
            (begin
              (hash-put! by-id pid p)
              (set! order (cons pid order)))
            (hash-put! by-id pid
              `((peer-id . ,pid)
                (shared-prefix-blocks . ,(min (%alist-ref prev 'shared-prefix-blocks 0)
                                              (%alist-ref p 'shared-prefix-blocks 0)))
                (total-prefix-blocks . ,(max (%alist-ref prev 'total-prefix-blocks 1)
                                             (%alist-ref p 'total-prefix-blocks 1)))
                (free-kv-blocks . ,(min (%alist-ref prev 'free-kv-blocks 0)
                                        (%alist-ref p 'free-kv-blocks 0)))
                (min-required-kv-blocks . ,(max (%alist-ref prev 'min-required-kv-blocks 1)
                                                (%alist-ref p 'min-required-kv-blocks 1)))
                (active-sessions . ,(max (%alist-ref prev 'active-sessions 0)
                                         (%alist-ref p 'active-sessions 0)))
                (max-sessions . ,(min (%alist-ref prev 'max-sessions 1)
                                      (%alist-ref p 'max-sessions 1)))
                (healthy . ,(and (%alist-ref prev 'healthy #t)
                                 (%alist-ref p 'healthy #t)))
                (draining . ,(or (%alist-ref prev 'draining #f)
                                 (%alist-ref p 'draining #f)))
                (circuit-open . ,(or (%alist-ref prev 'circuit-open #f)
                                     (%alist-ref p 'circuit-open #f))))))))
      peer-alists)
    (map (lambda (pid) (hash-get by-id pid)) (reverse order))))

(def (%maybe-audit! coord tenant-domain event-kind http-status detail)
  (let ((ac (TopologyGovernorCoordinator-audit-ctrl coord)))
    (when (and ac (> tenant-domain 0))
      (append-emmu-audit-entry! ac tenant-domain event-kind http-status detail))))

;;; -------------------------------------------------------------------------
;;; 3. Pure Domain Structs
;;; -------------------------------------------------------------------------
(defstruct AffinityScoreRecord
  (peer-id admitted? http-status decision score-bps prefix-bps reason-code)
  transparent: #t)

(defstruct SlaEvacuationPlanRecord
  (plan-id tenant-domain http-status critical-admitted interactive-admitted
   batch-admitted total-deferred assignments deferred-sessions)
  transparent: #t)

(defstruct TopologyRebalanceRecord
  (topology-epoch action http-status skew-bps planned-migrations reason-code)
  transparent: #t)

(defstruct TopologyGovernorCoordinator
  (cluster-id
   mtx
   audit-ctrl
   last-applied-epoch-box
   last-rebalance-ms-box
   affinity-scores-box
   sla-plans-box
   rebalance-evals-box
   rebalance-triggers-box
   rebalance-rejects-box
   sla-admitted-total-box
   sla-deferred-total-box)
  transparent: #t)

(def (make-topology-governor-coordinator cluster-id audit-ctrl: (audit-ctrl #f))
  (make-TopologyGovernorCoordinator
    cluster-id
    (make-completion-fifo-gate 'emmu-topology-governor)
    audit-ctrl
    (make-atomic-fxbox 0)
    (make-atomic-box 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)))

(def (topology-governor-last-epoch coord)
  (%with-mtx (TopologyGovernorCoordinator-mtx coord)
    (lambda () (atomic-fxbox-ref (TopologyGovernorCoordinator-last-applied-epoch-box coord) (memory-order acquire)))))

;;; -------------------------------------------------------------------------
;;; 4. FIPS 180-4 SHA-256 Topology Seal (Pure Scheme `:std/crypto/digest`)
;;; -------------------------------------------------------------------------
(def (%etg-put-be32! buf off v) (u8-put-u32-be! buf off v))
(def (%etg-ct-hex64-ci=? a b)   (str-ct-equal? a b 64 #t))

(def (topology-governor-compute-seal tenant-domain topology-epoch max-load-bps
                                     min-load-bps eligible-sessions cluster-id)
  (let* ((cid-u8 (string->utf8 (if (string? cluster-id) cluster-id "")))
         (hdr (make-u8vector 24 0)))
    (%etg-put-be32! hdr 0  (%clamp-u32 tenant-domain))
    (%etg-put-be32! hdr 4  (%clamp-u32 topology-epoch))
    (%etg-put-be32! hdr 8  (%clamp-u32 max-load-bps))
    (%etg-put-be32! hdr 12 (%clamp-u32 min-load-bps))
    (%etg-put-be32! hdr 16 (%clamp-u32 eligible-sessions))
    (%etg-put-be32! hdr 20 (u8vector-length cid-u8))
    (hex-encode (host-crypto-sha256 (u8vector-append +etg-seal-domain+ hdr cid-u8)))))

(def (topology-governor-verify-seal tenant-domain topology-epoch max-load-bps
                                    min-load-bps eligible-sessions cluster-id claimed-hex)
  (and (string? claimed-hex)
       (= (string-length claimed-hex) 64)
       (%etg-ct-hex64-ci=?
         (topology-governor-compute-seal
           tenant-domain topology-epoch max-load-bps min-load-bps
           eligible-sessions cluster-id)
         claimed-hex)))

;;; -------------------------------------------------------------------------
;;; 5. Op 1: Merkle Prefix-Affinity Peer Scoring & Ranking
;;; -------------------------------------------------------------------------
(def (topology-governor-score-peer! coord peer-id tenant-domain
                                    shared-prefix-blocks total-prefix-blocks
                                    free-kv-blocks min-required-kv-blocks
                                    active-sessions max-sessions
                                    peer-healthy? peer-draining? circuit-open?
                                    affinity-weight-bps: (affinity-weight-bps 6000)
                                    headroom-weight-bps: (headroom-weight-bps 4000))
  (let-values (((admitted? http-status decision score-bps prefix-bps reason-code)
                (topology-governor-score-affinity-pure
                  (%clamp-u32 tenant-domain)
                  (%clamp-u32 shared-prefix-blocks)
                  (%clamp-u32 total-prefix-blocks)
                  (%clamp-u32 free-kv-blocks)
                  (%clamp-u32 min-required-kv-blocks)
                  (%clamp-u32 active-sessions)
                  (%clamp-u32 max-sessions)
                  peer-healthy? peer-draining? circuit-open?
                  (%clamp-u32 affinity-weight-bps)
                  (%clamp-u32 headroom-weight-bps))))
    (let ((rec (make-AffinityScoreRecord
                 peer-id admitted? http-status decision score-bps prefix-bps reason-code)))
      (%with-mtx (TopologyGovernorCoordinator-mtx coord)
        (lambda ()
          (atomic-fxbox-fetch-add! (TopologyGovernorCoordinator-affinity-scores-box coord) 1 (memory-order relaxed))))
      rec)))

(def (%insert-ranked rec sorted)
  (cond
   ((null? sorted) (list rec))
   ((and (AffinityScoreRecord-admitted? rec)
         (not (AffinityScoreRecord-admitted? (car sorted))))
    (cons rec sorted))
   ((and (not (AffinityScoreRecord-admitted? rec))
         (AffinityScoreRecord-admitted? (car sorted)))
    (cons (car sorted) (%insert-ranked rec (cdr sorted))))
   ((> (AffinityScoreRecord-score-bps rec)
       (AffinityScoreRecord-score-bps (car sorted)))
    (cons rec sorted))
   ((and (= (AffinityScoreRecord-score-bps rec)
            (AffinityScoreRecord-score-bps (car sorted)))
         (> (AffinityScoreRecord-prefix-bps rec)
            (AffinityScoreRecord-prefix-bps (car sorted))))
    (cons rec sorted))
   ((and (= (AffinityScoreRecord-score-bps rec)
            (AffinityScoreRecord-score-bps (car sorted)))
         (= (AffinityScoreRecord-prefix-bps rec)
            (AffinityScoreRecord-prefix-bps (car sorted)))
         (string<? (AffinityScoreRecord-peer-id rec)
                   (AffinityScoreRecord-peer-id (car sorted))))
    (cons rec sorted))
   (else (cons (car sorted) (%insert-ranked rec (cdr sorted))))))

(def (topology-governor-rank-peers! coord tenant-domain peer-alists
                                    affinity-weight-bps: (affinity-weight-bps 6000)
                                    headroom-weight-bps: (headroom-weight-bps 4000))
  (let lp ((xs peer-alists) (acc '()))
    (if (null? xs)
      acc
      (let* ((p (car xs))
             (rec (topology-governor-score-peer!
                    coord
                    (%alist-ref p 'peer-id "unknown")
                    tenant-domain
                    (%alist-ref p 'shared-prefix-blocks 0)
                    (%alist-ref p 'total-prefix-blocks 1)
                    (%alist-ref p 'free-kv-blocks 0)
                    (%alist-ref p 'min-required-kv-blocks 1)
                    (%alist-ref p 'active-sessions 0)
                    (%alist-ref p 'max-sessions 1)
                    (%alist-ref p 'healthy #t)
                    (%alist-ref p 'draining #f)
                    (%alist-ref p 'circuit-open #f)
                    affinity-weight-bps: affinity-weight-bps
                    headroom-weight-bps: headroom-weight-bps)))
        (lp (cdr xs) (%insert-ranked rec acc))))))

;;; -------------------------------------------------------------------------
;;; 6. Op 2: Strict 3-Tier SLA-Prioritized Evacuation with Merkle Affinity
;;; -------------------------------------------------------------------------
(def (%tier-rank tier)
  (cond
   ((or (eq? tier 'critical) (equal? tier "critical") (equal? tier 2)) 2)
   ((or (eq? tier 'interactive) (equal? tier "interactive") (equal? tier 1)) 1)
   (else 0)))

(def (%tier-symbol r)
  (cond
   ((= r 2) 'critical)
   ((= r 1) 'interactive)
   (else 'batch)))

(def (%take-first n xs)
  (let lp ((k n) (rest xs) (acc '()))
    (if (or (<= k 0) (null? rest))
      (values (reverse acc) rest)
      (lp (- k 1) (cdr rest) (cons (car rest) acc)))))

(def (%assign-affinity-targets sessions ranked-peers cap-per-peer)
  (let ((cap-tbl (make-hash-table)))
    (for-each
      (lambda (r)
        (when (AffinityScoreRecord-admitted? r)
          (hash-put! cap-tbl (AffinityScoreRecord-peer-id r) cap-per-peer)))
      ranked-peers)
    (let ((eligible (let lp ((xs ranked-peers) (acc '()))
                      (if (null? xs)
                        (reverse acc)
                        (lp (cdr xs)
                            (if (AffinityScoreRecord-admitted? (car xs))
                              (cons (car xs) acc)
                              acc))))))
      (let lp ((ss sessions) (assigned '()) (leftover '()))
        (if (null? ss)
          (values (reverse assigned) (reverse leftover))
          (let* ((sess (car ss))
                 (best (let pick ((ps eligible))
                         (cond
                          ((null? ps) #f)
                          ((> (or (hash-get cap-tbl (AffinityScoreRecord-peer-id (car ps))) 0) 0)
                           (car ps))
                          (else (pick (cdr ps)))))))
            (if (not best)
              (lp (cdr ss) assigned (cons sess leftover))
              (let* ((pid (AffinityScoreRecord-peer-id best))
                     (rem (or (hash-get cap-tbl pid) 0)))
                (hash-put! cap-tbl pid (- rem 1))
                (lp (cdr ss)
                    (cons `((session-id . ,(%alist-ref sess 'session-id ""))
                            (sla-tier . ,(%tier-symbol (%tier-rank (%alist-ref sess 'sla-tier 'batch))))
                            (target-peer-id . ,pid)
                            (affinity-score-bps . ,(AffinityScoreRecord-score-bps best))
                            (prefix-bps . ,(AffinityScoreRecord-prefix-bps best)))
                          assigned)
                    leftover)))))))))

(def (topology-governor-plan-sla-evacuation! coord plan-id tenant-domain
                                             session-alists peer-alists
                                             capacity-per-peer: (capacity-per-peer 4)
                                             reserved-critical-slots: (reserved-critical-slots 0)
                                             affinity-weight-bps: (affinity-weight-bps 6000)
                                             headroom-weight-bps: (headroom-weight-bps 4000))
  (let* ((dedup-peers (%dedup-peer-alists peer-alists))
         (ranked (topology-governor-rank-peers!
                   coord tenant-domain dedup-peers
                   affinity-weight-bps: affinity-weight-bps
                   headroom-weight-bps: headroom-weight-bps))
         (total-peers (length dedup-peers))
         (healthy-peers
           (let lp ((xs ranked) (n 0))
             (if (null? xs) n
                 (lp (cdr xs) (if (AffinityScoreRecord-admitted? (car xs)) (+ n 1) n)))))
         (crit-ss '())
         (inter-ss '())
         (batch-ss '()))
    (for-each
      (lambda (s)
        (let ((r (%tier-rank (%alist-ref s 'sla-tier 'batch))))
          (cond
           ((= r 2) (set! crit-ss (cons s crit-ss)))
           ((= r 1) (set! inter-ss (cons s inter-ss)))
           (else    (set! batch-ss (cons s batch-ss))))))
      session-alists)
    (set! crit-ss (reverse crit-ss))
    (set! inter-ss (reverse inter-ss))
    (set! batch-ss (reverse batch-ss))
    (let-values (((admitted? http-status crit-adm inter-adm batch-adm deferred-n reason-code)
                  (topology-governor-admit-sla-evac-pure
                    (%clamp-u32 tenant-domain)
                    (length crit-ss)
                    (length inter-ss)
                    (length batch-ss)
                    healthy-peers
                    total-peers
                    (%clamp-u32 capacity-per-peer)
                    (%clamp-u32 reserved-critical-slots))))
      (if (not admitted?)
        (let ((def-ids (map (lambda (s) (%alist-ref s 'session-id "")) session-alists)))
          (%with-mtx (TopologyGovernorCoordinator-mtx coord)
            (lambda ()
              (atomic-fxbox-fetch-add! (TopologyGovernorCoordinator-sla-plans-box coord) 1 (memory-order relaxed))
              (atomic-fxbox-fetch-add! (TopologyGovernorCoordinator-sla-deferred-total-box coord) deferred-n (memory-order relaxed))))
          (%maybe-audit! coord (%clamp-u32 tenant-domain) 'quota-reject http-status
                         (string-append "etg-sla-evac-rejected:" plan-id))
          (values #f http-status
                  (make-SlaEvacuationPlanRecord
                    plan-id tenant-domain http-status 0 0 0 deferred-n '() def-ids)
                  reason-code))
        (let-values (((c-take c-def) (%take-first crit-adm crit-ss))
                     ((i-take i-def) (%take-first inter-adm inter-ss))
                     ((b-take b-def) (%take-first batch-adm batch-ss)))
          (let ((ordered-admitted (append c-take i-take b-take))
                (ordered-deferred (append c-def i-def b-def)))
            (let-values (((assignments extra-def)
                          (%assign-affinity-targets ordered-admitted ranked capacity-per-peer)))
              (let* ((all-def (append ordered-deferred extra-def))
                     (def-ids (map (lambda (s) (%alist-ref s 'session-id "")) all-def))
                     (total-adm (length assignments)))
                (%with-mtx (TopologyGovernorCoordinator-mtx coord)
                  (lambda ()
                    (atomic-fxbox-fetch-add! (TopologyGovernorCoordinator-sla-plans-box coord) 1 (memory-order relaxed))
                    (atomic-fxbox-fetch-add! (TopologyGovernorCoordinator-sla-admitted-total-box coord) total-adm (memory-order relaxed))
                    (atomic-fxbox-fetch-add! (TopologyGovernorCoordinator-sla-deferred-total-box coord) deferred-n (memory-order relaxed))))
                (%maybe-audit! coord (%clamp-u32 tenant-domain) 'drain-seal http-status
                               (string-append "etg-sla-evac-planned:" plan-id))
                (values #t http-status
                        (make-SlaEvacuationPlanRecord
                          plan-id tenant-domain http-status crit-adm inter-adm batch-adm
                          deferred-n assignments def-ids)
                        reason-code)))))))))

;;; -------------------------------------------------------------------------
;;; 7. Op 3: Hysteresis-Guarded Topology Rebalance with SHA-256 Seal & Epoch
;;; -------------------------------------------------------------------------
(def (topology-governor-evaluate-rebalance! coord tenant-domain topology-epoch
                                            max-peer-load-bps min-peer-load-bps
                                            skew-threshold-bps now-ms cooldown-ms
                                            max-migrations-per-wave eligible-sessions
                                            claimed-seal-hex)
  (let* ((cid (TopologyGovernorCoordinator-cluster-id coord))
         (seal-ok? (topology-governor-verify-seal
                     tenant-domain topology-epoch max-peer-load-bps min-peer-load-bps
                     eligible-sessions cid claimed-seal-hex)))
    (let-values (((admitted? http-status rec action)
                  (%with-mtx (TopologyGovernorCoordinator-mtx coord)
                    (lambda ()
                      (let* ((last-epoch (atomic-fxbox-ref (TopologyGovernorCoordinator-last-applied-epoch-box coord) (memory-order acquire)))
                             (last-ms    (atomic-box-ref (TopologyGovernorCoordinator-last-rebalance-ms-box coord) (memory-order acquire))))
                        (let-values (((admitted? http-status action skew-bps planned reason-code)
                                      (topology-governor-eval-rebalance-pure
                                        (%clamp-u32 tenant-domain)
                                        (%clamp-u32 topology-epoch)
                                        (%clamp-u32 last-epoch)
                                        (%clamp-u32 max-peer-load-bps)
                                        (%clamp-u32 min-peer-load-bps)
                                        (%clamp-u32 skew-threshold-bps)
                                        (%clamp-u64 now-ms)
                                        (%clamp-u64 last-ms)
                                        (%clamp-u64 cooldown-ms)
                                        (%clamp-u32 max-migrations-per-wave)
                                        (%clamp-u32 eligible-sessions)
                                        seal-ok?)))
                          (let ((rec (make-TopologyRebalanceRecord
                                       topology-epoch action http-status skew-bps planned reason-code)))
                            (atomic-fxbox-fetch-add! (TopologyGovernorCoordinator-rebalance-evals-box coord) 1 (memory-order relaxed))
                            (if admitted?
                              (begin
                                (atomic-fxbox-set! (TopologyGovernorCoordinator-last-applied-epoch-box coord)
                                                   (%clamp-u32 topology-epoch) (memory-order release))
                                (when (eq? action 'rebalance)
                                  (atomic-box-set! (TopologyGovernorCoordinator-last-rebalance-ms-box coord)
                                                   (%clamp-u64 now-ms) (memory-order release))
                                  (atomic-fxbox-fetch-add! (TopologyGovernorCoordinator-rebalance-triggers-box coord) 1 (memory-order relaxed))))
                              (atomic-fxbox-fetch-add! (TopologyGovernorCoordinator-rebalance-rejects-box coord) 1 (memory-order relaxed)))
                            (values admitted? http-status rec action))))))))
      (when admitted?
        (%maybe-audit! coord (%clamp-u32 tenant-domain) 'operator-note
                       http-status (string-append "etg-topology-rebalance:" (symbol->string action))))
      (values admitted? http-status rec))))

;;; -------------------------------------------------------------------------
;;; 8. Telemetry
;;; -------------------------------------------------------------------------
(def (topology-governor-telemetry coord)
  (%with-mtx (TopologyGovernorCoordinator-mtx coord)
    (lambda ()
      `((cluster-id . ,(TopologyGovernorCoordinator-cluster-id coord))
        (capabilities-mask . ,(topology-governor-caps))
        (converged-control-route-count . ,(length +emmu-distributed-control-routes+))
        (last-applied-epoch . ,(atomic-fxbox-ref (TopologyGovernorCoordinator-last-applied-epoch-box coord) (memory-order acquire)))
        (last-rebalance-ms . ,(atomic-box-ref (TopologyGovernorCoordinator-last-rebalance-ms-box coord) (memory-order acquire)))
        (affinity-scores . ,(atomic-fxbox-ref (TopologyGovernorCoordinator-affinity-scores-box coord) (memory-order acquire)))
        (sla-plans . ,(atomic-fxbox-ref (TopologyGovernorCoordinator-sla-plans-box coord) (memory-order acquire)))
        (sla-admitted-total . ,(atomic-fxbox-ref (TopologyGovernorCoordinator-sla-admitted-total-box coord) (memory-order acquire)))
        (sla-deferred-total . ,(atomic-fxbox-ref (TopologyGovernorCoordinator-sla-deferred-total-box coord) (memory-order acquire)))
        (rebalance-evals . ,(atomic-fxbox-ref (TopologyGovernorCoordinator-rebalance-evals-box coord) (memory-order acquire)))
        (rebalance-triggers . ,(atomic-fxbox-ref (TopologyGovernorCoordinator-rebalance-triggers-box coord) (memory-order acquire)))
        (rebalance-rejects . ,(atomic-fxbox-ref (TopologyGovernorCoordinator-rebalance-rejects-box coord) (memory-order acquire)))))))
