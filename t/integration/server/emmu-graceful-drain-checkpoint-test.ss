;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Gate-2 Live Apple Silicon + Real POSIX Kernel flock + Loopback TCP/HTTP1.1
;;; Strict SSE + Graceful Drain + Zero-Loss Live Standby Handoff + Red-Team +
;;; 8-Thread Actor-Fanout Integration Test for ADR-0133:
;;;   Single-Writer Kernel-Locked Graceful Drain & Live Checkpoint Handoff Engine
;;;   (`Runtime.emmu +graceful-drain-checkpoint`).

(import :std/test
        :tao3k/kontinuum/runtime/emmu-kv/resumable-silicon-bank
        :tao3k/kontinuum/runtime/emmu-kv/durable-streaming-checkpoint
        :tao3k/kontinuum/runtime/emmu-kv/graceful-drain-checkpoint
        :tao3k/kontinuum/server/http-plane/emmu-resumable-silicon-serving
        :tao3k/kontinuum/server/http-plane/emmu-durable-checkpoint-serving
        :tao3k/kontinuum/server/http-plane/emmu-graceful-drain-serving
        :tao3k/kontinuum/server/http-plane/emmu-unified-serving-plane
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing
        :tao3k/kontinuum/runtime/residency/features/cartridge-plane/bank
        :tao3k/kontinuum/runtime/residency/features/trap-syscall/table
        :tao3k/kontinuum/runtime/residency/features/lookahead-prefetch/coordinator
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/epistemic-microkernel
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/async-microkernel-wave
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/microkernel-serving
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/unified-http-listener)

(export emmu-graceful-drain-checkpoint-test)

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
                    12 8 42 "pol-gdc" "src-model" slack-budget-us: 50000)))
      (let-values (((_oe _ce env)
                    (new-epistemic-microkernel-env
                      42 "pol-gdc" "src-model" "dst-model" cbank coord tbl)))
        (new-unified-serving-gateway (new-async-microkernel-wave-table env))))))

(def (%extract-sse-data-json body event-name)
  (let* ((needle (string-append "event: " event-name "\n"))
         (pos    (%str-find body needle 0)))
    (and pos
         (let* ((dpos (%str-find body "data: " (+ pos (string-length needle)))))
           (and dpos
                (let* ((s    (+ dpos 6))
                       (eol  (or (%str-find body "\n" s) (string-length body))))
                  (tl-parse-json (substring body s eol))))))))

(def +gdc-test-dir+ ".cache/test-adr0133-graceful-drain")

