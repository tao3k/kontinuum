;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 Pure Hexagonal Runtime Feature for ADR-0143:
;;;   EMMU Distributed json-proto Cluster Quorum Lease Arbitration,
;;;   Per-Node Circuit Breaker & Idempotent Two-Phase Handoff Orchestration
;;;   (`Runtime.emmu +cluster-quorum-failover`).
;;;
;;; Strictly ZERO static sibling imports outside `runtime/emmu/*` and `csrc/*`,
;;; ZERO hardcoded model names, ZERO env reads, thread-safe under True Gambit-SMP.

(import :tao3k/kontinuum/csrc/ffi-cluster-quorum-failover
        :tao3k/kontinuum/runtime/emmu/audit-chain-policy-reload)

(export
  cluster-quorum-failover-caps
  emmu-has-cluster-quorum-failover?
  QuorumLeaseRecord
  QuorumLeaseRecord?
  QuorumLeaseRecord-session-id
  QuorumLeaseRecord-tenant-domain
  QuorumLeaseRecord-owner-node-id
  QuorumLeaseRecord-quorum-term
  QuorumLeaseRecord-votes-granted
  QuorumLeaseRecord-cluster-size
  QuorumLeaseRecord-expires-at-ms
  PeerCircuitBreaker
  PeerCircuitBreaker?
  PeerCircuitBreaker-peer-id
  PeerCircuitBreaker-state
  PeerCircuitBreaker-failures
  PeerCircuitBreaker-failure-threshold
  PeerCircuitBreaker-opened-at-ms
  PeerCircuitBreaker-cooldown-ms
  PeerCircuitBreaker-probe-inflight?
  HandoffTxRecord
  HandoffTxRecord?
  HandoffTxRecord-tx-id
  HandoffTxRecord-session-id
  HandoffTxRecord-tenant-domain
  HandoffTxRecord-source-node-id
  HandoffTxRecord-target-node-id
  HandoffTxRecord-quorum-term
  HandoffTxRecord-phase
  HandoffTxRecord-digest-hi
  HandoffTxRecord-digest-lo
  HandoffTxRecord-seal-hex
  ClusterQuorumFailoverCoordinator
  ClusterQuorumFailoverCoordinator?
  make-cluster-quorum-failover-coordinator
  cluster-quorum-hash-id
  cluster-quorum-now-ms
  cluster-quorum-acquire-lease!
  cluster-quorum-active-lease
  cluster-quorum-step-circuit!
  cluster-quorum-peer-circuit-state
  cluster-quorum-peer-allowed?
  cluster-quorum-compute-tx-seal
  cluster-quorum-verify-tx-seal
  cluster-quorum-step-tx!
  cluster-quorum-tx-record
  cluster-quorum-telemetry)

(def +cqf-caps-all+ 31)

(def (cluster-quorum-failover-caps)
  (c-kont-cqf-capabilities-mask))

(def (emmu-has-cluster-quorum-failover?)
  (= (bitwise-and (cluster-quorum-failover-caps) +cqf-caps-all+) +cqf-caps-all+))

