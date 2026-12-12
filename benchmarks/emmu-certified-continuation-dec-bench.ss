;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Pass Live Apple Silicon M2 Pro Benchmark for ADR-0156:
;;;   Durable Checkpoint Full De-C, Minimal-POSIX Syscall Slimming &
;;;   Native Certified Delimited-Continuation Distributed EMMU Effect Orchestration.

(import :tao3k/kontinuum/runtime/emmu-kv/durable-checkpoint-codec
        :tao3k/kontinuum/runtime/emmu-kv/graceful-drain-checkpoint
        :tao3k/kontinuum/runtime/emmu-kv/federated-bloom-inventory
        :tao3k/kontinuum/runtime/continuation/features/certified-orchestrator/orchestrator)

(export main)

(def (%now-us)
  (* 1000000.0 (time->seconds (current-time))))

(def (%fmt2 x)
  (let ((n (inexact->exact (round (* x 100.0)))))
    (string-append (number->string (quotient n 100)) "."
                   (let ((r (remainder (abs n) 100)))
                     (if (< r 10)
                       (string-append "0" (number->string r))
                       (number->string r))))))

(def (main . _args)
  (displayln "=== ADR-0156 Apple Silicon M2 Pro Durable De-C & Certified Continuation Benchmark ===")
  (let* ((gdig (compute-dsc-geometry-digest 16 128 512 256 256 32768 4))
         (skh  (compute-dsc-session-key-hash "bench-dsc-session"))
         (rec  (make-DurableCheckpointRecord
                 "bench-dsc-session" 42 skh 10 1024 512 256 4096 1000 300000 #f #f gdig ""))
         (rec2 (make-DurableCheckpointRecord
                 "bench-dsc-session" 42 skh 11 1024 768 256 4096 1000 300000 #f #f gdig ""))
         (ddig (graceful-drain-directory-digest ".cache/bench-adr0156"))
         (tkt0 (GracefulHandoffTicket 4242 'sealed 10 11 3 1 0 0 0 ddig 123456789 ""))
         (b0   (emmu-bloom-insert-prefix (emmu-bloom-empty-hex) #x12345678 #x9abcdef0)))

    ;; [0] Pure Gerbil-Scheme `:std/crypto/digest` Durable Checkpoint Seal + Rotation + Recovery (4000x, 0 FFI)
    (let ((t0 (%now-us)))
      (let lp ((i 0))
        (when (< i 4000)
          (let-values (((ok? shex) (seal-durable-checkpoint-record rec)))
            (let* ((srec (make-DurableCheckpointRecord
                           "bench-dsc-session" 42 skh 10 1024 512 256 4096 1000 300000 #f #f gdig shex))
                   (su8  (let-values (((_p _u64 s _r _g _e)
                                       (dsc-parse-checkpoint-json
                                         (dsc-record->json-string
                                           srec
                                           '((n-layers . 16) (n-experts . 128) (hidden-dim . 512)
                                             (shffn . 256) (sffn . 256) (vocab-size . 32768)
                                             (top-k . 4) (n-hot . 48) (cand-count . 256))
                                           '((cand-elide . 128) (cand-jf . 64)
                                             (verified-ms? . #t) (delta-ready? . #t))))))
                           s)))
              (dsc-check-rotation-pure #t #t srec su8 rec2)
              (dsc-verify-and-plan-recovery-pure #t #t srec su8 #f #f #f #f 42 skh gdig 1500 512 #f)))
          (lp (+ i 1))))
      (let ((dt (- (%now-us) t0)))
        (displayln "[0] Pure-Scheme Durable Checkpoint Seal+JSON+Rotate+Recover (4000x, 0 FFI): "
                   (%fmt2 (/ dt 4000.0)) " us/cycle")))

    ;; [1] Pure Gerbil-Scheme `:std/crypto/digest` Handoff Ticket Seal + Verify (4000x, 0 FFI)
    (let ((t0 (%now-us)))
      (let lp ((i 0))
        (when (< i 4000)
          (let* ((hex (graceful-drain-seal-ticket tkt0))
                 (tkt (GracefulHandoffTicket 4242 'sealed 10 11 3 1 0 0 0 ddig 123456789 hex)))
            (graceful-drain-verify-ticket-pure tkt #t 11 ddig 3))
          (lp (+ i 1))))
      (let ((dt (- (%now-us) t0)))
        (displayln "[1] Pure-Scheme Handoff Ticket Seal+Verify (4000x, 0 FFI): "
                   (%fmt2 (/ dt 4000.0)) " us/pair")))

    ;; [2] Certified Delimited-Continuation 'tail Zero-Capture Routing (4000x, 0 FFI)
    (let ((t0 (%now-us)))
      (let lp ((i 0))
        (when (< i 4000)
          (run-emmu-certified-tail-routing
            42 "bench-tail" b0 #x12345678 #x9abcdef0 12 16 4096 1024 2 8 gdig 1 1024 256 256)
          (lp (+ i 1))))
      (let ((dt (- (%now-us) t0)))
        (displayln "[2] Certified Delimited-Continuation 'tail Routing+Seal (4000x, 0 capture): "
                   (%fmt2 (/ dt 4000.0)) " us/op")))

    ;; [3] Certified Delimited-Continuation 'fast-abort Guard (10000x, 0 capture)
    (let ((t0 (%now-us)))
      (let lp ((i 0))
        (when (< i 10000)
          (run-emmu-certified-failover-guard
            42 5 3 0 1 2 999 30000 3 5 2 2 4 2 #t)
          (run-emmu-certified-failover-guard
            0 5 3 0 1 2 999 30000 3 5 2 2 4 2 #t)
          (lp (+ i 1))))
      (let ((dt (- (%now-us) t0)))
        (displayln "[3] Certified Delimited-Continuation 'fast-abort Admit+Abort (10000x, 0 capture): "
                   (%fmt2 (/ dt 10000.0)) " us/pair")))

    ;; [4] Certified Delimited-Continuation 'full Transparent Evacuation Suspend+Verify+Resume (2000x, opaque-top? = #f)
    (let ((t0 (%now-us)))
      (let lp ((i 0))
        (when (< i 2000)
          (let ((s (start-emmu-certified-evacuation-migration
                     42 "bench-mig" gdig 5 1024 512 256 cont-epoch: 7)))
            (resume-emmu-certified-evacuation-migration! s "peer-target"))
          (lp (+ i 1))))
      (let ((dt (- (%now-us) t0)))
        (displayln "[4] Certified Delimited-Continuation 'full Suspend+Resume (2000x, opaque=#f): "
                   (%fmt2 (/ dt 2000.0)) " us/migration"))))
  (displayln "BENCH_ADR0156_CERTIFIED_CONTINUATION_DEC_OK"))
