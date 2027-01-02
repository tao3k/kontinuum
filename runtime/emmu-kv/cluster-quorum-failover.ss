;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 Pure Gerbil-Scheme Runtime Feature (`Runtime.emmu +cluster-quorum-failover`):
;;;   EMMU Distributed json-proto Cluster Quorum Lease Arbitration,
;;;   Per-Node Circuit Breaker & Idempotent Two-Phase Handoff Orchestration.
;;;
;;; Synchronized with `docs/40-49-specs/48.01-distributed-federation-epp-and-cartridge-mesh.org`
;;; and `docs/30-39-architecture/31.01-six-layer-pure-scheme-and-poo-mop-foundation.org`.
;;;
;;; Strictly 100% Pure Gerbil-Scheme (ZERO `csrc/ffi-*` imports, ZERO C files,
;;; ZERO bit-packed `uint64_t` shims, `:std/crypto/digest` SHA-256),
;;; ZERO hardcoded model names, ZERO env reads, thread-safe under True Gambit-Multicore.

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .o force-object)
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops
                 +fnv32-offset+ +fnv32-prime+ hex-encode str-ct-equal?)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops u8-put-u32-be! u8-put-u64-be!)
        :tao3k/kontinuum/runtime/emmu-kv/audit-chain-policy-reload
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/contracts/host-crypto-ensemble-port-capability host-crypto-sha256))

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
  cluster-quorum-close!
  cluster-quorum-closed?
  cluster-quorum-telemetry
  cluster-quorum-evaluate-lease-pure
  cluster-quorum-step-circuit-pure
  cluster-quorum-step-tx-phase-pure
  cluster-quorum-tx-action-known?
  ClusterQuorumFailoverContract.
  cluster-quorum-failover-sealed?)

(def +cqf-caps-all+ 31)
(def +cqf-max-cluster-nodes+ 64)
(def +cqf-u32-max+ 4294967295)
(def +cqf-tx-domain+
  (u8vector-append (string->utf8 "kontinuum.emmu.cqf.tx.seal.v1") (u8vector 0)))
(def +cqf-tx-domain-len+ (u8vector-length +cqf-tx-domain+))
(def +cqf-tx-frame-len+ (fx+ +cqf-tx-domain-len+ 60))

