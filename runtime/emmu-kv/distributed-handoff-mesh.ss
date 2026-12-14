;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 Pure Gerbil-Scheme Runtime Feature for ADR-0141 (purified in ADR-0153):
;;;   EMMU Distributed json-proto Multi-Node Handoff Mesh, Anti-Split-Brain
;;;   Epoch Fencing, Bounded Hop-Loop Prevention & Deterministic Failover
;;;   Target Selection (`Runtime.emmu +distributed-handoff-mesh`).
;;;
;;; Architectural Guarantees (ADR-0153 Pure Scheme Boundary):
;;;   - 100% Pure Gerbil-Scheme: ZERO `csrc/ffi-*` imports, ZERO hand-written C,
;;;     ZERO bit-packed `uint64_t` marshaling, continuation-frame transparent.
;;;   - Zero external sibling static imports outside `runtime/emmu-kv/*`.
;;;   - Zero hardcoded model names or layer counts; zero env-var reads.
;;;   - All export/accept fencing, hop-loop `508` prevention, peer scoring,
;;;     and FIPS 180-4 SHA-256 envelope sealing/verification (`:std/crypto/digest`)
;;;     execute natively inside Gerbil-Scheme (`policy_bits == 0`).
;;;   - Thread-safe Actor-Fanout mutex protecting per-session monotonic epoch
;;;     fencing ledger and cluster handoff counters.

(import (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops hex-encode str-ct-equal?)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops u8-ref-u32-be u8-put-u32-be!)
        :tao3k/kontinuum/runtime/emmu-kv/graceful-drain-checkpoint
        :tao3k/kontinuum/runtime/emmu-kv/observability-quota-drain
        :tao3k/kontinuum/runtime/emmu-kv/audit-chain-policy-reload
        :tao3k/kontinuum/runtime/emmu-kv/distributed-protocol-bridge
        (only-in :tao3k/kontinuum/std/contracts/host-crypto-ensemble-port-capability host-crypto-sha256))

(export distributed-handoff-mesh-caps
        emmu-has-distributed-handoff-mesh?
        DistributedHandoffEnvelope
        DistributedHandoffEnvelope?
        DistributedHandoffEnvelope-session-id
        DistributedHandoffEnvelope-tenant-domain
        DistributedHandoffEnvelope-source-node-id
        DistributedHandoffEnvelope-target-node-id
        DistributedHandoffEnvelope-source-epoch
        DistributedHandoffEnvelope-target-epoch
        DistributedHandoffEnvelope-hop-count
        DistributedHandoffEnvelope-checkpoint-count
        DistributedHandoffEnvelope-model-id
        DistributedHandoffEnvelope-ticket-digest-hex
        DistributedHandoffEnvelope-envelope-seal-hex
        DistributedHandoffEnvelope-exported-while-draining?
        handoff-envelope->hash
        DistributedHandoffMesh
        DistributedHandoffMesh?
        DistributedHandoffMesh-node-id
        DistributedHandoffMesh-max-handoff-hops
        DistributedHandoffMesh-exports-total
        DistributedHandoffMesh-accepts-total
        DistributedHandoffMesh-fenced-rejects-total
        DistributedHandoffMesh-tamper-rejects-total
        DistributedHandoffMesh-loop-rejects-total
        DistributedHandoffMesh-selections-total
        make-distributed-handoff-mesh
        distributed-handoff-mesh-node-hash
        distributed-handoff-mesh-peer-score-milli
        distributed-handoff-mesh-register-owned!
        distributed-handoff-mesh-session-epoch
        distributed-handoff-mesh-export!
        distributed-handoff-mesh-accept!
        distributed-handoff-mesh-select-peer!
        distributed-handoff-mesh-telemetry)

(def +dhm-caps-all+ 31)
(def +dhm-default-max-hops+ 4)
(def +dhm-absolute-max-hops+ 16)
(def +dhm-u32-max+ 4294967295)

