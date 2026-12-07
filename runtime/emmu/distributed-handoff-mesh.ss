;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 Pure Hexagonal Runtime Feature for ADR-0141:
;;;   EMMU Distributed json-proto Multi-Node Handoff Mesh, Anti-Split-Brain
;;;   Epoch Fencing, Bounded Hop-Loop Prevention & Deterministic Failover
;;;   Target Selection (`Runtime.emmu +distributed-handoff-mesh`).
;;;
;;; Architectural Guarantees:
;;;   - Zero external sibling static imports outside `runtime/emmu/*` and
;;;     `csrc/ffi-distributed-handoff-mesh` (Lever E).
;;;   - Zero hardcoded model names or layer counts; zero env-var reads.
;;;   - All export/accept fencing, hop-loop `508` prevention, peer scoring,
;;;     and FIPS 180-4 SHA-256 envelope sealing/verification delegate directly
;;;     to Plane-1 pure C11 (`policy_bits == 0`).
;;;   - Thread-safe True-SMP mutex protecting per-session monotonic epoch
;;;     fencing ledger and cluster handoff counters.

(import :tao3k/kontinuum/csrc/ffi-distributed-handoff-mesh
        :tao3k/kontinuum/runtime/emmu/graceful-drain-checkpoint
        :tao3k/kontinuum/runtime/emmu/observability-quota-drain
        :tao3k/kontinuum/runtime/emmu/audit-chain-policy-reload
        :tao3k/kontinuum/runtime/emmu/distributed-protocol-bridge)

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

(def (distributed-handoff-mesh-caps)
  (c-kont-dhm-hardware-caps))

(def (emmu-has-distributed-handoff-mesh?)
  (= (c-kont-dhm-hardware-caps) +dhm-caps-all+))

(def (distributed-handoff-mesh-node-hash (node-id : :string))
  (if (and (string? node-id) (> (string-length node-id) 0))
    (c-kont-dhm-node-hash node-id)
    0))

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

