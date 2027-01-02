;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 35 Live Apple M2 Pro Cross-Process FNV-1a Portable Continuation
;;; Checkpoint & Zero-RAM Hibernation / Cold-Boot Replay (`REQ-IDWR-32`, `gxi -:p4`):
;;;   Proves across TWO completely separate Worker OS process lifecycles
;;;   (`Coordinator = 0 MB GPU`):
;;;     1. Session A runs 16 tokens on `Qwen4-35B-A3B` 40L + `16x` Cold `PLE`
;;;        (`11.52 GB` Shard-2), captures one-shot continuation via
;;;        `idwr-eff-hibernate-at-cut!`, seals cut with FNV-1a to disk, and
;;;        FULLY EXITS Worker OS process (`hibernated_worker_rss = 0 MiB` —
;;;        100% of 32 GB Mac RAM returned to macOS!).
;;;     2. Tamper-Rejection Gate: modifies 1 byte of a copied checkpoint file
;;;        and verifies `continuation-checkpoint-load` fail-closed rejects (`#f`)!
;;;     3. Session B ("tomorrow cold-boot replay"): verifies FNV-1a seal, spawns
;;;        a BRAND-NEW Worker OS PID, resumes from exact `cursor-token-id` for
;;;        the remaining 16 tokens + `16x` Cold `PLE` (`16 + 16 = 32/32` tokens,
;;;        `32x` Cold `PLE`, `nan = 0`, `REQ-IDWR-32 = #t`).

(import :tao3k/kontinuum/server/http-plane/features/cluster-gateway/worker-session
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/control-plane
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/checkpoint)

(def (must cond msg . args)
  (unless cond (apply error (cons (string-append "ASSERT-FAIL: " msg) args))))

(def (%r2 x) (/ (round (* 100.0 x)) 100.0))