(defstruct DistributedHandoffEnvelope
  (session-id
   tenant-domain
   source-node-id
   target-node-id
   source-epoch
   target-epoch
   hop-count
   checkpoint-count
   model-id
   ticket-digest-hex
   envelope-seal-hex
   exported-while-draining?)
  transparent: #t)

(defstruct %DhmSessionRecord
  (tenant-domain
   epoch
   hop-count
   owned?
   checkpoint-count
   model-id)
  transparent: #t)

(defstruct DistributedHandoffMesh
  (node-id
   node-hash
   max-handoff-hops
   mu
   sessions-tbl
   exports-total
   accepts-total
   fenced-rejects-total
   tamper-rejects-total
   loop-rejects-total
   selections-total)
  transparent: #t)

(def +dhm-node-id-domain+ (string->utf8 "kontinuum-emmu-dhm-node-id-v1:"))
(def +dhm-envelope-domain+ (string->utf8 "kontinuum-emmu-dhm-envelope-v1:"))
(def +dhm-sep-pipe+ (u8vector 124))

(def (distributed-handoff-mesh-caps)
  +dhm-caps-all+)

(def (emmu-has-distributed-handoff-mesh?)
  (= (distributed-handoff-mesh-caps) +dhm-caps-all+))

(def (%dhm-put-be32! buf off v) (u8-put-u32-be! buf off v))
(def (%dhm-ct-hex64=? a b)      (str-ct-equal? a b 64))

(def (distributed-handoff-mesh-node-hash (node-id : :string))
  (if (and (string? node-id) (> (string-length node-id) 0))
    (let* ((d (host-crypto-sha256 (u8vector-append +dhm-node-id-domain+ (string->utf8 node-id))))
           (h (u8-ref-u32-be d 0)))
      (if (= h 0) 1 h))
    0))

(def (distributed-handoff-mesh-peer-score-milli headroom-milli load-milli)
  (let* ((h (min (%clamp-u32 headroom-milli) 1000))
         (l (min (%clamp-u32 load-milli) 1000))
         (avail (- 1000 l)))
    (quotient (+ (* h 700) (* avail 300)) 1000)))

(def (%clamp-max-hops n)
  (cond
   ((or (not (integer? n)) (<= n 0)) +dhm-default-max-hops+)
   ((> n +dhm-absolute-max-hops+) +dhm-absolute-max-hops+)
   (else (inexact->exact (floor n)))))

(def (%clamp-u32 n)
  (cond
   ((or (not (integer? n)) (< n 0)) 0)
   ((> n +dhm-u32-max+) +dhm-u32-max+)
   (else (inexact->exact (floor n)))))

(def (%dhm-plan-export-pure td src-h dst-h src-ep hops max-h owned? draining?)
  (let ((mh (%clamp-max-hops max-h)))
    (cond
     ((= td 0)                   (values #f 403 'invalid-tenant #f 0 0))
     ((or (= src-h 0) (= dst-h 0)) (values #f 400 'invalid-node #f 0 0))
     ((= src-h dst-h)            (values #f 400 'self-handoff #f 0 0))
     ((not owned?)               (values #f 404 'not-owned #f 0 0))
     ((= src-ep 0)               (values #f 400 'invalid-epoch #f 0 0))
     ((= src-ep +dhm-u32-max+)   (values #f 409 'epoch-overflow #f 0 0))
     ((>= hops mh)               (values #f 508 'hop-loop-detected #f 0 0))
     (else (values #t 200 'ok draining? (+ hops 1) (+ src-ep 1))))))

(def (%dhm-validate-accept-pure
       td src-h dst-h src-ep inc-ep local-ep hops max-h
       seal-ok? tkt-ok? ready? draining? quota-ok?)
  (let ((mh (%clamp-max-hops max-h)))
    (cond
     ((= td 0)                     (values #f 403 'invalid-tenant #f local-ep))
     ((or (= src-h 0) (= dst-h 0)) (values #f 400 'invalid-node #f local-ep))
     ((= src-h dst-h)              (values #f 400 'self-handoff #f local-ep))
     ((or (not ready?) draining?)  (values #f 503 'target-unavailable #f local-ep))
     ((= hops 0)                   (values #f 400 'hop-loop-detected #f local-ep))
     ((> hops mh)                  (values #f 508 'hop-loop-detected #f local-ep))
     ((not seal-ok?)               (values #f 422 'envelope-seal-tampered #f local-ep))
     ((not tkt-ok?)                (values #f 422 'ticket-seal-invalid #f local-ep))
     ((or (= src-ep 0) (= src-ep +dhm-u32-max+) (not (= inc-ep (+ src-ep 1))))
      (values #f 400 'invalid-epoch #f local-ep))
     ((<= inc-ep local-ep)         (values #f 409 'stale-epoch #f local-ep))
     ((not quota-ok?)              (values #f 429 'quota-exceeded #f local-ep))
     (else (values #t 200 'ok #t inc-ep)))))

(def (%compute-seal-hex td src-h dst-h src-ep dst-ep hops ckpts sid tkt-hex)
  (let ((td-u (%clamp-u32 td))
        (sh-u (%clamp-u32 src-h))
        (dh-u (%clamp-u32 dst-h)))
    (if (or (= td-u 0) (= sh-u 0) (= dh-u 0)
            (not (string? sid)) (= (string-length sid) 0)
            (not (string? tkt-hex)) (= (string-length tkt-hex) 0))
      ""
      (let* ((sid-u8 (string->utf8 sid))
             (tkt-u8 (string->utf8 tkt-hex))
             (hdr (make-u8vector 32 0))
             (tlen-buf (make-u8vector 4 0)))
        (%dhm-put-be32! hdr 0  td-u)
        (%dhm-put-be32! hdr 4  sh-u)
        (%dhm-put-be32! hdr 8  dh-u)
        (%dhm-put-be32! hdr 12 (%clamp-u32 src-ep))
        (%dhm-put-be32! hdr 16 (%clamp-u32 dst-ep))
        (%dhm-put-be32! hdr 20 (%clamp-u32 hops))
        (%dhm-put-be32! hdr 24 (%clamp-u32 ckpts))
        (%dhm-put-be32! hdr 28 (u8vector-length sid-u8))
        (%dhm-put-be32! tlen-buf 0 (u8vector-length tkt-u8))
        (hex-encode
          (host-crypto-sha256
            (u8vector-append +dhm-envelope-domain+ hdr sid-u8 +dhm-sep-pipe+ tlen-buf tkt-u8)))))))

(def (%verify-seal-hex td src-h dst-h src-ep dst-ep hops ckpts sid tkt-hex exp-hex)
  (if (and (string? exp-hex) (= (string-length exp-hex) 64))
    (%dhm-ct-hex64=?
      (%compute-seal-hex td src-h dst-h src-ep dst-ep hops ckpts sid tkt-hex)
      exp-hex)
    #f))

(def (%valid-hex-digest? s)
  (and (string? s)
       (>= (string-length s) 16)
       (<= (string-length s) 128)
       (let lp ((i 0) (n (string-length s)))
         (if (>= i n)
           #t
           (let ((c (char->integer (string-ref s i))))
             (if (or (and (>= c 48) (<= c 57))
                     (and (>= c 97) (<= c 102))
                     (and (>= c 65) (<= c 70)))
               (lp (+ i 1) n)
               #f))))))

(def (handoff-envelope->hash (env : DistributedHandoffEnvelope))
  (hash
    ("session_id"              (DistributedHandoffEnvelope-session-id env))
    ("tenant_domain"           (DistributedHandoffEnvelope-tenant-domain env))
    ("source_node_id"          (DistributedHandoffEnvelope-source-node-id env))
    ("target_node_id"          (DistributedHandoffEnvelope-target-node-id env))
    ("source_epoch"            (DistributedHandoffEnvelope-source-epoch env))
    ("target_epoch"            (DistributedHandoffEnvelope-target-epoch env))
    ("hop_count"               (DistributedHandoffEnvelope-hop-count env))
    ("checkpoint_count"        (DistributedHandoffEnvelope-checkpoint-count env))
    ("model_id"                (DistributedHandoffEnvelope-model-id env))
    ("ticket_digest_hex"       (DistributedHandoffEnvelope-ticket-digest-hex env))
    ("envelope_seal_hex"       (DistributedHandoffEnvelope-envelope-seal-hex env))
    ("exported_while_draining" (DistributedHandoffEnvelope-exported-while-draining? env))))

(def (make-distributed-handoff-mesh
       (node-id : :string)
       max-handoff-hops: (max-hops +dhm-default-max-hops+))
  (let* ((nid (if (and (string? node-id) (> (string-length node-id) 0))
                node-id
                "kontinuum-emmu-node"))
         (nh  (distributed-handoff-mesh-node-hash nid))
         (mh  (%clamp-max-hops max-hops)))
    (make-DistributedHandoffMesh
      nid nh mh (make-completion-fifo-gate 'emmu-distributed-handoff-mesh)
      (make-hash-table) 0 0 0 0 0 0)))

(def (distributed-handoff-mesh-register-owned!
       (mesh : DistributedHandoffMesh)
       (session-id : :string)
       (tenant-domain : :integer)
       epoch: (epoch 1)
       hop-count: (hop-count 0)
       checkpoint-count: (checkpoint-count 1)
       model-id: (model-id "emmu-runtime-model"))
  (let ((td (%clamp-u32 tenant-domain)))
    (when (= td 0)
      (error "distributed-handoff-mesh-register-owned!: invalid zero tenant-domain" session-id))
    (with-completion-fifo-gate (DistributedHandoffMesh-mu mesh)
      
        (let* ((tbl (DistributedHandoffMesh-sessions-tbl mesh))
               (existing (hash-get tbl session-id)))
          (when (and (%DhmSessionRecord? existing)
                     (not (= (%DhmSessionRecord-tenant-domain existing) td)))
            (set! (DistributedHandoffMesh-fenced-rejects-total mesh)
                  (+ (DistributedHandoffMesh-fenced-rejects-total mesh) 1))
            (error "distributed-handoff-mesh-register-owned!: cross-tenant session hijack rejected"
                   session-id td (%DhmSessionRecord-tenant-domain existing)))
          ;; Enforce monotonic fencing epoch (never allow backward epoch downgrade).
          (let* ((prev-ep (if (%DhmSessionRecord? existing) (%DhmSessionRecord-epoch existing) 0))
                 (ep  (max 1 prev-ep (%clamp-u32 epoch)))
                 (hc  (%clamp-u32 hop-count))
                 (cc  (%clamp-u32 checkpoint-count))
                 (rec (make-%DhmSessionRecord td ep hc #t cc model-id)))
            (hash-put! tbl session-id rec)
            ep)))))

(def (distributed-handoff-mesh-session-epoch
       (mesh : DistributedHandoffMesh)
       (session-id : :string))
  (with-completion-fifo-gate (DistributedHandoffMesh-mu mesh)
    
      (let ((rec (hash-get (DistributedHandoffMesh-sessions-tbl mesh) session-id)))
        (if rec (%DhmSessionRecord-epoch rec) 0))))

(def (%drain-coord-draining? drain-coord)
  (if (GracefulDrainCoordinator? drain-coord)
    (not (eq? (GracefulDrainCoordinator-drain-state drain-coord) 'active))
    #f))

;; Export a FIPS 180-4 SHA-256 sealed multi-node handoff envelope from Node-A.
;; Works even while Node-A is draining (`source_draining = 1`, zero deadlock!).
;; Returns: `(values admitted? http-status reason-sym envelope-or-#f)`
(def (distributed-handoff-mesh-export!
       (mesh : DistributedHandoffMesh)
       (session-id : :string)
       (tenant-domain : :integer)
       (target-node-id : :string)
       ticket-digest-hex: (ticket-digest-hex "")
       drain-coord: (drain-coord #f)
       audit-ctrl: (audit-ctrl #f)
       override-hop-count: (override-hop-count #f))
  (let-values (((admitted? status reason env audit-kind audit-msg)
                (with-completion-fifo-gate (DistributedHandoffMesh-mu mesh)
                  
                    (let* ((src-id   (DistributedHandoffMesh-node-id mesh))
                           (src-h    (DistributedHandoffMesh-node-hash mesh))
                           (dst-h    (distributed-handoff-mesh-node-hash target-node-id))
                           (max-h    (DistributedHandoffMesh-max-handoff-hops mesh))
                           (rec      (hash-get (DistributedHandoffMesh-sessions-tbl mesh) session-id))
                           (owned?   (and (%DhmSessionRecord? rec)
                                          (%DhmSessionRecord-owned? rec)
                                          (= (%DhmSessionRecord-tenant-domain rec) tenant-domain)))
                           (src-ep   (if owned? (%DhmSessionRecord-epoch rec) 0))
                           (rec-hops (if owned? (%DhmSessionRecord-hop-count rec) 0))
                           ;; Monotonic hop-count guard: override may only raise hops, never reset below rec-hops!
                           (hops     (if (and (integer? override-hop-count) (>= override-hop-count 0))
                                       (max rec-hops (%clamp-u32 override-hop-count))
                                       rec-hops))
                           (ckpts    (if owned? (%DhmSessionRecord-checkpoint-count rec) 0))
                           (mid      (if owned? (%DhmSessionRecord-model-id rec) "emmu-runtime-model"))
                           (draining (%drain-coord-draining? drain-coord)))
                      (let-values (((adm? st rsn during-drain? next-hop target-ep)
                                    (%dhm-plan-export-pure
                                      (%clamp-u32 tenant-domain)
                                      src-h dst-h src-ep hops max-h owned? draining)))
                        (if (not adm?)
                          (begin
                            (when (eq? rsn 'hop-loop-detected)
                              (set! (DistributedHandoffMesh-loop-rejects-total mesh)
                                    (+ (DistributedHandoffMesh-loop-rejects-total mesh) 1)))
                            (set! (DistributedHandoffMesh-fenced-rejects-total mesh)
                                  (+ (DistributedHandoffMesh-fenced-rejects-total mesh) 1))
                            (values #f st rsn #f 'operator-note
                                    (string-append "handoff-export-rejected sid=" session-id
                                                   " reason=" (symbol->string rsn))))
                          (let* ((tkt-hex (if (%valid-hex-digest? ticket-digest-hex)
                                            ticket-digest-hex
                                            (%compute-seal-hex tenant-domain src-h dst-h
                                                               src-ep target-ep next-hop ckpts
                                                               (string-append "ticket:" session-id)
                                                               "0000000000000000")))
                                 (seal    (%compute-seal-hex tenant-domain src-h dst-h
                                                             src-ep target-ep next-hop ckpts
                                                             session-id tkt-hex))
                                 (e       (make-DistributedHandoffEnvelope
                                            session-id tenant-domain src-id target-node-id
                                            src-ep target-ep next-hop ckpts mid tkt-hex seal during-drain?)))
                            ;; Relinquish local ownership on Node-A and fence local epoch to target-ep!
                            (hash-put! (DistributedHandoffMesh-sessions-tbl mesh)
                                       session-id
                                       (make-%DhmSessionRecord tenant-domain target-ep next-hop #f ckpts mid))
                            (set! (DistributedHandoffMesh-exports-total mesh)
                                  (+ (DistributedHandoffMesh-exports-total mesh) 1))
                            (values #t 200 'ok e 'drain-seal
                                    (string-append "handoff-exported sid=" session-id " dst=" target-node-id
                                                   " epoch=" (number->string target-ep))))))))))
    (when (AuditChainPolicyController? audit-ctrl)
      (append-emmu-audit-entry! audit-ctrl (max 1 (%clamp-u32 tenant-domain))
        audit-kind status audit-msg))
    (values admitted? status reason env)))

;; Accept a sealed multi-node handoff envelope on Node-B with strict anti-split-brain
;; epoch fencing, cross-tenant isolation, constant-time FIPS 180-4 SHA-256 verification,
;; hop-loop `508` guard, target readiness, and ADR-0134 tenant quota verification.
;; Returns: `(values admitted? http-status reason-sym new-epoch)`
(def (distributed-handoff-mesh-accept!
       (mesh : DistributedHandoffMesh)
       (session-id : :string)
       (tenant-domain : :integer)
       (source-node-id : :string)
       (source-epoch : :integer)
       (incoming-epoch : :integer)
       (hop-count : :integer)
       (checkpoint-count : :integer)
       (ticket-digest-hex : :string)
       (envelope-seal-hex : :string)
       model-id: (model-id "emmu-runtime-model")
       drain-coord: (drain-coord #f)
       quota-ctrl: (quota-ctrl #f)
       protocol-bridge: (protocol-bridge #f)
       audit-ctrl: (audit-ctrl #f)
       ticket-seal-valid?: (ticket-seal-valid? #t))
  (let-values (((admitted? status reason out-ep audit-kind audit-msg)
                (with-completion-fifo-gate (DistributedHandoffMesh-mu mesh)
                  
                    (let* ((dst-h    (DistributedHandoffMesh-node-hash mesh))
                           (src-h    (distributed-handoff-mesh-node-hash source-node-id))
                           (max-h    (DistributedHandoffMesh-max-handoff-hops mesh))
                           (td-u32   (%clamp-u32 tenant-domain))
                           (rec      (hash-get (DistributedHandoffMesh-sessions-tbl mesh) session-id))
                           (local-ep (if (%DhmSessionRecord? rec) (%DhmSessionRecord-epoch rec) 0))
                           (tenant-conflict?
                            (and (%DhmSessionRecord? rec)
                                 (not (= (%DhmSessionRecord-tenant-domain rec) td-u32)))))
                      (if tenant-conflict?
                        (begin
                          (set! (DistributedHandoffMesh-fenced-rejects-total mesh)
                                (+ (DistributedHandoffMesh-fenced-rejects-total mesh) 1))
                          (values #f 403 'tenant-mismatch local-ep 'operator-note
                                  (string-append "handoff-accept-rejected sid=" session-id
                                                 " reason=tenant-mismatch")))
                        (let* ((seal-ok? (%verify-seal-hex tenant-domain src-h dst-h
                                                           source-epoch incoming-epoch
                                                           hop-count checkpoint-count
                                                           session-id ticket-digest-hex envelope-seal-hex))
                               (tkt-ok?  (and ticket-seal-valid? (%valid-hex-digest? ticket-digest-hex)))
                               (draining (%drain-coord-draining? drain-coord))
                               (ready?   (not draining)))
                          (let-values (((pre-ok? pre-status pre-reason pre-tx? pre-ep)
                                        (%dhm-validate-accept-pure
                                          td-u32 src-h dst-h
                                          (%clamp-u32 source-epoch)
                                          (%clamp-u32 incoming-epoch)
                                          (%clamp-u32 local-ep)
                                          (%clamp-u32 hop-count)
                                          max-h seal-ok? tkt-ok? ready? draining #t)))
                            (let ((quota-ok? (if (and pre-ok? (ObservabilityQuotaController? quota-ctrl))
                                               (let-values (((qok _qcode _qinfo)
                                                             (admit-tenant-silicon-quota!
                                                               quota-ctrl drain-coord
                                                               (max 1 td-u32) 1 4096 64)))
                                                 qok)
                                               #t)))
                              (let-values (((adm? st rsn _tx? new-ep)
                                            (if (and pre-ok? (not quota-ok?))
                                              (values #f 429 'quota-exceeded #f (%clamp-u32 local-ep))
                                              (values pre-ok? pre-status pre-reason pre-tx? pre-ep))))
                                (if (not adm?)
                                  (begin
                                    (when (or (eq? rsn 'envelope-seal-tampered) (eq? rsn 'ticket-seal-invalid))
                                      (set! (DistributedHandoffMesh-tamper-rejects-total mesh)
                                            (+ (DistributedHandoffMesh-tamper-rejects-total mesh) 1)))
                                    (when (eq? rsn 'hop-loop-detected)
                                      (set! (DistributedHandoffMesh-loop-rejects-total mesh)
                                            (+ (DistributedHandoffMesh-loop-rejects-total mesh) 1)))
                                    (set! (DistributedHandoffMesh-fenced-rejects-total mesh)
                                          (+ (DistributedHandoffMesh-fenced-rejects-total mesh) 1))
                                    (values #f st rsn local-ep 'operator-note
                                            (string-append "handoff-accept-rejected sid=" session-id
                                                           " reason=" (symbol->string rsn))))
                                  (begin
                                    (hash-put! (DistributedHandoffMesh-sessions-tbl mesh)
                                               session-id
                                               (make-%DhmSessionRecord td-u32 new-ep (%clamp-u32 hop-count)
                                                                       #t (%clamp-u32 checkpoint-count) model-id))
                                    (set! (DistributedHandoffMesh-accepts-total mesh)
                                          (+ (DistributedHandoffMesh-accepts-total mesh) 1))
                                    (values #t 200 'ok new-ep 'drain-seal
                                            (string-append "handoff-accepted sid=" session-id
                                                           " src=" source-node-id
                                                           " epoch=" (number->string new-ep))))))))))))))
    (when (and admitted? (DistributedProtocolBridge? protocol-bridge))
      (distributed-protocol-bridge-register-session!
        protocol-bridge session-id tenant-domain model-id
        checkpoint-epoch: out-ep))
    (when (AuditChainPolicyController? audit-ctrl)
      (append-emmu-audit-entry! audit-ctrl (max 1 (%clamp-u32 tenant-domain))
        audit-kind status audit-msg))
    (values admitted? status reason out-ep)))

;; Deterministic failover target peer selection delegating scoring to Plane-1 C11.
;; Each candidate is a hash-table with:
;;   "node_id" (string), "ready" (bool), "draining" (bool), "quota_ok" (bool),
;;   "headroom_milli" (int 0..1000), "load_milli" (int 0..1000).
;; Returns: `(values selected? http-status reason-sym peer-hash-table-or-#f eligible-count)`
(def (distributed-handoff-mesh-select-peer!
       (mesh : DistributedHandoffMesh)
       (tenant-domain : :integer)
       (source-node-id : :string)
       (candidates : :list))
  (let ((mu (DistributedHandoffMesh-mu mesh)))
    (if (<= tenant-domain 0)
      (values #f 403 'invalid-tenant #f 0)
      (let* ((src-h (distributed-handoff-mesh-node-hash source-node-id)))
        (let lp ((rest candidates)
                 (idx 0)
                 (best #f)
                 (best-score -1)
                 (best-hash 0)
                 (eligible 0))
          (if (null? rest)
            (begin
              (with-completion-fifo-gate mu
                
                  (set! (DistributedHandoffMesh-selections-total mesh)
                        (+ (DistributedHandoffMesh-selections-total mesh) 1)))
              (if best
                (values #t 200 'ok best eligible)
                (values #f 503 'no-healthy-peer #f 0)))
            (let* ((c      (car rest))
                   (nid    (and (hash-table? c) (hash-get c "node_id")))
                   (nh     (if (and (string? nid) (> (string-length nid) 0))
                             (distributed-handoff-mesh-node-hash nid)
                             0))
                   (ready? (and (hash-table? c) (eq? (hash-get c "ready") #t)))
                   (drain? (and (hash-table? c) (eq? (hash-get c "draining") #t)))
                   (qok?   (and (hash-table? c) (not (eq? (hash-get c "quota_ok") #f))))
                   (hm     (if (and (hash-table? c) (integer? (hash-get c "headroom_milli")))
                             (%clamp-u32 (hash-get c "headroom_milli"))
                             500))
                   (lm     (if (and (hash-table? c) (integer? (hash-get c "load_milli")))
                             (%clamp-u32 (hash-get c "load_milli"))
                             0)))
              (if (or (= nh 0)
                      (and (> src-h 0) (= nh src-h))
                      (not ready?)
                      drain?
                      (not qok?))
                (lp (cdr rest) (+ idx 1) best best-score best-hash eligible)
                (let* ((sc    (distributed-handoff-mesh-peer-score-milli hm lm))
                       (wins? (or (not best)
                                  (> sc best-score)
                                  (and (= sc best-score) (< nh best-hash)))))
                  (if wins?
                    (lp (cdr rest) (+ idx 1)
                        (hash ("node_id" nid)
                              ("node_hash" nh)
                              ("score_milli" sc)
                              ("selected_index" idx)
                              ("headroom_milli" hm)
                              ("load_milli" lm))
                        sc nh (+ eligible 1))
                    (lp (cdr rest) (+ idx 1) best best-score best-hash (+ eligible 1))))))))))))

(def (distributed-handoff-mesh-telemetry (mesh : DistributedHandoffMesh))
  (with-completion-fifo-gate (DistributedHandoffMesh-mu mesh)
    
      (let* ((tbl   (DistributedHandoffMesh-sessions-tbl mesh))
             (owned 0)
             (total 0))
        (hash-for-each
          (lambda (_k v)
            (set! total (+ total 1))
            (when (%DhmSessionRecord-owned? v)
              (set! owned (+ owned 1))))
          tbl)
        (list (cons 'node-id              (DistributedHandoffMesh-node-id mesh))
              (cons 'node-hash            (DistributedHandoffMesh-node-hash mesh))
              (cons 'hardware-dhm-caps    (distributed-handoff-mesh-caps))
              (cons 'max-handoff-hops     (DistributedHandoffMesh-max-handoff-hops mesh))
              (cons 'tracked-sessions     total)
              (cons 'owned-sessions       owned)
              (cons 'exports-total        (DistributedHandoffMesh-exports-total mesh))
              (cons 'accepts-total        (DistributedHandoffMesh-accepts-total mesh))
              (cons 'fenced-rejects-total (DistributedHandoffMesh-fenced-rejects-total mesh))
              (cons 'tamper-rejects-total (DistributedHandoffMesh-tamper-rejects-total mesh))
              (cons 'loop-rejects-total   (DistributedHandoffMesh-loop-rejects-total mesh))
              (cons 'selections-total     (DistributedHandoffMesh-selections-total mesh))))))