(def (%reason-code->symbol rc)
  (case rc
    ((0)  'ok)
    ((1)  'invalid-tenant)
    ((2)  'invalid-node)
    ((3)  'self-handoff)
    ((4)  'not-owned)
    ((5)  'invalid-epoch)
    ((6)  'stale-epoch)
    ((7)  'epoch-overflow)
    ((8)  'hop-loop-detected)
    ((9)  'envelope-seal-tampered)
    ((10) 'ticket-seal-invalid)
    ((11) 'target-unavailable)
    ((12) 'quota-exceeded)
    ((13) 'no-healthy-peer)
    (else 'rejected-unknown)))

(def (%unpack-export packed)
  (let ((admitted     (= (bitwise-and packed 1) 1))
        (http-status  (bitwise-and (arithmetic-shift packed -1) #x3FF))
        (reason-code  (bitwise-and (arithmetic-shift packed -11) #xF))
        (during-drain (= (bitwise-and (arithmetic-shift packed -15) 1) 1))
        (next-hop     (bitwise-and (arithmetic-shift packed -16) #xFF))
        (target-epoch (bitwise-and (arithmetic-shift packed -24) #xFFFFFFFF)))
    (values admitted http-status (%reason-code->symbol reason-code)
            during-drain next-hop target-epoch)))

(def (%unpack-accept packed)
  (let ((admitted      (= (bitwise-and packed 1) 1))
        (http-status   (bitwise-and (arithmetic-shift packed -1) #x3FF))
        (reason-code   (bitwise-and (arithmetic-shift packed -11) #xF))
        (transferred?  (= (bitwise-and (arithmetic-shift packed -15) 1) 1))
        (new-epoch     (bitwise-and (arithmetic-shift packed -24) #xFFFFFFFF)))
    (values admitted http-status (%reason-code->symbol reason-code)
            transferred? new-epoch)))

(def (%u8vec->hex-str u8 len)
  (let ((s (make-string len)))
    (let lp ((i 0))
      (if (< i len)
        (begin
          (string-set! s i (integer->char (u8vector-ref u8 i)))
          (lp (+ i 1)))
        s))))

(def (%compute-seal-hex td src-h dst-h src-ep dst-ep hops ckpts sid tkt-hex)
  (let* ((buf (make-u8vector 65 0))
         (ok  (c-kont-dhm-compute-envelope-seal
                (%clamp-u32 td) (%clamp-u32 src-h) (%clamp-u32 dst-h)
                (%clamp-u32 src-ep) (%clamp-u32 dst-ep)
                (%clamp-u32 hops) (%clamp-u32 ckpts)
                sid tkt-hex buf)))
    (if (= ok 1) (%u8vec->hex-str buf 64) "")))

(def (%verify-seal-hex td src-h dst-h src-ep dst-ep hops ckpts sid tkt-hex exp-hex)
  (if (and (string? exp-hex) (= (string-length exp-hex) 64))
    (= (c-kont-dhm-verify-envelope-seal
         (%clamp-u32 td) (%clamp-u32 src-h) (%clamp-u32 dst-h)
         (%clamp-u32 src-ep) (%clamp-u32 dst-ep)
         (%clamp-u32 hops) (%clamp-u32 ckpts)
         sid tkt-hex exp-hex)
       1)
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
      nid nh mh (make-mutex 'emmu-distributed-handoff-mesh)
      (make-hash-table) 0 0 0 0 0 0)))

(def (distributed-handoff-mesh-register-owned!
       (mesh : DistributedHandoffMesh)
       (session-id : :string)
       (tenant-domain : :integer)
       epoch: (epoch 1)
       hop-count: (hop-count 0)
       checkpoint-count: (checkpoint-count 1)
       model-id: (model-id "emmu-runtime-model"))
  (let ((mu (DistributedHandoffMesh-mu mesh)))
    (mutex-lock! mu)
    (with-catch
      (lambda (e) (mutex-unlock! mu) (raise e))
      (lambda ()
        (let* ((ep  (max 1 (%clamp-u32 epoch)))
               (hc  (%clamp-u32 hop-count))
               (cc  (%clamp-u32 checkpoint-count))
               (rec (make-%DhmSessionRecord (%clamp-u32 tenant-domain) ep hc #t cc model-id)))
          (hash-put! (DistributedHandoffMesh-sessions-tbl mesh) session-id rec)
          (mutex-unlock! mu)
          ep)))))

(def (distributed-handoff-mesh-session-epoch
       (mesh : DistributedHandoffMesh)
       (session-id : :string))
  (let ((mu (DistributedHandoffMesh-mu mesh)))
    (mutex-lock! mu)
    (with-catch
      (lambda (e) (mutex-unlock! mu) (raise e))
      (lambda ()
        (let* ((rec (hash-get (DistributedHandoffMesh-sessions-tbl mesh) session-id))
               (ep  (if rec (%DhmSessionRecord-epoch rec) 0)))
          (mutex-unlock! mu)
          ep)))))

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
  (let ((mu (DistributedHandoffMesh-mu mesh)))
    (mutex-lock! mu)
    (with-catch
      (lambda (e) (mutex-unlock! mu) (raise e))
      (lambda ()
        (let* ((src-id   (DistributedHandoffMesh-node-id mesh))
               (src-h    (DistributedHandoffMesh-node-hash mesh))
               (dst-h    (distributed-handoff-mesh-node-hash target-node-id))
               (max-h    (DistributedHandoffMesh-max-handoff-hops mesh))
               (rec      (hash-get (DistributedHandoffMesh-sessions-tbl mesh) session-id))
               (owned?   (and (%DhmSessionRecord? rec)
                              (%DhmSessionRecord-owned? rec)
                              (= (%DhmSessionRecord-tenant-domain rec) tenant-domain)))
               (src-ep   (if owned? (%DhmSessionRecord-epoch rec) 0))
               (hops     (cond
                          ((and (integer? override-hop-count) (>= override-hop-count 0))
                           (%clamp-u32 override-hop-count))
                          (owned? (%DhmSessionRecord-hop-count rec))
                          (else 0)))
               (ckpts    (if owned? (%DhmSessionRecord-checkpoint-count rec) 0))
               (mid      (if owned? (%DhmSessionRecord-model-id rec) "emmu-runtime-model"))
               (draining (%drain-coord-draining? drain-coord))
               (packed   (c-kont-dhm-plan-export-packed
                           (%clamp-u32 tenant-domain)
                           src-h dst-h src-ep hops max-h
                           (if owned? 1 0)
                           (if draining 1 0)
                           ckpts)))
          (let-values (((admitted? status reason during-drain? next-hop target-ep)
                        (%unpack-export packed)))
            (if (not admitted?)
              (begin
                (when (eq? reason 'hop-loop-detected)
                  (set! (DistributedHandoffMesh-loop-rejects-total mesh)
                        (+ (DistributedHandoffMesh-loop-rejects-total mesh) 1)))
                (set! (DistributedHandoffMesh-fenced-rejects-total mesh)
                      (+ (DistributedHandoffMesh-fenced-rejects-total mesh) 1))
                (mutex-unlock! mu)
                (when (AuditChainPolicyController? audit-ctrl)
                  (append-emmu-audit-entry! audit-ctrl (max 1 (%clamp-u32 tenant-domain))
                    'operator-note status
                    (string-append "handoff-export-rejected sid=" session-id
                                   " reason=" (symbol->string reason))))
                (values #f status reason #f))
              (let* ((tkt-hex (if (%valid-hex-digest? ticket-digest-hex)
                                ticket-digest-hex
                                ;; Derive deterministic 64-hex fallback digest bound to drain epoch
                                (%compute-seal-hex tenant-domain src-h dst-h
                                                   src-ep target-ep next-hop ckpts
                                                   (string-append "ticket:" session-id)
                                                   "0000000000000000")))
                     (seal    (%compute-seal-hex tenant-domain src-h dst-h
                                                 src-ep target-ep next-hop ckpts
                                                 session-id tkt-hex))
                     (env     (make-DistributedHandoffEnvelope
                                session-id tenant-domain src-id target-node-id
                                src-ep target-ep next-hop ckpts mid tkt-hex seal during-drain?)))
                ;; Relinquish local ownership on Node-A and fence local epoch to target-ep!
                (hash-put! (DistributedHandoffMesh-sessions-tbl mesh)
                           session-id
                           (make-%DhmSessionRecord tenant-domain target-ep next-hop #f ckpts mid))
                (set! (DistributedHandoffMesh-exports-total mesh)
                      (+ (DistributedHandoffMesh-exports-total mesh) 1))
                (mutex-unlock! mu)
                (when (AuditChainPolicyController? audit-ctrl)
                  (append-emmu-audit-entry! audit-ctrl tenant-domain
                    'drain-seal 200
                    (string-append "handoff-exported sid=" session-id " dst=" target-node-id
                                   " epoch=" (number->string target-ep))))
                (values #t 200 'ok env)))))))))

;; Accept a sealed multi-node handoff envelope on Node-B with strict anti-split-brain
;; epoch fencing, constant-time FIPS 180-4 SHA-256 verification, hop-loop `508`
;; guard, target readiness, and ADR-0134 tenant quota verification.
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
  (let ((mu (DistributedHandoffMesh-mu mesh)))
    (mutex-lock! mu)
    (with-catch
      (lambda (e) (mutex-unlock! mu) (raise e))
      (lambda ()
        (let* ((dst-id   (DistributedHandoffMesh-node-id mesh))
               (dst-h    (DistributedHandoffMesh-node-hash mesh))
               (src-h    (distributed-handoff-mesh-node-hash source-node-id))
               (max-h    (DistributedHandoffMesh-max-handoff-hops mesh))
               (rec      (hash-get (DistributedHandoffMesh-sessions-tbl mesh) session-id))
               (local-ep (if (%DhmSessionRecord? rec) (%DhmSessionRecord-epoch rec) 0))
               (seal-ok? (%verify-seal-hex tenant-domain src-h dst-h
                                           source-epoch incoming-epoch
                                           hop-count checkpoint-count
                                           session-id ticket-digest-hex envelope-seal-hex))
               (tkt-ok?  (and ticket-seal-valid? (%valid-hex-digest? ticket-digest-hex)))
               (draining (%drain-coord-draining? drain-coord))
               (ready?   (not draining))
               ;; Pre-check all cryptographic, node, hop-loop & epoch-fencing gates BEFORE
               ;; charging target tenant quota (prevents DoS quota-exhaustion via tampered/replayed envelopes!).
               (pre-packed (c-kont-dhm-validate-accept-packed
                             (%clamp-u32 tenant-domain)
                             src-h dst-h
                             (%clamp-u32 source-epoch)
                             (%clamp-u32 incoming-epoch)
                             (%clamp-u32 local-ep)
                             (%clamp-u32 hop-count)
                             max-h
                             (if seal-ok? 1 0)
                             (if tkt-ok? 1 0)
                             (if ready? 1 0)
                             (if draining 1 0)
                             1))
               (pre-ok?  (= (bitwise-and pre-packed 1) 1))
               (quota-ok? (if (and pre-ok? (ObservabilityQuotaController? quota-ctrl))
                            (let-values (((qok _qcode _qinfo)
                                          (admit-tenant-silicon-quota!
                                            quota-ctrl drain-coord
                                            (max 1 (%clamp-u32 tenant-domain))
                                            1 4096 64)))
                              qok)
                            #t))
               (packed   (if (and pre-ok? (not quota-ok?))
                           (c-kont-dhm-validate-accept-packed
                             (%clamp-u32 tenant-domain)
                             src-h dst-h
                             (%clamp-u32 source-epoch)
                             (%clamp-u32 incoming-epoch)
                             (%clamp-u32 local-ep)
                             (%clamp-u32 hop-count)
                             max-h
                             (if seal-ok? 1 0)
                             (if tkt-ok? 1 0)
                             (if ready? 1 0)
                             (if draining 1 0)
                             0)
                           pre-packed)))
          (let-values (((admitted? status reason _tx? new-ep)
                        (%unpack-accept packed)))
            (if (not admitted?)
              (begin
                (when (or (eq? reason 'envelope-seal-tampered) (eq? reason 'ticket-seal-invalid))
                  (set! (DistributedHandoffMesh-tamper-rejects-total mesh)
                        (+ (DistributedHandoffMesh-tamper-rejects-total mesh) 1)))
                (when (eq? reason 'hop-loop-detected)
                  (set! (DistributedHandoffMesh-loop-rejects-total mesh)
                        (+ (DistributedHandoffMesh-loop-rejects-total mesh) 1)))
                (set! (DistributedHandoffMesh-fenced-rejects-total mesh)
                      (+ (DistributedHandoffMesh-fenced-rejects-total mesh) 1))
                (mutex-unlock! mu)
                (when (AuditChainPolicyController? audit-ctrl)
                  (append-emmu-audit-entry! audit-ctrl (max 1 (%clamp-u32 tenant-domain))
                    'operator-note status
                    (string-append "handoff-accept-rejected sid=" session-id
                                   " reason=" (symbol->string reason))))
                (values #f status reason local-ep))
              (begin
                (hash-put! (DistributedHandoffMesh-sessions-tbl mesh)
                           session-id
                           (make-%DhmSessionRecord tenant-domain new-ep (%clamp-u32 hop-count)
                                                   #t (%clamp-u32 checkpoint-count) model-id))
                (set! (DistributedHandoffMesh-accepts-total mesh)
                      (+ (DistributedHandoffMesh-accepts-total mesh) 1))
                (mutex-unlock! mu)
                ;; Promote transferred session to hot EMMU resident on Node-B's protocol bridge!
                (when (DistributedProtocolBridge? protocol-bridge)
                  (distributed-protocol-bridge-register-session!
                    protocol-bridge session-id tenant-domain model-id
                    checkpoint-epoch: new-ep))
                (when (AuditChainPolicyController? audit-ctrl)
                  (append-emmu-audit-entry! audit-ctrl tenant-domain
                    'drain-seal 200
                    (string-append "handoff-accepted sid=" session-id " src=" source-node-id
                                   " epoch=" (number->string new-ep))))
                (values #t 200 'ok new-ep)))))))))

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
              (mutex-lock! mu)
              (set! (DistributedHandoffMesh-selections-total mesh)
                    (+ (DistributedHandoffMesh-selections-total mesh) 1))
              (mutex-unlock! mu)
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
                (let* ((sc    (c-kont-dhm-peer-score-milli hm lm))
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
  (let ((mu (DistributedHandoffMesh-mu mesh)))
    (mutex-lock! mu)
    (with-catch
      (lambda (e) (mutex-unlock! mu) (raise e))
      (lambda ()
        (let* ((tbl   (DistributedHandoffMesh-sessions-tbl mesh))
               (owned 0)
               (total 0))
          (hash-for-each
            (lambda (_k v)
              (set! total (+ total 1))
              (when (%DhmSessionRecord-owned? v)
                (set! owned (+ owned 1))))
            tbl)
          (let ((out (list (cons 'node-id              (DistributedHandoffMesh-node-id mesh))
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
                           (cons 'selections-total     (DistributedHandoffMesh-selections-total mesh)))))
            (mutex-unlock! mu)
            out))))))
