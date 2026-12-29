;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: Multi-Tenant Token-Bucket Rate Limiting (`HTTP 429` +
;;; `Retry-After`, Zero-Downtime `SIGHUP` Burst Hot-Adjustment) & Tamper-Evident
;;; SHA-256 Hash-Chained JSONL Security/Admin Audit Trail Governance with
;;; Size-Threshold Atomic Rotation (`--audit-log-path PATH`, `--audit-max-bytes N`,
;;; Masked Secret Tokens, Admin-Only `GET /v1/8d/admin/audit-tail` &
;;; `GET /v1/8d/admin/audit-verify`)
;;; (`server/http-plane/features/cluster-gateway/packstore-ratelimit-audit.ss`, `REQ-IDWR-91..92`,
;;; 263-Mutant / 39th SysML v2 Milestone, Pure Native EMMU Cache,
;;; Dimension-Agnostic POO, 100% `:std/encoding/json`, explicit CLI args only).

(export MeshPackstoreRateLimitAudit.
        AUDIT-GENESIS-HASH
        audit-sha256-hex
        ratelimit-mask-token
        ratelimit-check-token!
        audit-trail-configure!
        audit-trail-record-event!
        audit-trail-read-tail
        audit-trail-verify-chain!
        ratelimit-audit-try-http-route!
        packstore-rate-limit-audit-contract-admitted?
        packstore-audit-hashchain-rotate-contract-admitted?
        packstore-ratelimit-audit-fault-count reset-packstore-ratelimit-audit-fault-count!)

(import (only-in :clan/poo/object .def .o .@)
        :std/encoding/json
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/emmu-kv/mesh-serving-sync-governor
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-daemon-lifecycle
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s host-file-info-size host-storage-call-with-input-file host-storage-delete-file host-storage-file-exists? host-storage-file-info host-storage-open-output-file host-storage-rename-file)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-port-close!)
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops atomic-box-update!))