(def (%write-tampered-copy! src dst)
  (let* ((s (call-with-input-file src (lambda (p) (read-line p #f))))
         (b (string->bytes s)))
    ;; Flip a digit inside the serialized cut payload to corrupt integrity
    (u8vector-set! b (- (u8vector-length b) 3)
                   (bitwise-xor (u8vector-ref b (- (u8vector-length b) 3)) 1))
    (call-with-output-file (list path: dst truncate: #t)
      (lambda (p) (write-subu8vector b 0 (u8vector-length b) p)))))

(def (run-phase35-tests!)
  ;; 1. Negative REQ-IDWR-32 formal contract gates
  (must (idwr-portable-ckpt-admitted? 1 1 1 0 1 1 32 16 16 1 0 0) "req32 valid 16+16")
  (must (not (idwr-portable-ckpt-admitted? 1 0 1 0 1 1 32 16 16 1 0 0)) "req32 reject tamper")
  (must (not (idwr-portable-ckpt-admitted? 1 1 0 800 1 1 32 16 16 1 0 0)) "req32 reject non-zero hibernate")
  (must (not (idwr-portable-ckpt-admitted? 1 1 1 0 1 1 32 16 12 1 0 0)) "req32 reject dropped tokens")
  (displayln "P35_CONTRACT_REQ_IDWR_32_OK")

  (let* ((ckpt-path "/tmp/idwr_p35_continuation_cut.ckpt")
         (bad-path  "/tmp/idwr_p35_tampered_cut.ckpt")
         (ckptr     (make-portable-continuation-checkpointer))
         (sess-a    (make-worker-session-controller 19435))
         (plane-a   (make-idwr-delimited-control-plane sess-a)))
    (try
      ;; 2. Session A: Run 16 tokens of a 32-token Qwen4-35B + Cold PLE reasoning turn,
      ;;    then hibernate via delimited continuation to 0 MiB Worker RAM!
      (let* ((vm (session-open-worker! sess-a))
             (hib (with-hibernating-continuation ckptr sess-a
                    (lambda ()
                      (with-idwr-control-plane plane-a
                        (lambda ()
                          (let* ((prompt "Persist Qwen4-35B sparse MoE continuation across sessions")
                                 (r1 (idwr-eff-decode! plane-a prompt 2 16 6144 0)))
                            (idwr-eff-hibernate-at-cut!
                              ckptr ckpt-path 2
                              (cdr (assq 'last-token-id r1))
                              32
                              (cdr (assq 'total-tokens r1))
                              (cdr (assq 'total-ple-lookups r1))
                              16
                              (prompt->seed-token prompt))
                            (error "unreachable after hibernate"))))))))
        (displayln "Session A hibernated (0 MiB Worker RAM!) | Live macOS avail="
                   (cdr (assq 'avail-ram-mb vm)) " MiB")
        (displayln "  [1-hibernate-cut]   old_pid=" (cdr (assq 'hibernated-pid hib))
                   " exited=" (cdr (assq 'hibernated-worker-exited hib))
                   " hib_worker_rss=" (cdr (assq 'hibernated-worker-rss-mb hib)) " MiB"
                   " pre_toks=" (cdr (assq 'pre-toks hib))
                   " pre_ple=" (cdr (assq 'pre-ple hib)) "x"
                   " cursor=" (cdr (assq 'cursor-tok hib))
                   " fnv1a_seal=" (cdr (assq 'seal hib)))
        (must (and (cdr (assq 'hibernated hib))
                   (= (cdr (assq 'hibernated-worker-exited hib)) 1)
                   (= (cdr (assq 'hibernated-worker-rss-mb hib)) 0)
                   (= (cdr (assq 'pre-toks hib)) 16)
                   (= (cdr (assq 'pre-ple hib)) 16)) "session A hibernate failed")

        ;; 3. Tamper-Rejection Gate: flip 1 byte -> fail-closed reject!
        (%write-tampered-copy! ckpt-path bad-path)
        (let ((tamper-rejected? (not (continuation-checkpoint-load bad-path))))
          (displayln "  [2-tamper-gate]     corrupted_1_byte_rejected=" tamper-rejected?)
          (must tamper-rejected? "tampered checkpoint was NOT rejected!")

          ;; 4. Session B ("Tomorrow Cold-Boot Replay"): brand-new Worker OS PID!
          (let ((rep (resume-from-continuation-checkpoint!
                       ckpt-path 19436 tamper-rejected? (cdr (assq 'hibernated-pid hib)))))
            (displayln "  [3-cold-boot-replay] old_pid=" (cdr (assq 'hibernated-pid hib))
                       " -> new_pid=" (cdr (assq 'resumed-pid rep))
                       " cursor=" (cdr (assq 'resumed-cursor-tok rep))
                       " toks=" (cdr (assq 'pre-tokens rep)) "+" (cdr (assq 'post-tokens rep))
                       "=" (cdr (assq 'total-tokens rep)) "/" (cdr (assq 'target-tokens rep))
                       " ple=" (cdr (assq 'total-ple-lookups rep)) "x"
                       " e2e=" (%r2 (cdr (assq 'replay-e2e-tok-s rep))) " tok/s"
                       " rss=" (cdr (assq 'replay-end-rss-mb rep)) " MiB"
                       " coord_rss=" (cdr (assq 'coord-rss-now-mb rep)) " MiB (delta="
                       (cdr (assq 'coord-rss-delta-mb rep)) " MiB, 0 MB GPU!)"
                       " exit=" (cdr (assq 'worker-exit rep))
                       " req32=" (cdr (assq 'req32-ok rep)))
            (must (and (cdr (assq 'new-pid-distinct rep))
                       (= (cdr (assq 'total-tokens rep)) 32)
                       (= (cdr (assq 'total-ple-lookups rep)) 32)
                       (= (cdr (assq 'max-active-big rep)) 1)
                       (= (cdr (assq 'total-nan-inf rep)) 0)
                       (= (cdr (assq 'worker-exit rep)) 0)
                       (<= (cdr (assq 'coord-rss-delta-mb rep)) 32)
                       (cdr (assq 'req32-ok rep))) "cold-boot replay gate failed"))))
      (finally
        (session-close! sess-a)
        (with-catch void (lambda () (delete-file ckpt-path)))
        (with-catch void (lambda () (delete-file bad-path))))))
  (displayln "\nHARNESS-OK"))

(run-phase35-tests!)
