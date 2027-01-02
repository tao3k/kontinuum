;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-3 Modular Live IoC Serving Adapter for ADR-0136:
;;;   EMMU Tamper-Evident FIPS 180-4 SHA-256 Hash-Chained Operational Audit
;;;   Trail & Async-Signal-Safe POSIX SIGHUP Zero-Downtime Policy Hot-Reload.
;;;
;;; Exposes 4 composable IoC routes (routed via `emmu-unified-serving-plane.ss`,
;;; Island-2 of `server/http-plane/features/microkernel-gateway/microkernel-serving.ss`, and live loopback
;;; TCP/HTTP1.1 `unified-http-listener.ss`):
;;;   - `POST /v1/emmu/audit/append`
;;;   - `GET /v1/emmu/audit/verify`
;;;   - `POST /v1/emmu/policy/reload`
;;;   - `GET /v1/emmu/policy/telemetry`

(import (only-in :tao3k/kontinuum/std/ops/runtime-paths runtime-scratch-path)
        :tao3k/kontinuum/runtime/emmu-kv/observability-quota-drain
        :tao3k/kontinuum/runtime/emmu-kv/audit-chain-policy-reload
        :tao3k/kontinuum/runtime/emmu-kv/serving-lifecycle-governor
        :tao3k/kontinuum/server/http-plane/emmu-observability-quota-serving
        (only-in :tao3k/kontinuum/server/wire/route-contract
                 +rc-max-u32+ +rc-max-ts-ms+ rc-opt-exact-int rc-any-invalid?)
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-storage-path-expand))

(export +emmu-audit-max-detail-bytes+
        emmu-audit-parse-event-kind
        emmu-audit-detail-safe?
        emmu-audit-route-resolve
        dispatch-emmu-audit-policy-route
        reset-emmu-audit-policy-serving!
        current-emmu-audit-policy-controller)

