;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 Pure Hexagonal Runtime Feature for ADR-0139:
;;;   EMMU Unified Distributed json-proto Protocol Bridge, Cluster Cache-Affinity
;;;   Probe & Cloud Control-Plane Convergence
;;;   (`Runtime.emmu +distributed-protocol-bridge`).
;;;
;;; Strictly ZERO sibling static imports outside `runtime/emmu/*`, ZERO server
;;; imports, ZERO hardcoded model names, ZERO env-var reads, ZERO OpenSSL.

(import :tao3k/kontinuum/csrc/ffi-distributed-protocol-bridge
        :tao3k/kontinuum/runtime/emmu/durable-streaming-checkpoint
        :tao3k/kontinuum/runtime/emmu/graceful-drain-checkpoint
        :tao3k/kontinuum/runtime/emmu/observability-quota-drain
        :tao3k/kontinuum/runtime/emmu/audit-chain-policy-reload)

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
(def +dpb-default-max-protocols+ 64)
(def +dpb-default-same-model-milli+ 1000)
(def +dpb-default-spectral-bridge-milli+ 850)
(def +dpb-default-inflight-penalty-milli+ 100)

(def (distributed-protocol-bridge-caps)
  (c-kont-dpb-cap-mask))

(def (emmu-has-distributed-protocol-bridge?)
  (= (distributed-protocol-bridge-caps) +dpb-caps-all+))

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
  (let ((mu (DistributedProtocolBridge-mu br)))
    (mutex-lock! mu)
    (with-catch
      (lambda (e) (mutex-unlock! mu) (raise e))
      (lambda ()
        (let ((r (thunk)))
          (mutex-unlock! mu)
          r)))))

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
    (make-mutex 'distributed-protocol-bridge)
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

(def (distributed-protocol-bridge-compute-fingerprint
       (tenant-domain : :integer)
       (checkpoint-epoch : :integer)
       (policy-epoch : :integer)
       (session-id : :string))
  (let* ((sid-u8 (%utf8->ascii-u8vec session-id))
         (out-u8 (make-u8vector 16 0))
         (rc     (c-kont-dpb-cluster-fingerprint
                   (if (> tenant-domain 0) tenant-domain 0)
                   (if (>= checkpoint-epoch 0) checkpoint-epoch 0)
                   (if (>= policy-epoch 0) policy-epoch 0)
                   sid-u8
                   out-u8)))
    (if (= rc 0)
      (%u8vec-ascii->string out-u8 16)
      "")))

(def (%tenant-cache-lookup-key (tenant-domain : :integer) (cache-key : :string))
  (string-append (number->string tenant-domain) "::" cache-key))

(def (distributed-protocol-bridge-register-session!
       (br : DistributedProtocolBridge)
       (session-id : :string)
       (tenant-domain : :integer)
       (model-id : :string)
       prompt-cache-key: (prompt-cache-key "")
       checkpoint-epoch: (checkpoint-epoch 1))
  (let* ((fam (if (string? model-id) (%extract-model-family model-id) "generic"))
         (ck  (if (string? prompt-cache-key) prompt-cache-key ""))
         (rec (make-DistributedSessionAffinity
                session-id
                tenant-domain
                fam
                ck
                (if (and (integer? checkpoint-epoch) (>= checkpoint-epoch 0))
                  checkpoint-epoch 1))))
    (%with-bridge-lock br
      (lambda ()
        (hash-put! (DistributedProtocolBridge-sessions-by-id br) session-id rec)
        (when (> (string-length ck) 0)
          (hash-put! (DistributedProtocolBridge-sessions-by-cache-key br)
                     (%tenant-cache-lookup-key tenant-domain ck)
                     rec))
        rec))))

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
                 (xm-ok       (if (and (= tenant-ok 1) (= same-fam 0) cross-model-enabled?) 1 0))
                 (in12        (u64vector
                                node-ready
                                draining
                                ckpt-res
                                same-fam
                                xm-ok
                                tenant-ok
                                global-inflight
                                tenant-active
                                tenant-max
                                (DistributedProtocolBridge-same-model-weight-milli br)
                                (DistributedProtocolBridge-spectral-bridge-weight-milli br)
                                (DistributedProtocolBridge-inflight-penalty-milli br)))
                 (out6        (make-u64vector 6 0))
                 (rc          (c-kont-dpb-evaluate-affinity-probe in12 out6))
                 (http-st     (if (= rc 0) (u64vector-ref out6 0) 500))
                 (loc-code    (if (= rc 0) (u64vector-ref out6 1) 0))
                 (act-code    (if (= rc 0) (u64vector-ref out6 2) 0))
                 (score-milli (if (= rc 0) (u64vector-ref out6 3) 0))
                 (res-out     (and (= rc 0) (= (u64vector-ref out6 4) 1)))
                 (slp-out     (and (= rc 0) (= (u64vector-ref out6 5) 1)))
                 (loc-sym     (%locality-code->sym loc-code))
                 (act-sym     (%action-code->sym act-code))
                 (ckpt-ep     (if (and res-out (DistributedSessionAffinity? rec))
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
              (audit-chain-seq . ,audit-seq))))))))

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
    (let* ((op-code    (%op-sym->code operation))
           (quota-exc  (if (and (> tenant-max 0) (>= tenant-active tenant-max)) 1 0))
           (req-caps   (if (and (integer? required-caps) (>= required-caps 0)) required-caps 0))
           (node-caps  (distributed-protocol-bridge-caps))
           (in8        (u64vector
                         (if protocol-found? 1 0)
                         node-ready
                         draining
                         quota-exc
                         req-caps
                         node-caps
                         op-code
                         (if (and (integer? tenant-domain) (> tenant-domain 0)) tenant-domain 0)))
           (out5       (make-u64vector 5 0))
           (rc         (c-kont-dpb-negotiate-protocol in8 out5))
           (http-st    (if (= rc 0) (u64vector-ref out5 0) 500))
           (verdict    (%verdict-code->sym (if (= rc 0) (u64vector-ref out5 1) 3)))
           (granted    (if (= rc 0) (u64vector-ref out5 2) 0))
           (missing    (if (= rc 0) (u64vector-ref out5 3) req-caps))
           (admitted?  (and (= rc 0) (= (u64vector-ref out5 4) 1))))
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
          (audit-hash . ,(if audit-res (cdr (assq 'entry-hash audit-res)) "")))))))

;; Plane-1 bounded declarative json-proto extension load gate + audit entry.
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
  (let* ((max-p     (DistributedProtocolBridge-max-protocols br))
         (in6       (u64vector
                      (if schema-valid? 1 0)
                      (if protocol-id-nonempty? 1 0)
                      (if parent-found? 1 0)
                      (if is-overwrite? 1 0)
                      (if (>= current-count 0) current-count 0)
                      max-p))
         (out3      (make-u64vector 3 0))
         (rc        (c-kont-dpb-validate-extension-load in6 out3))
         (http-st   (if (= rc 0) (u64vector-ref out3 0) 400))
         (verdict   (%ext-verdict-code->sym (if (= rc 0) (u64vector-ref out3 1) 1)))
         (admitted? (and (= rc 0) (= (u64vector-ref out3 2) 1))))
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
        (audit-hash . ,(if audit-res (cdr (assq 'entry-hash audit-res)) ""))))))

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
