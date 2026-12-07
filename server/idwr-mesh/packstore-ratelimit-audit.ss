;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: Multi-Tenant Token-Bucket Rate Limiting (`HTTP 429` +
;;; `Retry-After`, Zero-Downtime `SIGHUP` Burst Hot-Adjustment) & Append-Only
;;; Structured JSONL Security/Admin Audit Trail Governance (`--audit-log-path PATH`,
;;; Masked Secret Tokens, Admin-Only `GET /v1/8d/admin/audit-tail`)
;;; (`server/idwr-mesh/packstore-ratelimit-audit.ss`, `REQ-IDWR-91`, 260-Mutant /
;;; 38th SysML v2 Milestone, Pure Native EMMU Cache, Dimension-Agnostic POO,
;;; 100% `:std/encoding/json`, explicit CLI args only).

(export MeshPackstoreRateLimitAudit.
        ratelimit-mask-token
        ratelimit-check-token!
        audit-trail-configure!
        audit-trail-record-event!
        audit-trail-read-tail
        ratelimit-audit-try-http-route!
        packstore-rate-limit-audit-contract-admitted?)

(import (only-in :clan/poo/object .def .o .@)
        :std/encoding/json
        :tao3k/kontinuum/csrc/ffi-idwr-emmu
        :tao3k/kontinuum/server/idwr-mesh/mesh-http-router
        :tao3k/kontinuum/server/idwr-mesh/packstore-daemon-lifecycle)

