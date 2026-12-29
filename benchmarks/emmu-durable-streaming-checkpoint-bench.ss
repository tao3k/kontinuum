;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple M2 Pro Silicon Benchmark for ADR-0132:
;;;   Crash-Resumable Dual-Slot Cryptographically-Sealed Streaming Silicon
;;;   Checkpoints (`Runtime.emmu +durable-streaming-checkpoint`) over real
;;;   loopback TCP/HTTP1.1 (`strict-sse?: #t`), real Metal 3 Q4_K MoE + ARM64
;;;   I8MM Q6_K Head dual-substrate handles, and pure-C11 FIPS 180-4 SHA-256.

(import :tao3k/kontinuum/runtime/emmu-kv/resumable-silicon-bank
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

(export main)

(def (%now-s) (time->seconds (current-time)))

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

(def (%tcp-req port method target (body ""))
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

(def (%corrupt-seal! path)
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
             (alt (if (char=? ch #\0) #\1 #\0)))
        (call-with-output-file path
          (lambda (p)
            (display (string-append (substring raw 0 pos)
                                    (string alt)
                                    (substring raw (+ pos 1) (string-length raw)))
                     p)))))))

(def (%clean-dir! dir)
  (when (file-exists? dir)
    (with-exception-catcher
      (lambda (_) #f)
      (lambda ()
        (for-each
          (lambda (f)
            (with-exception-catcher (lambda (_) #f)
              (lambda () (delete-file (string-append dir "/" f)))))
          (directory-files dir))))))

(def (%fmt2 x)
  (/ (round (* x 100.0)) 100.0))

(def (%make-bench-gateway)
  (let* ((cbank (make-gdn-cartridge-bank max-composed: 8))
         (tbl   (make-empty-trap-syscall-table)))
    (let-values (((_oc _cc coord)
                  (new-lookahead-prefetch-coordinator
                    12 8 42 "pol-bench" "src-model" slack-budget-us: 50000)))
      (let-values (((_oe _ce env)
                    (new-epistemic-microkernel-env
                      42 "pol-bench" "src-model" "dst-model" cbank coord tbl)))
        (new-unified-serving-gateway (new-async-microkernel-wave-table env))))))

(def (main . _args)
  (let ((bdir ".cache/bench-adr0132-durable"))
    (%clean-dir! bdir)
    (reset-emmu-session-telemetry!)
    (reset-emmu-resumable-silicon-serving! bank: (make-dual-silicon-bank max-slots: 4))
    (reset-emmu-durable-checkpoint-serving! store-dir: bdir)
    (let* ((gw  (%make-bench-gateway))
           (srv (start-unified-serving-http-listener! gw port: 0 strict-sse?: #t))
           (port (unified-serving-http-listener-port srv)))
      (unwind-protect
        (begin
          (displayln "=== ADR-0132 Live Apple Silicon Durable Streaming Checkpoint Benchmark ===")
          (displayln "  dsc_caps=" (durable-streaming-checkpoint-caps)
                     " geometry=16Lx128E H=512 SFFN=256 ShFFN=256 K=4 V=32768 |U|=256")
          ;; [0] Microbench pure-C11 FIPS 180-4 SHA-256 seal latency (1000 seals)
          (let* ((g   (compute-dsc-geometry-digest 16 128 512 256 256 32768 4))
                 (sk  (compute-dsc-session-key-hash "bench-seal"))
                 (rec (make-DurableCheckpointRecord "bench-seal" 1001 sk 1 1024 256 256 165675008 1000 300000 #f #f g ""))
                 (t0  (%now-s)))
            (let lp ((i 0))
              (when (< i 1000)
                (seal-durable-checkpoint-record rec)
                (lp (+ i 1))))
            (let ((us-per-seal (* (- (%now-s) t0) 1000.0)))
              (displayln "  [0] Pure-C11 FIPS 180-4 SHA-256 seal (1000x): avg_us=" (%fmt2 us-per-seal))))

          ;; [1] Cold start durable SSE stream + Slot A seal (live Metal 3 + ARM64 I8MM open)
          (let* ((t0 (%now-s)))
            (let-values (((c1 _h1 _b1)
                          (%tcp-req port "POST" "/v1/emmu/sessions/durable-stream/start"
                                    "{\"tenant_domain\":1001,\"session_id\":\"bench-s1\",\"total_tokens\":2048,\"chunk_tokens\":256}")))
              (let ((cold-ms (* (- (%now-s) t0) 1000.0)))
                (displayln "  [1] Cold Durable SSE Start + Slot A Seal: http=" c1 " ms=" (%fmt2 cold-ms))

                ;; [2] Warm resident 4-chunk live TCP Strict SSE + Dual-Slot A/B Rotation
                (let ((tw0 (%now-s)))
                  (let lp ((k 1))
                    (when (<= k 4)
                      (let-values (((ck _hk _bk)
                                    (%tcp-req port "POST" "/v1/emmu/sessions/durable-stream/resume"
                                              (string-append "{\"tenant_domain\":1001,\"session_id\":\"bench-s1\",\"resume_cursor\":"
                                                             (number->string (* k 256)) "}"))))
                        (unless (= ck 200) (error "warm resume failed" ck)))
                      (lp (+ k 1))))
                  (let* ((warm-tot (* (- (%now-s) tw0) 1000.0))
                         (warm-avg (/ warm-tot 4.0)))
                    (displayln "  [2] Warm Resident 4x Live TCP Strict SSE + A/B Rotate: total_ms="
                               (%fmt2 warm-tot) " avg_chunk_ms=" (%fmt2 warm-avg)
                               " speedup_vs_cold=" (%fmt2 (/ cold-ms warm-avg)) "x")))

                ;; [3] Hard Crash/Restart + Primary Slot A Rehydration over Live TCP Strict SSE
                (simulate-durable-checkpoint-restart! bank: (make-dual-silicon-bank max-slots: 4))
                (let ((tr0 (%now-s)))
                  (let-values (((cr _hr br)
                                (%tcp-req port "POST" "/v1/emmu/sessions/durable-stream/resume"
                                          "{\"tenant_domain\":1001,\"session_id\":\"bench-s1\",\"resume_cursor\":1280}")))
                    (let ((rec-ms (* (- (%now-s) tr0) 1000.0)))
                      (displayln "  [3] Hard Crash/Restart Slot A Rehydrate + Live Silicon Open + SSE: http="
                                 cr " ms=" (%fmt2 rec-ms)
                                 " rehydrated=" (and (%str-find br "\"rehydrated_from_disk\":true" 0) #t)))))

                ;; [4] Bit-Flip Tamper Primary + Hard Crash/Restart -> Slot B Fallback + Self-Heal
                (let ((st (current-emmu-durable-checkpoint-store)))
                  (%corrupt-seal! (durable-checkpoint-primary-path st "bench-s1")))
                (simulate-durable-checkpoint-restart! bank: (make-dual-silicon-bank max-slots: 4))
                (let ((tf0 (%now-s)))
                  (let-values (((cf _hf bf)
                                (%tcp-req port "POST" "/v1/emmu/sessions/durable-stream/resume"
                                          "{\"tenant_domain\":1001,\"session_id\":\"bench-s1\",\"resume_cursor\":1280}")))
                    (let ((fb-ms (* (- (%now-s) tf0) 1000.0)))
                      (displayln "  [4] Bit-Flip Tamper + Crash/Restart Slot B Fallback + Self-Heal SSE: http="
                                 cf " ms=" (%fmt2 fb-ms)
                                 " fallback=" (and (%str-find bf "\"fallback_used\":true" 0) #t)
                                 " self_healed=" (and (%str-find bf "\"self_healed_primary\":true" 0) #t)))))

                ;; [5] Quarantine Latch Survives Hard Crash/Restart
                (%tcp-req port "POST" "/v1/emmu/sessions/firewall"
                          "{\"tenant_domain\":2002,\"action\":\"trip\"}")
                (%tcp-req port "POST" "/v1/emmu/sessions/durable-stream/start"
                          "{\"tenant_domain\":2002,\"session_id\":\"bench-fw\",\"total_tokens\":512,\"chunk_tokens\":256}")
                (reset-emmu-session-telemetry!)
                (reset-emmu-durable-checkpoint-serving! store-dir: bdir)
                (simulate-durable-checkpoint-restart!)
                (let ((tq0 (%now-s)))
                  (let-values (((cq _hq bq)
                                (%tcp-req port "POST" "/v1/emmu/sessions/durable-stream/resume"
                                          "{\"tenant_domain\":2002,\"session_id\":\"bench-fw\",\"resume_cursor\":256}")))
                    (let ((q-ms (* (- (%now-s) tq0) 1000.0)))
                      (displayln "  [5] Post-Restart Quarantine Latch Live TCP SSE: http="
                                 cq " ms=" (%fmt2 q-ms)
                                 " rollback_event=" (and (%str-find bq "event: quarantine-rollback" 0) #t)))))

                (let ((ltel (unified-serving-http-listener-telemetry srv))
                      (btel (dual-silicon-bank-telemetry (current-emmu-resumable-silicon-bank))))
                  (displayln "  [6] Conservation & Strict SSE: bank_conservation_ok="
                             (cdr (assq 'conservation-ok? btel))
                             " strict_sse_502=" (hash-get ltel "sse_strict_502"))
                  (displayln "BENCH_ADR0132_DURABLE_STREAMING_CHECKPOINT_OK"))))))
        (begin
          (stop-unified-serving-http-listener! srv)
          (dual-silicon-bank-drain! (current-emmu-resumable-silicon-bank))
          (%clean-dir! bdir))))))
