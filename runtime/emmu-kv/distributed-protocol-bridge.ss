;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 Pure Hexagonal Runtime Feature for ADR-0139:
;;;   EMMU Unified Distributed json-proto Protocol Bridge, Cluster Cache-Affinity
;;;   Probe & Cloud Control-Plane Convergence
;;;   (`Runtime.emmu +distributed-protocol-bridge`).
;;;
;;; Strictly ZERO sibling static imports outside `runtime/emmu-kv/*`, ZERO server
;;; imports, ZERO hardcoded model names, ZERO env-var reads, ZERO OpenSSL.

(import (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops hex-encode)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops u8-put-u32-be! u8-put-u64-be!)
        :tao3k/kontinuum/runtime/emmu-kv/durable-streaming-checkpoint
        :tao3k/kontinuum/runtime/emmu-kv/graceful-drain-checkpoint
        :tao3k/kontinuum/runtime/emmu-kv/observability-quota-drain
        :tao3k/kontinuum/runtime/emmu-kv/audit-chain-policy-reload
        (only-in :tao3k/kontinuum/std/contracts/host-crypto-ensemble-port-capability host-crypto-sha256))

(export distributed-protocol-bridge-caps
        emmu-has-distributed-protocol-bridge?
        DistributedSessionAffinity
        DistributedSessionAffinity?
        DistributedSessionAffinity-session-id
        DistributedSessionAffinity-tenant-domain
        DistributedSessionAffinity-model-family
        DistributedSessionAffinity-prompt-cache-key
        DistributedSessionAffinity-checkpoint-epoch
        DistributedProtocolBridge
        DistributedProtocolBridge?
        DistributedProtocolBridge-node-id
        DistributedProtocolBridge-max-protocols
        DistributedProtocolBridge-same-model-weight-milli
        DistributedProtocolBridge-spectral-bridge-weight-milli
        DistributedProtocolBridge-inflight-penalty-milli
        make-distributed-protocol-bridge
        distributed-protocol-bridge-set-node-id!
        distributed-protocol-bridge-register-session!
        distributed-protocol-bridge-compute-fingerprint
        distributed-protocol-bridge-probe-affinity!
        distributed-protocol-bridge-negotiate!
        distributed-protocol-bridge-validate-extension!
        distributed-protocol-bridge-telemetry)

(def +dpb-caps-all+ 31)
(def +dpb-max-milli-weight+ 10000)
(def +dpb-max-session-id-len+ 256)
(def +dpb-default-max-protocols+ 64)
(def +dpb-default-same-model-milli+ 1000)
(def +dpb-default-spectral-bridge-milli+ 850)
(def +dpb-default-inflight-penalty-milli+ 100)

(def (distributed-protocol-bridge-caps)
  +dpb-caps-all+)

(def (emmu-has-distributed-protocol-bridge?)
  (= (distributed-protocol-bridge-caps) +dpb-caps-all+))

;;; Pure Gerbil-Scheme deterministic contracts (ADR-0153: zero C, zero FFI).

(def (%dpb-clamp-u32 v)
  (cond ((not (integer? v)) 0)
        ((< v 0) 0)
        ((> v 4294967295) 4294967295)
        (else v)))

(def (%dpb-penalized-score-milli base-w inflight pen-w)
  (let* ((base (min (%dpb-clamp-u32 base-w) +dpb-max-milli-weight+))
         (pen  (* (%dpb-clamp-u32 inflight)
                  (min (%dpb-clamp-u32 pen-w) +dpb-max-milli-weight+))))
    (if (>= pen base) 0 (- base pen))))

