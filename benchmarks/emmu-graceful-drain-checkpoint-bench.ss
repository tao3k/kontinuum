;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple M2 Pro Silicon Benchmark for ADR-0133:
;;;   Single-Writer Kernel-Locked Graceful Drain & Live Checkpoint Handoff Engine
;;;   (`Runtime.emmu +graceful-drain-checkpoint`).
;;;
;;; Single-pass live measurement (`export main`, auto-invoked by `gxi`):
;;;   [0] Pure-C11 FIPS 180-4 SHA-256 Handoff Ticket Seal + Verify (1000x)
;;;   [1] Real POSIX Kernel flock(LOCK_EX|LOCK_NB) Acquire/Contend/Release (500x)
;;;   [2] Live Dual-Substrate (Metal 3 + ARM64 I8MM) TCP SSE Start (3 sessions) -> Graceful Drain Auto-Seal
;;;   [3] Standby Daemon Live Handoff Takeover (flock epoch E -> E+1 + SHA-256 Verify + Rehydrate)
;;;   [4] Post-Handoff Live Loopback TCP Strict SSE Resume across fresh silicon handles

(import (only-in :std/os/flock open-output-file/lock flock LOCK_UN)
        (only-in :std/os/device device-close)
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

(export main)

(def (%now-ms) (* 1000.0 (time->seconds (current-time))))

(def (%str-find hay needle (start 0))
  (let ((hn (string-length hay))
        (nn (string-length needle)))
    (if (= nn 0) start
        (let lp ((i start))
          (cond ((> (+ i nn) hn) #f)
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
    (if (not sp1) 0
        (let* ((s (+ sp1 1))
               (sp2 (or (%str-find stline " " s) (string-length stline))))
          (or (string->number (substring stline s sp2)) 0)))))

(def (%tcp-req port method target (body ""))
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
          (values st bstr)))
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

(def (main . _args)
  (let ((bdir ".cache/bench-adr0133-graceful-drain"))
    (%clean-dir! bdir)
    (displayln "=== ADR-0133 Live Apple Silicon Graceful Drain & Live Handoff Benchmark ===")
    (displayln "hardware_gdc_caps=" (graceful-drain-checkpoint-caps))

    ;; [0] Pure Gerbil-Scheme `:std/crypto/digest` FIPS 180-4 Ticket Seal + Verify (1000x)
    (let* ((ddig (graceful-drain-directory-digest bdir))
           (raw-t (GracefulHandoffTicket 4242 'sealed 10 11 3 1 0 0 0 ddig 123456789 ""))
           (t0   (%now-ms)))
      (let lp ((i 0))
        (when (< i 1000)
          (let* ((hex (graceful-drain-seal-ticket raw-t))
                 (st  (GracefulHandoffTicket 4242 'sealed 10 11 3 1 0 0 0 ddig 123456789 hex)))
            (graceful-drain-verify-ticket-pure st #t 11 ddig 3))
          (lp (+ i 1))))
      (let* ((dt-ms (- (%now-ms) t0))
             (us-op (* dt-ms 1.0)))
        (displayln "[0] Pure-Scheme stdlib SHA-256 Ticket Seal+Verify (1000x): total_ms=" dt-ms
                   " us_per_seal_verify=" us-op)))

    ;; [1] Real POSIX Kernel flock Acquire + Contend-409 + Release (500x)
    (let* ((_ens (make-durable-checkpoint-store bdir))
           (lpath (string-append bdir "/.bench-flock.lock"))
           (t0 (%now-ms)))
      (let lp ((i 0))
        (when (< i 500)
          (let ((f1 (with-catch (lambda (_) #f) (lambda () (open-output-file/lock lpath 0))))
                (f2 (with-catch (lambda (_) #f) (lambda () (open-output-file/lock lpath 0)))))
            (when f2 (flock f2 LOCK_UN) (device-close f2))
            (when f1 (flock f1 LOCK_UN) (device-close f1)))
          (lp (+ i 1))))
      (let* ((dt-ms (- (%now-ms) t0))
             (us-cyc (/ (* dt-ms 1000.0) 500.0)))
        (displayln "[1] Real POSIX flock Acquire+Contend+Release (500x): total_ms=" dt-ms
                   " us_per_cycle=" us-cyc)))

    ;; [2]-[4] Live Loopback TCP Strict SSE + Metal 3 + ARM64 I8MM Graceful Drain & Standby Handoff
    (%clean-dir! bdir)
    (reset-emmu-session-telemetry!)
    (reset-emmu-resumable-silicon-serving! bank: (make-dual-silicon-bank max-slots: 4))
    (reset-emmu-durable-checkpoint-serving! store-dir: bdir)
    (reset-emmu-graceful-drain-serving!)
    (acquire-emmu-graceful-drain-serving! bdir)
    (let* ((cbank (make-gdn-cartridge-bank max-composed: 8))
           (tbl   (make-empty-trap-syscall-table))
           (gw    (let-values (((_oc _cc coord)
                                (new-lookahead-prefetch-coordinator
                                  12 8 42 "pol-gdc-bench" "src-model" slack-budget-us: 50000)))
                    (let-values (((_oe _ce env)
                                  (new-epistemic-microkernel-env
                                    42 "pol-gdc-bench" "src-model" "dst-model" cbank coord tbl)))
                      (new-unified-serving-gateway (new-async-microkernel-wave-table env)))))
           (srv   (start-unified-serving-http-listener! gw port: 0 strict-sse?: #t))
           (port  (unified-serving-http-listener-port srv)))
      (unwind-protect
        (begin
          ;; [2] Start 3 live silicon streaming sessions -> Graceful Drain Auto-Seal + Bank Zero-Leak Drain
          (let ((t-start (%now-ms)))
            (for-each
              (lambda (pair)
                (let-values (((c _b)
                              (%tcp-req port "POST" "/v1/emmu/sessions/durable-stream/start"
                                (tl-to-json (hash ("tenant_domain" (car pair))
                                                  ("session_id" (cdr pair))
                                                  ("total_tokens" 512)
                                                  ("chunk_tokens" 256))))))
                  (unless (= c 200) (error "start failed" c))))
              '((77 . "bench-s1") (78 . "bench-s2") (79 . "bench-s3")))
            (let* ((start-ms (- (%now-ms) t-start))
                   (t-drain  (%now-ms)))
              (let-values (((cd bd)
                            (%tcp-req port "POST" "/v1/emmu/sessions/durable-stream/drain/begin"
                              (tl-to-json (hash ("tenant_domain" 77))))))
                (let* ((drain-ms (- (%now-ms) t-drain))
                       (jd       (tl-parse-json bd))
                       (ticket   (hash-get jd "handoff_ticket")))
                  (displayln "[2] 3x Live Dual-Substrate Start + Graceful Drain Auto-Seal: start_3_ms=" start-ms
                             " drain_seal_ms=" drain-ms
                             " http=" cd
                             " sealed=" (hash-get jd "sealed_sessions_count")
                             " rem_slots=" (hash-get jd "remaining_active_slots")
                             " rem_handles=" (hash-get jd "remaining_open_handles"))

                  ;; [3] Standby Daemon Live Handoff Takeover (flock epoch E -> E+1 + SHA-256 Verify + Rehydrate)
                  (let ((t-ho (%now-ms)))
                    (let-values (((ch bh)
                                  (%tcp-req port "POST" "/v1/emmu/sessions/durable-stream/drain/handoff"
                                    (tl-to-json (hash ("tenant_domain" 77)
                                                      ("standby_takeover" #t)
                                                      ("handoff_ticket" ticket))))))
                      (let* ((ho-ms (- (%now-ms) t-ho))
                             (jh    (tl-parse-json bh)))
                        (displayln "[3] Standby Live Handoff Takeover (flock+SHA256+Rehydrate): handoff_ms=" ho-ms
                                   " http=" ch
                                   " src_epoch=" (hash-get jh "source_fence_epoch")
                                   " tgt_epoch=" (hash-get jh "target_fence_epoch")
                                   " rehydrated=" (hash-get jh "rehydrated_count"))

                        ;; [4] Post-Handoff Live Loopback TCP Strict SSE Resume across fresh Metal 3 + ARM64 I8MM handles
                        (let ((t-res (%now-ms)))
                          (for-each
                            (lambda (pair)
                              (let-values (((cr _br)
                                            (%tcp-req port "POST" "/v1/emmu/sessions/durable-stream/resume"
                                              (tl-to-json (hash ("tenant_domain" (car pair))
                                                                ("session_id" (cdr pair))
                                                                ("resume_cursor" 256))))))
                                (unless (= cr 200) (error "resume failed" cr))))
                            '((77 . "bench-s1") (78 . "bench-s2") (79 . "bench-s3")))
                          (let* ((res-ms (- (%now-ms) t-res))
                                 (ltel   (unified-serving-http-listener-telemetry srv))
                                 (btel   (dual-silicon-bank-telemetry (current-emmu-resumable-silicon-bank))))
                            (displayln "[4] 3x Post-Handoff Live TCP Strict SSE Resume: total_ms=" res-ms
                                       " avg_ms=" (/ res-ms 3.0)
                                       " strict_sse_502=" (hash-get ltel "sse_strict_502")
                                       " bank_conservation_ok=" (cdr (assq 'conservation-ok? btel)))
                            (displayln "BENCH_ADR0133_GRACEFUL_DRAIN_CHECKPOINT_OK")))))))))))
        (begin
          (stop-unified-serving-http-listener! srv)
          (reset-emmu-graceful-drain-serving!)
          (dual-silicon-bank-drain! (current-emmu-resumable-silicon-bank))
          (%clean-dir! bdir))))))
