;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Pass Live Apple Silicon M2 Pro Benchmark for ADR-0134:
;;;   EMMU Cloud-Native Observability, Per-Tenant Quota Backpressure (HTTP 429)
;;;   & Async-Signal-Safe OS Signal Auto-Drain.

(import :tao3k/kontinuum/runtime/emmu-kv/resumable-silicon-bank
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

(export main)

(def (%now-us)
  (inexact->exact (round (* (time->seconds (current-time)) 1000000.0))))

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
                    12 8 42 "pol-oqd-bench" "src-model" slack-budget-us: 50000)))
      (let-values (((_oe _ce env)
                    (new-epistemic-microkernel-env
                      42 "pol-oqd-bench" "src-model" "dst-model" cbank coord tbl)))
        (new-unified-serving-gateway (new-async-microkernel-wave-table env))))))

(def (main . _args)
  (let* ((dir "/tmp/kont-adr0134-oqd-bench")
         (gw  (%make-live-gw)))
    (%clean-dir! dir)
    (reset-emmu-session-telemetry!)
    (reset-emmu-durable-checkpoint-serving! store-dir: dir)
    (reset-emmu-observability-quota-serving! max-sessions: 8 max-bytes: 1048576 max-tokens: 65536)
    (let-values (((_ok _c coord) (acquire-emmu-graceful-drain-serving! dir)))
      (let ((ctrl (current-emmu-observability-quota-controller))
            (store (current-emmu-durable-checkpoint-store))
            (bank (current-emmu-resumable-silicon-bank)))
        ;; [0] Plane-1 Pure-C11 Probe Evaluation (10000x)
        (let ((t0 (%now-us)))
          (let lp ((i 0))
            (when (< i 10000)
              (evaluate-emmu-probes ctrl coord bank probe-kind: 'readyz)
              (lp (+ i 1))))
          (let* ((dt (max 1 (- (%now-us) t0)))
                 (per-us (/ (exact->inexact dt) 10000.0)))
            (displayln "[0] Plane-1 C11 Probe Eval (10000x): " per-us " us/op (caps=" (observability-quota-drain-caps) ")")))

        ;; [1] Per-Tenant Quota Admit + Release Cycle (5000x)
        (let ((t1 (%now-us)))
          (let lp ((i 0))
            (when (< i 5000)
              (admit-tenant-silicon-quota! ctrl coord 1001 1 4096 64)
              (release-tenant-silicon-quota! ctrl 1001 1 4096 64)
              (lp (+ i 1))))
          (let* ((dt (max 1 (- (%now-us) t1)))
                 (per-us (/ (exact->inexact dt) 5000.0)))
            (displayln "[1] Per-Tenant Quota Admit+Release (5000x): " per-us " us/cycle")))

        ;; [2] Prometheus 0.0.4 Metrics Exposition Render (2000x)
        (let ((t2 (%now-us))
              (bytes-len 0))
          (let lp ((i 0))
            (when (< i 2000)
              (set! bytes-len (string-length (render-emmu-prometheus-metrics ctrl coord store bank)))
              (lp (+ i 1))))
          (let* ((dt (max 1 (- (%now-us) t2)))
                 (per-us (/ (exact->inexact dt) 2000.0)))
            (displayln "[2] Prometheus 0.0.4 Render (2000x): " per-us " us/scrape (payload=" bytes-len "B)")))

        ;; [3] Live Loopback TCP: 3x Dual-Substrate Sessions -> Real POSIX SIGTERM Auto-Drain
        (let ((lst (start-unified-serving-http-listener! gw port: 0 strict-sse?: #t)))
          (unwind-protect
            (let ((port (unified-serving-http-listener-port lst)))
              (for-each
                (lambda (sid)
                  (%tcp-roundtrip
                    port "POST" "/v1/emmu/sessions/durable-stream/start"
                    (string-append "{\"tenant_domain\":1001,\"session_id\":\"oqd-bench-" sid
                                   "\",\"total_tokens\":512,\"chunk_tokens\":128}")))
                '("alpha" "beta" "gamma"))
              (let* ((t3 (%now-us))
                     (res (call-with-values
                            (lambda ()
                              (%tcp-roundtrip port "POST" "/v1/emmu/sessions/signal/trigger"
                                              "{\"tenant_domain\":1001,\"signal\":\"SIGTERM\"}"))
                            list))
                     (dt-ms (/ (exact->inexact (max 1 (- (%now-us) t3))) 1000.0))
                     (js (tl-parse-json (caddr res))))
                (displayln "[3] Live TCP Real POSIX SIGTERM Auto-Drain (3x Metal3+I8MM sessions): "
                           dt-ms " ms (http=" (car res)
                           " sealed=" (hash-get js "sealed_sessions_count")
                           " rem_slots=" (hash-get js "remaining_active_slots")
                           " rem_handles=" (hash-get js "remaining_open_handles")
                           " post_healthz=" (hash-get js "post_liveness_http")
                           " post_readyz=" (hash-get js "post_readiness_http") ")")))
            (begin
              (stop-unified-serving-http-listener! lst)
              (reset-emmu-session-telemetry!)
              (restore-emmu-signal-handlers!)
              (%clean-dir! dir)))))))
  (displayln "BENCH_ADR0134_OBSERVABILITY_QUOTA_DRAIN_OK"))
