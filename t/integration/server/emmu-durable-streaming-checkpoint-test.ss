;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Gate-2 Live Apple Silicon + Real Loopback TCP/HTTP1.1 Strict SSE +
;;; Crash/Restart Rehydration + Bit-Flip Tamper + Red-Team + 8-Thread Actor-Fanout
;;; Integration Test for ADR-0132:
;;;   Crash-Resumable Dual-Slot Cryptographically-Sealed Streaming Silicon
;;;   Checkpoints (`Runtime.emmu +durable-streaming-checkpoint`).

(import :std/test
        :tao3k/kontinuum/runtime/emmu-kv/resumable-silicon-bank
        :tao3k/kontinuum/runtime/emmu-kv/durable-streaming-checkpoint
        :tao3k/kontinuum/server/http-plane/emmu-resumable-silicon-serving
        :tao3k/kontinuum/server/http-plane/emmu-durable-checkpoint-serving
        :tao3k/kontinuum/server/http-plane/emmu-unified-serving-plane
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing
        :tao3k/kontinuum/runtime/residency/features/cartridge-plane/bank
        :tao3k/kontinuum/runtime/residency/features/trap-syscall/table
        :tao3k/kontinuum/runtime/residency/features/lookahead-prefetch/coordinator
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/epistemic-microkernel
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/async-microkernel-wave
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/microkernel-serving
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/unified-http-listener)

(export emmu-durable-streaming-checkpoint-test)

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
                (if (> (u8vector-length bbytes) 0)
                    (string-append "Content-Type: application/json\r\n"
                                   "Content-Length: " (number->string (u8vector-length bbytes)) "\r\n")
                    "")
                "\r\n"))
         (rbytes (string->bytes req))
         (p (open-tcp-client (list server-address: "127.0.0.1" port-number: port))))
    (try
      (write-subu8vector rbytes 0 (u8vector-length rbytes) p)
      (when (> (u8vector-length bbytes) 0)
        (write-subu8vector bbytes 0 (u8vector-length bbytes) p))
      (force-output p)
      (let* ((raw (%read-port-all-str p))
             (sep (%str-find raw "\r\n\r\n" 0)))
        (if (not sep)
            (values 0 "" raw)
            (let* ((hdr (substring raw 0 sep))
                   (rbody (substring raw (+ sep 4) (string-length raw)))
                   (eol (or (%str-find hdr "\r\n" 0) (string-length hdr)))
                   (stline (substring hdr 0 eol)))
              (values (%parse-status stline) hdr rbody))))
      (finally (close-port p)))))

