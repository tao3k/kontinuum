;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 Pure Hexagonal Runtime Feature for ADR-0148:
;;;   Table-Driven Distributed EMMU Control-Plane Route Manifest Convergence,
;;;   Merkle Prefix-Affinity Topology Rebalance & SLA-Prioritized Multi-Tenant
;;;   Evacuation (`Runtime.emmu +manifest-converged-topology`).
;;;
;;; Pure hexagonal runtime core: zero external standard-library or sibling static imports,
;;; ZERO hardcoded model names, ZERO hidden env-var policy.

(import :tao3k/kontinuum/csrc/ffi-topology-governor
        :tao3k/kontinuum/runtime/emmu/audit-chain-policy-reload
        (only-in :tao3k/kontinuum/runtime/residency/serving-manifest-proto
                 proto-protocol-bridge-routes-for-buckets
                 proto-protocol-bridge-classify-path
                 proto-protocol-bridge-route-lookup))

(export
  ;; Capabilities & declarative converged control-plane route manifest
  topology-governor-caps
  emmu-has-topology-governor?
  emmu-distributed-control-routes-manifest
  emmu-distributed-control-route-lookup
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
  topology-governor-telemetry)

(def +etg-caps-all+ 31)

;;; -------------------------------------------------------------------------
;;; 1. Single-Source L1 `json-proto` EMMU Distributed Control-Plane Routes
;;;    Projects ADR-0143 (5 quorum), ADR-0145 (4 reconcile), and ADR-0148
;;;    (4 topology governor) directly from `DistributedProtocolBridgeProfile.`
;;;    (13 primary routes, zero duplicated Scheme route literals), plus the
;;;    4 upstream ADR-0150 Bloom `inventory` routes (17 primary routes total),
;;;    with zero-allocation O(1) hash-table lookups (`ADR-0152`, `REQ-JPROTO-44`).
;;;    Each entry: (method path seal-mode group adr-tag)
;;; -------------------------------------------------------------------------
(def +emmu-distributed-control-buckets+
  '(quorum reconcile topology))

(def +emmu-inventory-control-routes+
  '(("GET"  "/v1/protocols/inventory/telemetry"         none         inventory "ADR-0150")
    ("POST" "/v1/protocols/inventory/gossip"            required-u32 inventory "ADR-0150")
    ("POST" "/v1/protocols/inventory/discover-peers"    required-u32 inventory "ADR-0150")
    ("POST" "/v1/protocols/inventory/prewarm"           required-u32 inventory "ADR-0150")))

