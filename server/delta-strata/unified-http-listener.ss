;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-3 Hardened Live Loopback TCP/HTTP1.1 + SSE Unified Serving Listener
;;; (`ADR-0127`, `REQ-BANK-4,5`).
;;;
;;; Reuses `server/delta-strata/http-framing.ss` byte-accurate HTTP/1.1 framing
;;; (`408`/`413`/`400`/`503`) and routes validated requests into
;;; `dispatch-unified-microkernel-serving-route` plus resident head-bank endpoints:
;;;   - `GET  /v1/serving/head-bank/telemetry`
;;;   - `POST /v1/serving/head-bank/reap`
;;; Enforces RFC 9112 request-target validation (`400` on traversal/ctrl/bad method),
;;; strict Island-3 `/v1/8d/emmu/*` exact allowlist (`404` on `F13`/`F13-ext` suffix
;;; smuggling incl. `REQ-IDWR-75` routes), JSON-string-aware SSE sanitization (with
;;; optional `strict-sse?: #t` fail-closed `502` abort on bare non-finite floats),
;;; and graceful shutdown with automatic head-bank drain.

(import :tao3k/kontinuum/runtime/residency/subspace-head-bank-policy
        :tao3k/kontinuum/runtime/residency/head-bank-budget-policy
        (only-in :tao3k/kontinuum/runtime/residency/serving-manifest-proto
                 proto-protocol-bridge-primary-route?)
        :tao3k/kontinuum/server/delta-strata/dag-sealing
        :tao3k/kontinuum/server/delta-strata/http-framing
        :tao3k/kontinuum/server/delta-strata/subspace-head-bank
        :tao3k/kontinuum/server/delta-strata/subspace-head-bank-governor
        :tao3k/kontinuum/server/delta-strata/microkernel-serving)

(export (struct-out unified-serving-http-listener)
        handle-unified-serving-http-request
        start-unified-serving-http-listener!
        stop-unified-serving-http-listener!
        unified-serving-http-listener-telemetry)