(def (%parse-sse-data-objects (sse : :string))
  (let ((n (string-length sse)))
    (let lp ((pos 0) (acc '()))
      (let ((idx (%str-find sse "data: " pos)))
        (if (not idx)
            (reverse acc)
            (let* ((ds (+ idx 6))
                   (de (or (%str-find sse "\n" ds) n))
                   (raw (substring sse ds de))
                   (obj (tl-parse-json raw)))
              (lp (+ de 1) (if (hash-table? obj) (cons obj acc) acc))))))))

(def (%make-test-gateway)
  (let* ((cbank (make-gdn-cartridge-bank max-composed: 8))
         (tbl   (make-empty-trap-syscall-table)))
    (let-values (((_oc _cc coord)
                  (new-lookahead-prefetch-coordinator
                    12 8 42 "pol-dsc" "src-model" slack-budget-us: 50000)))
      (let-values (((_oe _ce env)
                    (new-epistemic-microkernel-env
                      42 "pol-dsc" "src-model" "dst-model" cbank coord tbl)))
        (new-unified-serving-gateway (new-async-microkernel-wave-table env))))))

(def (%clean-dir! dir)
  (when (file-exists? dir)
    (with-exception-catcher
      (lambda (_) #f)
      (lambda ()
        (for-each
          (lambda (f)
            (with-exception-catcher
              (lambda (_) #f)
              (lambda () (delete-file (string-append dir "/" f)))))
          (directory-files dir))))))

(def (%corrupt-file-flip-seal! path)
  (let* ((raw (call-with-input-file path
                (lambda (p)
                  (let ((out (open-output-string)))
                    (let lp ()
                      (let ((ch (read-char p)))
                        (unless (eof-object? ch) (write-char ch out) (lp))))
                    (get-output-string out)))))
         (idx (%str-find raw "\"seal_sha256\":\"" 0)))
    (when idx
      (let* ((pos (+ idx 15))
             (ch  (string-ref raw pos))
             (alt (if (char=? ch #\0) #\1 #\0))
             (tampered (string-append (substring raw 0 pos)
                                      (string alt)
                                      (substring raw (+ pos 1) (string-length raw)))))
        (call-with-output-file path (lambda (p) (display tampered p)))))))

(def (%corrupt-file-truncate! path)
  (call-with-output-file path (lambda (p) (display "{\"format\":\"broken" p))))

(def +test-dir+ ".cache/test-adr0132-durable-checkpoints")

(def emmu-durable-streaming-checkpoint-test
  (test-suite "ADR-0132 Crash-Resumable Dual-Slot Cryptographically-Sealed Streaming Checkpoints"

    (test-case "Plane-1 FIPS 180-4 SHA-256 caps, deterministic digest, poison-proof rotation guard"
      (check (durable-streaming-checkpoint-caps) => +dsc-cap-all+)
      (check (emmu-has-durable-streaming-checkpoint?) => #t)
      (let ((g1 (compute-dsc-geometry-digest 16 128 512 256 256 32768 4))
            (g2 (compute-dsc-geometry-digest 16 128 512 256 256 32768 4))
            (g3 (compute-dsc-geometry-digest 32 128 512 256 256 32768 4))
            (s1 (compute-dsc-session-key-hash "sess-alpha"))
            (s2 (compute-dsc-session-key-hash "sess-beta")))
        (check (> g1 0) => #t)
        (check g1 => g2)
        (check (not (= g1 g3)) => #t)
        (check (> s1 0) => #t)
        (check (not (= s1 s2)) => #t))
      ;; Poison-proof rotation: corrupt primary must NEVER overwrite valid Slot B (.prev)
      (%clean-dir! +test-dir+)
      (let* ((st (make-durable-checkpoint-store +test-dir+))
             (g  (compute-dsc-geometry-digest 16 128 512 256 256 32768 4))
             (sk (compute-dsc-session-key-hash "poison-guard"))
             (geom '((n-layers . 16) (n-experts . 128) (hidden-dim . 512)
                     (shffn . 256) (sffn . 256) (vocab-size . 32768)
                     (top-k . 4) (n-hot . 48) (cand-count . 256)))
             (esc  '((cand-elide . 128) (cand-jf . 64) (verified-ms? . #t) (delta-ready? . #t)))
             (r1   (make-DurableCheckpointRecord "poison-guard" 77 sk 1 1024 256 256 1048576 1000 300000 #f #f g ""))
             (r2   (make-DurableCheckpointRecord "poison-guard" 77 sk 2 1024 512 256 1048576 1000 300000 #f #f g ""))
             (r3   (make-DurableCheckpointRecord "poison-guard" 77 sk 3 1024 768 256 1048576 1000 300000 #f #f g "")))
        (let-values (((ok1 c1 _m1) (persist-durable-checkpoint! st r1 geom esc)))
          (check ok1 => #t) (check c1 => 200))
        (let-values (((ok2 c2 m2) (persist-durable-checkpoint! st r2 geom esc)))
          (check ok2 => #t) (check c2 => 200)
          (check (cdr (assq 'rotated-to-prev? m2)) => #t))
        ;; Tamper primary on disk, then persist epoch 3 -> must NOT rotate poisoned primary into .prev!
        (%corrupt-file-flip-seal! (durable-checkpoint-primary-path st "poison-guard"))
        (let-values (((ok3 c3 m3) (persist-durable-checkpoint! st r3 geom esc)))
          (check ok3 => #t) (check c3 => 200)
          (check (cdr (assq 'rotated-to-prev? m3)) => #f)
          (check (cdr (assq 'rotation-action m3)) => 'skip-poisoned))
        ;; Verify Slot B (.prev) is still clean epoch 1 (not poisoned!)
        (%corrupt-file-truncate! (durable-checkpoint-primary-path st "poison-guard"))
        (let-values (((rok rc rres)
                      (recover-durable-checkpoint! st "poison-guard" 77 g 256 now-ms: 2000)))
          (check rok => #t) (check rc => 200)
          (check (cdr (assq 'origin rres)) => 'previous)
          (check (cdr (assq 'fallback-used? rres)) => #t)
          (check (cdr (assq 'self-healed-primary? rres)) => #t)
          (check (cdr (assq 'recovered-epoch-gen rres)) => 1))
        ;; Regression write (epoch <= primary) must fail closed 409
        (let-values (((ok-reg c-reg _mr) (persist-durable-checkpoint! st r1 geom esc)))
          (check ok-reg => #f) (check c-reg => 409))))

    (test-case "Live Loopback TCP/HTTP1.1 Strict SSE Crash/Restart + Bit-Flip Self-Heal + Red-Team"
      (%clean-dir! +test-dir+)
      (reset-emmu-session-telemetry!)
      (reset-emmu-resumable-silicon-serving! bank: (make-dual-silicon-bank max-slots: 4))
      (reset-emmu-durable-checkpoint-serving! store-dir: +test-dir+)
      (let* ((gw  (%make-test-gateway))
             (srv (start-unified-serving-http-listener! gw port: 0 strict-sse?: #t))
             (port (unified-serving-http-listener-port srv)))
        (unwind-protect
          (begin
            ;; 1) Start live durable stream over TCP/HTTP1.1 Strict SSE -> chunk [0, 256)
            (let-values (((c1 h1 b1)
                          (%tcp-roundtrip
                            port "POST" "/v1/emmu/sessions/durable-stream/start"
                            "{\"tenant_domain\":1001,\"session_id\":\"live-crash-s1\",\"total_tokens\":1024,\"chunk_tokens\":256}")))
              (check c1 => 200)
              (check (and (%str-find h1 "text/event-stream" 0) #t) => #t)
              (let* ((objs (%parse-sse-data-objects b1))
                     (d1   (car objs)))
                (check (hash-get d1 "session_id") => "live-crash-s1")
                (check (hash-get d1 "epoch_gen") => 1)
                (check (hash-get d1 "emit_start") => 0)
                (check (hash-get d1 "emit_end") => 256)
                (check (hash-get d1 "ring_handle_live") => #t)
                (check (hash-get d1 "head_handle_live") => #t)
                (check (= (string-length (hash-get d1 "seal_sha256")) 64) => #t)))

            ;; 2) Warm resident chunk 2 -> [256, 512), rotates epoch 1 -> .prev, writes epoch 2 -> primary
            (let-values (((c2 _h2 b2)
                          (%tcp-roundtrip
                            port "POST" "/v1/emmu/sessions/durable-stream/resume"
                            "{\"tenant_domain\":1001,\"session_id\":\"live-crash-s1\",\"resume_cursor\":256}")))
              (check c2 => 200)
              (let ((d2 (car (%parse-sse-data-objects b2))))
                (check (hash-get d2 "epoch_gen") => 2)
                (check (hash-get d2 "emit_start") => 256)
                (check (hash-get d2 "emit_end") => 512)
                (check (hash-get d2 "cache_hit") => #t)
                (check (hash-get d2 "rehydrated_from_disk") => #f)))

            ;; 3) SIMULATE HARD SERVER CRASH/RESTART (0 live handles, 0 in-memory sessions!)
            (simulate-durable-checkpoint-restart! bank: (make-dual-silicon-bank max-slots: 4))

            ;; 4) Resume chunk 3 -> [512, 768) across restart via live TCP Strict SSE!
            (let-values (((c3 _h3 b3)
                          (%tcp-roundtrip
                            port "POST" "/v1/emmu/sessions/durable-stream/resume"
                            "{\"tenant_domain\":1001,\"session_id\":\"live-crash-s1\",\"resume_cursor\":512}")))
              (check c3 => 200)
              (let ((d3 (car (%parse-sse-data-objects b3))))
                (check (hash-get d3 "epoch_gen") => 3)
                (check (hash-get d3 "emit_start") => 512)
                (check (hash-get d3 "emit_end") => 768)
                (check (hash-get d3 "rehydrated_from_disk") => #t)
                (check (hash-get d3 "recovery_origin") => "primary")
                (check (hash-get d3 "fallback_used") => #f)
                (check (hash-get d3 "ring_handle_live") => #t)
                (check (hash-get d3 "head_handle_live") => #t)))

            ;; 5) BIT-FLIP TAMPER Primary (epoch 3) + HARD RESTART -> auto-fallback to Slot B (epoch 2, committed=512) + self-heal!
            (let ((st (current-emmu-durable-checkpoint-store)))
              (%corrupt-file-flip-seal! (durable-checkpoint-primary-path st "live-crash-s1")))
            (simulate-durable-checkpoint-restart! bank: (make-dual-silicon-bank max-slots: 4))
            (let-values (((c4 _h4 b4)
                          (%tcp-roundtrip
                            port "POST" "/v1/emmu/sessions/durable-stream/resume"
                            "{\"tenant_domain\":1001,\"session_id\":\"live-crash-s1\",\"resume_cursor\":512}")))
              (check c4 => 200)
              (let ((d4 (car (%parse-sse-data-objects b4))))
                (check (hash-get d4 "rehydrated_from_disk") => #t)
                (check (hash-get d4 "recovery_origin") => "previous")
                (check (hash-get d4 "fallback_used") => #t)
                (check (hash-get d4 "self_healed_primary") => #t)
                (check (hash-get d4 "emit_start") => 512)
                (check (hash-get d4 "emit_end") => 768)))

            ;; 6) Red-Team: Cursor replay (< 768) & ahead (> 768) -> 409
            (let-values (((cr _hr _br)
                          (%tcp-roundtrip
                            port "POST" "/v1/emmu/sessions/durable-stream/resume"
                            "{\"tenant_domain\":1001,\"session_id\":\"live-crash-s1\",\"resume_cursor\":256}"))
                         ((ca _ha _ba)
                          (%tcp-roundtrip
                            port "POST" "/v1/emmu/sessions/durable-stream/resume"
                            "{\"tenant_domain\":1001,\"session_id\":\"live-crash-s1\",\"resume_cursor\":900}")))
              (check cr => 409)
              (check ca => 409))

            ;; 7) Red-Team: Cross-tenant hijack -> 403, Missing/Overflow tenant -> 403, Geometry mismatch -> 409, Expired -> 410
            (let-values (((cx _hx _bx)
                          (%tcp-roundtrip
                            port "POST" "/v1/emmu/sessions/durable-stream/resume"
                            "{\"tenant_domain\":2002,\"session_id\":\"live-crash-s1\",\"resume_cursor\":768}"))
                         ((cz _hz _bz)
                          (%tcp-roundtrip
                            port "POST" "/v1/emmu/sessions/durable-stream/resume"
                            "{\"tenant_domain\":0,\"session_id\":\"live-crash-s1\",\"resume_cursor\":768}"))
                         ((co _ho _bo)
                          (%tcp-roundtrip
                            port "POST" "/v1/emmu/sessions/durable-stream/resume"
                            "{\"tenant_domain\":4294967296,\"session_id\":\"live-crash-s1\",\"resume_cursor\":768}"))
                         ((cg _hg _bg)
                          (%tcp-roundtrip
                            port "POST" "/v1/emmu/sessions/durable-stream/resume"
                            "{\"tenant_domain\":1001,\"session_id\":\"live-crash-s1\",\"resume_cursor\":768,\"n_layers\":32}"))
                         ((ce _he _be)
                          (%tcp-roundtrip
                            port "POST" "/v1/emmu/sessions/durable-stream/resume"
                            "{\"tenant_domain\":1001,\"session_id\":\"live-crash-s1\",\"resume_cursor\":768,\"now_ms\":9999999999999}")))
              (check cx => 403)
              (check cz => 403)
              (check co => 403)
              (check cg => 409)
              (check ce => 410))

            ;; 8) Final chunk [768, 1024) -> stream-done!
            (let-values (((c5 _h5 b5)
                          (%tcp-roundtrip
                            port "POST" "/v1/emmu/sessions/durable-stream/resume"
                            "{\"tenant_domain\":1001,\"session_id\":\"live-crash-s1\",\"resume_cursor\":768}")))
              (check c5 => 200)
              (check (and (%str-find b5 "event: stream-done" 0) #t) => #t))

            ;; 9) Red-Team: BOTH slots tampered -> fail-closed 409 with zero partial state
            (let ((st (current-emmu-durable-checkpoint-store)))
              (%corrupt-file-flip-seal! (durable-checkpoint-primary-path st "live-crash-s1"))
              (%corrupt-file-flip-seal! (durable-checkpoint-prev-path st "live-crash-s1")))
            (simulate-durable-checkpoint-restart!)
            (let-values (((cb _hb _bb)
                          (%tcp-roundtrip
                            port "POST" "/v1/emmu/sessions/durable-stream/resume"
                            "{\"tenant_domain\":1001,\"session_id\":\"live-crash-s1\",\"resume_cursor\":1024}")))
              (check cb => 409))

            ;; 10) Causal Firewall Quarantine Latch SURVIVES Hard Crash/Restart!
            (let-values (((cfw _hfw _bfw)
                          (%tcp-roundtrip
                            port "POST" "/v1/emmu/sessions/firewall"
                            "{\"tenant_domain\":3003,\"action\":\"trip\"}")))
              (check cfw => 200))
            (let-values (((cq1 _hq1 bq1)
                          (%tcp-roundtrip
                            port "POST" "/v1/emmu/sessions/durable-stream/start"
                            "{\"tenant_domain\":3003,\"session_id\":\"live-fw-latch\",\"total_tokens\":512,\"chunk_tokens\":256}")))
              (check cq1 => 200)
              (check (and (%str-find bq1 "event: quarantine-rollback" 0) #t) => #t))
            ;; Clear live in-memory firewall AND hard crash/restart!
            (reset-emmu-session-telemetry!)
            (reset-emmu-durable-checkpoint-serving! store-dir: +test-dir+)
            (simulate-durable-checkpoint-restart!)
            (let-values (((cq2 _hq2 bq2)
                          (%tcp-roundtrip
                            port "POST" "/v1/emmu/sessions/durable-stream/resume"
                            "{\"tenant_domain\":3003,\"session_id\":\"live-fw-latch\",\"resume_cursor\":256}")))
              (check cq2 => 200)
              (check (and (%str-find bq2 "event: quarantine-rollback" 0) #t) => #t)
              (let ((objs (%parse-sse-data-objects bq2)))
                (check (hash-get (car objs) "quarantine_latched") => #t)
                (check (hash-get (car objs) "effective_audit_exact") => #t)))

            ;; 11) Directory rehydrate & telemetry endpoints
            (let-values (((creh _hreh breh)
                          (%tcp-roundtrip
                            port "POST" "/v1/emmu/sessions/durable-stream/rehydrate"
                            "{\"tenant_domain\":3003}"))
                         ((ctel _htel btel)
                          (%tcp-roundtrip
                            port "GET" "/v1/emmu/sessions/durable-stream/telemetry")))
              (check creh => 200)
              (check ctel => 200)
              (let ((j-reh (tl-parse-json breh))
                    (j-tel (tl-parse-json btel)))
                (check (>= (hash-get j-reh "verified_count") 1) => #t)
                (check (hash-get j-tel "hardware_dsc_caps") => +dsc-cap-all+)
                (check (>= (hash-get j-tel "seals_written") 1) => #t)))

            ;; 12) Check listener strict SSE counters & DualSiliconBank conservation
            (let ((ltel (unified-serving-http-listener-telemetry srv))
                  (btel (dual-silicon-bank-telemetry (current-emmu-resumable-silicon-bank))))
              (check (hash-get ltel "sse_strict_502") => 0)
              (check (cdr (assq 'conservation-ok? btel)) => #t)))
          (begin
            (stop-unified-serving-http-listener! srv)
            (dual-silicon-bank-drain! (current-emmu-resumable-silicon-bank))
            (%clean-dir! +test-dir+)))))

    (test-case "8-Thread Actor-Fanout Concurrent Seal/Rotate/Crash-Recovery Stress"
      (let ((fanout-dir ".cache/test-adr0132-fanout"))
        (%clean-dir! fanout-dir)
        (let* ((st (make-durable-checkpoint-store fanout-dir))
               (bk (make-dual-silicon-bank
                     max-slots: 8
                     open-pair-fn: (lambda _ (values 301 402))
                     close-pair-fn: (lambda (_r _h) (void))))
               (threads
                (let lp ((i 0) (acc '()))
                  (if (= i 8)
                    (reverse acc)
                    (let ((tid (+ 5001 i))
                          (sid (string-append "fanout-dsc-" (number->string i))))
                      (lp (+ i 1)
                          (cons
                            (thread-start!
                              (make-thread
                                (lambda ()
                                  (let-values (((ok1 c1 _r1)
                                                (start-durable-streaming-wave!
                                                  st bk tid session-id: sid
                                                  total-tokens: 512 chunk-tokens: 256)))
                                    (and ok1 (= c1 200)
                                         (let-values (((ok2 c2 r2)
                                                       (resume-durable-streaming-wave!
                                                         st bk sid tid 256
                                                         force-disk-rehydrate?: #t)))
                                           (and ok2 (= c2 200)
                                                (cdr (assq 'rehydrated-from-disk? r2))
                                                (cdr (assq 'is-done? r2)))))))))
                            acc)))))))
          (unwind-protect
            (begin
              (for-each (lambda (th) (check (thread-join! th) => #t)) threads)
              (let ((tel (durable-checkpoint-store-telemetry st))
                    (bt  (dual-silicon-bank-telemetry bk)))
                (check (cdr (assq 'seals-written tel)) => 16)
                (check (cdr (assq 'rotations-promoted tel)) => 8)
                (check (cdr (assq 'recoveries-primary tel)) => 8)
                (check (cdr (assq 'conservation-ok? bt)) => #t)))
            (begin
              (dual-silicon-bank-drain! bk)
              (%clean-dir! fanout-dir))))))))