;;; Pure deterministic 64-bit FNV-1a (masked to non-zero positive 53-bit safe uint64)
(def (cluster-quorum-hash-id s)
  (let* ((str (if (string? s) s (if (symbol? s) (symbol->string s) "")))
         (len (string-length str)))
    (if (= len 0)
      0
      (let loop ((i 0) (h #x811c9dc5))
        (if (>= i len)
          (let ((masked (bitwise-and h #x1fffffffffffff)))
            (if (= masked 0) 1 masked))
          (let* ((b (char->integer (string-ref str i)))
                 (x (bitwise-xor h b))
                 (m (bitwise-and (* x 16777619) #xffffffffffffff)))
            (loop (+ i 1) m)))))))

(def (cluster-quorum-now-ms)
  (inexact->exact (floor (* (time->seconds (current-time)) 1000.0))))

(def (%lease-status->sym code)
  (case code
    ((1) 'granted)
    ((2) 'fenced)
    ((3) 'no-quorum)
    ((4) 'forbidden)
    (else 'invalid)))

(def (%cb-state->int sym)
  (case sym
    ((closed) 0)
    ((open) 1)
    ((half-open) 2)
    (else 99)))

(def (%int->cb-state code)
  (case code
    ((0) 'closed)
    ((1) 'open)
    ((2) 'half-open)
    (else 'open)))

(def (%cb-event->int sym)
  (case sym
    ((success) 0)
    ((failure) 1)
    ((probe-tick) 2)
    (else 99)))

(def (%tx-phase->int sym)
  (case sym
    ((idle) 0)
    ((prepared) 1)
    ((committed) 2)
    ((aborted) 3)
    (else 99)))

(def (%int->tx-phase code)
  (case code
    ((0) 'idle)
    ((1) 'prepared)
    ((2) 'committed)
    ((3) 'aborted)
    (else 'aborted)))

(def (%tx-action->int sym)
  (case sym
    ((prepare) 1)
    ((commit) 2)
    ((abort) 3)
    (else 99)))

(def (%reason-code->sym code)
  (case code
    ((0) 'ok)
    ((1) 'tenant-zero)
    ((2) 'invalid-arg)
    ((3) 'quorum-lost)
    ((4) 'term-stale)
    ((5) 'split-brain-conflict)
    ((6) 'circuit-open)
    ((7) 'half-open-busy)
    ((8) 'invalid-tx-transition)
    ((9) 'digest-conflict)
    ((10) 'terminal-aborted)
    ((11) 'seal-mismatch)
    ((12) 'lease-expired)
    (else 'invalid-arg)))

(defstruct QuorumLeaseRecord
  (session-id
   tenant-domain
   owner-node-id
   quorum-term
   votes-granted
   cluster-size
   expires-at-ms)
  transparent: #t)

(defstruct PeerCircuitBreaker
  (peer-id
   state
   failures
   failure-threshold
   opened-at-ms
   cooldown-ms
   probe-inflight?)
  transparent: #t)

(defstruct HandoffTxRecord
  (tx-id
   session-id
   tenant-domain
   source-node-id
   target-node-id
   quorum-term
   phase
   digest-hi
   digest-lo
   seal-hex)
  transparent: #t)

(defstruct ClusterQuorumFailoverCoordinator
  (node-id
   node-hash
   cluster-size
   default-lease-ttl-ms
   default-failure-threshold
   default-cooldown-ms
   mu
   leases
   circuits
   txs
   leases-granted
   leases-rejected
   circuit-trips
   circuit-recoveries
   tx-prepares
   tx-commits
   tx-aborts
   tx-idempotent-replays
   tx-rejections)
  transparent: #t)

(def (make-cluster-quorum-failover-coordinator
       node-id
       cluster-size: (cluster-size 3)
       lease-ttl-ms: (lease-ttl-ms 15000)
       failure-threshold: (failure-threshold 2)
       cooldown-ms: (cooldown-ms 5000))
  (let* ((nid (if (and (string? node-id) (> (string-length node-id) 0))
                node-id
                "node-local"))
         (cs (max 1 (min 64 cluster-size)))
         (ttl (max 1 lease-ttl-ms))
         (ft (max 1 failure-threshold))
         (cd (max 1 cooldown-ms)))
    (make-ClusterQuorumFailoverCoordinator
      nid
      (cluster-quorum-hash-id nid)
      cs
      ttl
      ft
      cd
      (make-mutex 'cluster-quorum-failover)
      (make-hash-table)
      (make-hash-table)
      (make-hash-table)
      0 0 0 0 0 0 0 0 0)))

(def (%with-cqf-lock coord thunk)
  (let ((mu (ClusterQuorumFailoverCoordinator-mu coord)))
    (mutex-lock! mu)
    (unwind-protect
      (thunk)
      (mutex-unlock! mu))))

(def (%audit-cqf-event! audit-ctrl event-kind tenant-domain http-status detail)
  (when (and audit-ctrl (AuditChainPolicyController? audit-ctrl) (> tenant-domain 0))
    (append-emmu-audit-entry! audit-ctrl tenant-domain event-kind http-status detail)))

(def (cluster-quorum-acquire-lease!
       coord
       session-id
       tenant-domain
       candidate-node-id
       votes-granted
       proposed-term
       cluster-size: (cluster-size #f)
       conflicting-votes: (conflicting-votes 0)
       conflicting-higher-term?: (conflicting-higher-term? #f)
       now-ms: (now-ms #f)
       lease-ttl-ms: (lease-ttl-ms #f)
       audit-ctrl: (audit-ctrl #f))
  (let* ((cs (or cluster-size (ClusterQuorumFailoverCoordinator-cluster-size coord)))
         (ttl (or lease-ttl-ms (ClusterQuorumFailoverCoordinator-default-lease-ttl-ms coord)))
         (ts (or now-ms (cluster-quorum-now-ms)))
         (td (if (and (integer? tenant-domain) (>= tenant-domain 0)) tenant-domain 0))
         (vg (if (and (integer? votes-granted) (>= votes-granted 0)) votes-granted 0))
         (cv (if (and (integer? conflicting-votes) (>= conflicting-votes 0)) conflicting-votes 0))
         (cht (if conflicting-higher-term? 1 0))
         (pterm (if (and (integer? proposed-term) (>= proposed-term 0)) proposed-term 0))
         (cand-hash (cluster-quorum-hash-id candidate-node-id)))
    (%with-cqf-lock
      coord
      (lambda ()
        (let* ((existing (hash-get (ClusterQuorumFailoverCoordinator-leases coord) session-id))
               (cur-term (if existing (QuorumLeaseRecord-quorum-term existing) 0))
               (packed (c-kont-cqf-quorum-lease-packed
                         td cs vg cv cht cur-term pterm cand-hash ts ttl))
               (admitted (= (bitwise-and packed 1) 1))
               (http-status (bitwise-and (arithmetic-shift packed -1) #x3ff))
               (lease-status (%lease-status->sym (bitwise-and (arithmetic-shift packed -11) #x0f)))
               (reason (%reason-code->sym (bitwise-and (arithmetic-shift packed -15) #x3f)))
               (quorum-needed (bitwise-and (arithmetic-shift packed -21) #x7f)))
          (if admitted
            (let* ((exp-ms (+ ts ttl))
                   (rec (make-QuorumLeaseRecord
                          session-id td candidate-node-id pterm vg cs exp-ms)))
              (hash-put! (ClusterQuorumFailoverCoordinator-leases coord) session-id rec)
              (set! (ClusterQuorumFailoverCoordinator-leases-granted coord)
                (+ (ClusterQuorumFailoverCoordinator-leases-granted coord) 1))
              (%audit-cqf-event! audit-ctrl 'quota-admit td http-status
                                 (string-append "cqf-lease-granted:" session-id))
              (values #t http-status lease-status reason rec quorum-needed))
            (begin
              (set! (ClusterQuorumFailoverCoordinator-leases-rejected coord)
                (+ (ClusterQuorumFailoverCoordinator-leases-rejected coord) 1))
              (%audit-cqf-event! audit-ctrl 'quota-reject td http-status
                                 (string-append "cqf-lease-rejected:" (symbol->string reason)))
              (values #f http-status lease-status reason existing quorum-needed))))))))

(def (cluster-quorum-active-lease coord session-id)
  (%with-cqf-lock
    coord
    (lambda ()
      (hash-get (ClusterQuorumFailoverCoordinator-leases coord) session-id))))

(def (%get-or-init-circuit! coord peer-id)
  (or (hash-get (ClusterQuorumFailoverCoordinator-circuits coord) peer-id)
      (let ((cb (make-PeerCircuitBreaker
                  peer-id
                  'closed
                  0
                  (ClusterQuorumFailoverCoordinator-default-failure-threshold coord)
                  0
                  (ClusterQuorumFailoverCoordinator-default-cooldown-ms coord)
                  #f)))
        (hash-put! (ClusterQuorumFailoverCoordinator-circuits coord) peer-id cb)
        cb)))

(def (cluster-quorum-step-circuit!
       coord
       peer-id
       event
       now-ms: (now-ms #f)
       failure-threshold: (failure-threshold #f)
       cooldown-ms: (cooldown-ms #f))
  (let ((ts (or now-ms (cluster-quorum-now-ms))))
    (%with-cqf-lock
      coord
      (lambda ()
        (let* ((cb (%get-or-init-circuit! coord peer-id))
               (prev-state (PeerCircuitBreaker-state cb))
               (ft (or failure-threshold (PeerCircuitBreaker-failure-threshold cb)))
               (cd (or cooldown-ms (PeerCircuitBreaker-cooldown-ms cb)))
               (packed (c-kont-cqf-circuit-breaker-packed
                         (%cb-state->int prev-state)
                         (PeerCircuitBreaker-failures cb)
                         ft
                         (PeerCircuitBreaker-opened-at-ms cb)
                         cd
                         ts
                         (if (PeerCircuitBreaker-probe-inflight? cb) 1 0)
                         (%cb-event->int event)))
               (allow? (= (bitwise-and packed 1) 1))
               (http-status (bitwise-and (arithmetic-shift packed -1) #x3ff))
               (next-state (%int->cb-state (bitwise-and (arithmetic-shift packed -11) #x07)))
               (reason (%reason-code->sym (bitwise-and (arithmetic-shift packed -14) #x3f)))
               (next-failures (bitwise-and (arithmetic-shift packed -20) #xff))
               (next-probe? (= (bitwise-and (arithmetic-shift packed -28) 1) 1))
               (next-opened (if (and (eq? next-state 'open) (not (eq? prev-state 'open)))
                              ts
                              (PeerCircuitBreaker-opened-at-ms cb)))
               (updated (make-PeerCircuitBreaker
                          peer-id next-state next-failures ft next-opened cd next-probe?)))
          (when (and (not (eq? prev-state 'open)) (eq? next-state 'open))
            (set! (ClusterQuorumFailoverCoordinator-circuit-trips coord)
              (+ (ClusterQuorumFailoverCoordinator-circuit-trips coord) 1)))
          (when (and (eq? prev-state 'half-open) (eq? next-state 'closed))
            (set! (ClusterQuorumFailoverCoordinator-circuit-recoveries coord)
              (+ (ClusterQuorumFailoverCoordinator-circuit-recoveries coord) 1)))
          (hash-put! (ClusterQuorumFailoverCoordinator-circuits coord) peer-id updated)
          (values allow? http-status next-state reason updated))))))

(def (cluster-quorum-peer-circuit-state coord peer-id)
  (%with-cqf-lock
    coord
    (lambda ()
      (let ((cb (hash-get (ClusterQuorumFailoverCoordinator-circuits coord) peer-id)))
        (if cb (PeerCircuitBreaker-state cb) 'closed)))))

(def (cluster-quorum-peer-allowed? coord peer-id now-ms: (now-ms #f))
  (let ((ts (or now-ms (cluster-quorum-now-ms))))
    (%with-cqf-lock
      coord
      (lambda ()
        (let ((cb (hash-get (ClusterQuorumFailoverCoordinator-circuits coord) peer-id)))
          (if (not cb)
            #t
            (let ((st (PeerCircuitBreaker-state cb)))
              (cond
                ((eq? st 'closed) #t)
                ((eq? st 'half-open) (not (PeerCircuitBreaker-probe-inflight? cb)))
                (else
                 (>= (- ts (PeerCircuitBreaker-opened-at-ms cb))
                     (PeerCircuitBreaker-cooldown-ms cb)))))))))))

(def (%u8vector-ascii->string (v : :u8vector) (len : :fixnum))
  (let ((out (make-string len)))
    (let lp ((i 0))
      (if (< i len)
        (begin
          (string-set! out i (integer->char (u8vector-ref v i)))
          (lp (+ i 1)))
        out))))

(def (cluster-quorum-compute-tx-seal
       tenant-domain
       session-id
       source-node-id
       target-node-id
       quorum-term
       digest-hi
       digest-lo
       action)
  (let* ((buf (make-u8vector 65 0))
         (rc (c-kont-cqf-compute-tx-seal
               (if (and (integer? tenant-domain) (>= tenant-domain 0)) tenant-domain 0)
               (cluster-quorum-hash-id session-id)
               (cluster-quorum-hash-id source-node-id)
               (cluster-quorum-hash-id target-node-id)
               (if (and (integer? quorum-term) (>= quorum-term 0)) quorum-term 0)
               (if (and (integer? digest-hi) (>= digest-hi 0)) digest-hi 0)
               (if (and (integer? digest-lo) (>= digest-lo 0)) digest-lo 0)
               (%tx-action->int action)
               buf)))
    (if (= rc 0)
      (%u8vector-ascii->string buf 64)
      "")))

(def (cluster-quorum-verify-tx-seal
       tenant-domain
       session-id
       source-node-id
       target-node-id
       quorum-term
       digest-hi
       digest-lo
       action
       candidate-hex)
  (and (string? candidate-hex)
       (= (c-kont-cqf-verify-tx-seal
            (if (and (integer? tenant-domain) (>= tenant-domain 0)) tenant-domain 0)
            (cluster-quorum-hash-id session-id)
            (cluster-quorum-hash-id source-node-id)
            (cluster-quorum-hash-id target-node-id)
            (if (and (integer? quorum-term) (>= quorum-term 0)) quorum-term 0)
            (if (and (integer? digest-hi) (>= digest-hi 0)) digest-hi 0)
            (if (and (integer? digest-lo) (>= digest-lo 0)) digest-lo 0)
            (%tx-action->int action)
            candidate-hex)
          1)))

(def (cluster-quorum-step-tx!
       coord
       tx-id
       session-id
       tenant-domain
       source-node-id
       target-node-id
       action
       req-term
       digest-hi
       digest-lo
       seal-hex
       now-ms: (now-ms #f)
       audit-ctrl: (audit-ctrl #f))
  (let* ((ts (or now-ms (cluster-quorum-now-ms)))
         (td (if (and (integer? tenant-domain) (>= tenant-domain 0)) tenant-domain 0))
         (rt (if (and (integer? req-term) (>= req-term 0)) req-term 0))
         (dhi (if (and (integer? digest-hi) (>= digest-hi 0)) digest-hi 0))
         (dlo (if (and (integer? digest-lo) (>= digest-lo 0)) digest-lo 0))
         (seal-ok? (cluster-quorum-verify-tx-seal
                     td session-id source-node-id target-node-id rt dhi dlo action seal-hex)))
    (%with-cqf-lock
      coord
      (lambda ()
        (let* ((existing (hash-get (ClusterQuorumFailoverCoordinator-txs coord) tx-id))
               (cur-phase (if existing (HandoffTxRecord-phase existing) 'idle))
               (stored-hi (if existing (HandoffTxRecord-digest-hi existing) dhi))
               (stored-lo (if existing (HandoffTxRecord-digest-lo existing) dlo))
               (lease (hash-get (ClusterQuorumFailoverCoordinator-leases coord) session-id))
               (quorum-term (if lease (QuorumLeaseRecord-quorum-term lease) 0))
               (lease-valid?
                (and lease
                     (= (QuorumLeaseRecord-tenant-domain lease) td)
                     (string=? (QuorumLeaseRecord-owner-node-id lease) target-node-id)
                     (<= ts (QuorumLeaseRecord-expires-at-ms lease))))
               (packed (c-kont-cqf-tx-phase-packed
                         td
                         (%tx-phase->int cur-phase)
                         (%tx-action->int action)
                         (if lease-valid? 1 0)
                         (if seal-ok? 1 0)
                         stored-hi
                         stored-lo
                         dhi
                         dlo
                         quorum-term
                         rt))
               (admitted (= (bitwise-and packed 1) 1))
               (http-status (bitwise-and (arithmetic-shift packed -1) #x3ff))
               (next-phase (%int->tx-phase (bitwise-and (arithmetic-shift packed -11) #x07)))
               (idempotent? (= (bitwise-and (arithmetic-shift packed -14) 1) 1))
               (reason (%reason-code->sym (bitwise-and (arithmetic-shift packed -15) #x3f))))
          (if admitted
            (let ((rec (make-HandoffTxRecord
                         tx-id session-id td source-node-id target-node-id
                         rt next-phase dhi dlo seal-hex)))
              (hash-put! (ClusterQuorumFailoverCoordinator-txs coord) tx-id rec)
              (if idempotent?
                (set! (ClusterQuorumFailoverCoordinator-tx-idempotent-replays coord)
                  (+ (ClusterQuorumFailoverCoordinator-tx-idempotent-replays coord) 1))
                (case next-phase
                  ((prepared)
                   (set! (ClusterQuorumFailoverCoordinator-tx-prepares coord)
                     (+ (ClusterQuorumFailoverCoordinator-tx-prepares coord) 1)))
                  ((committed)
                   (set! (ClusterQuorumFailoverCoordinator-tx-commits coord)
                     (+ (ClusterQuorumFailoverCoordinator-tx-commits coord) 1)))
                  ((aborted)
                   (set! (ClusterQuorumFailoverCoordinator-tx-aborts coord)
                     (+ (ClusterQuorumFailoverCoordinator-tx-aborts coord) 1)))))
              (%audit-cqf-event! audit-ctrl 'quota-admit td http-status
                                 (string-append "cqf-tx-" (symbol->string next-phase) ":" tx-id))
              (values #t http-status next-phase idempotent? reason rec))
            (begin
              (set! (ClusterQuorumFailoverCoordinator-tx-rejections coord)
                (+ (ClusterQuorumFailoverCoordinator-tx-rejections coord) 1))
              (%audit-cqf-event! audit-ctrl 'quota-reject td http-status
                                 (string-append "cqf-tx-rejected:" (symbol->string reason)))
              (values #f http-status cur-phase #f reason existing))))))))

(def (cluster-quorum-tx-record coord tx-id)
  (%with-cqf-lock
    coord
    (lambda ()
      (hash-get (ClusterQuorumFailoverCoordinator-txs coord) tx-id))))

(def (cluster-quorum-telemetry coord)
  (%with-cqf-lock
    coord
    (lambda ()
      `((node-id . ,(ClusterQuorumFailoverCoordinator-node-id coord))
        (cluster-size . ,(ClusterQuorumFailoverCoordinator-cluster-size coord))
        (quorum-caps . ,(cluster-quorum-failover-caps))
        (active-leases . ,(hash-length (ClusterQuorumFailoverCoordinator-leases coord)))
        (tracked-peers . ,(hash-length (ClusterQuorumFailoverCoordinator-circuits coord)))
        (tracked-txs . ,(hash-length (ClusterQuorumFailoverCoordinator-txs coord)))
        (leases-granted . ,(ClusterQuorumFailoverCoordinator-leases-granted coord))
        (leases-rejected . ,(ClusterQuorumFailoverCoordinator-leases-rejected coord))
        (circuit-trips . ,(ClusterQuorumFailoverCoordinator-circuit-trips coord))
        (circuit-recoveries . ,(ClusterQuorumFailoverCoordinator-circuit-recoveries coord))
        (tx-prepares . ,(ClusterQuorumFailoverCoordinator-tx-prepares coord))
        (tx-commits . ,(ClusterQuorumFailoverCoordinator-tx-commits coord))
        (tx-aborts . ,(ClusterQuorumFailoverCoordinator-tx-aborts coord))
        (tx-idempotent-replays . ,(ClusterQuorumFailoverCoordinator-tx-idempotent-replays coord))
        (tx-rejections . ,(ClusterQuorumFailoverCoordinator-tx-rejections coord))))))