(defstruct unified-serving-http-listener
  (mu gateway head-bank budget-governor server-handle port strict-sse?
   slab-pool live-emmu-executor
   req-total ok-200 bad-400 forbid-403 notfound-404 smuggle-blocked-404
   sse-strict-502 sse-frames-out sse-quoted-preserved sse-bare-sanitized
   err-500)
  final: #t)

(def (%with-lst-lock (lst : unified-serving-http-listener) thunk)
  (let ((mu lst.mu))
    (mutex-lock! mu)
    (with-catch
      (lambda (e) (mutex-unlock! mu) (raise e))
      (lambda () (let ((r (thunk))) (mutex-unlock! mu) r)))))

(def (%lst-json (ok? : :boolean) (code : :fixnum) ht)
  (let ((cp (hash-copy ht)))
    (hash-put! cp "ok" ok?)
    (values code "application/json" (tl-to-json cp))))

(def (%record-status! (lst : unified-serving-http-listener) (code : :fixnum))
  (%with-lst-lock lst
    (lambda ()
      (set! lst.req-total (fx+ lst.req-total 1))
      (cond
       ((and (fx>= code 200) (fx< code 300))
        (set! lst.ok-200 (fx+ lst.ok-200 1)))
       ((fx= code 400) (set! lst.bad-400 (fx+ lst.bad-400 1)))
       ((fx= code 403) (set! lst.forbid-403 (fx+ lst.forbid-403 1)))
       ((fx= code 404) (set! lst.notfound-404 (fx+ lst.notfound-404 1)))
       ((fx= code 502) (set! lst.sse-strict-502 (fx+ lst.sse-strict-502 1)))
       ((fx>= code 500) (set! lst.err-500 (fx+ lst.err-500 1)))))))

(def (%dispatch-head-bank-route (bk : i8mm-head-bank) (method : :string) (path : :string) (body : :string))
  (cond
   ((and (string=? method "GET") (string=? path "/v1/serving/head-bank/telemetry"))
    (%lst-json #t 200 (i8mm-head-bank-telemetry bk)))
   ((and (string=? method "POST") (string=? path "/v1/serving/head-bank/reap"))
    (let* ((trimmed-empty? (fx= (string-length body) 0))
           (j (if trimmed-empty? (hash) (tl-parse-json body))))
      (if (not (hash-table? j))
        (%lst-json #f 400 (hash ("error" "invalid-json-body")))
        (let ((ttl (hash-get j "ttl_ms"))
              (now (hash-get j "now_ms")))
          (cond
           ((and ttl (or (not (integer? ttl)) (not (exact? ttl)) (< ttl 0)))
            (%lst-json #f 400 (hash ("error" "invalid-ttl-ms"))))
           ((and now (or (not (integer? now)) (not (exact? now)) (< now 0)))
            (%lst-json #f 400 (hash ("error" "invalid-now-ms"))))
           (else
            (let ((n (i8mm-head-bank-reap-idle! bk ttl-ms: ttl now-ms: now)))
              (%lst-json #t 200
                (hash ("reaped_now" n)
                      ("telemetry" (i8mm-head-bank-telemetry bk)))))))))))
   (else #f)))

(def (%dispatch-budget-governor-route gov (method : :string) (path : :string) (body : :string))
  (cond
   ((and (string=? method "GET") (string=? path "/v1/serving/emmu-caps"))
    (%lst-json #t 200 (probe-governed-emmu-cap-matrix)))
   ((not gov) #f)
   ((and (string=? method "GET") (string=? path "/v1/serving/head-bank/budget"))
    (%lst-json #t 200 (head-bank-governor-telemetry gov)))
   ((and (string=? method "POST") (string=? path "/v1/serving/head-bank/trim"))
    (let* ((trimmed-empty? (fx= (string-length body) 0))
           (j (if trimmed-empty? (hash) (tl-parse-json body))))
      (if (not (hash-table? j))
        (%lst-json #f 400 (hash ("error" "invalid-json-body")))
        (let ((tbytes (hash-get j "target_bytes")))
          (if (and tbytes (or (not (integer? tbytes)) (not (exact? tbytes)) (< tbytes 0)))
            (%lst-json #f 400 (hash ("error" "invalid-target-bytes")))
            (let-values (((closed-n freed-b eff-b)
                          (head-bank-governor-trim! gov target-bytes: tbytes)))
              (%lst-json #t 200
                (hash ("trimmed_slots" closed-n)
                      ("freed_bytes" freed-b)
                      ("target_budget_bytes" eff-b)
                      ("budget_telemetry" (head-bank-governor-telemetry gov))))))))))
   (else #f)))

;; Canonical 3-value HTTP/1.1 handler wrapped around `unified-serving-gateway`.
;; Safe to invoke both directly in-process and from the live TCP accept loop.
(def (handle-unified-serving-http-request (lst : unified-serving-http-listener)
                                          (method : :string)
                                          (raw-target : :string)
                                          (body : :string := ""))
  (with-catch
    (lambda (e)
      (%record-status! lst 500)
      (%lst-json #f 500 (hash ("error" (error-message e)))))
    (lambda ()
      (let-values (((tok? tcode path q-or-err) (validate-http-request-target method raw-target)))
        (cond
         ((not tok?)
          (%record-status! lst tcode)
          (%lst-json #f tcode (hash ("error" q-or-err) ("guard" "adr-0127-http-target"))))
         ((or (not (strict-idwr-emmu-route-allowed? path))
              (and (not (or (proto-protocol-bridge-primary-route? method path)
                            ;; ADR-0143 cluster quorum failover & ADR-0145 federated reconciler primary routes
                            (and (string=? method "GET")
                                 (or (string=? path "/v1/protocols/quorum/telemetry")
                                     (string=? path "/v1/protocols/reconcile/telemetry")))
                            (and (string=? method "POST")
                                 (or (string=? path "/v1/protocols/quorum/lease")
                                     (string=? path "/v1/protocols/quorum/circuit/step")
                                     (string=? path "/v1/protocols/quorum/tx/step")
                                     (string=? path "/v1/protocols/quorum/failover-orchestrate")
                                     (string=? path "/v1/protocols/reconcile/evacuate-batch")
                                     (string=? path "/v1/protocols/reconcile/split-brain")
                                     (string=? path "/v1/protocols/reconcile/stream-reattach")))))
                   (not (strict-island-three-route-allowed? method path))))
          (%with-lst-lock lst
            (lambda () (set! lst.smuggle-blocked-404 (fx+ lst.smuggle-blocked-404 1))))
          (%record-status! lst 404)
          (%lst-json #f 404 (hash ("error" "not_found") ("guard" "adr-0127-f13-exact-allowlist"))))
         (else
          (let* ((bk lst.head-bank)
                 (gov lst.budget-governor)
                 (dispatch-target (if (string=? q-or-err "")
                                    path
                                    (string-append path "?" q-or-err)))
                 (bk-vals (if bk
                            (call-with-values
                              (lambda () (%dispatch-head-bank-route bk method path body))
                              list)
                            '(#f)))
                 (gov-vals (if (and (pair? bk-vals) (eq? (car bk-vals) #f) (null? (cdr bk-vals)))
                             (call-with-values
                               (lambda () (%dispatch-budget-governor-route gov method path body))
                               list)
                             bk-vals)))
            (if (not (and (pair? gov-vals) (eq? (car gov-vals) #f) (null? (cdr gov-vals))))
              (let ((c (car gov-vals)))
                (%record-status! lst c)
                (apply values gov-vals))
              (let ((vals (call-with-values
                            (lambda ()
                              (dispatch-unified-microkernel-serving-route
                                lst.gateway method dispatch-target body
                                slab-pool: lst.slab-pool
                                live-emmu-executor: lst.live-emmu-executor
                                sanitize-sse?: #f))
                            list)))
                (cond
                 ((and (pair? vals) (eq? (car vals) #f) (null? (cdr vals)))
                  (%record-status! lst 404)
                  (%lst-json #f 404 (hash ("error" "not_found"))))
                 ((and (fx= (length vals) 3)
                       (string=? (cadr vals) "text/event-stream")
                       (string? (caddr vals)))
                  (let-values (((clean? san bare-cnt q-cnt)
                                (sanitize-json-aware-sse-payload (caddr vals))))
                    (%with-lst-lock lst
                      (lambda ()
                        (set! lst.sse-frames-out (fx+ lst.sse-frames-out 1))
                        (set! lst.sse-quoted-preserved (fx+ lst.sse-quoted-preserved q-cnt))
                        (set! lst.sse-bare-sanitized (fx+ lst.sse-bare-sanitized bare-cnt))))
                    (if (and lst.strict-sse? (not clean?))
                      (begin
                        (%record-status! lst 502)
                        (%lst-json #f 502
                          (hash ("error" "non-finite-sse-token-detected")
                                ("bare_count" bare-cnt)
                                ("guard" "adr-0127-strict-sse"))))
                      (begin
                        (%record-status! lst (car vals))
                        (values (car vals) "text/event-stream" san)))))
                 (else
                  (%record-status! lst (car vals))
                  (apply values vals))))))))))))

;; Start a live ephemeral `127.0.0.1:0` (or explicit port) byte-framed HTTP/1.1 + SSE
;; listener wrapping `unified-serving-gateway` and optional resident `i8mm-head-bank`.
(def (start-unified-serving-http-listener! (gw : unified-serving-gateway)
                                           head-bank: (bk #f)
                                           budget-governor: (gov #f)
                                           port: (port 0)
                                           max-body-bytes: (max-body +max-rest-body-bytes+)
                                           read-timeout-sec: (rtimeout +default-rest-read-timeout-sec+)
                                           max-conns: (max-conns +default-rest-max-conns+)
                                           strict-sse?: (strict-sse? #f)
                                           slab-pool: (slab-pool #f)
                                           live-emmu-executor: (live-exec #f))
  (let* ((eff-bk (or bk (and gov (head-bank-governor-bank gov))))
         (lst (make-unified-serving-http-listener
                (make-mutex 'unified-serving-http-listener)
                gw eff-bk gov #f 0 (if strict-sse? #t #f)
                slab-pool live-exec
                0 0 0 0 0 0 0 0 0 0 0)))
    (let ((sh (start-byte-framed-loopback-server!
                (lambda (m target body)
                  (handle-unified-serving-http-request lst m target body))
                port
                max-body-bytes: max-body
                read-timeout-sec: rtimeout
                max-conns: max-conns
                preserve-query?: #t)))
      (unified-serving-http-listener-server-handle-set! lst sh)
      (unified-serving-http-listener-port-set! lst (vector-ref sh 1))
      lst)))

;; Gracefully stop TCP listener; when `drain-bank?: #t` (default), drains attached
;; resident `i8mm-head-bank` so idle C11 handles are closed deterministically.
(def (stop-unified-serving-http-listener! (lst : unified-serving-http-listener)
                                          drain-bank?: (drain-bank? #t))
  (let ((sh lst.server-handle))
    (when sh
      (stop-byte-framed-loopback-server! sh)))
  (if (and drain-bank? lst.head-bank)
    (let-values (((closed-now rem-act) (i8mm-head-bank-drain! lst.head-bank)))
      (hash ("stopped" #t) ("bank_closed_now" closed-now) ("bank_remaining_active" rem-act)))
    (hash ("stopped" #t) ("bank_closed_now" 0) ("bank_remaining_active" 0))))

(def (unified-serving-http-listener-telemetry (lst : unified-serving-http-listener))
  (let ((tcp-st (if lst.server-handle (loopback-server-stats lst.server-handle) (hash)))
        (bk-tel (if lst.head-bank (i8mm-head-bank-telemetry lst.head-bank) #f))
        (gw-tel (unified-serving-gateway-telemetry lst.gateway)))
    (%with-lst-lock lst
      (lambda ()
        (hash ("port" lst.port)
              ("strict_sse" lst.strict-sse?)
              ("req_total" lst.req-total)
              ("ok_200" lst.ok-200)
              ("bad_400" lst.bad-400)
              ("forbid_403" lst.forbid-403)
              ("notfound_404" lst.notfound-404)
              ("smuggle_blocked_404" lst.smuggle-blocked-404)
              ("sse_strict_502" lst.sse-strict-502)
              ("sse_frames_out" lst.sse-frames-out)
              ("sse_quoted_preserved" lst.sse-quoted-preserved)
              ("sse_bare_sanitized" lst.sse-bare-sanitized)
              ("err_500" lst.err-500)
              ("tcp_stats" tcp-st)
              ("head_bank_telemetry" bk-tel)
              ("gateway_telemetry" gw-tel))))))