(def +emmu-audit-max-detail-bytes+ 1024)
(def *acpr-serving-cell* (create-serving-singleton-cell 'acpr-serving-state 1))
(def *acpr-default-dir* (runtime-scratch-path "kontinuum-emmu-audit-default"))

;; Load-time immutable O(1) lookup tables (zero per-request linear string scans).
(def +emmu-audit-event-kind-lut+
  (let ((ht (make-hash-table)))
    (hash-put! ht "quota-admit"   'quota-admit)
    (hash-put! ht "quota-reject"  'quota-reject)
    (hash-put! ht "policy-reload" 'policy-reload)
    (hash-put! ht "sighup-reload" 'sighup-reload)
    (hash-put! ht "drain-seal"    'drain-seal)
    (hash-put! ht "operator-note" 'operator-note)
    ht))

(def +emmu-audit-route-table+
  (let ((ht (make-hash-table)))
    (hash-put! ht "/v1/emmu/audit/verify"      '("GET"  . audit-verify))
    (hash-put! ht "/v1/emmu/policy/telemetry"  '("GET"  . policy-telemetry))
    (hash-put! ht "/v1/emmu/audit/append"      '("POST" . audit-append))
    (hash-put! ht "/v1/emmu/policy/reload"     '("POST" . policy-reload))
    ht))

;; Pre-interned zero-allocation constant JSON error payloads.
(def +acpr-err-invalid-json+
  (tl-to-json (hash ("ok" #f) ("error" "invalid-json-body"))))
(def +acpr-err-forbidden-tenant+
  (tl-to-json (hash ("ok" #f) ("error" "forbidden-zero-tenant-domain"))))
(def +acpr-err-invalid-audit-params+
  (tl-to-json (hash ("ok" #f) ("error" "invalid-audit-params"))))
(def +acpr-err-invalid-event-kind+
  (tl-to-json (hash ("ok" #f) ("error" "invalid-event-kind"))))
(def +acpr-err-invalid-audit-detail+
  (tl-to-json (hash ("ok" #f) ("error" "invalid-audit-detail"))))
(def +acpr-err-invalid-reload-params+
  (tl-to-json (hash ("ok" #f) ("error" "invalid-policy-reload-params"))))

(def (%acpr-json! (ok? : :boolean) (code : :fixnum) ht)
  (hash-put! ht "ok" ok?)
  (values code "application/json" (tl-to-json ht)))

;; O(1) strict event-kind parser: returns canonical symbol or `#f`.
(def (emmu-audit-parse-event-kind v)
  (if (string? v)
    (hash-ref +emmu-audit-event-kind-lut+ v #f)
    #f))

;; Zero-alloc single-pass fixnum byte validator blocking empty, overlong, or
;; control-character (`< 32` or `127`, incl. CRLF/NUL) JSONL audit injection.
(def (emmu-audit-detail-safe? s) => :boolean
  (if (string? s)
    (let ((n (string-length s)))
      (if (and (fx> n 0) (fx<= n +emmu-audit-max-detail-bytes+))
        (if (let lp ((i 0))
              (if (fx>= i n)
                #t
                (let ((c (char->integer (string-ref s i))))
                  (if (or (fx< c 32) (fx= c 127))
                    #f
                    (lp (fx+ i 1))))))
          #t
          #f)
        #f))
    #f))

;; O(1) route resolver: returns route tag symbol if `(method, path)` matches, else `#f`.
(def (emmu-audit-route-resolve (method : :string) (path : :string))
  (let ((entry (hash-ref +emmu-audit-route-table+ path #f)))
    (if (and entry (string=? method (car entry)))
      (cdr entry)
      #f)))

(def (%json-detail-checked j default)
  (if (hash-key? j "detail")
    (let ((v (hash-get j "detail")))
      (if (emmu-audit-detail-safe? v) v 'invalid))
    default))

(def (%json-event-kind-checked j default)
  (if (hash-key? j "event_kind")
    (or (emmu-audit-parse-event-kind (hash-get j "event_kind")) 'invalid)
    default))

(def (current-emmu-audit-policy-controller)
  (serving-cell-get-or-init!
    *acpr-serving-cell*
    (lambda () (make-audit-chain-policy-controller *acpr-default-dir*))
    valid?: AuditChainPolicyController?))

(def (reset-emmu-audit-policy-serving!
       audit-dir: (audit-dir #f)
       policy-epoch: (policy-epoch 1)
       max-sessions: (max-sessions 4)
       max-bytes: (max-bytes (* 64 1024 1024))
       max-tokens: (max-tokens 16384)
       max-audit-bytes: (max-audit-bytes (* 4 1024 1024)))
  (let ((dir (or audit-dir *acpr-default-dir*)))
    (unless (serving-valid-dir-path? dir)
      (error "reset-emmu-audit-policy-serving!: invalid audit directory path" dir))
    (reset-emmu-sighup-count!)
    (serving-cell-reset-with!
      *acpr-serving-cell*
      (lambda (_prev)
        (serving-safe-unlink-regular! (host-storage-path-expand "emmu-audit.jsonl" dir))
        (serving-safe-unlink-regular! (host-storage-path-expand "emmu-audit.jsonl.1" dir))
        (make-audit-chain-policy-controller
          dir
          policy-epoch: policy-epoch
          max-sessions: max-sessions
          max-bytes: max-bytes
          max-tokens: max-tokens
          max-audit-bytes: max-audit-bytes))
      valid?: AuditChainPolicyController?)
    (void)))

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
  (let ((route (emmu-audit-route-resolve method path)))
    (if (not route)
      #f
      (let ((ctrl (current-emmu-audit-policy-controller)))
        (case route
          ;; GET /v1/emmu/audit/verify
          ((audit-verify)
           (let* ((v    (verify-emmu-audit-chain ctrl))
                  (code (cdr (assq 'http-status v)))
                  (ok?  (cdr (assq 'valid? v))))
             (%acpr-json! ok? code (%verify->hash v))))

          ;; GET /v1/emmu/policy/telemetry
          ((policy-telemetry)
           (let ((t (audit-chain-policy-telemetry ctrl)))
             (%acpr-json! #t 200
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
          ((audit-append)
           (let ((j (tl-parse-json body)))
             (if (not (hash-table? j))
               (values 400 "application/json" +acpr-err-invalid-json+)
               (let ((tenant (rc-opt-exact-int j "tenant_domain" 0 0 +rc-max-u32+)))
                 (cond
                  ((or (eq? tenant 'invalid) (<= tenant 0))
                   (values 403 "application/json" +acpr-err-forbidden-tenant+))
                  ((and fw-fn (fw-fn tenant))
                   (%acpr-json! #f 403 (hash ("error" "tenant-firewall-quarantined")
                                             ("tenant_domain" tenant))))
                  (else
                   (let ((hstat  (rc-opt-exact-int j "http_status" 200 100 599))
                         (kind   (%json-event-kind-checked j 'operator-note))
                         (detail (%json-detail-checked j "audit-event")))
                     (cond
                      ((eq? hstat 'invalid)
                       (values 400 "application/json" +acpr-err-invalid-audit-params+))
                      ((eq? kind 'invalid)
                       (values 400 "application/json" +acpr-err-invalid-event-kind+))
                      ((eq? detail 'invalid)
                       (values 400 "application/json" +acpr-err-invalid-audit-detail+))
                      (else
                       (let ((rec (append-emmu-audit-entry! ctrl tenant kind hstat detail)))
                         (%acpr-json! #t 200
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
                                            ("file_bytes" (cdr (assq 'file-bytes rec)))))))))))))))

          ;; POST /v1/emmu/policy/reload
          ((policy-reload)
           (let ((j (tl-parse-json body)))
             (if (not (hash-table? j))
               (values 400 "application/json" +acpr-err-invalid-json+)
               (let ((tenant (rc-opt-exact-int j "tenant_domain" 0 0 +rc-max-u32+)))
                 (cond
                  ((or (eq? tenant 'invalid) (<= tenant 0))
                   (values 403 "application/json" +acpr-err-forbidden-tenant+))
                  ((and fw-fn (fw-fn tenant))
                   (%acpr-json! #f 403 (hash ("error" "tenant-firewall-quarantined")
                                             ("tenant_domain" tenant))))
                  (else
                   (let* ((qctrl  (current-emmu-observability-quota-controller))
                          (ms     (rc-opt-exact-int j "max_sessions" (AuditChainPolicyController-max-sessions ctrl) 0 +rc-max-ts-ms+))
                          (mb     (rc-opt-exact-int j "max_bytes" (AuditChainPolicyController-max-bytes ctrl) 0 +rc-max-ts-ms+))
                          (mt     (rc-opt-exact-int j "max_tokens" (AuditChainPolicyController-max-tokens ctrl) 0 +rc-max-ts-ms+))
                          (ma     (rc-opt-exact-int j "max_audit_bytes" (AuditChainPolicyController-max-audit-bytes ctrl) 0 +rc-max-ts-ms+))
                          (ep     (rc-opt-exact-int j "policy_epoch" (+ (AuditChainPolicyController-policy-epoch ctrl) 1) 0 +rc-max-ts-ms+))
                          (detail (%json-detail-checked j "http-policy-hot-reload"))
                          (trig?  (eq? (hash-get j "trigger_sighup") #t)))
                     (cond
                      ((rc-any-invalid? (list ms mb mt ma ep))
                       (values 400 "application/json" +acpr-err-invalid-reload-params+))
                      ((eq? detail 'invalid)
                       (values 400 "application/json" +acpr-err-invalid-audit-detail+))
                      (trig?
                       (stage-pending-sighup-policy! ctrl ms mb mt ma)
                       (install-emmu-sighup-handler!)
                       (raise-emmu-sighup-self!)
                       (let* ((res  (poll-and-apply-sighup-policy-reload! ctrl tenant quota-ctrl: qctrl))
                              (code (cdr (assq 'http-status res)))
                              (ok?  (cdr (assq 'applied? res))))
                         (%acpr-json! ok? code (%reload->hash res))))
                      (else
                       (let* ((res  (apply-emmu-policy-reload!
                                      ctrl tenant ep ms mb mt ma
                                      quota-ctrl: qctrl
                                      event-kind: 'policy-reload
                                      detail: detail))
                              (code (cdr (assq 'http-status res)))
                              (ok?  (cdr (assq 'applied? res))))
                         (%acpr-json! ok? code (%reload->hash res))))))))))))

          (else #f))))))
