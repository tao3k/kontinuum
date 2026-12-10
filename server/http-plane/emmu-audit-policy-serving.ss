;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-3 Modular Live IoC Serving Adapter for ADR-0136:
;;;   EMMU Tamper-Evident FIPS 180-4 SHA-256 Hash-Chained Operational Audit
;;;   Trail & Async-Signal-Safe POSIX SIGHUP Zero-Downtime Policy Hot-Reload.
;;;
;;; Exposes 4 composable IoC routes (routed via `emmu-unified-serving-plane.ss`,
;;; Island-2 of `server/delta-strata/microkernel-serving.ss`, and live loopback
;;; TCP/HTTP1.1 `unified-http-listener.ss`):
;;;   - `POST /v1/emmu/audit/append`
;;;   - `GET  /v1/emmu/audit/verify`
;;;   - `POST /v1/emmu/policy/reload`
;;;   - `GET  /v1/emmu/policy/telemetry`

(import (only-in :std/sync/atomic
                 make-atomic-box atomic-box-ref atomic-box-set! memory-order)
        (only-in :std/sync/mutex-guard with-owned-mutex-wait)
        :tao3k/kontinuum/runtime/emmu/observability-quota-drain
        :tao3k/kontinuum/runtime/emmu/audit-chain-policy-reload
        :tao3k/kontinuum/server/http-plane/emmu-observability-quota-serving
        (only-in :tao3k/kontinuum/server/http-plane/route-contract
                 +rc-max-u32+ +rc-max-ts-ms+ rc-opt-exact-int rc-any-invalid?)
        :tao3k/kontinuum/server/delta-strata/dag-sealing)

(export dispatch-emmu-audit-policy-route
        reset-emmu-audit-policy-serving!
        current-emmu-audit-policy-controller)

