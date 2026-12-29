;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Gate-2 Live Apple Silicon + Loopback TCP/HTTP1.1 Strict SSE + Separated
;;; Liveness/Readiness Probes + Per-Tenant HTTP 429 Quota Backpressure +
;;; Real POSIX SIGTERM Auto-Drain + Live Prometheus 0.0.4 Metrics +
;;; 8-Thread Actor-Fanout Concurrency Integration Test for ADR-0134:
;;;   `Runtime.emmu +observability-quota-drain`.

(import :std/test
        :tao3k/kontinuum/runtime/emmu-kv/resumable-silicon-bank
        :tao3k/kontinuum/runtime/emmu-kv/durable-streaming-checkpoint
        :tao3k/kontinuum/runtime/emmu-kv/graceful-drain-checkpoint
        :tao3k/kontinuum/runtime/emmu-kv/observability-quota-drain
        :tao3k/kontinuum/server/http-plane/emmu-resumable-silicon-serving
        :tao3k/kontinuum/server/http-plane/emmu-durable-checkpoint-serving
        :tao3k/kontinuum/server/http-plane/emmu-graceful-drain-serving
        :tao3k/kontinuum/server/http-plane/emmu-observability-quota-serving
        :tao3k/kontinuum/server/http-plane/emmu-unified-serving-plane
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing
        :tao3k/kontinuum/runtime/residency/features/cartridge-plane/bank
        :tao3k/kontinuum/runtime/residency/features/trap-syscall/table
        :tao3k/kontinuum/runtime/residency/features/lookahead-prefetch/coordinator
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/epistemic-microkernel
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/async-microkernel-wave
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/microkernel-serving
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/unified-http-listener)

(export emmu-observability-quota-drain-test)