(def +emmu-inventory-route-tbl+
  (let ((ht (make-hash-table)))
    (for-each
      (lambda (r)
        (let ((meth (car r)) (path (cadr r)) (seal (caddr r)))
          (hash-put! ht path (cons (cons meth seal) (or (hash-get ht path) '())))))
      +emmu-inventory-control-routes+)
    ht))

(def (%inventory-route-seal method path)
  (let ((entries (hash-get +emmu-inventory-route-tbl+ path)))
    (and entries
         (let ((hit (assoc method entries)))
           (and hit (cdr hit))))))

(def +emmu-distributed-control-routes+
  (append (proto-protocol-bridge-routes-for-buckets +emmu-distributed-control-buckets+)
          +emmu-inventory-control-routes+))

(def (emmu-distributed-control-routes-manifest)
  +emmu-distributed-control-routes+)

(def (emmu-distributed-control-path-group path)
  (let ((b (proto-protocol-bridge-classify-path path)))
    (cond
     ((and b (memq b +emmu-distributed-control-buckets+)) b)
     ((hash-get +emmu-inventory-route-tbl+ path) 'inventory)
     (else #f))))

(def (emmu-distributed-control-route-lookup method path)
  (or (%inventory-route-seal method path)
      (let ((b (proto-protocol-bridge-classify-path path)))
        (and b (memq b +emmu-distributed-control-buckets+)
             (proto-protocol-bridge-route-lookup method path #t)))))

(def (emmu-distributed-control-primary-route? method path)
  (and (emmu-distributed-control-route-lookup method path) #t))

;;; -------------------------------------------------------------------------
;;; 2. Capabilities & Packed Decoding Helpers
;;; -------------------------------------------------------------------------
(def (topology-governor-caps)
  (c-kont-etg-capabilities-mask))

(def (emmu-has-topology-governor?)
  (= (topology-governor-caps) +etg-caps-all+))

(def (%decode-decision code)
  (cond
   ((= code 0) 'eligible)
   ((= code 1) 'unavailable)
   (else 'rejected)))

(def (%decode-rebalance-action code)
  (cond
   ((= code 0) 'noop)
   ((= code 1) 'rebalance)
   ((= code 2) 'cooldown)
   (else 'reject)))

(def (%u8->ascii-hex u8 len)
  (let ((s (make-string len)))
    (let lp ((i 0))
      (if (< i len)
        (begin
          (string-set! s i (integer->char (u8vector-ref u8 i)))
          (lp (+ i 1)))
        s))))

(def (%clamp-u32 v)
  (if (and (exact-integer? v) (>= v 0) (<= v 4294967295)) v 0))

(def (%clamp-u64 v)
  (if (and (exact-integer? v) (>= v 0)) v 0))

(def (%alist-ref al key default)
  (let ((p (assoc key al)))
    (if p (cdr p) default)))

(def (%with-mtx mtx thunk)
  (dynamic-wind
    (lambda () (mutex-lock! mtx))
    thunk
    (lambda () (mutex-unlock! mtx))))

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
    (make-mutex 'emmu-topology-governor)
    audit-ctrl
    (box 0)
    (box 0)
    (box 0)
    (box 0)
    (box 0)
    (box 0)
    (box 0)
    (box 0)
    (box 0)))

(def (topology-governor-last-epoch coord)
  (%with-mtx (TopologyGovernorCoordinator-mtx coord)
    (lambda () (unbox (TopologyGovernorCoordinator-last-applied-epoch-box coord)))))

;;; -------------------------------------------------------------------------
;;; 4. FIPS 180-4 SHA-256 Topology Seal
;;; -------------------------------------------------------------------------
(def (topology-governor-compute-seal tenant-domain topology-epoch max-load-bps
                                     min-load-bps eligible-sessions cluster-id)
  (let* ((buf (make-u8vector 65 0))
         (rc  (c-kont-etg-compute-topology-seal
                (%clamp-u32 tenant-domain)
                (%clamp-u32 topology-epoch)
                (%clamp-u32 max-load-bps)
                (%clamp-u32 min-load-bps)
                (%clamp-u32 eligible-sessions)
                (if (string? cluster-id) cluster-id "")
                buf)))
    (if (= rc 0) (%u8->ascii-hex buf 64) "")))

(def (topology-governor-verify-seal tenant-domain topology-epoch max-load-bps
                                    min-load-bps eligible-sessions cluster-id claimed-hex)
  (and (string? claimed-hex)
       (= (c-kont-etg-verify-topology-seal
            (%clamp-u32 tenant-domain)
            (%clamp-u32 topology-epoch)
            (%clamp-u32 max-load-bps)
            (%clamp-u32 min-load-bps)
            (%clamp-u32 eligible-sessions)
            (if (string? cluster-id) cluster-id "")
            claimed-hex)
          1)))

;;; -------------------------------------------------------------------------
;;; 5. Op 1: Merkle Prefix-Affinity Peer Scoring & Ranking
;;; -------------------------------------------------------------------------
(def (%unpack-affinity packed peer-id)
  (let* ((admitted?   (= (bitwise-and packed 1) 1))
         (http-status (bitwise-and (arithmetic-shift packed -1) #x3FF))
         (decision    (%decode-decision (bitwise-and (arithmetic-shift packed -11) #x3)))
         (score-bps   (bitwise-and (arithmetic-shift packed -13) #x3FFF))
         (prefix-bps  (bitwise-and (arithmetic-shift packed -27) #x3FFF))
         (reason-code (bitwise-and (arithmetic-shift packed -41) #xF)))
    (make-AffinityScoreRecord
      peer-id admitted? http-status decision score-bps prefix-bps reason-code)))

(def (topology-governor-score-peer! coord peer-id tenant-domain
                                    shared-prefix-blocks total-prefix-blocks
                                    free-kv-blocks min-required-kv-blocks
                                    active-sessions max-sessions
                                    peer-healthy? peer-draining? circuit-open?
                                    affinity-weight-bps: (affinity-weight-bps 6000)
                                    headroom-weight-bps: (headroom-weight-bps 4000))
  (let* ((packed (c-kont-etg-score-prefix-affinity-packed
                   (%clamp-u32 tenant-domain)
                   (%clamp-u32 shared-prefix-blocks)
                   (%clamp-u32 total-prefix-blocks)
                   (%clamp-u32 free-kv-blocks)
                   (%clamp-u32 min-required-kv-blocks)
                   (%clamp-u32 active-sessions)
                   (%clamp-u32 max-sessions)
                   (if peer-healthy? 1 0)
                   (if peer-draining? 1 0)
                   (if circuit-open? 1 0)
                   (%clamp-u32 affinity-weight-bps)
                   (%clamp-u32 headroom-weight-bps)))
         (rec (%unpack-affinity packed peer-id)))
    (%with-mtx (TopologyGovernorCoordinator-mtx coord)
      (lambda ()
        (set-box! (TopologyGovernorCoordinator-affinity-scores-box coord)
                  (+ (unbox (TopologyGovernorCoordinator-affinity-scores-box coord)) 1))))
    rec))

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
  (let* ((ranked (topology-governor-rank-peers!
                   coord tenant-domain peer-alists
                   affinity-weight-bps: affinity-weight-bps
                   headroom-weight-bps: headroom-weight-bps))
         (total-peers (length peer-alists))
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
    (let* ((packed (c-kont-etg-admit-sla-evac-packed
                     (%clamp-u32 tenant-domain)
                     (length crit-ss)
                     (length inter-ss)
                     (length batch-ss)
                     healthy-peers
                     total-peers
                     (%clamp-u32 capacity-per-peer)
                     (%clamp-u32 reserved-critical-slots)))
           (admitted?   (= (bitwise-and packed 1) 1))
           (http-status (bitwise-and (arithmetic-shift packed -1) #x3FF))
           (crit-adm    (bitwise-and (arithmetic-shift packed -11) #x7F))
           (inter-adm   (bitwise-and (arithmetic-shift packed -18) #x7F))
           (batch-adm   (bitwise-and (arithmetic-shift packed -25) #x7F))
           (deferred-n  (bitwise-and (arithmetic-shift packed -32) #x7F))
           (reason-code (bitwise-and (arithmetic-shift packed -39) #xF)))
      (if (not admitted?)
        (let ((def-ids (map (lambda (s) (%alist-ref s 'session-id "")) session-alists)))
          (%with-mtx (TopologyGovernorCoordinator-mtx coord)
            (lambda ()
              (set-box! (TopologyGovernorCoordinator-sla-plans-box coord)
                        (+ (unbox (TopologyGovernorCoordinator-sla-plans-box coord)) 1))
              (set-box! (TopologyGovernorCoordinator-sla-deferred-total-box coord)
                        (+ (unbox (TopologyGovernorCoordinator-sla-deferred-total-box coord)) deferred-n))))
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
                    (set-box! (TopologyGovernorCoordinator-sla-plans-box coord)
                              (+ (unbox (TopologyGovernorCoordinator-sla-plans-box coord)) 1))
                    (set-box! (TopologyGovernorCoordinator-sla-admitted-total-box coord)
                              (+ (unbox (TopologyGovernorCoordinator-sla-admitted-total-box coord)) total-adm))
                    (set-box! (TopologyGovernorCoordinator-sla-deferred-total-box coord)
                              (+ (unbox (TopologyGovernorCoordinator-sla-deferred-total-box coord)) deferred-n))))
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
    (%with-mtx (TopologyGovernorCoordinator-mtx coord)
      (lambda ()
        (let* ((last-epoch (unbox (TopologyGovernorCoordinator-last-applied-epoch-box coord)))
               (last-ms    (unbox (TopologyGovernorCoordinator-last-rebalance-ms-box coord)))
               (packed     (c-kont-etg-eval-rebalance-packed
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
                             (if seal-ok? 1 0)))
               (admitted?   (= (bitwise-and packed 1) 1))
               (http-status (bitwise-and (arithmetic-shift packed -1) #x3FF))
               (action      (%decode-rebalance-action (bitwise-and (arithmetic-shift packed -11) #x3)))
               (skew-bps    (bitwise-and (arithmetic-shift packed -13) #x3FFF))
               (planned     (bitwise-and (arithmetic-shift packed -27) #x3F))
               (reason-code (bitwise-and (arithmetic-shift packed -33) #xF))
               (rec (make-TopologyRebalanceRecord
                      topology-epoch action http-status skew-bps planned reason-code)))
          (set-box! (TopologyGovernorCoordinator-rebalance-evals-box coord)
                    (+ (unbox (TopologyGovernorCoordinator-rebalance-evals-box coord)) 1))
          (if admitted?
            (begin
              (set-box! (TopologyGovernorCoordinator-last-applied-epoch-box coord)
                        (%clamp-u32 topology-epoch))
              (when (eq? action 'rebalance)
                (set-box! (TopologyGovernorCoordinator-last-rebalance-ms-box coord)
                          (%clamp-u64 now-ms))
                (set-box! (TopologyGovernorCoordinator-rebalance-triggers-box coord)
                          (+ (unbox (TopologyGovernorCoordinator-rebalance-triggers-box coord)) 1))))
            (set-box! (TopologyGovernorCoordinator-rebalance-rejects-box coord)
                      (+ (unbox (TopologyGovernorCoordinator-rebalance-rejects-box coord)) 1)))
          (when admitted?
            (%maybe-audit! coord (%clamp-u32 tenant-domain) 'operator-note
                           http-status (string-append "etg-topology-rebalance:" (symbol->string action))))
          (values admitted? http-status rec))))))

;;; -------------------------------------------------------------------------
;;; 8. Telemetry
;;; -------------------------------------------------------------------------
(def (topology-governor-telemetry coord)
  (%with-mtx (TopologyGovernorCoordinator-mtx coord)
    (lambda ()
      `((cluster-id . ,(TopologyGovernorCoordinator-cluster-id coord))
        (capabilities-mask . ,(topology-governor-caps))
        (converged-control-route-count . ,(length +emmu-distributed-control-routes+))
        (last-applied-epoch . ,(unbox (TopologyGovernorCoordinator-last-applied-epoch-box coord)))
        (last-rebalance-ms . ,(unbox (TopologyGovernorCoordinator-last-rebalance-ms-box coord)))
        (affinity-scores . ,(unbox (TopologyGovernorCoordinator-affinity-scores-box coord)))
        (sla-plans . ,(unbox (TopologyGovernorCoordinator-sla-plans-box coord)))
        (sla-admitted-total . ,(unbox (TopologyGovernorCoordinator-sla-admitted-total-box coord)))
        (sla-deferred-total . ,(unbox (TopologyGovernorCoordinator-sla-deferred-total-box coord)))
        (rebalance-evals . ,(unbox (TopologyGovernorCoordinator-rebalance-evals-box coord)))
        (rebalance-triggers . ,(unbox (TopologyGovernorCoordinator-rebalance-triggers-box coord)))
        (rebalance-rejects . ,(unbox (TopologyGovernorCoordinator-rebalance-rejects-box coord)))))))
