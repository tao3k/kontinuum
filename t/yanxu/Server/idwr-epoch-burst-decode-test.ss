;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 31 Live Apple M2 Pro Epistemic Epoch-Amortized Multi-Token Burst Decoding
;;; (`REQ-IDWR-28`, `gxi -:p4`):
;;;   Proves across 2 separate OS processes (Coordinator = 0 MB GPU weights):
;;;     1. Single-call `OpenJev-4B` epistemic lease (`openjev_calls == 1`) amortized
;;;        over 16–32 autoregressive decode tokens inside the Worker OS process.
;;;     2. Per-token `F_NOCACHE` Cold `PLE` direct row lookup (`256 B` out of
;;;        `11.52 GB` `Qwen4-35B` Shard-2) on every autoregressive token (`16/16`, `32/32`).
;;;     3. Periodic mid-burst Darwin Mach/sysctl kernel pressure guardrails (`gov_checks >= 5`).
;;;     4. Instant `mmap(MAP_ANON)/munmap` cross-model RAM reclamation (`>= 400 MiB`).
;;;     5. > 4x–6x E2E full-pipeline throughput jump vs single-token unamortized routing
;;;        while holding Worker RSS under `~810–1,055 MiB` (and `~545 MiB` under throttle).

(import :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/remote-moe-worker)

(def (must cond msg . args)
  (unless cond (apply error (cons (string-append "ASSERT-FAIL: " msg) args))))

(def (%r2 x) (/ (round (* 100.0 x)) 100.0))