(def (%dpb-eval-affinity-pure
       node-ready draining ckpt-res same-fam xm-ok tenant-ok
       inflight t-act t-max same-w spec-w pen-w)
  (cond
   ((or (= node-ready 0) (not (= draining 0)))
    (values 200 'draining-unavailable 'route-other-draining 0 #f #t))
   ((and (> t-max 0) (>= t-act t-max))
    (values 200 'quota-saturated 'route-other-quota 0 #f #f))
   ((or (= ckpt-res 0) (= tenant-ok 0))
    (values 200 'cold-miss 'route-any 0 #f #f))
   ((not (= same-fam 0))
    (values 200 'hot-emmu-resident 'route-local
            (%dpb-penalized-score-milli same-w inflight pen-w) #t #f))
   ((not (= xm-ok 0))
    (values 200 'cross-model-spectral-bridge 'route-local-spectral-bridge
            (%dpb-penalized-score-milli spec-w inflight pen-w) #t #f))
   (else
    (values 200 'cold-miss 'route-any 0 #f #f))))

(def (%dpb-op-allowed-during-drain? op)
  (or (eq? op 'checkpoint-telemetry)
      (eq? op 'drain-handoff)
      (eq? op 'audit-verify)
      (eq? op 'policy-telemetry)))

(def (%dpb-op-requires-quota? op)
  (or (eq? op 'quota-admit)
      (eq? op 'session-register)))

(def (%dpb-negotiate-pure
       proto-found? node-ready draining quota-exc? req-caps node-caps op tenant-domain)
  (let ((op-code (%op-sym->code op)))
    (cond
     ((<= tenant-domain 0)
      (values 403 'rejected-tenant 0 0 #f))
     ((not proto-found?)
      (values 404 'rejected-protocol 0 0 #f))
     ((or (< op-code 1) (> op-code 7))
      (values 400 'rejected-operation 0 0 #f))
     ((and (or (= node-ready 0) (not (= draining 0)))
           (not (%dpb-op-allowed-during-drain? op)))
      (values 503 'rejected-draining 0 0 #f))
     ((and quota-exc? (%dpb-op-requires-quota? op))
      (values 429 'rejected-quota 0 0 #f))
     (else
      (let* ((rc (bitwise-and (%dpb-clamp-u32 req-caps) #xffffffff))
             (nc (bitwise-and (%dpb-clamp-u32 node-caps) #xffffffff))
             (granted (bitwise-and rc nc))
             (missing (bitwise-and rc (bitwise-not nc))))
        (if (not (= missing 0))
          (values 422 'rejected-caps granted missing #f)
          (values 200 'admitted granted 0 #t)))))))

(def (%dpb-validate-extension-pure
       schema-valid? id-nonempty? parent-found? overwrite? cur-count max-p)
  (cond
   ((not schema-valid?)  (values 400 'rejected-schema #f))
   ((not id-nonempty?)   (values 400 'rejected-id #f))
   ((not parent-found?)  (values 400 'rejected-parent #f))
   ((and (not overwrite?) (or (<= max-p 0) (>= cur-count max-p)))
    (values 409 'rejected-capacity #f))
   (else                 (values 200 'admitted #t))))

(def (%locality-code->sym (c : :fixnum))
  (cond
   ((= c 1) 'hot-emmu-resident)
   ((= c 2) 'cross-model-spectral-bridge)
   ((= c 3) 'draining-unavailable)
   ((= c 4) 'quota-saturated)
   (else 'cold-miss)))

(def (%locality-sym->wire sym)
  (cond
   ((eq? sym 'hot-emmu-resident)           "hot_emmu_resident")
   ((eq? sym 'cross-model-spectral-bridge) "cross_model_spectral_bridge")
   ((eq? sym 'draining-unavailable)        "draining_unavailable")
   ((eq? sym 'quota-saturated)             "quota_saturated")
   (else                                   "cold_miss")))

(def (%action-code->sym (c : :fixnum))
  (cond
   ((= c 1) 'route-local)
   ((= c 2) 'route-local-spectral-bridge)
   ((= c 3) 'route-other-draining)
   ((= c 4) 'route-other-quota)
   (else 'route-any)))

(def (%action-sym->wire sym)
  (cond
   ((eq? sym 'route-local)                 "route_local")
   ((eq? sym 'route-local-spectral-bridge) "route_local_spectral_bridge")
   ((eq? sym 'route-other-draining)        "route_other_draining")
   ((eq? sym 'route-other-quota)           "route_other_quota")
   (else                                   "route_any")))

(def (%verdict-code->sym (c : :fixnum))
  (cond
   ((= c 0) 'admitted)
   ((= c 1) 'rejected-tenant)
   ((= c 2) 'rejected-protocol)
   ((= c 3) 'rejected-operation)
   ((= c 4) 'rejected-draining)
   ((= c 5) 'rejected-quota)
   ((= c 6) 'rejected-caps)
   (else 'rejected-operation)))

(def (%ext-verdict-code->sym (c : :fixnum))
  (cond
   ((= c 0) 'admitted)
   ((= c 1) 'rejected-schema)
   ((= c 2) 'rejected-id)
   ((= c 3) 'rejected-parent)
   ((= c 4) 'rejected-capacity)
   (else 'rejected-schema)))

(def (%op-sym->code op)
  (cond
   ((eq? op 'checkpoint-telemetry) 1)
   ((eq? op 'drain-handoff)        2)
   ((eq? op 'quota-admit)          3)
   ((eq? op 'audit-verify)         4)
   ((eq? op 'policy-telemetry)     5)
   ((eq? op 'policy-reload)        6)
   ((eq? op 'session-register)     7)
   (else                           0)))

;; Model-agnostic family extraction: lowercase prefix before '-', '/', ':', or space.
;; Zero hardcoded model names.
(def (%extract-model-family (model-id : :string))
  (let* ((s (string-downcase model-id))
         (n (string-length s)))
    (let loop ((i 0))
      (if (>= i n)
        (if (= n 0) "generic" s)
        (let ((ch (string-ref s i)))
          (if (or (char=? ch #\-) (char=? ch #\/) (char=? ch #\:) (char=? ch #\space))
            (if (> i 0) (substring s 0 i) "generic")
            (loop (+ i 1))))))))

(def (%utf8->ascii-u8vec (s : :string))
  (string->utf8 s))

(def (%u8vec-ascii->string (u : :u8vector) (len : :fixnum))
  (let ((out (make-string len #\0)))
    (let loop ((i 0))
      (if (>= i len)
        out
        (begin
          (string-set! out i (integer->char (u8vector-ref u i)))
          (loop (+ i 1)))))))

(def (%with-bridge-lock br thunk)
  (with-completion-fifo-gate (DistributedProtocolBridge-mu br)
    (thunk)))

(defstruct DistributedSessionAffinity
  (session-id tenant-domain model-family prompt-cache-key checkpoint-epoch)
  final: #t)

(defstruct DistributedProtocolBridge
  (mu node-id max-protocols
   same-model-weight-milli spectral-bridge-weight-milli inflight-penalty-milli
   sessions-by-id sessions-by-cache-key
   probes-total hot-hits-total spectral-hits-total cold-misses-total
   cross-tenant-blocked-total drain-failovers-total quota-steers-total
   negotiations-total negotiations-admitted negotiations-rejected
   extensions-admitted extensions-rejected)
  final: #t)

(def (make-distributed-protocol-bridge
       (node-id : :string := "kontinuum-emmu-node")
       max-protocols: (max-protocols +dpb-default-max-protocols+)
       same-model-weight-milli: (same-w +dpb-default-same-model-milli+)
       spectral-bridge-weight-milli: (spec-w +dpb-default-spectral-bridge-milli+)
       inflight-penalty-milli: (pen-w +dpb-default-inflight-penalty-milli+))
  (make-DistributedProtocolBridge
    (make-completion-fifo-gate 'distributed-protocol-bridge)
    (if (> (string-length node-id) 0) node-id "kontinuum-emmu-node")
    (if (and (integer? max-protocols) (> max-protocols 0)) max-protocols +dpb-default-max-protocols+)
    (if (and (integer? same-w) (>= same-w 0)) same-w +dpb-default-same-model-milli+)
    (if (and (integer? spec-w) (>= spec-w 0)) spec-w +dpb-default-spectral-bridge-milli+)
    (if (and (integer? pen-w) (>= pen-w 0)) pen-w +dpb-default-inflight-penalty-milli+)
    (make-hash-table)
    (make-hash-table)
    0 0 0 0 0 0 0 0 0 0 0 0))

(def (distributed-protocol-bridge-set-node-id! (br : DistributedProtocolBridge) (nid : :string))
  (%with-bridge-lock br
    (lambda ()
      (when (> (string-length nid) 0)
        (set! (DistributedProtocolBridge-node-id br) nid))
      (DistributedProtocolBridge-node-id br))))

(def (%dpb-put-be32! buf off v) (u8-put-u32-be! buf off v))
(def (%dpb-put-be64! buf off v) (u8-put-u64-be! buf off v))

(def +dpb-fp-domain-sep+
  (u8vector 75 79 78 84 45 69 77 77 85 45 68 80 66 45 70 80 45 86 49 0))

(def (distributed-protocol-bridge-compute-fingerprint
       (tenant-domain : :integer)
       (checkpoint-epoch : :integer)
       (policy-epoch : :integer)
       (session-id : :string))
  (let* ((sid-u8 (%utf8->ascii-u8vec session-id))
         (sid-len (u8vector-length sid-u8)))
    (if (or (<= tenant-domain 0) (> sid-len +dpb-max-session-id-len+))
      ""
      (let ((hdr (make-u8vector 24 0)))
        (%dpb-put-be32! hdr 0  (%dpb-clamp-u32 tenant-domain))
        (%dpb-put-be64! hdr 4  (if (>= checkpoint-epoch 0) checkpoint-epoch 0))
        (%dpb-put-be64! hdr 12 (if (>= policy-epoch 0) policy-epoch 0))
        (%dpb-put-be32! hdr 20 sid-len)
        (substring (hex-encode (host-crypto-sha256 (u8vector-append +dpb-fp-domain-sep+ hdr sid-u8))) 0 16)))))

(def (%tenant-cache-lookup-key (tenant-domain : :integer) (cache-key : :string))
  (string-append (number->string tenant-domain) "::" cache-key))

(def (distributed-protocol-bridge-register-session!
       (br : DistributedProtocolBridge)
       (session-id : :string)
       (tenant-domain : :integer)
       (model-id : :string)
       prompt-cache-key: (prompt-cache-key "")
       checkpoint-epoch: (checkpoint-epoch 1))
  (let* ((sid-len (if (string? session-id) (string-length session-id) 0))
         (eff-ep  (if (and (integer? checkpoint-epoch) (>= checkpoint-epoch 0))
                    checkpoint-epoch 1)))
    (if (or (<= tenant-domain 0) (= sid-len 0) (> sid-len +dpb-max-session-id-len+))
      #f
      (let* ((fam (if (string? model-id) (%extract-model-family model-id) "generic"))
             (ck  (if (string? prompt-cache-key) prompt-cache-key ""))
             (rec (make-DistributedSessionAffinity
                    session-id
                    tenant-domain
                    fam
                    ck
                    eff-ep)))
        (%with-bridge-lock br
          (lambda ()
            (let* ((by-id (DistributedProtocolBridge-sessions-by-id br))
                   (by-ck (DistributedProtocolBridge-sessions-by-cache-key br))
                   (prev  (hash-get by-id session-id)))
              (if (and prev
                       (or (not (= (DistributedSessionAffinity-tenant-domain prev) tenant-domain))
                           (< eff-ep (DistributedSessionAffinity-checkpoint-epoch prev))))
                #f
                (begin
                  (when (and prev
                             (> (string-length (DistributedSessionAffinity-prompt-cache-key prev)) 0)
                             (not (string=? (DistributedSessionAffinity-prompt-cache-key prev) ck)))
                    (hash-remove! by-ck
                      (%tenant-cache-lookup-key
                        tenant-domain
                        (DistributedSessionAffinity-prompt-cache-key prev))))
                  (hash-put! by-id session-id rec)
                  (when (> (string-length ck) 0)
                    (hash-put! by-ck
                               (%tenant-cache-lookup-key tenant-domain ck)
                               rec))
                  rec)))))))))

(def (%find-session-locked br tenant-domain session-id cache-key)
  (let ((by-id (DistributedProtocolBridge-sessions-by-id br))
        (by-ck (DistributedProtocolBridge-sessions-by-cache-key br)))
    (cond
     ((and (string? session-id) (> (string-length session-id) 0))
      (hash-get by-id session-id))
     ((and (string? cache-key) (> (string-length cache-key) 0) (> tenant-domain 0))
      (hash-get by-ck (%tenant-cache-lookup-key tenant-domain cache-key)))
     (else #f))))

(def (%extract-quota-metrics quota-ctrl tenant-domain)
  (if (ObservabilityQuotaController? quota-ctrl)
    (let* ((tel   (observability-quota-telemetry quota-ctrl #f #f))
           (max-s (ObservabilityQuotaController-max-sessions-per-tenant quota-ctrl))
           (tents (let ((p (assq 'tenants tel))) (if p (cdr p) '())))
           (t-row (let loop ((xs tents))
                    (cond
                     ((null? xs) #f)
                     ((= (cdr (assq 'tenant-domain (car xs))) tenant-domain) (car xs))
                     (else (loop (cdr xs))))))
           (t-act (if t-row (cdr (assq 'active-sessions t-row)) 0))
           (g-act (let loop ((xs tents) (acc 0))
                    (if (null? xs)
                      acc
                      (loop (cdr xs) (+ acc (cdr (assq 'active-sessions (car xs)))))))))
      (values g-act t-act max-s))
    (values 0 0 0)))

(def (%extract-drain-flags drain-coord)
  (if (GracefulDrainCoordinator? drain-coord)
    (let* ((held? (GracefulDrainCoordinator-lock-held? drain-coord))
           (st    (GracefulDrainCoordinator-drain-state drain-coord))
           (ep    (GracefulDrainCoordinator-writer-fence-epoch drain-coord))
           (rdy?  (and held? (eq? st 'active)))
           (drn?  (not (eq? st 'active))))
      (values (if rdy? 1 0) (if drn? 1 0) ep))
    (values 1 0 1)))

(def (%extract-policy-epoch audit-ctrl)
  (if (AuditChainPolicyController? audit-ctrl)
    (values (AuditChainPolicyController-policy-epoch audit-ctrl)
            (AuditChainPolicyController-entries-total audit-ctrl))
    (values 1 0)))

;; Evaluate live EMMU Silicon cache-affinity probe via Plane-1 pure-C11 contract.
(def (distributed-protocol-bridge-probe-affinity!
       (br : DistributedProtocolBridge)
       (tenant-domain : :integer)
       (model-id : :string)
       session-id: (session-id "")
       prompt-cache-key: (prompt-cache-key "")
       cross-model-bridge-enabled?: (cross-model-enabled? #t)
       drain-coord: (drain-coord #f)
       quota-ctrl: (quota-ctrl #f)
       audit-ctrl: (audit-ctrl #f))
  (let-values (((node-ready draining fence-epoch) (%extract-drain-flags drain-coord))
               ((global-inflight tenant-active tenant-max) (%extract-quota-metrics quota-ctrl tenant-domain))
               ((policy-epoch audit-seq) (%extract-policy-epoch audit-ctrl)))
    (let ((req-fam (%extract-model-family (if (string? model-id) model-id ""))))
      (%with-bridge-lock br
        (lambda ()
          (let* ((rec (and (or (> (string-length session-id) 0)
                               (> (string-length prompt-cache-key) 0))
                           (%find-session-locked br tenant-domain session-id prompt-cache-key)))
                 (ckpt-res    (if (DistributedSessionAffinity? rec) 1 0))
                 (tenant-ok   (if (and (DistributedSessionAffinity? rec)
                                       (> tenant-domain 0)
                                       (= (DistributedSessionAffinity-tenant-domain rec) tenant-domain))
                                1 0))
                 (same-fam    (if (and (= tenant-ok 1)
                                       (string=? (DistributedSessionAffinity-model-family rec) req-fam))
                                1 0))
                 (xm-ok       (if (and (= tenant-ok 1) (= same-fam 0) cross-model-enabled?) 1 0)))
            (let-values (((http-st loc-sym act-sym score-milli res-out slp-out)
                          (%dpb-eval-affinity-pure
                            node-ready draining ckpt-res same-fam xm-ok tenant-ok
                            global-inflight tenant-active tenant-max
                            (DistributedProtocolBridge-same-model-weight-milli br)
                            (DistributedProtocolBridge-spectral-bridge-weight-milli br)
                            (DistributedProtocolBridge-inflight-penalty-milli br))))
              (let* ((ckpt-ep     (if (and res-out (DistributedSessionAffinity? rec))
                                    (DistributedSessionAffinity-checkpoint-epoch rec)
                                    fence-epoch))
                     (eff-sid     (if (and res-out (DistributedSessionAffinity? rec))
                                    (DistributedSessionAffinity-session-id rec)
                                    session-id))
                     (aff-key     (if res-out
                                    (string-append "t" (number->string tenant-domain) ":"
                                                   (if (> (string-length prompt-cache-key) 0)
                                                     prompt-cache-key eff-sid))
                                    ""))
                     (fp          (if (and res-out (> tenant-domain 0))
                                    (distributed-protocol-bridge-compute-fingerprint
                                      tenant-domain ckpt-ep policy-epoch eff-sid)
                                    "")))
                (set! (DistributedProtocolBridge-probes-total br)
                      (+ (DistributedProtocolBridge-probes-total br) 1))
                (cond
                 ((eq? loc-sym 'hot-emmu-resident)
                  (set! (DistributedProtocolBridge-hot-hits-total br)
                        (+ (DistributedProtocolBridge-hot-hits-total br) 1)))
                 ((eq? loc-sym 'cross-model-spectral-bridge)
                  (set! (DistributedProtocolBridge-spectral-hits-total br)
                        (+ (DistributedProtocolBridge-spectral-hits-total br) 1)))
                 ((eq? loc-sym 'draining-unavailable)
                  (set! (DistributedProtocolBridge-drain-failovers-total br)
                        (+ (DistributedProtocolBridge-drain-failovers-total br) 1)))
                 ((eq? loc-sym 'quota-saturated)
                  (set! (DistributedProtocolBridge-quota-steers-total br)
                        (+ (DistributedProtocolBridge-quota-steers-total br) 1)))
                 (else
                  (set! (DistributedProtocolBridge-cold-misses-total br)
                        (+ (DistributedProtocolBridge-cold-misses-total br) 1))))
                (when (and (= ckpt-res 1) (= tenant-ok 0))
                  (set! (DistributedProtocolBridge-cross-tenant-blocked-total br)
                        (+ (DistributedProtocolBridge-cross-tenant-blocked-total br) 1)))
                `((http-status . ,http-st)
                  (node-id . ,(DistributedProtocolBridge-node-id br))
                  (model-family . ,req-fam)
                  (resident? . ,res-out)
                  (is-sleeping? . ,slp-out)
                  (locality . ,loc-sym)
                  (locality-wire . ,(%locality-sym->wire loc-sym))
                  (action . ,act-sym)
                  (action-wire . ,(%action-sym->wire act-sym))
                  (score-milli . ,score-milli)
                  (affinity-score . ,(/ (exact->inexact score-milli) 1000.0))
                  (cache-affinity-key . ,aff-key)
                  (cluster-fingerprint . ,fp)
                  (active-inflight . ,global-inflight)
                  (checkpoint-epoch . ,ckpt-ep)
                  (policy-epoch . ,policy-epoch)
                  (audit-chain-seq . ,audit-seq))))))))))

;; Plane-1 fail-closed capability negotiation & unified cloud operation envelope check.
(def (distributed-protocol-bridge-negotiate!
       (br : DistributedProtocolBridge)
       (tenant-domain : :integer)
       (protocol-found? : :boolean)
       operation
       required-caps: (required-caps 0)
       drain-coord: (drain-coord #f)
       quota-ctrl: (quota-ctrl #f)
       audit-ctrl: (audit-ctrl #f))
  (let-values (((node-ready draining _fence-ep) (%extract-drain-flags drain-coord))
               ((_g-act tenant-active tenant-max) (%extract-quota-metrics quota-ctrl tenant-domain)))
    (let* ((quota-exc? (and (> tenant-max 0) (>= tenant-active tenant-max)))
           (req-caps   (if (and (integer? required-caps) (>= required-caps 0)) required-caps 0))
           (node-caps  (distributed-protocol-bridge-caps))
           (td         (if (and (integer? tenant-domain) (> tenant-domain 0)) tenant-domain 0)))
      (let-values (((http-st verdict granted missing admitted?)
                    (%dpb-negotiate-pure
                      protocol-found? node-ready draining quota-exc? req-caps node-caps operation td)))
        (%with-bridge-lock br
          (lambda ()
            (set! (DistributedProtocolBridge-negotiations-total br)
                  (+ (DistributedProtocolBridge-negotiations-total br) 1))
            (if admitted?
              (set! (DistributedProtocolBridge-negotiations-admitted br)
                    (+ (DistributedProtocolBridge-negotiations-admitted br) 1))
              (set! (DistributedProtocolBridge-negotiations-rejected br)
                    (+ (DistributedProtocolBridge-negotiations-rejected br) 1)))))
        (let ((audit-res
               (if (and (AuditChainPolicyController? audit-ctrl)
                        (integer? tenant-domain)
                        (> tenant-domain 0))
                 (append-emmu-audit-entry!
                   audit-ctrl
                   tenant-domain
                   (if admitted? 'operator-note 'quota-reject)
                   http-st
                   (string-append "dpb-negotiate:"
                                  (if (symbol? operation) (symbol->string operation) "unknown")
                                  ":" (symbol->string verdict)))
                 #f)))
          `((admitted? . ,admitted?)
            (http-status . ,http-st)
            (verdict . ,verdict)
            (operation . ,operation)
            (granted-caps . ,granted)
            (missing-caps . ,missing)
            (node-caps . ,node-caps)
            (node-id . ,(DistributedProtocolBridge-node-id br))
            (audit-seq . ,(if audit-res (cdr (assq 'seq audit-res)) 0))
            (audit-hash . ,(if audit-res (cdr (assq 'entry-hash audit-res)) ""))))))))

;; Pure Gerbil-Scheme bounded declarative json-proto extension load gate + audit entry.
(def (distributed-protocol-bridge-validate-extension!
       (br : DistributedProtocolBridge)
       (tenant-domain : :integer)
       (schema-valid? : :boolean)
       (protocol-id-nonempty? : :boolean)
       (parent-found? : :boolean)
       (is-overwrite? : :boolean)
       (current-count : :integer)
       protocol-id: (protocol-id "")
       audit-ctrl: (audit-ctrl #f))
  (let ((max-p (DistributedProtocolBridge-max-protocols br)))
    (let-values (((http-st verdict admitted?)
                  (%dpb-validate-extension-pure
                    schema-valid? protocol-id-nonempty? parent-found? is-overwrite?
                    (if (>= current-count 0) current-count 0) max-p)))
      (%with-bridge-lock br
        (lambda ()
          (if admitted?
            (set! (DistributedProtocolBridge-extensions-admitted br)
                  (+ (DistributedProtocolBridge-extensions-admitted br) 1))
            (set! (DistributedProtocolBridge-extensions-rejected br)
                  (+ (DistributedProtocolBridge-extensions-rejected br) 1)))))
      (let ((audit-res
             (if (and (AuditChainPolicyController? audit-ctrl)
                      (integer? tenant-domain)
                      (> tenant-domain 0))
               (append-emmu-audit-entry!
                 audit-ctrl
                 tenant-domain
                 (if admitted? 'policy-reload 'operator-note)
                 http-st
                 (string-append "dpb-protocol-load:"
                                (if (string? protocol-id) protocol-id "")
                                ":" (symbol->string verdict)))
               #f)))
        `((admitted? . ,admitted?)
          (http-status . ,http-st)
          (verdict . ,verdict)
          (max-protocols . ,max-p)
          (audit-seq . ,(if audit-res (cdr (assq 'seq audit-res)) 0))
          (audit-hash . ,(if audit-res (cdr (assq 'entry-hash audit-res)) "")))))))

(def (distributed-protocol-bridge-telemetry (br : DistributedProtocolBridge))
  (%with-bridge-lock br
    (lambda ()
      `((hardware-dpb-caps . ,(distributed-protocol-bridge-caps))
        (node-id . ,(DistributedProtocolBridge-node-id br))
        (max-protocols . ,(DistributedProtocolBridge-max-protocols br))
        (registered-sessions . ,(hash-length (DistributedProtocolBridge-sessions-by-id br)))
        (probes-total . ,(DistributedProtocolBridge-probes-total br))
        (hot-hits-total . ,(DistributedProtocolBridge-hot-hits-total br))
        (spectral-hits-total . ,(DistributedProtocolBridge-spectral-hits-total br))
        (cold-misses-total . ,(DistributedProtocolBridge-cold-misses-total br))
        (cross-tenant-blocked-total . ,(DistributedProtocolBridge-cross-tenant-blocked-total br))
        (drain-failovers-total . ,(DistributedProtocolBridge-drain-failovers-total br))
        (quota-steers-total . ,(DistributedProtocolBridge-quota-steers-total br))
        (negotiations-total . ,(DistributedProtocolBridge-negotiations-total br))
        (negotiations-admitted . ,(DistributedProtocolBridge-negotiations-admitted br))
        (negotiations-rejected . ,(DistributedProtocolBridge-negotiations-rejected br))
        (extensions-admitted . ,(DistributedProtocolBridge-extensions-admitted br))
        (extensions-rejected . ,(DistributedProtocolBridge-extensions-rejected br))))))