;; O(1) immutable eq? LUTs replacing legacy C-enum integer shims and linear memq scans.
(def +cqf-cb-state-lut+
  (let ((t (make-hash-table-eq)))
    (hash-put! t 'closed #t) (hash-put! t 'open #t) (hash-put! t 'half-open #t) t))
(def +cqf-cb-event-lut+
  (let ((t (make-hash-table-eq)))
    (hash-put! t 'success #t) (hash-put! t 'failure #t) (hash-put! t 'probe-tick #t) t))
(def +cqf-tx-phase-lut+
  (let ((t (make-hash-table-eq)))
    (hash-put! t 'idle #t) (hash-put! t 'prepared #t)
    (hash-put! t 'committed #t) (hash-put! t 'aborted #t) t))
(def +cqf-tx-action-code-lut+
  (let ((t (make-hash-table-eq)))
    (hash-put! t 'prepare 1) (hash-put! t 'commit 2) (hash-put! t 'abort 3) t))

(def (cluster-quorum-tx-action-known? action)
  (and (symbol? action) (hash-key? +cqf-tx-action-code-lut+ action)))

(def (cluster-quorum-failover-caps)
  +cqf-caps-all+)

(def (emmu-has-cluster-quorum-failover?)
  (= (bitwise-and (cluster-quorum-failover-caps) +cqf-caps-all+) +cqf-caps-all+))

(def (cluster-quorum-evaluate-lease-pure
       td cs vg cv cht? cur-term pterm cand-hash ttl)
  (cond
   ((<= td 0)
    (values #f 403 'forbidden 'tenant-zero 0))
   ((or (<= cs 0) (> cs +cqf-max-cluster-nodes+) (= cand-hash 0) (<= ttl 0))
    (values #f 400 'invalid 'invalid-arg 0))
   ((or (> vg cs) (> cv cs) (> (+ vg cv) cs))
    (values #f 400 'invalid 'invalid-arg 0))
   (else
    (let ((qn (+ (quotient cs 2) 1)))
      (cond
       (cht?              (values #f 409 'fenced 'split-brain-conflict qn))
       ((<= pterm cur-term) (values #f 409 'fenced 'term-stale qn))
       ((< vg qn)         (values #f 503 'no-quorum 'quorum-lost qn))
       (else              (values #t 200 'granted 'ok qn)))))))

(def (cluster-quorum-step-circuit-pure
       cur-state failures ft opened-at cd now-ms probe-inflight? event)
  (cond
   ((or (not (hash-key? +cqf-cb-state-lut+ cur-state))
        (not (hash-key? +cqf-cb-event-lut+ event))
        (<= ft 0) (<= cd 0))
    (values #f 400 cur-state 'invalid-arg failures probe-inflight?))
   ((eq? cur-state 'closed)
    (cond
     ((eq? event 'success)
      (values #t 200 'closed 'ok 0 #f))
     ((eq? event 'failure)
      (let ((nf (min +cqf-u32-max+ (+ failures 1))))
        (if (>= nf ft)
          (values #f 503 'open 'circuit-open (min 255 ft) #f)
          (values #t 200 'closed 'ok (min 255 nf) #f))))
     (else
      (values #t 200 'closed 'ok (min 255 failures) #f))))
   ((eq? cur-state 'open)
    (let ((elapsed? (and (>= now-ms opened-at) (>= (- now-ms opened-at) cd))))
      (if (and elapsed? (eq? event 'probe-tick))
        (values #t 200 'half-open 'ok (min 255 failures) #t)
        (values #f 503 'open 'circuit-open (min 255 failures) #f))))
   (else ;; half-open
    (cond
     ((eq? event 'success)
      (values #t 200 'closed 'ok 0 #f))
     ((eq? event 'failure)
      (values #f 503 'open 'circuit-open (min 255 ft) #f))
     (probe-inflight?
      (values #f 503 'half-open 'half-open-busy (min 255 failures) #t))
     (else
      (values #t 200 'half-open 'ok (min 255 failures) #t))))))

(def (cluster-quorum-step-tx-phase-pure
       td cur-phase action lease-valid? seal-ok?
       stored-hi stored-lo req-hi req-lo quorum-term req-term)
  (let ((digest-matches? (and (= stored-hi req-hi) (= stored-lo req-lo))))
    (cond
     ((<= td 0)
      (values #f 403 cur-phase #f 'tenant-zero))
     ((or (not (hash-key? +cqf-tx-phase-lut+ cur-phase))
          (not (hash-key? +cqf-tx-action-code-lut+ action))
          (and (= req-hi 0) (= req-lo 0)))
      (values #f 400 cur-phase #f 'invalid-arg))
     ((not seal-ok?)
      (values #f 422 cur-phase #f 'seal-mismatch))
     ((or (= req-term 0) (< req-term quorum-term))
      (values #f 409 cur-phase #f 'term-stale))
     ((eq? cur-phase 'committed)
      (if (eq? action 'commit)
        (if (not digest-matches?)
          (values #f 409 cur-phase #f 'digest-conflict)
          (values #t 200 'committed #t 'ok))
        (values #f 409 cur-phase #f
                (if digest-matches? 'invalid-tx-transition 'digest-conflict))))
     ((eq? cur-phase 'aborted)
      (if (and (eq? action 'abort) digest-matches?)
        (values #t 200 'aborted #t 'ok)
        (values #f 409 cur-phase #f 'terminal-aborted)))
     ((not lease-valid?)
      (values #f 503 cur-phase #f 'lease-expired))
     ((eq? cur-phase 'idle)
      (cond
       ((eq? action 'prepare) (values #t 200 'prepared #f 'ok))
       ((eq? action 'abort)   (values #t 200 'aborted #f 'ok))
       (else                  (values #f 409 cur-phase #f 'invalid-tx-transition))))
     (else ;; prepared
      (if (not digest-matches?)
        (values #f 409 cur-phase #f 'digest-conflict)
        (cond
         ((eq? action 'prepare) (values #t 200 'prepared #t 'ok))
         ((eq? action 'commit)  (values #t 200 'committed #f 'ok))
         (else                  (values #t 200 'aborted #f 'ok))))))))

;;; Pure deterministic 64-bit FNV-1a (masked to non-zero positive 53-bit safe uint64)
(def (cluster-quorum-hash-id s)
  (let* ((str (if (string? s) s (if (symbol? s) (symbol->string s) "")))
         (len (string-length str)))
    (if (fx= len 0)
      0
      (let loop ((i 0) (h +fnv32-offset+))
        (if (fx>= i len)
          (let ((masked (bitwise-and h #x1fffffffffffff)))
            (if (= masked 0) 1 masked))
          (let* ((b (char->integer (string-ref str i)))
                 (x (bitwise-xor h b))
                 (m (bitwise-and (* x +fnv32-prime+) #xffffffffffffff)))
            (loop (fx+ i 1) m)))))))

(def (cluster-quorum-now-ms)
  (inexact->exact (floor (* (host-clock-now-s) 1000.0))))

(def (%tx-action->int sym)
  (or (and (symbol? sym) (hash-get +cqf-tx-action-code-lut+ sym)) 99))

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
   closed-b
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
      (make-completion-fifo-gate 'cluster-quorum-failover)
      (make-atomic-fxbox 0)
      (make-hash-table)
      (make-hash-table)
      (make-hash-table)
      0 0 0 0 0 0 0 0 0)))

(def (%with-cqf-lock coord thunk)
  (with-completion-fifo-gate (ClusterQuorumFailoverCoordinator-mu coord)
    (thunk)))

(def (cluster-quorum-closed? coord)
  (fx= (atomic-fxbox-ref (ClusterQuorumFailoverCoordinator-closed-b coord) (memory-order acquire)) 1))

;; Exact-once quiescent shutdown fence: synchronizes with `mu` so no
;; in-flight lease/circuit/tx transition mutates state after close returns.
(def (cluster-quorum-close! coord)
  (%with-cqf-lock coord
    (lambda ()
      (fx= (atomic-fxbox-swap!
             (ClusterQuorumFailoverCoordinator-closed-b coord) 1 (memory-order acquire-release))
           0))))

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
         (pterm (if (and (integer? proposed-term) (>= proposed-term 0)) proposed-term 0))
         (cand-hash (cluster-quorum-hash-id candidate-node-id)))
    (%with-cqf-lock
      coord
      (lambda ()
        (cond
         ((cluster-quorum-closed? coord)
          (values #f 503 'fenced 'coordinator-closed #f 0))
         ((not (and (string? session-id) (fx> (string-length session-id) 0)))
          (set! (ClusterQuorumFailoverCoordinator-leases-rejected coord)
            (+ (ClusterQuorumFailoverCoordinator-leases-rejected coord) 1))
          (values #f 400 'invalid 'invalid-arg #f 0))
         (else
          (let* ((existing (hash-get (ClusterQuorumFailoverCoordinator-leases coord) session-id))
                 (cur-term (if existing (QuorumLeaseRecord-quorum-term existing) 0)))
            ;; Strict cross-tenant lease isolation — a different tenant
            ;; can NEVER steal an existing session's lease record.
            (if (and existing (not (= (QuorumLeaseRecord-tenant-domain existing) td)))
              (begin
                (set! (ClusterQuorumFailoverCoordinator-leases-rejected coord)
                  (+ (ClusterQuorumFailoverCoordinator-leases-rejected coord) 1))
                (%audit-cqf-event! audit-ctrl 'quota-reject td 403
                                   (string-append "cqf-lease-tenant-mismatch:" session-id))
                (values #f 403 'forbidden 'tenant-mismatch existing (+ (quotient cs 2) 1)))
              (let-values (((admitted http-status lease-status reason quorum-needed)
                            (cluster-quorum-evaluate-lease-pure
                              td cs vg cv conflicting-higher-term? cur-term pterm cand-hash ttl)))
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
                    (values #f http-status lease-status reason existing quorum-needed))))))))))))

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
        (if (cluster-quorum-closed? coord)
          (values #f 503 'open 'coordinator-closed
                  (make-PeerCircuitBreaker peer-id 'open 0 1 0 1 #f))
          (let* ((cb (%get-or-init-circuit! coord peer-id))
                 (prev-state (PeerCircuitBreaker-state cb))
                 (ft (or failure-threshold (PeerCircuitBreaker-failure-threshold cb)))
                 (cd (or cooldown-ms (PeerCircuitBreaker-cooldown-ms cb))))
            (let-values (((allow? http-status next-state reason next-failures next-probe?)
                          (cluster-quorum-step-circuit-pure
                            prev-state
                            (PeerCircuitBreaker-failures cb)
                            ft
                            (PeerCircuitBreaker-opened-at-ms cb)
                            cd
                            ts
                            (PeerCircuitBreaker-probe-inflight? cb)
                            event)))
              (let* ((next-opened (if (and (eq? next-state 'open) (not (eq? prev-state 'open)))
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
                (values allow? http-status next-state reason updated)))))))))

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
        (if (cluster-quorum-closed? coord)
          #f
          (let ((cb (hash-get (ClusterQuorumFailoverCoordinator-circuits coord) peer-id)))
            (if (not cb)
              #t
              (let ((st (PeerCircuitBreaker-state cb)))
                (cond
                  ((eq? st 'closed) #t)
                  ((eq? st 'half-open) (not (PeerCircuitBreaker-probe-inflight? cb)))
                  (else
                   (>= (- ts (PeerCircuitBreaker-opened-at-ms cb))
                       (PeerCircuitBreaker-cooldown-ms cb))))))))))))

;; Single-buffer SHA-256 domain-framed seal (zero extra u8vector-append allocation).
(def (cluster-quorum-compute-tx-seal
       tenant-domain
       session-id
       source-node-id
       target-node-id
       quorum-term
       digest-hi
       digest-lo
       action)
  (let ((frame (make-u8vector +cqf-tx-frame-len+ 0))
        (base  +cqf-tx-domain-len+))
    (subu8vector-move! +cqf-tx-domain+ 0 base frame 0)
    (u8-put-u64-be! frame base          (if (and (integer? tenant-domain) (>= tenant-domain 0)) tenant-domain 0))
    (u8-put-u64-be! frame (fx+ base 8)  (cluster-quorum-hash-id session-id))
    (u8-put-u64-be! frame (fx+ base 16) (cluster-quorum-hash-id source-node-id))
    (u8-put-u64-be! frame (fx+ base 24) (cluster-quorum-hash-id target-node-id))
    (u8-put-u64-be! frame (fx+ base 32) (if (and (integer? quorum-term) (>= quorum-term 0)) quorum-term 0))
    (u8-put-u64-be! frame (fx+ base 40) (if (and (integer? digest-hi) (>= digest-hi 0)) digest-hi 0))
    (u8-put-u64-be! frame (fx+ base 48) (if (and (integer? digest-lo) (>= digest-lo 0)) digest-lo 0))
    (u8-put-u32-be! frame (fx+ base 56) (%tx-action->int action))
    (hex-encode (host-crypto-sha256 frame))))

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
       (fx= (string-length candidate-hex) 64)
       (str-ct-equal?
         (cluster-quorum-compute-tx-seal
           tenant-domain session-id source-node-id target-node-id
           quorum-term digest-hi digest-lo action)
         candidate-hex
         64)))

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
        (cond
         ((cluster-quorum-closed? coord)
          (values #f 503 'aborted #f 'coordinator-closed #f))
         ((or (not (and (string? tx-id) (fx> (string-length tx-id) 0)))
              (not (and (string? session-id) (fx> (string-length session-id) 0))))
          (set! (ClusterQuorumFailoverCoordinator-tx-rejections coord)
            (+ (ClusterQuorumFailoverCoordinator-tx-rejections coord) 1))
          (values #f 400 'idle #f 'invalid-arg #f))
         (else
          (let* ((existing (hash-get (ClusterQuorumFailoverCoordinator-txs coord) tx-id))
                 (cur-phase (if existing (HandoffTxRecord-phase existing) 'idle))
                 (identity-ok?
                  (or (not existing)
                      (and (= (HandoffTxRecord-tenant-domain existing) td)
                           (string=? (HandoffTxRecord-session-id existing) session-id)
                           (string=? (HandoffTxRecord-source-node-id existing) source-node-id)
                           (string=? (HandoffTxRecord-target-node-id existing) target-node-id)))))
            ;; Reject cross-tenant / cross-session / cross-node tx_id hijack fail-closed!
            (if (not identity-ok?)
              (begin
                (set! (ClusterQuorumFailoverCoordinator-tx-rejections coord)
                  (+ (ClusterQuorumFailoverCoordinator-tx-rejections coord) 1))
                (%audit-cqf-event! audit-ctrl 'quota-reject td 403
                                   (string-append "cqf-tx-identity-mismatch:" tx-id))
                (values #f 403 cur-phase #f 'tx-identity-mismatch existing))
              (let* ((stored-hi (if existing (HandoffTxRecord-digest-hi existing) dhi))
                     (stored-lo (if existing (HandoffTxRecord-digest-lo existing) dlo))
                     (lease (hash-get (ClusterQuorumFailoverCoordinator-leases coord) session-id))
                     (quorum-term (if lease (QuorumLeaseRecord-quorum-term lease) 0))
                     (lease-valid?
                      (and lease
                           (= (QuorumLeaseRecord-tenant-domain lease) td)
                           (string=? (QuorumLeaseRecord-owner-node-id lease) target-node-id)
                           (<= ts (QuorumLeaseRecord-expires-at-ms lease)))))
                (let-values (((admitted http-status next-phase idempotent? reason)
                              (cluster-quorum-step-tx-phase-pure
                                td cur-phase action lease-valid? seal-ok?
                                stored-hi stored-lo dhi dlo quorum-term rt)))
                  (if admitted
                    (let ((rec (if (and idempotent? existing)
                                 existing
                                 (make-HandoffTxRecord
                                   tx-id session-id td source-node-id target-node-id
                                   rt next-phase dhi dlo seal-hex))))
                      (unless (and idempotent? existing)
                        (hash-put! (ClusterQuorumFailoverCoordinator-txs coord) tx-id rec))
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
                      (values #f http-status cur-phase #f reason existing)))))))))))))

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

(def ClusterQuorumFailoverContract.
  (.o module: 'runtime/emmu-kv/cluster-quorum-failover
      zero-ffi?: #t
      single-frame-seal?: #t
      quiescent-close-fence?: #t
      max-cluster-nodes: +cqf-max-cluster-nodes+
      caps: +cqf-caps-all+
      evaluate-lease: cluster-quorum-evaluate-lease-pure
      step-circuit: cluster-quorum-step-circuit-pure
      step-tx-phase: cluster-quorum-step-tx-phase-pure
      tx-action-known?: cluster-quorum-tx-action-known?))

(def *cluster-quorum-failover-sealed?*
  (begin
    (force-object ClusterQuorumFailoverContract.)
    #t))

(def (cluster-quorum-failover-sealed?)
  *cluster-quorum-failover-sealed?*)