(def (%str-find hay needle (start 0))
  (let ((hn (string-length hay))
        (nn (string-length needle)))
    (if (= nn 0)
        start
        (let lp ((i start))
          (cond
           ((> (+ i nn) hn) #f)
           ((string=? (substring hay i (+ i nn)) needle) i)
           (else (lp (+ i 1))))))))

(def (%read-port-all-str p)
  (let ((buf (make-u8vector 4096 0)))
    (let lp ((chunks '()))
      (let ((k (read-subu8vector buf 0 4096 p)))
        (if (or (not (integer? k)) (<= k 0))
            (bytes->string (apply u8vector-append (reverse chunks)))
            (lp (cons (subu8vector buf 0 k) chunks)))))))

(def (%parse-status stline)
  (let ((sp1 (%str-find stline " " 0)))
    (if (not sp1)
        0
        (let* ((s (+ sp1 1))
               (sp2 (or (%str-find stline " " s) (string-length stline))))
          (or (string->number (substring stline s sp2)) 0)))))

(def (%tcp-roundtrip port method target (body ""))
  (let* ((bbytes (string->bytes body))
         (req (string-append
                method " " target " HTTP/1.1\r\n"
                "Host: 127.0.0.1\r\n"
                "Connection: close\r\n"
                "Content-Type: application/json\r\n"
                "Content-Length: " (number->string (u8vector-length bbytes)) "\r\n\r\n"
                body))
         (p (open-tcp-client (list server-address: "127.0.0.1" port-number: port))))
    (unwind-protect
      (begin
        (write-subu8vector (string->bytes req) 0 (u8vector-length (string->bytes req)) p)
        (force-output p)
        (let* ((raw  (%read-port-all-str p))
               (sep  (%str-find raw "\r\n\r\n" 0))
               (hdr  (if sep (substring raw 0 sep) raw))
               (bstr (if sep (substring raw (+ sep 4) (string-length raw)) ""))
               (eol  (or (%str-find hdr "\r\n" 0) (string-length hdr)))
               (st   (%parse-status (substring hdr 0 eol))))
          (values st hdr bstr)))
      (with-catch (lambda (_) #f) (lambda () (close-port p))))))

(def (%clean-dir! dir)
  (when (file-exists? dir)
    (with-catch
      (lambda (_) #f)
      (lambda ()
        (for-each
          (lambda (f)
            (with-catch (lambda (_) #f)
              (lambda () (delete-file (string-append dir "/" f)))))
          (directory-files (list path: dir ignore-hidden: #f)))))))

(def (%make-live-gw)
  (let* ((cbank (make-gdn-cartridge-bank max-composed: 8))
         (tbl   (make-empty-trap-syscall-table)))
    (let-values (((_oc _cc coord)
                  (new-lookahead-prefetch-coordinator
                    12 8 42 "pol-oqd" "src-model" slack-budget-us: 50000)))
      (let-values (((_oe _ce env)
                    (new-epistemic-microkernel-env
                      42 "pol-oqd" "src-model" "dst-model" cbank coord tbl)))
        (new-unified-serving-gateway (new-async-microkernel-wave-table env))))))

(def emmu-observability-quota-drain-test
  (test-suite "ADR-0134 EMMU Cloud-Native Observability, Quota 429 & OS Signal Auto-Drain"

    (test-case "Plane-1 caps=31, POSIX sigaction self-SIGTERM sticky latch & reset"
      (check (observability-quota-drain-caps) => 31)
      (check (emmu-has-observability-quota-drain?) => #t)
      (reset-emmu-signal-latch!)
      (check (install-emmu-signal-handlers!) => #t)
      (check (poll-emmu-signal-state) => 'armed)
      (check (emmu-signal-count) => 0)
      ;; Deliver real POSIX SIGTERM via raise() to our async-signal-safe handler
      (check (raise-emmu-self-signal! 'sigterm) => #t)
      (check (poll-emmu-signal-state) => 'sigterm)
      (check (>= (emmu-signal-count) 1) => #t)
      ;; Subsequent SIGINT does NOT overwrite latched SIGTERM (monotone sticky)
      (check (raise-emmu-self-signal! 'sigint) => #t)
      (check (poll-emmu-signal-state) => 'sigterm)
      (check (>= (emmu-signal-count) 2) => #t)
      (reset-emmu-signal-latch!)
      (check (poll-emmu-signal-state) => 'armed)
      (check (restore-emmu-signal-handlers!) => #t))

    (test-case "Live Loopback TCP: Separated /healthz vs /readyz, Per-Tenant 429, Sibling Isolation, Real SIGTERM Auto-Drain & Prometheus 0.0.4"
      (let* ((dir "/tmp/kont-adr0134-oqd-test")
             (gw  (%make-live-gw)))
        (%clean-dir! dir)
        (reset-emmu-session-telemetry!)
        (reset-emmu-durable-checkpoint-serving! store-dir: dir)
        (reset-emmu-observability-quota-serving! max-sessions: 2 max-bytes: 16384 max-tokens: 512)
        (let ((lst (start-unified-serving-http-listener! gw port: 0 strict-sse?: #t)))
          (unwind-protect
            (let ((port (unified-serving-http-listener-port lst)))
              ;; 1. Before acquiring flock coordinator: healthz=200, readyz=503 (stopped/unlocked)
              (let-values (((st1 _h1 b1) (%tcp-roundtrip port "GET" "/v1/emmu/healthz")))
                (check st1 => 200)
                (let ((j1 (tl-parse-json b1)))
                  (check (hash-get j1 "liveness_ok") => #t)
                  (check (hash-get j1 "readiness_ok") => #f)))
              (let-values (((st2 _h2 b2) (%tcp-roundtrip port "GET" "/v1/emmu/readyz")))
                (check st2 => 503)
                (let ((j2 (tl-parse-json b2)))
                  (check (hash-get j2 "readiness_ok") => #f)))

              ;; 2. Acquire real POSIX flock single-writer lease => readyz flips to 200 OK!
              (let-values (((aok? acode _coord) (acquire-emmu-graceful-drain-serving! dir)))
                (check aok? => #t)
                (check acode => 200))
              (let-values (((st3 _h3 b3) (%tcp-roundtrip port "GET" "/v1/emmu/readyz")))
                (check st3 => 200)
                (let ((j3 (tl-parse-json b3)))
                  (check (hash-get j3 "readiness_ok") => #t)
                  (check (hash-get j3 "probe_status") => "ready")
                  (check (hash-get j3 "lock_held") => #t)
                  (check (hash-get j3 "bank_conservation_ok") => #t)))

              ;; 3. Zero tenant fails closed HTTP 403 (F12)
              (let-values (((st4 _h4 _b4)
                            (%tcp-roundtrip port "POST" "/v1/emmu/sessions/quota/admit"
                                            "{\"tenant_domain\":0,\"req_sessions\":1,\"req_bytes\":4096,\"req_tokens\":64}")))
                (check st4 => 403))

              ;; 4. Tenant 1001 admits 2 sessions (200), 3rd session hits HTTP 429 backpressure!
              (let-values (((s1 _h _b)
                            (%tcp-roundtrip port "POST" "/v1/emmu/sessions/quota/admit"
                                            "{\"tenant_domain\":1001,\"req_sessions\":1,\"req_bytes\":4096,\"req_tokens\":128}")))
                (check s1 => 200))
              (let-values (((s2 _h _b)
                            (%tcp-roundtrip port "POST" "/v1/emmu/sessions/quota/admit"
                                            "{\"tenant_domain\":1001,\"req_sessions\":1,\"req_bytes\":4096,\"req_tokens\":128}")))
                (check s2 => 200))
              (let-values (((s3 _h b3)
                            (%tcp-roundtrip port "POST" "/v1/emmu/sessions/quota/admit"
                                            "{\"tenant_domain\":1001,\"req_sessions\":1,\"req_bytes\":4096,\"req_tokens\":128}")))
                (check s3 => 429)
                (let ((j (tl-parse-json b3)))
                  (check (hash-get j "admitted") => #f)
                  (check (hash-get j "status") => "reject-sessions")
                  (check (hash-get j "active_sessions") => 2)
                  (check (>= (hash-get j "retry_after_secs") 1) => #t)))

              ;; 5. Sibling Tenant 2002 is COMPLETELY UNAFFECTED by Tenant 1001's 429!
              (let-values (((sb _h _b)
                            (%tcp-roundtrip port "POST" "/v1/emmu/sessions/quota/admit"
                                            "{\"tenant_domain\":2002,\"req_sessions\":1,\"req_bytes\":4096,\"req_tokens\":128}")))
                (check sb => 200))

              ;; 6. Start 2 live Dual-Substrate (Metal 3 + ARM64 I8MM) durable streaming sessions
              (let-values (((ds1 _h bds1)
                            (%tcp-roundtrip port "POST" "/v1/emmu/sessions/durable-stream/start"
                                            "{\"tenant_domain\":1001,\"session_id\":\"oqd-sess-alpha\",\"total_tokens\":512,\"chunk_tokens\":256}")))
                (check ds1 => 200)
                (check (not (not (%str-find bds1 "event: token-chunk"))) => #t))
              (let-values (((ds2 _h bds2)
                            (%tcp-roundtrip port "POST" "/v1/emmu/sessions/durable-stream/start"
                                            "{\"tenant_domain\":2002,\"session_id\":\"oqd-sess-beta\",\"total_tokens\":512,\"chunk_tokens\":128}")))
                (check ds2 => 200)
                (check (not (not (%str-find bds2 "event: token-chunk"))) => #t))

              ;; 7. Scrape GET /v1/emmu/metrics before SIGTERM (Prometheus 0.0.4)
              (let-values (((ms1 hms1 bms1) (%tcp-roundtrip port "GET" "/v1/emmu/metrics")))
                (check ms1 => 200)
                (check (not (not (%str-find hms1 "text/plain; version=0.0.4"))) => #t)
                (check (not (not (%str-find bms1 "kontinuum_emmu_liveness_up 1"))) => #t)
                (check (not (not (%str-find bms1 "kontinuum_emmu_readiness_up 1"))) => #t)
                (check (not (not (%str-find bms1 "kontinuum_emmu_quota_admits_total 3"))) => #t)
                (check (not (not (%str-find bms1 "kontinuum_emmu_quota_reject_backpressure_total 1"))) => #t)
                (check (not (not (%str-find bms1 "kontinuum_emmu_tenant_active_sessions{tenant=\"1001\"} 2"))) => #t)
                (check (not (not (%str-find bms1 "kontinuum_emmu_tenant_active_sessions{tenant=\"2002\"} 1"))) => #t))

              ;; 8. Trigger REAL POSIX SIGTERM auto-drain over HTTP!
              (let-values (((st-sig _h b-sig)
                            (%tcp-roundtrip port "POST" "/v1/emmu/sessions/signal/trigger"
                                            "{\"tenant_domain\":1001,\"signal\":\"SIGTERM\"}")))
                (check st-sig => 200)
                (let ((js (tl-parse-json b-sig)))
                  (check (hash-get js "auto_drained") => #t)
                  (check (hash-get js "signal_state") => "sigterm")
                  (check (hash-get js "post_liveness_http") => 200)
                  (check (hash-get js "post_readiness_http") => 503)
                  (check (hash-get js "sealed_sessions_count") => 2)
                  (check (hash-get js "remaining_active_slots") => 0)
                  (check (hash-get js "remaining_open_handles") => 0)
                  (check (hash-table? (hash-get js "handoff_ticket")) => #t)))

              ;; 9. Post-SIGTERM: /healthz STILL 200 (never SIGKILL mid-drain), /readyz is 503, quota admit is 503!
              (let-values (((hl _h _b) (%tcp-roundtrip port "GET" "/v1/emmu/healthz")))
                (check hl => 200))
              (let-values (((rd _h brd) (%tcp-roundtrip port "GET" "/v1/emmu/readyz")))
                (check rd => 503)
                (check (hash-get (tl-parse-json brd) "probe_status") => "not-ready-signal"))
              (let-values (((qa _h _b)
                            (%tcp-roundtrip port "POST" "/v1/emmu/sessions/quota/admit"
                                            "{\"tenant_domain\":2002,\"req_sessions\":1,\"req_bytes\":1024,\"req_tokens\":16}")))
                (check qa => 503))

              ;; 10. Post-SIGTERM Prometheus metrics verify readiness=0, active_slots=0, open_handles=0, auto_drain=1
              (let-values (((ms2 _hms2 bms2) (%tcp-roundtrip port "GET" "/v1/emmu/metrics")))
                (check ms2 => 200)
                (check (not (not (%str-find bms2 "kontinuum_emmu_liveness_up 1"))) => #t)
                (check (not (not (%str-find bms2 "kontinuum_emmu_readiness_up 0"))) => #t)
                (check (not (not (%str-find bms2 "kontinuum_emmu_signal_stop_latched 1"))) => #t)
                (check (not (not (%str-find bms2 "kontinuum_emmu_bank_active_slots 0"))) => #t)
                (check (not (not (%str-find bms2 "kontinuum_emmu_bank_open_handles 0"))) => #t)
                (check (not (not (%str-find bms2 "kontinuum_emmu_auto_drain_triggers_total 1"))) => #t)))
            (begin
              (stop-unified-serving-http-listener! lst)
              (reset-emmu-session-telemetry!)
              (restore-emmu-signal-handlers!)
              (%clean-dir! dir))))))

    (test-case "8-Thread Actor-Fanout Concurrent Per-Tenant Quota Race: Exact Ceiling, Zero Oversubscription"
      (let* ((dir "/tmp/kont-adr0134-fanout-test")
             (ctrl (make-observability-quota-controller max-sessions: 5 max-bytes: 1048576 max-tokens: 65536)))
        (%clean-dir! dir)
        (reset-emmu-signal-latch!)
        (let-values (((aok? _ac coord) (acquire-graceful-drain-coordinator! dir)))
          (check aok? => #t)
          (unwind-protect
            (let* ((n-threads 8)
                   (results (make-vector n-threads 0))
                   (threads
                    (let lp ((i 0) (acc '()))
                      (if (= i n-threads)
                        (reverse acc)
                        (lp (+ i 1)
                            (cons
                              (spawn
                                (lambda ()
                                  (let-values (((ok? code _info)
                                                (admit-tenant-silicon-quota! ctrl coord 7777 1 1024 32)))
                                    (vector-set! results i (if ok? 200 code)))))
                              acc))))))
              (for-each thread-join! threads)
              (let ((c200 0) (c429 0))
                (let lp ((i 0))
                  (when (< i n-threads)
                    (let ((v (vector-ref results i)))
                      (cond ((= v 200) (set! c200 (+ c200 1)))
                            ((= v 429) (set! c429 (+ c429 1)))))
                    (lp (+ i 1))))
                ;; Strictly 5 admitted (200) and 3 rejected (429) — ZERO oversubscription!
                (check c200 => 5)
                (check c429 => 3))
              ;; Saturating release clamps cleanly to 0 with zero underflow
              (let ((rel (release-tenant-silicon-quota! ctrl 7777 99 9999999 9999999)))
                (check (cdr (assq 'active-sessions rel)) => 0)
                (check (cdr (assq 'used-bytes rel)) => 0)
                (check (cdr (assq 'used-tokens rel)) => 0)
                (check (cdr (assq 'underflow-clamped? rel)) => #t)))
            (begin
              (release-graceful-drain-coordinator! coord)
              (%clean-dir! dir))))))))