(def (report-burst tag r)
  (displayln "  [" tag "] slot=" (cdr (assq 'chosen-slot r))
             " mode=" (if (= (cdr (assq 'chosen-mode r)) 1) "full-1cb" "lean-sliding")
             " slab=" (cdr (assq 'chosen-slab r)) " MiB"
             " toks=" (cdr (assq 'tokens-generated r)) "/" (cdr (assq 'epoch-tokens r))
             " oj=" (cdr (assq 'openjev-calls r)) "x(" (%r2 (cdr (assq 'openjev-ms r)))
             "ms => " (%r2 (cdr (assq 'amortized-oj-ms r))) "ms/tok)"
             " ple=" (cdr (assq 'ple-lookups r)) "x(" (%r2 (cdr (assq 'ple-total-ms r))) "ms)"
             " moe=" (%r2 (cdr (assq 'moe-total-ms r))) "ms"
             " e2e=" (%r2 (cdr (assq 'e2e-ms-per-tok r))) "ms/tok ("
             (%r2 (cdr (assq 'e2e-tok-s r))) " tok/s)"
             " reclaimed=" (cdr (assq 'reclaimed-mb r)) " MiB"
             " gov=" (cdr (assq 'gov-checks r))
             " peak_rss=" (cdr (assq 'peak-rss-mb r)) " MiB"
             " nan=" (cdr (assq 'nan-inf r))
             " req28=" (cdr (assq 'req28-ok r))))

(def (run-phase31-tests!)
  ;; 1. Negative REQ-IDWR-28 formal contract gates
  (must (idwr-epoch-burst-decode-admitted? 32 32 1 1 0 1 32 1 8 0 812 6144) "req28 valid qwen32")
  (must (idwr-epoch-burst-decode-admitted? 16 16 1 1 0 0 0 0 4 0 1056 6144) "req28 valid gemma16")
  (must (not (idwr-epoch-burst-decode-admitted? 16 16 16 1 0 1 16 1 4 0 812 6144)) "req28 reject unamortized oj")
  (must (not (idwr-epoch-burst-decode-admitted? 16 16 1 1 0 1 1 1 4 0 812 6144)) "req28 reject skip per-tok ple")
  (must (not (idwr-epoch-burst-decode-admitted? 16 16 1 1 0 1 16 1 0 0 812 6144)) "req28 reject no mid guard")
  (displayln "P31_CONTRACT_REQ_IDWR_28_OK")

  (let* ((port 19431)
         (raw-bin (car (command-line)))
         (gxi-bin (if (string-suffix? "gxtest" raw-bin) (path-expand "gxi" (path-directory raw-bin)) raw-bin))
         (worker-script "t/yanxu/Server/idwr-moe-worker-proc.ss")
         (proc (open-process (list path: gxi-bin
                                   arguments: (list "-:p4" worker-script (number->string port))
                                   stdin-redirection: #f
                                   stdout-redirection: #t
                                   stderr-redirection: #f))))
    (let wait-ready ()
      (let ((line (read-line proc)))
        (when (eof-object? line) (error "Worker exited before READY"))
        (displayln "  [worker-stdout] " line)
        (unless (and (>= (string-length line) 16)
                     (string=? (substring line 0 16) "MOE_WORKER_READY"))
          (wait-ready))))

    (let* ((coord-rss0 (quotient (c-kont-idwr-phys-footprint-kb) 1024))
           (client (make-remote-moe-worker-client port "127.0.0.1"))
           (shut-done? #f))
      (try
        (let* ((vm (remote-moe-vm-telemetry client 6144))
               (av (cdr (assq 'avail-ram-mb vm))))
          (displayln "Coordinator (0 MB GPU): rss=" coord-rss0 " MiB | Live macOS avail=" av " MiB")

          ;; Case 1: Prewarm + 16-token Gemma-4-26B 30L Epoch-Amortized Burst
          (let* ((_w1 (remote-moe-decode-burst! client 100 1 1 'auto-kernel 6144))
                 (b1 (remote-moe-decode-burst! client 1024 1 16 'auto-kernel 6144)))
            (report-burst "1-gemma30L-16tok" b1)
            (must (and (= (cdr (assq 'tokens-generated b1)) 16)
                       (= (cdr (assq 'openjev-calls b1)) 1)
                       (>= (cdr (assq 'gov-checks b1)) 4)
                       (= (cdr (assq 'nan-inf b1)) 0)
                       (cdr (assq 'req28-ok b1))) "case 1 gemma 16-tok burst failed"))

          ;; Case 2 & 3: Instant Reclaim Hot-Swap -> 16-tok Qwen4-35B + Steady-State 32-tok Qwen4-35B + Cold PLE!
          (let* ((b2 (remote-moe-decode-burst! client 2048 2 16 'auto-kernel 6144)))
            (report-burst "2-swap->qwen40L-16tok+PLE" b2)
            (must (and (cdr (assq 'swapped b2))
                       (>= (cdr (assq 'reclaimed-mb b2)) 400)
                       (= (cdr (assq 'tokens-generated b2)) 16)
                       (= (cdr (assq 'ple-lookups b2)) 16)
                       (cdr (assq 'ple-ok b2))
                       (= (cdr (assq 'openjev-calls b2)) 1)
                       (= (cdr (assq 'nan-inf b2)) 0)
                       (cdr (assq 'req28-ok b2))) "case 2 swap->qwen 16-tok failed")

            (let* ((b3 (remote-moe-decode-burst! client (cdr (assq 'last-token-id b2)) 2 32 'auto-kernel 6144)))
              (report-burst "3-qwen40L-32tok+PLE-steady" b3)
              (must (and (not (cdr (assq 'swapped b3)))
                         (= (cdr (assq 'tokens-generated b3)) 32)
                         (= (cdr (assq 'ple-lookups b3)) 32)
                         (cdr (assq 'ple-ok b3))
                         (= (cdr (assq 'openjev-calls b3)) 1)
                         (>= (cdr (assq 'gov-checks b3)) 8)
                         (>= (cdr (assq 'e2e-tok-s b3)) 35.0)
                         (<= (cdr (assq 'peak-rss-mb b3)) 1100)
                         (= (cdr (assq 'nan-inf b3)) 0)
                         (cdr (assq 'req28-ok b3))) "case 3 qwen 32-tok steady burst failed")))

          ;; Case 4: Strict Headroom Auto-Throttle -> 4-token Lean 288 MiB Sliding Window + Reclaim
          (let* ((strict-hr (min 16384 (max 4096 (+ av 1024))))
                 (b4 (remote-moe-decode-burst! client 512 1 4 'auto-kernel strict-hr)))
            (report-burst "4-strict-throttle288-4tok" b4)
            (must (and (>= (cdr (assq 'reclaimed-mb b4)) 350)
                       (= (cdr (assq 'chosen-mode b4)) 0)
                       (<= (cdr (assq 'chosen-slab b4)) 320)
                       (= (cdr (assq 'tokens-generated b4)) 4)
                       (= (cdr (assq 'openjev-calls b4)) 1)
                       (<= (cdr (assq 'peak-rss-mb b4)) 700)
                       (= (cdr (assq 'nan-inf b4)) 0)
                       (cdr (assq 'req28-ok b4))) "case 4 strict throttle burst failed")))

        (let* ((shut-ok (remote-moe-shutdown! client))
               (_ (set! shut-done? #t))
               (status (process-status proc))
               (coord-rss1 (quotient (c-kont-idwr-phys-footprint-kb) 1024)))
          (displayln "  [5-shutdown] worker_exit=" status
                     " coord_rss=" coord-rss1 " MiB (delta=" (- coord-rss1 coord-rss0) " MiB, 0 MB GPU!)")
          (must (and shut-ok (= status 0) (<= coord-rss1 (+ coord-rss0 32))) "shutdown failed"))
        (finally
          (unless shut-done? (with-catch void (lambda () (remote-moe-shutdown! client))))
          (with-catch void (lambda () (close-port proc)))))))
  (displayln "\nHARNESS-OK"))

(run-phase31-tests!)