(def *acpr-serving-mu* (make-mutex 'acpr-serving-state))
(def *acpr-serving-ctrl-box* (make-atomic-box #f))
(def *acpr-default-dir* "/tmp/kontinuum-emmu-audit-default")

(def (%acpr-json (ok? : :boolean) (code : :fixnum) ht)
  (let ((cp (hash-copy ht)))
    (hash-put! cp "ok" ok?)
    (values code "application/json" (tl-to-json cp))))

(def (%json-str j k default)
  (let ((v (hash-get j k)))
    (if (string? v) v default)))

(def (%json-event-kind j default)
  (let ((v (hash-get j "event_kind")))
    (cond
     ((equal? v "quota-admit")   'quota-admit)
     ((equal? v "quota-reject")  'quota-reject)
     ((equal? v "policy-reload") 'policy-reload)
     ((equal? v "sighup-reload") 'sighup-reload)
     ((equal? v "drain-seal")    'drain-seal)
     ((equal? v "operator-note") 'operator-note)
     (else default))))

(def (current-emmu-audit-policy-controller)
  (let ((cur (atomic-box-ref *acpr-serving-ctrl-box* (memory-order acquire))))
    (if (AuditChainPolicyController? cur)
      cur
      (with-owned-mutex-wait *acpr-serving-mu*
        (let ((cur2 (atomic-box-ref *acpr-serving-ctrl-box* (memory-order acquire))))
          (if (AuditChainPolicyController? cur2)
            cur2
            (let ((c (make-audit-chain-policy-controller *acpr-default-dir*)))
              (atomic-box-set! *acpr-serving-ctrl-box* c (memory-order release))
              c)))))))

(def (reset-emmu-audit-policy-serving!
       audit-dir: (audit-dir #f)
       policy-epoch: (policy-epoch 1)
       max-sessions: (max-sessions 4)
       max-bytes: (max-bytes (* 64 1024 1024))
       max-tokens: (max-tokens 16384)
       max-audit-bytes: (max-audit-bytes (* 4 1024 1024)))
  (reset-emmu-sighup-count!)
  (with-owned-mutex-wait *acpr-serving-mu*
    (let ((dir (or audit-dir *acpr-default-dir*)))
      (let ((p1 (path-expand "emmu-audit.jsonl" dir))
            (p2 (path-expand "emmu-audit.jsonl.1" dir)))
        (when (file-exists? p1) (delete-file p1))
        (when (file-exists? p2) (delete-file p2)))
      (let ((c (make-audit-chain-policy-controller
                 dir
                 policy-epoch: policy-epoch
                 max-sessions: max-sessions
                 max-bytes: max-bytes
                 max-tokens: max-tokens
                 max-audit-bytes: max-audit-bytes)))
        (atomic-box-set! *acpr-serving-ctrl-box* c (memory-order release))
        (void)))))

(def (%verify->hash v)
  (hash ("hardware_acpr_caps" (audit-chain-policy-reload-caps))
        ("valid" (cdr (assq 'valid? v)))
        ("status" (symbol->string (cdr (assq 'status v))))
        ("http_status" (cdr (assq 'http-status v)))
        ("entries_verified" (cdr (assq 'entries-verified v)))
        ("failed_seq" (cdr (assq 'failed-seq v)))
        ("tail_hash" (cdr (assq 'tail-hash v)))))

(def (%reload->hash r)
  (let ((ht (hash ("hardware_acpr_caps" (audit-chain-policy-reload-caps))
                  ("applied" (cdr (assq 'applied? r)))
                  ("status" (symbol->string (cdr (assq 'status r))))
                  ("http_status" (cdr (assq 'http-status r)))
                  ("policy_epoch" (cdr (assq 'policy-epoch r)))
                  ("max_sessions" (cdr (assq 'max-sessions r)))
                  ("max_bytes" (cdr (assq 'max-bytes r)))
                  ("max_tokens" (cdr (assq 'max-tokens r)))
                  ("max_audit_bytes" (cdr (assq 'max-audit-bytes r)))
                  ("audit_seq" (cdr (assq 'audit-seq r)))
                  ("audit_hash" (cdr (assq 'audit-hash r))))))
    (when (assq 'triggered? r)
      (hash-put! ht "sighup_triggered" (cdr (assq 'triggered? r))))
    (when (assq 'sighup-count r)
      (hash-put! ht "sighup_count" (cdr (assq 'sighup-count r))))
    (when (assq 'delta-signals r)
      (hash-put! ht "delta_signals" (cdr (assq 'delta-signals r))))
    ht))

(def (dispatch-emmu-audit-policy-route (method : :string)
                                       (path : :string)
                                       (body : :string)
                                       firewall-quarantined?-fn: (fw-fn #f))
  (let ((ctrl (current-emmu-audit-policy-controller)))
    (cond
     ;; GET /v1/emmu/audit/verify
     ((and (string=? method "GET") (string=? path "/v1/emmu/audit/verify"))
      (let* ((v    (verify-emmu-audit-chain ctrl))
             (code (cdr (assq 'http-status v)))
             (ok?  (cdr (assq 'valid? v))))
        (%acpr-json ok? code (%verify->hash v))))

     ;; GET /v1/emmu/policy/telemetry
     ((and (string=? method "GET") (string=? path "/v1/emmu/policy/telemetry"))
      (let ((t (audit-chain-policy-telemetry ctrl)))
        (%acpr-json #t 200
                    (hash ("hardware_acpr_caps" (cdr (assq 'hardware-acpr-caps t)))
                          ("policy_epoch" (cdr (assq 'policy-epoch t)))
                          ("max_sessions" (cdr (assq 'max-sessions t)))
                          ("max_bytes" (cdr (assq 'max-bytes t)))
                          ("max_tokens" (cdr (assq 'max-tokens t)))
                          ("max_audit_bytes" (cdr (assq 'max-audit-bytes t)))
                          ("cur_file_bytes" (cdr (assq 'cur-file-bytes t)))
                          ("entries_total" (cdr (assq 'entries-total t)))
                          ("rotations_total" (cdr (assq 'rotations-total t)))
                          ("reloads_applied" (cdr (assq 'reloads-applied t)))
                          ("reloads_rejected" (cdr (assq 'reloads-rejected t)))
                          ("sighup_count" (cdr (assq 'sighup-count t)))
                          ("sighup_seen_count" (cdr (assq 'sighup-seen-count t)))
                          ("last_seq" (cdr (assq 'last-seq t)))
                          ("tail_hash" (cdr (assq 'tail-hash t)))))))

     ;; POST /v1/emmu/audit/append
     ((and (string=? method "POST") (string=? path "/v1/emmu/audit/append"))
      (let ((j (tl-parse-json body)))
        (if (not (hash-table? j))
          (%acpr-json #f 400 (hash ("error" "invalid-json-body")))
          (let ((tenant (rc-opt-exact-int j "tenant_domain" 0 0 +rc-max-u32+)))
            (cond
             ((or (eq? tenant 'invalid) (<= tenant 0))
              (%acpr-json #f 403 (hash ("error" "forbidden-zero-tenant-domain"))))
             ((and fw-fn (fw-fn tenant))
              (%acpr-json #f 403 (hash ("error" "tenant-firewall-quarantined")
                                       ("tenant_domain" tenant))))
             (else
              (let ((hstat (rc-opt-exact-int j "http_status" 200 100 599)))
                (if (eq? hstat 'invalid)
                  (%acpr-json #f 400 (hash ("error" "invalid-audit-params")))
                  (let* ((kind   (%json-event-kind j 'operator-note))
                         (detail (%json-str j "detail" "audit-event"))
                         (rec    (append-emmu-audit-entry! ctrl tenant kind hstat detail)))
                    (%acpr-json #t 200
                                (hash ("hardware_acpr_caps" (audit-chain-policy-reload-caps))
                                      ("seq" (cdr (assq 'seq rec)))
                                      ("policy_epoch" (cdr (assq 'policy-epoch rec)))
                                      ("tenant_domain" (cdr (assq 'tenant-domain rec)))
                                      ("event_kind" (symbol->string (cdr (assq 'event-kind rec))))
                                      ("http_status" (cdr (assq 'http-status rec)))
                                      ("payload_digest" (cdr (assq 'payload-digest rec)))
                                      ("prev_hash" (cdr (assq 'prev-hash rec)))
                                      ("entry_hash" (cdr (assq 'entry-hash rec)))
                                      ("rotated" (cdr (assq 'rotated? rec)))
                                      ("rotations_total" (cdr (assq 'rotations-total rec)))
                                      ("file_bytes" (cdr (assq 'file-bytes rec))))))))))))))

     ;; POST /v1/emmu/policy/reload
     ((and (string=? method "POST") (string=? path "/v1/emmu/policy/reload"))
      (let ((j (tl-parse-json body)))
        (if (not (hash-table? j))
          (%acpr-json #f 400 (hash ("error" "invalid-json-body")))
          (let ((tenant (rc-opt-exact-int j "tenant_domain" 0 0 +rc-max-u32+)))
            (cond
             ((or (eq? tenant 'invalid) (<= tenant 0))
              (%acpr-json #f 403 (hash ("error" "forbidden-zero-tenant-domain"))))
             ((and fw-fn (fw-fn tenant))
              (%acpr-json #f 403 (hash ("error" "tenant-firewall-quarantined")
                                       ("tenant_domain" tenant))))
             (else
              (let* ((qctrl (current-emmu-observability-quota-controller))
                     (ms    (rc-opt-exact-int j "max_sessions" (AuditChainPolicyController-max-sessions ctrl) 0 +rc-max-ts-ms+))
                     (mb    (rc-opt-exact-int j "max_bytes" (AuditChainPolicyController-max-bytes ctrl) 0 +rc-max-ts-ms+))
                     (mt    (rc-opt-exact-int j "max_tokens" (AuditChainPolicyController-max-tokens ctrl) 0 +rc-max-ts-ms+))
                     (ma    (rc-opt-exact-int j "max_audit_bytes" (AuditChainPolicyController-max-audit-bytes ctrl) 0 +rc-max-ts-ms+))
                     (ep    (rc-opt-exact-int j "policy_epoch" (+ (AuditChainPolicyController-policy-epoch ctrl) 1) 0 +rc-max-ts-ms+))
                     (trig? (eq? (hash-get j "trigger_sighup") #t)))
                (if (rc-any-invalid? (list ms mb mt ma ep))
                  (%acpr-json #f 400 (hash ("error" "invalid-policy-reload-params")))
                  (if trig?
                    (begin
                      (stage-pending-sighup-policy! ctrl ms mb mt ma)
                      (install-emmu-sighup-handler!)
                      (raise-emmu-sighup-self!)
                      (let* ((res  (poll-and-apply-sighup-policy-reload! ctrl tenant quota-ctrl: qctrl))
                             (code (cdr (assq 'http-status res)))
                             (ok?  (cdr (assq 'applied? res))))
                        (%acpr-json ok? code (%reload->hash res))))
                    (let* ((detail (%json-str j "detail" "http-policy-hot-reload"))
                           (res    (apply-emmu-policy-reload!
                                     ctrl tenant ep ms mb mt ma
                                     quota-ctrl: qctrl
                                     event-kind: 'policy-reload
                                     detail: detail))
                           (code   (cdr (assq 'http-status res)))
                           (ok?    (cdr (assq 'applied? res))))
                      (%acpr-json ok? code (%reload->hash res))))))))))))

     (else #f))))