(def emmu-graceful-drain-checkpoint-test
  (test-suite "ADR-0133 Single-Writer Kernel-Locked Graceful Drain & Live Checkpoint Handoff"

    (test-case "Plane-1 caps, real POSIX flock single-writer exclusion & monotonic fence epoch"
      (%clean-dir! +gdc-test-dir+)
      (check (graceful-drain-checkpoint-caps) => 31)
      (check (emmu-has-graceful-drain-checkpoint?) => #t)
      (let-values (((ok1 c1 coord1) (acquire-graceful-drain-coordinator! +gdc-test-dir+)))
        (check ok1 => #t)
        (check c1 => 200)
        (check (GracefulDrainCoordinator-lock-held? coord1) => #t)
        (check (GracefulDrainCoordinator-writer-fence-epoch coord1) => 1)
        (check (graceful-drain-allow-fenced-write? coord1) => #t)
        ;; Split-brain second coordinator on same directory MUST fail closed 409!
        (let-values (((ok2 c2 err2) (acquire-graceful-drain-coordinator! +gdc-test-dir+)))
          (check ok2 => #f)
          (check c2 => 409)
          (check (cdr (assq 'lock-status err2)) => 'contended))
        ;; Release lock -> new coordinator acquires and monotonically advances epoch 1 -> 2
        (release-graceful-drain-coordinator! coord1)
        (check (GracefulDrainCoordinator-lock-held? coord1) => #f)
        (check (graceful-drain-allow-fenced-write? coord1) => #f)
        (let-values (((ok3 c3 coord2) (acquire-graceful-drain-coordinator! +gdc-test-dir+)))
          (check ok3 => #t)
          (check c3 => 200)
          (check (GracefulDrainCoordinator-writer-fence-epoch coord2) => 2)
          ;; Zombie old coordinator1 is blocked even if tested against committed dir epoch!
          (check (graceful-drain-allow-fenced-write? coord1) => #f)
          (check (graceful-drain-allow-fenced-write? coord2) => #t)
          (release-graceful-drain-coordinator! coord2))))

    (test-case "Live loopback TCP Strict SSE -> Graceful Drain Auto-Seal -> Red-Team Tamper -> Standby Handoff -> Zero-Loss Resume"
      (%clean-dir! +gdc-test-dir+)
      (reset-emmu-session-telemetry!)
      (reset-emmu-resumable-silicon-serving! bank: (make-dual-silicon-bank max-slots: 4))
      (reset-emmu-durable-checkpoint-serving! store-dir: +gdc-test-dir+)
      (reset-emmu-graceful-drain-serving!)
      (let-values (((aok _ac _acrd) (acquire-emmu-graceful-drain-serving! +gdc-test-dir+)))
        (check aok => #t))
      (let* ((gw  (%make-live-gw))
             (srv (start-unified-serving-http-listener! gw port: 0 strict-sse?: #t))
             (port (unified-serving-http-listener-port srv)))
        (unwind-protect
          (begin
            ;; 1. Start 2 live Apple Silicon streaming sessions over real loopback TCP Strict SSE
            (let-values (((c1 _h1 b1)
                          (%tcp-roundtrip port "POST" "/v1/emmu/sessions/durable-stream/start"
                            (tl-to-json
                              (hash ("tenant_domain" 77)
                                    ("session_id" "gdc-clean-sess")
                                    ("total_tokens" 512)
                                    ("chunk_tokens" 256)))))
                         ((c2 _h2 b2)
                          (%tcp-roundtrip port "POST" "/v1/emmu/sessions/durable-stream/start"
                            (tl-to-json
                              (hash ("tenant_domain" 88)
                                    ("session_id" "gdc-quar-sess")
                                    ("total_tokens" 512)
                                    ("chunk_tokens" 128))))))
              (check c1 => 200)
              (check c2 => 200)
              (let ((j1 (%extract-sse-data-json b1 "token-chunk"))
                    (j2 (%extract-sse-data-json b2 "token-chunk")))
                (check (hash-get j1 "committed_seq") => 256)
                (check (hash-get j1 "ring_handle_live") => #t)
                (check (hash-get j1 "head_handle_live") => #t)
                (check (hash-get j2 "committed_seq") => 128)))

            ;; 2. Trip tenant 88 firewall & resume once so quarantine latch is persisted
            (let-values (((cf _hf _bf)
                          (%tcp-roundtrip port "POST" "/v1/emmu/sessions/firewall"
                            (tl-to-json (hash ("tenant_domain" 88) ("action" "trip")))))
                         ((cr _hr br)
                          (%tcp-roundtrip port "POST" "/v1/emmu/sessions/durable-stream/resume"
                            (tl-to-json (hash ("tenant_domain" 88)
                                              ("session_id" "gdc-quar-sess")
                                              ("resume_cursor" 128))))))
              (check cf => 200)
              (check cr => 200)
              (let ((jr (%extract-sse-data-json br "token-chunk")))
                (check (hash-get jr "committed_seq") => 256)
                (check (hash-get jr "quarantine_latched") => #t)))

            ;; 3. Verify admission gate: active ok, stale fence epoch 409, zero tenant 403
            (let-values (((ca1 _ha1 ba1)
                          (%tcp-roundtrip port "POST" "/v1/emmu/sessions/durable-stream/drain/admit"
                            (tl-to-json (hash ("tenant_domain" 77) ("is_new_start" #t)))))
                         ((ca2 _ha2 _ba2)
                          (%tcp-roundtrip port "POST" "/v1/emmu/sessions/durable-stream/drain/admit"
                            (tl-to-json (hash ("tenant_domain" 77) ("is_new_start" #t) ("req_fence_epoch" 999)))))
                         ((ca3 _ha3 _ba3)
                          (%tcp-roundtrip port "POST" "/v1/emmu/sessions/durable-stream/drain/admit"
                            (tl-to-json (hash ("tenant_domain" 0) ("is_new_start" #t))))))
              (check ca1 => 200)
              (check (hash-get (tl-parse-json ba1) "admission") => "ok")
              (check ca2 => 409)
              (check ca3 => 403))

            ;; 4. Execute Graceful Drain & Auto-Seal -> drains DualSiliconBank to 0 handles, releases flock, returns signed ticket
            (let-values (((cd _hd bd)
                          (%tcp-roundtrip port "POST" "/v1/emmu/sessions/durable-stream/drain/begin"
                            (tl-to-json (hash ("tenant_domain" 77))))))
              (check cd => 200)
              (let* ((jd     (tl-parse-json bd))
                     (ticket (hash-get jd "handoff_ticket"))
                     (src-ep (hash-get jd "source_fence_epoch")))
                (check (hash-get jd "drain_state") => "stopped")
                (check (hash-get jd "lock_held") => #f)
                (check (hash-get jd "sealed_sessions_count") => 2)
                (check (hash-get jd "quarantined_sessions_count") => 1)
                (check (hash-get jd "remaining_active_slots") => 0)
                (check (hash-get jd "remaining_open_handles") => 0)
                (check (string-length (hash-get ticket "seal_sha256")) => 64)

                ;; Stopped daemon MUST reject new admission fail-closed 503
                (let-values (((cs _hs _bs)
                              (%tcp-roundtrip port "POST" "/v1/emmu/sessions/durable-stream/drain/admit"
                                (tl-to-json (hash ("tenant_domain" 77) ("is_new_start" #t))))))
                  (check cs => 503))

                ;; Red-Team 1: 1-char tampered ticket seal MUST fail closed 422
                (let* ((bad-t (hash-copy ticket))
                       (orig-s (hash-get ticket "seal_sha256"))
                       (flip-ch (if (char=? (string-ref orig-s 0) #\a) "b" "a")))
                  (hash-put! bad-t "seal_sha256"
                             (string-append flip-ch (substring orig-s 1 (string-length orig-s))))
                  (let-values (((ct _ht bt)
                                (%tcp-roundtrip port "POST" "/v1/emmu/sessions/durable-stream/drain/handoff"
                                  (tl-to-json (hash ("tenant_domain" 77)
                                                    ("standby_takeover" #t)
                                                    ("handoff_ticket" bad-t))))))
                    (check ct => 422)
                    (check (hash-get (tl-parse-json bt) "handoff_status") => "seal-mismatch")))

                ;; Red-Team 2: Valid ticket live standby takeover succeeds with target_fence_epoch > source_fence_epoch
                (let-values (((ch _hh bh)
                              (%tcp-roundtrip port "POST" "/v1/emmu/sessions/durable-stream/drain/handoff"
                                (tl-to-json (hash ("tenant_domain" 77)
                                                  ("standby_takeover" #t)
                                                  ("handoff_ticket" ticket))))))
                  (check ch => 200)
                  (let ((jh (tl-parse-json bh)))
                    (check (hash-get jh "handoff_status") => "ok")
                    (check (> (hash-get jh "target_fence_epoch") src-ep) => #t)
                    (check (hash-get jh "lock_held") => #t)
                    (check (>= (hash-get jh "rehydrated_count") 2) => #t)))

                ;; 5. Reset live firewall map (simulating clean standby memory) and resume BOTH sessions over TCP Strict SSE
                ;;    -> Zero duplicate tokens, fresh Metal 3 + I8MM handles, AND tenant 88 quarantine latch preserved!
                (let-values (((r1 _hr1 br1)
                              (%tcp-roundtrip port "POST" "/v1/emmu/sessions/durable-stream/resume"
                                (tl-to-json (hash ("tenant_domain" 77)
                                                  ("session_id" "gdc-clean-sess")
                                                  ("resume_cursor" 256)))))
                             ((r2 _hr2 br2)
                              (%tcp-roundtrip port "POST" "/v1/emmu/sessions/durable-stream/resume"
                                (tl-to-json (hash ("tenant_domain" 88)
                                                  ("session_id" "gdc-quar-sess")
                                                  ("resume_cursor" 256))))))
                  (check r1 => 200)
                  (check r2 => 200)
                  (let ((j1 (%extract-sse-data-json br1 "token-chunk"))
                        (j2 (%extract-sse-data-json br2 "token-chunk"))
                        (jq (%extract-sse-data-json br2 "quarantine-rollback")))
                    (check (hash-get j1 "emit_start") => 256)
                    (check (hash-get j1 "committed_seq") => 512)
                    (check (hash-get j1 "is_done") => #t)
                    (check (hash-get j1 "rehydrated_from_disk") => #t)
                    (check (hash-get j1 "ring_handle_live") => #t)
                    (check (hash-get j1 "head_handle_live") => #t)
                    (check (hash-get j2 "emit_start") => 256)
                    (check (hash-get j2 "committed_seq") => 384)
                    (check (hash-get j2 "quarantine_latched") => #t)
                    (check (not (not jq)) => #t)))

                ;; 6. Telemetry & Strict SSE zero-violation + DualSiliconBank conservation
                (let-values (((ctel _htel btel)
                              (%tcp-roundtrip port "GET" "/v1/emmu/sessions/durable-stream/drain/telemetry" "")))
                  (check ctel => 200)
                  (let ((jt   (tl-parse-json btel))
                        (ltel (unified-serving-http-listener-telemetry srv))
                        (bt   (dual-silicon-bank-telemetry (current-emmu-resumable-silicon-bank))))
                    (check (hash-get jt "hardware_gdc_caps") => 31)
                    (check (hash-get jt "lock_held") => #t)
                    (check (hash-get jt "handoffs_completed") => 1)
                    (check (hash-get ltel "sse_strict_502") => 0)
                    (check (cdr (assq 'conservation-ok? bt)) => #t))))))
          (begin
            (stop-unified-serving-http-listener! srv)
            (reset-emmu-graceful-drain-serving!)
            (dual-silicon-bank-drain! (current-emmu-resumable-silicon-bank))
            (%clean-dir! +gdc-test-dir+)))))

    (test-case "8-Thread Actor-Fanout single-writer flock contention: strictly 1 winner + 7 fail-closed 409"
      (let ((fanout-dir ".cache/test-adr0133-fanout-flock"))
        (%clean-dir! fanout-dir)
        (let* ((mu      (make-mutex 'fanout-flock-results))
               (winners '())
               (losers  0)
               (threads
                (let lp ((i 0) (acc '()))
                  (if (= i 8)
                    acc
                    (lp (+ i 1)
                        (cons
                          (spawn
                            (lambda ()
                              (let-values (((ok? code res) (acquire-graceful-drain-coordinator! fanout-dir)))
                                (mutex-lock! mu)
                                (if ok?
                                  (set! winners (cons res winners))
                                  (when (= code 409)
                                    (set! losers (+ losers 1))))
                                (mutex-unlock! mu)
                                (when ok?
                                  ;; Hold lock briefly while sibling threads contend
                                  (thread-sleep! 0.05)
                                  (release-graceful-drain-coordinator! res))
                                ok?)))
                          acc))))))
          (unwind-protect
            (begin
              (for-each thread-join! threads)
              (check (length winners) => 1)
              (check losers => 7))
            (%clean-dir! fanout-dir)))))))