(def *packstore-ratelimit-audit-fault-count* (make-atomic-fxbox 0))
(def (packstore-ratelimit-audit-fault-count) (atomic-fxbox-ref *packstore-ratelimit-audit-fault-count* (memory-order acquire)))
(def (reset-packstore-ratelimit-audit-fault-count!) (atomic-fxbox-set! *packstore-ratelimit-audit-fault-count* 0 (memory-order release)) (void))
(def (%packstore-ratelimit-audit-record-fault-empty-list! _e) (atomic-fxbox-fetch-add! *packstore-ratelimit-audit-fault-count* 1 (memory-order relaxed)) '())
(def (%packstore-ratelimit-audit-record-fault-zero! _e) (atomic-fxbox-fetch-add! *packstore-ratelimit-audit-fault-count* 1 (memory-order relaxed)) 0)

(def AUDIT-GENESIS-HASH
  "0000000000000000000000000000000000000000000000000000000000000000")

(.def (MeshPackstoreRateLimitAudit. self)
  cache-engine: 'emmu-cache
  role:         'packstore-ratelimit-audit-governance)

(def (audit-sha256-hex str)
  (let* ((s   (if (string? str) str ""))
         (buf (make-u8vector 64 0)))
    (c-kont-idwr-sha256-hex s buf)
    (let ((out (make-string 64 #\0)))
      (let lp ((i 0))
        (when (< i 64)
          (string-set! out i (integer->char (u8vector-ref buf i)))
          (lp (+ i 1))))
      out)))

(def (%clean-route rl)
  (if (not (string? rl))
    ""
    (let ((p (http-str-find-sub rl " HTTP/" 0)))
      (if p (substring rl 0 p) rl))))

;; Never expose raw secret Bearer tokens in audit logs.
(def (ratelimit-mask-token tok)
  (if (or (not (string? tok)) (= (string-length tok) 0))
    "none"
    (let* ((n (string-length tok))
           (k (min 4 (max 1 (quotient n 3)))))
      (string-append (substring tok 0 k) "***"))))

(def (%audit-rotated-path path)
  (string-append path ".1"))

(def (%audit-canonical-payload seq prev-hash ts event status route tok-mask dom detail ver engine)
  (json->string
    (vector seq prev-hash ts event status route tok-mask dom detail ver engine)))

(def (%read-all-lines path)
  (with-exception-catcher %packstore-ratelimit-audit-record-fault-empty-list!
    (lambda ()
      (if (and (string? path) (host-storage-file-exists? path))
        (host-storage-call-with-input-file path
          (lambda (p)
            (let lp ((acc '()))
              (let ((line (read-line p)))
                (if (eof-object? line)
                  (reverse acc)
                  (if (> (string-length line) 0)
                    (lp (cons line acc))
                    (lp acc)))))))
        '()))))

(def (%last-elem xs)
  (if (null? xs)
    #f
    (let lp ((cur xs))
      (if (null? (cdr cur)) (car cur) (lp (cdr cur))))))

(def (%resume-chain-state-locked! lc path)
  (let* ((active-lines (if path (%read-all-lines path) '()))
         (rot-lines    (if (and path (null? active-lines))
                         (%read-all-lines (%audit-rotated-path path))
                         '()))
         (last-line    (or (%last-elem active-lines) (%last-elem rot-lines)))
         (obj          (and last-line (http-json-parse last-line)))
         (seq          (and (hash-table? obj) (hash-get obj "seq")))
         (ehash        (and (hash-table? obj) (hash-get obj "entry_hash"))))
    (if (and (integer? seq) (> seq 0) (string? ehash) (= (string-length ehash) 64))
      (begin
        (atomic-box-set! (.@ lc audit-seq-box) seq)
        (atomic-box-set! (.@ lc audit-last-hash-box) ehash))
      (begin
        (atomic-box-set! (.@ lc audit-seq-box) 0)
        (atomic-box-set! (.@ lc audit-last-hash-box) AUDIT-GENESIS-HASH)))))

(def (audit-trail-configure! gw path max-bytes: (p-max-bytes 0))
  (let* ((lc   (.@ gw lifecycle))
         (p    (if (and (string? path) (> (string-length path) 0)) path #f))
         (maxb (if (and (integer? p-max-bytes) (> p-max-bytes 0)) p-max-bytes 0)))
    (mesh-with-owned-lock (.@ lc mtx)
      (lambda ()
        (atomic-box-set! (.@ lc audit-log-path-box) p)
        (atomic-box-set! (.@ lc audit-max-bytes-box) maxb)
        (%resume-chain-state-locked! lc p)))
    #t))

(def (%maybe-rotate-locked! lc path)
  (let ((maxb (atomic-box-ref (.@ lc audit-max-bytes-box))))
    (when (and (> maxb 0) (host-storage-file-exists? path))
      (let ((sz (with-exception-catcher %packstore-ratelimit-audit-record-fault-zero!
                  (lambda () (host-file-info-size (host-storage-file-info path))))))
        (when (>= sz maxb)
          (let ((rot (%audit-rotated-path path)))
            (when (host-storage-file-exists? rot) (host-storage-delete-file rot))
            (host-storage-rename-file path rot)
            (atomic-box-update! (.@ lc audit-rotations-box) (lambda (cur) (+ cur 1)))))))))

;; Thread-safe append-only SHA-256 hash-chained JSONL writer (100% `:std/encoding/json`).
(def (audit-trail-record-event! gw event status rl bearer-tok dom detail)
  (let* ((lc       (.@ gw lifecycle))
         (mtx      (.@ lc mtx))
         (route-s  (%clean-route rl))
         (mask-s   (ratelimit-mask-token bearer-tok))
         (dom-i    (if (integer? dom) dom 0))
         (det-s    (if (string? detail) detail ""))
         (engine-s "emmu-cache"))
    (mesh-with-owned-lock mtx
      (lambda ()
        (let ((path (atomic-box-ref (.@ lc audit-log-path-box))))
          (if (not path)
            #f
            (let ((ts  (inexact->exact (floor (* 1000.0 (host-clock-now-s)))))
                  (ver (atomic-box-ref (.@ lc auth-policy-version-box))))
              (with-exception-catcher
                (lambda (_e)
                  (atomic-box-update! (.@ lc audit-errors-box) (lambda (cur) (+ cur 1)))
                  #f)
                (lambda ()
                  (%maybe-rotate-locked! lc path)
                  (let* ((seq   (+ (atomic-box-ref (.@ lc audit-seq-box)) 1))
                         (prev  (atomic-box-ref (.@ lc audit-last-hash-box)))
                         (canon (%audit-canonical-payload
                                  seq prev ts event status route-s mask-s dom-i det-s ver engine-s))
                         (ehash (audit-sha256-hex canon))
                         (line  (json->string
                                  (list->hash-table
                                    `(("seq"            . ,seq)
                                      ("prev_hash"      . ,prev)
                                      ("entry_hash"     . ,ehash)
                                      ("ts_ms"          . ,ts)
                                      ("event"          . ,event)
                                      ("status"         . ,status)
                                      ("route"          . ,route-s)
                                      ("token_mask"     . ,mask-s)
                                      ("tenant_domain"  . ,dom-i)
                                      ("detail"         . ,det-s)
                                      ("policy_version" . ,ver)
                                      ("cache_engine"   . ,engine-s))))))
                    (let ((p (host-storage-open-output-file (list path: path append: #t create: 'maybe))))
                      (unwind-protect
                        (begin
                          (display line p)
                          (newline p)
                          (force-output p))
                        (host-port-close! p)))
                    (atomic-box-update! (.@ lc audit-seq-box) (lambda (c) (max (+ c 1) seq)))
                    (atomic-box-update! (.@ lc audit-last-hash-box) (lambda (_cur) ehash))
                    (atomic-box-update! (.@ lc audit-events-box) (lambda (cur) (+ cur 1)))
                    #t))))))))))

(def (%take-tail xs n)
  (let ((len (length xs)))
    (if (<= len n)
      xs
      (let lp ((cur xs) (skip (- len n)))
        (if (<= skip 0) cur (lp (cdr cur) (- skip 1)))))))

(def (%audit-trail-parse-lines lines)
  (let lp ((cur lines) (acc '()))
    (if (null? cur)
      (reverse acc)
      (let ((obj (http-json-parse (car cur))))
        (lp (cdr cur) (if (hash-table? obj) (cons obj acc) acc))))))

(def (audit-trail-read-tail gw limit)
  (let* ((lc    (.@ gw lifecycle))
         (lim   (min 100 (max 1 (if (integer? limit) limit 20))))
         (lines (mesh-with-owned-lock (.@ lc mtx)
                  (lambda ()
                    (let ((path (atomic-box-ref (.@ lc audit-log-path-box))))
                      (if path
                        (%take-tail
                          (append (%read-all-lines (%audit-rotated-path path))
                                  (%read-all-lines path))
                          lim)
                        '()))))))
    (%audit-trail-parse-lines lines)))

(def (%verify-tagged-lines tagged)
  (let lp ((cur tagged) (idx 0) (exp-seq #f) (exp-prev #f) (head-seq 0) (head-hash AUDIT-GENESIS-HASH) (gen-ok? #f))
    (if (null? cur)
      `((ok . #t) (verified . #t) (status . 200) (total-entries . ,idx)
        (head-seq . ,head-seq) (head-hash . ,head-hash)
        (genesis-ok . ,(if (or gen-ok? (= idx 0)) 1 0)))
      (let* ((pair (car cur))
             (file (car pair))
             (line (cdr pair))
             (obj  (http-json-parse line))
             (chk  (+ idx 1)))
        (cond
         ((not (hash-table? obj))
          `((ok . #f) (verified . #f) (status . 409) (error . "audit_chain_tampered")
            (reason . "invalid_json") (failed-seq . ,(or exp-seq chk)) (failed-file . ,file)
            (expected-hash . ,(or exp-prev AUDIT-GENESIS-HASH)) (actual-hash . "") (total-checked . ,chk)))
         (else
          (let* ((seq   (hash-get obj "seq"))
                 (prev  (hash-get obj "prev_hash"))
                 (ehash (hash-get obj "entry_hash"))
                 (ts    (hash-get obj "ts_ms"))
                 (ev    (hash-get obj "event"))
                 (st    (hash-get obj "status"))
                 (rt    (hash-get obj "route"))
                 (mk    (hash-get obj "token_mask"))
                 (dom   (hash-get obj "tenant_domain"))
                 (det   (hash-get obj "detail"))
                 (ver   (hash-get obj "policy_version"))
                 (eng   (hash-get obj "cache_engine")))
            (cond
             ((not (and (integer? seq) (> seq 0) (string? prev) (= (string-length prev) 64)
                        (string? ehash) (= (string-length ehash) 64)
                        (integer? ts) (string? ev) (integer? st) (string? rt)
                        (string? mk) (integer? dom) (string? det) (integer? ver) (string? eng)))
              `((ok . #f) (verified . #f) (status . 409) (error . "audit_chain_tampered")
                (reason . "missing_chain_fields") (failed-seq . ,(or (and (integer? seq) seq) exp-seq chk))
                (failed-file . ,file) (expected-hash . ,(or exp-prev AUDIT-GENESIS-HASH))
                (actual-hash . ,(if (string? ehash) ehash "")) (total-checked . ,chk)))
             ((and (= idx 0) (= seq 1) (not (string=? prev AUDIT-GENESIS-HASH)))
              `((ok . #f) (verified . #f) (status . 409) (error . "audit_chain_tampered")
                (reason . "genesis_prev_mismatch") (failed-seq . 1) (failed-file . ,file)
                (expected-hash . ,AUDIT-GENESIS-HASH) (actual-hash . ,prev) (total-checked . ,chk)))
             ((and (> idx 0) (or (not (= seq exp-seq)) (not (string=? prev exp-prev))))
              `((ok . #f) (verified . #f) (status . 409) (error . "audit_chain_tampered")
                (reason . "chain_link_broken") (failed-seq . ,seq) (failed-file . ,file)
                (expected-hash . ,exp-prev) (actual-hash . ,prev) (total-checked . ,chk)))
             (else
              (let* ((canon (%audit-canonical-payload seq prev ts ev st rt mk dom det ver eng))
                     (recomp (audit-sha256-hex canon)))
                (if (not (string=? recomp ehash))
                  `((ok . #f) (verified . #f) (status . 409) (error . "audit_chain_tampered")
                    (reason . "entry_hash_mismatch") (failed-seq . ,seq) (failed-file . ,file)
                    (expected-hash . ,recomp) (actual-hash . ,ehash) (total-checked . ,chk))
                  (lp (cdr cur) chk (+ seq 1) ehash seq ehash
                      (or gen-ok? (and (= idx 0) (= seq 1) (string=? prev AUDIT-GENESIS-HASH)))))))))))))))

;; Online cryptographic audit chain verification across rotated archive (.1) + active log.
(def (audit-trail-verify-chain! gw)
  (let* ((lc   (.@ gw lifecycle))
         (mtx  (.@ lc mtx))
         (snap (mesh-with-owned-lock mtx
                 (lambda ()
                   (let ((path (atomic-box-ref (.@ lc audit-log-path-box))))
                     (if (not path)
                       #f
                       (let* ((rot    (%audit-rotated-path path))
                              (has-r  (host-storage-file-exists? rot))
                              (has-a  (host-storage-file-exists? path))
                              (rlines (if has-r (map (lambda (l) (cons rot l)) (%read-all-lines rot)) '()))
                              (alines (if has-a (map (lambda (l) (cons path l)) (%read-all-lines path)) '())))
                         (list (+ (if has-r 1 0) (if has-a 1 0))
                               (atomic-box-ref (.@ lc audit-rotations-box))
                               (append rlines alines)))))))))
    (if (not snap)
      `((ok . #t) (verified . #t) (status . 200) (files-checked . 0) (total-entries . 0)
        (rotations . 0) (head-seq . 0) (head-hash . ,AUDIT-GENESIS-HASH) (genesis-ok . 1))
      (let* ((fchk (car snap))
             (rots (cadr snap))
             (tgs  (caddr snap))
             (res  (%verify-tagged-lines tgs)))
        (unless (cdr (assoc 'verified res))
          (mesh-with-owned-lock mtx
            (lambda ()
              (atomic-box-update! (.@ lc audit-tamper-box) (lambda (cur) (+ cur 1))))))
        (append res `((files-checked . ,fchk) (rotations . ,rots)))))))

;; Owned-mutex per-token token-bucket rate limiter with hot-reload burst credit.
;; Samples clock and reads bucket table strictly inside `mtx` with monotonic `eff-now`
;; clamping so concurrent threads or backwards NTP jumps cannot trigger double-refill.
(def (ratelimit-check-token! gw tok rpm burst)
  (if (<= rpm 0)
    '((ok . #t))
    (let* ((lc     (.@ gw lifecycle))
           (mtx    (.@ lc mtx))
           (cap    (exact->inexact (max 1 (if (> burst 0) burst rpm))))
           (rate-s (/ (exact->inexact rpm) 60.0)))
      (mesh-with-owned-lock mtx
        (lambda ()
          (let* ((buckets  (atomic-box-ref (.@ lc rate-buckets-box)))
                 (now      (host-clock-now-s))
                 (st       (hash-get buckets tok))
                 (eff-now  (if st (max now (vector-ref st 1)) now))
                 (cur-toks (if st
                             (let* ((prev-t   (vector-ref st 0))
                                    (prev-ts  (vector-ref st 1))
                                    (prev-cap (vector-ref st 2))
                                    (dt       (max 0.0 (- eff-now prev-ts)))
                                    (bonus    (if (> cap prev-cap) (- cap prev-cap) 0.0))
                                    (refilled (+ prev-t bonus (* dt rate-s))))
                               (min cap refilled))
                             cap)))
            (if (>= cur-toks 1.0)
              (begin
                (hash-put! buckets tok (vector (- cur-toks 1.0) eff-now cap))
                `((ok               . #t)
                  (rate-limit-rpm   . ,rpm)
                  (rate-limit-burst . ,(inexact->exact (round cap)))))
              (let ((retry-sec (max 1 (inexact->exact (ceiling (/ (- 1.0 cur-toks) rate-s))))))
                (hash-put! buckets tok (vector cur-toks eff-now cap))
                (atomic-box-update! (.@ lc rate-429-box) (lambda (cur) (+ cur 1)))
                `((ok               . #f)
                  (status           . 429)
                  (error            . "tenant_rate_limit_exceeded")
                  (retry-after      . ,retry-sec)
                  (rate-limit-rpm   . ,rpm)
                  (rate-limit-burst . ,(inexact->exact (round cap))))))))))))

(def (ratelimit-audit-try-http-route! gw rl)
  (cond
   ((or (http-rl-match? rl "GET" "/admin/audit/tail")
        (http-rl-match? rl "GET" "/v1/8d/admin/audit-tail"))
    (let* ((lc   (.@ gw lifecycle))
           (lim  (http-rl-query-param-int rl "limit" 20 1 100))
           (snap (mesh-with-owned-lock (.@ lc mtx)
                   (lambda ()
                     (let* ((path  (atomic-box-ref (.@ lc audit-log-path-box)))
                            (lines (if path
                                     (%take-tail
                                       (append (%read-all-lines (%audit-rotated-path path))
                                               (%read-all-lines path))
                                       lim)
                                     '())))
                       (list (or path "")
                             (atomic-box-ref (.@ lc audit-events-box))
                             (atomic-box-ref (.@ lc audit-rotations-box))
                             (atomic-box-ref (.@ lc audit-seq-box))
                             lines)))))
           (path   (car snap))
           (ev-cnt (cadr snap))
           (rots   (caddr snap))
           (cseq   (cadddr snap))
           (events (%audit-trail-parse-lines (car (cddddr snap)))))
      (cons "200 OK"
            (list->hash-table
              `(("ok"           . #t)
                ("cache_engine" . "emmu-cache")
                ("audit_path"   . ,path)
                ("total_events" . ,ev-cnt)
                ("rotations"    . ,rots)
                ("chain_seq"    . ,cseq)
                ("returned"     . ,(length events))
                ("events"       . ,events))))))
   ((or (http-rl-match? rl "GET" "/admin/audit/verify")
        (http-rl-match? rl "GET" "/v1/8d/admin/audit-verify"))
    (let ((vr (audit-trail-verify-chain! gw)))
      (if (cdr (assoc 'verified vr))
        (cons "200 OK"
              (list->hash-table
                `(("ok"            . #t)
                  ("verified"      . #t)
                  ("cache_engine"  . "emmu-cache")
                  ("files_checked" . ,(cdr (assoc 'files-checked vr)))
                  ("total_entries" . ,(cdr (assoc 'total-entries vr)))
                  ("rotations"     . ,(cdr (assoc 'rotations vr)))
                  ("head_seq"      . ,(cdr (assoc 'head-seq vr)))
                  ("head_hash"     . ,(cdr (assoc 'head-hash vr)))
                  ("genesis_ok"    . ,(= (cdr (assoc 'genesis-ok vr)) 1)))))
        (cons "409 Conflict"
              (list->hash-table
                `(("ok"            . #f)
                  ("verified"      . #f)
                  ("cache_engine"  . "emmu-cache")
                  ("error"         . ,(cdr (assoc 'error vr)))
                  ("reason"        . ,(cdr (assoc 'reason vr)))
                  ("failed_seq"    . ,(cdr (assoc 'failed-seq vr)))
                  ("failed_file"   . ,(cdr (assoc 'failed-file vr)))
                  ("expected_hash" . ,(cdr (assoc 'expected-hash vr)))
                  ("actual_hash"   . ,(cdr (assoc 'actual-hash vr)))
                  ("files_checked" . ,(cdr (assoc 'files-checked vr)))
                  ("total_checked" . ,(cdr (assoc 'total-checked vr)))
                  ("rotations"     . ,(cdr (assoc 'rotations vr)))))))))
   (else #f)))

(def (packstore-rate-limit-audit-contract-admitted?
      native-only planes-disjoint burst-200 rate-429 retry-hdr other-200 sighup-200
      crashes deadlocks audit-lines audit-json audit-mask audit-cov
      admin-tail-200 nonadm-403 surv-rec rec-sys disk-gguf cli-ok
      distinct-models reloads aux-ram peak-phys peak-mtl headroom nan-inf)
  (let ((v (u32vector native-only planes-disjoint burst-200 rate-429 retry-hdr other-200 sighup-200
                      crashes deadlocks audit-lines audit-json audit-mask audit-cov
                      admin-tail-200 nonadm-403 surv-rec rec-sys disk-gguf cli-ok
                      distinct-models reloads aux-ram peak-phys peak-mtl headroom nan-inf)))
    (= (c-kont-idwr-packstore-rate-limit-audit-admitted v) 1)))

(def (packstore-audit-hashchain-rotate-contract-admitted?
      native-only planes-disjoint chained-entries genesis-ok verify-200 verify-403 audit-mask
      crashes deadlocks rotations rot-exists cross-rot-ok tamper-409 tamper-seq restart-resumed
      surv-rec rec-sys disk-gguf cli-ok
      distinct-models reloads aux-ram peak-phys peak-mtl headroom nan-inf)
  (let ((v (u32vector native-only planes-disjoint chained-entries genesis-ok verify-200 verify-403 audit-mask
                      crashes deadlocks rotations rot-exists cross-rot-ok tamper-409 tamper-seq restart-resumed
                      surv-rec rec-sys disk-gguf cli-ok
                      distinct-models reloads aux-ram peak-phys peak-mtl headroom nan-inf)))
    (= (c-kont-idwr-packstore-audit-hashchain-rotate-admitted v) 1)))