(.def (MeshPackstoreRateLimitAudit. self)
  cache-engine: 'emmu-cache
  role:         'packstore-ratelimit-audit-governance)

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

(def (audit-trail-configure! gw path)
  (let* ((lc  (.@ gw lifecycle))
         (mtx (.@ lc mtx)))
    (dynamic-wind
      (lambda () (mutex-lock! mtx))
      (lambda ()
        (set-box! (.@ lc audit-log-path-box)
                  (if (and (string? path) (> (string-length path) 0)) path #f)))
      (lambda () (mutex-unlock! mtx)))
    #t))

;; Thread-safe append-only JSONL writer (100% `:std/encoding/json`).
(def (audit-trail-record-event! gw event status rl bearer-tok dom detail)
  (let* ((lc   (.@ gw lifecycle))
         (path (unbox (.@ lc audit-log-path-box))))
    (if (not path)
      #f
      (let* ((mtx  (.@ lc mtx))
             (ts   (inexact->exact (floor (* 1000.0 (time->seconds (current-time))))))
             (ver  (unbox (.@ lc auth-policy-version-box)))
             (line (json->string
                     (list->hash-table
                       `(("ts_ms"          . ,ts)
                         ("event"          . ,event)
                         ("status"         . ,status)
                         ("route"          . ,(%clean-route rl))
                         ("token_mask"     . ,(ratelimit-mask-token bearer-tok))
                         ("tenant_domain"  . ,(if (integer? dom) dom 0))
                         ("detail"         . ,(if (string? detail) detail ""))
                         ("policy_version" . ,ver)
                         ("cache_engine"   . "emmu-cache"))))))
        (dynamic-wind
          (lambda () (mutex-lock! mtx))
          (lambda ()
            (with-exception-catcher
              (lambda (_e)
                (set-box! (.@ lc audit-errors-box)
                          (+ (unbox (.@ lc audit-errors-box)) 1))
                #f)
              (lambda ()
                (let ((p (open-output-file (list path: path append: #t create: 'maybe))))
                  (dynamic-wind
                    (lambda () #f)
                    (lambda ()
                      (display line p)
                      (newline p)
                      (force-output p))
                    (lambda () (close-port p))))
                (set-box! (.@ lc audit-events-box)
                          (+ (unbox (.@ lc audit-events-box)) 1))
                #t)))
          (lambda () (mutex-unlock! mtx)))))))

(def (%read-all-lines path)
  (with-exception-catcher
    (lambda (_e) '())
    (lambda ()
      (if (and (string? path) (file-exists? path))
        (call-with-input-file path
          (lambda (p)
            (let lp ((acc '()))
              (let ((line (read-line p)))
                (if (eof-object? line)
                  (reverse acc)
                  (if (> (string-length line) 0)
                    (lp (cons line acc))
                    (lp acc)))))))
        '()))))

(def (%take-tail xs n)
  (let ((len (length xs)))
    (if (<= len n)
      xs
      (let lp ((cur xs) (skip (- len n)))
        (if (<= skip 0) cur (lp (cdr cur) (- skip 1)))))))

(def (audit-trail-read-tail gw limit)
  (let* ((lc    (.@ gw lifecycle))
         (path  (unbox (.@ lc audit-log-path-box)))
         (lim   (min 100 (max 1 (if (integer? limit) limit 20))))
         (lines (let ((mtx (.@ lc mtx)))
                  (dynamic-wind
                    (lambda () (mutex-lock! mtx))
                    (lambda () (%take-tail (%read-all-lines path) lim))
                    (lambda () (mutex-unlock! mtx))))))
    (let lp ((cur lines) (acc '()))
      (if (null? cur)
        (reverse acc)
        (let ((obj (http-json-parse (car cur))))
          (lp (cdr cur) (if (hash-table? obj) (cons obj acc) acc)))))))

;; Mutex-protected per-token token-bucket rate limiter with hot-reload burst credit.
(def (ratelimit-check-token! gw tok rpm burst)
  (if (<= rpm 0)
    '((ok . #t))
    (let* ((lc      (.@ gw lifecycle))
           (mtx     (.@ lc mtx))
           (buckets (unbox (.@ lc rate-buckets-box)))
           (cap     (exact->inexact (max 1 (if (> burst 0) burst rpm))))
           (rate-s  (/ (exact->inexact rpm) 60.0))
           (now     (time->seconds (current-time))))
      (dynamic-wind
        (lambda () (mutex-lock! mtx))
        (lambda ()
          (let* ((st       (hash-get buckets tok))
                 (cur-toks (if st
                             (let* ((prev-t   (vector-ref st 0))
                                    (prev-ts  (vector-ref st 1))
                                    (prev-cap (vector-ref st 2))
                                    (dt       (max 0.0 (- now prev-ts)))
                                    (bonus    (if (> cap prev-cap) (- cap prev-cap) 0.0))
                                    (refilled (+ prev-t bonus (* dt rate-s))))
                               (min cap refilled))
                             cap)))
            (if (>= cur-toks 1.0)
              (begin
                (hash-put! buckets tok (vector (- cur-toks 1.0) now cap))
                `((ok               . #t)
                  (rate-limit-rpm   . ,rpm)
                  (rate-limit-burst . ,(inexact->exact (round cap)))))
              (let ((retry-sec (max 1 (inexact->exact (ceiling (/ (- 1.0 cur-toks) rate-s))))))
                (hash-put! buckets tok (vector cur-toks now cap))
                (set-box! (.@ lc rate-429-box) (+ (unbox (.@ lc rate-429-box)) 1))
                `((ok               . #f)
                  (status           . 429)
                  (error            . "tenant_rate_limit_exceeded")
                  (retry-after      . ,retry-sec)
                  (rate-limit-rpm   . ,rpm)
                  (rate-limit-burst . ,(inexact->exact (round cap))))))))
        (lambda () (mutex-unlock! mtx))))))

(def (%parse-limit-query rl)
  (let ((p (http-str-find-sub rl "limit=" 0)))
    (if (not p)
      20
      (let* ((start (+ p 6))
             (n     (string-length rl)))
        (let lp ((i start))
          (if (and (< i n) (char-numeric? (string-ref rl i)))
            (lp (+ i 1))
            (let ((v (and (> i start) (string->number (substring rl start i)))))
              (if (and v (integer? v)) (min 100 (max 1 (inexact->exact v))) 20))))))))

(def (ratelimit-audit-try-http-route! gw rl)
  (cond
   ((http-str-find-sub rl "GET /v1/8d/admin/audit-tail" 0)
    (let* ((lc     (.@ gw lifecycle))
           (path   (or (unbox (.@ lc audit-log-path-box)) ""))
           (lim    (%parse-limit-query rl))
           (events (audit-trail-read-tail gw lim)))
      (cons "200 OK"
            (list->hash-table
              `(("ok"           . #t)
                ("cache_engine" . "emmu-cache")
                ("audit_path"   . ,path)
                ("total_events" . ,(unbox (.@ lc audit-events-box)))
                ("returned"     . ,(length events))
                ("events"       . ,events))))))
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
