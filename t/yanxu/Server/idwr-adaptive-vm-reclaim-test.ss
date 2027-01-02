;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 28 Live Apple M2 Pro Verification (`REQ-IDWR-25`, Gambit Actor-Fanout `gxi -:p4`):
;;;   1. Direct `mmap(MAP_ANON)` + `munmap` Instant Kernel VM-Ledger Physical RAM
;;;      Reclamation (bypasses Darwin `libmalloc` magazine retention -> returns
;;;      `>= 400–700 MiB` instantaneously to macOS on hot-swap unload!).
;;;   2. Closed-Loop Live `OpenJev-4B` + Desktop-Pressure Adaptive Policy Router
;;;      (`OP_IDWR_MOE_ROUTE_STEP = 21`) across 2 OS processes (Coordinator `0 MB` GPU!):
;;;        - Task 1 (low pressure): routes to 30L Gemma-4 1-CB (`832 MiB`)
;;;        - Task 2 (same regime, low pressure): zero-swap cache hit (`swapped = #f`)
;;;        - Task 3 (low pressure -> 40L Qwen4): proves instant physical RAM reclaim
;;;          (`>= 400 MiB` dropped before Qwen4 loads!) + Full-40L 1-CB execution
;;;        - Task 4 (HIGH desktop pressure): autonomously throttles to Ultra-Lean
;;;          `288 MiB` Sliding Window (`mode = 0`), reclaiming `>= 400 MiB` back to macOS!

(import :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/remote-moe-worker)

(def (must cond msg . args)
  (unless cond (apply error (cons (string-append "ASSERT-FAIL: " msg) args))))

(def (%r2 x) (/ (round (* 100.0 x)) 100.0))

(def (report-route tag r)
  (displayln "  [" tag "] slot=" (cdr (assq 'chosen-slot r))
             " mode=" (if (= (cdr (assq 'chosen-mode r)) 1) "full-1cb" "ultra-lean-sliding")
             " slab=" (cdr (assq 'chosen-slab r)) " MiB"
             " swapped=" (cdr (assq 'swapped r))
             " rss=" (cdr (assq 'rss-before-mb r)) "->" (cdr (assq 'rss-unload-mb r))
             "->" (cdr (assq 'rss-after-mb r)) " MiB"
             " (reclaimed=" (cdr (assq 'rss-reclaimed r)) " MiB!)"
             " wall=" (%r2 (cdr (assq 'wall-ms r))) " ms"
             " gpu=" (%r2 (cdr (assq 'gpu-ms r))) " ms"
             " tok/s=" (%r2 (cdr (assq 'moe-tok-s r)))
             " nan=" (cdr (assq 'nan-inf r))
             " req25=" (cdr (assq 'req25-ok r))))

(def (run-phase28-tests!)
  ;; 1. Negative REQ-IDWR-25 formal contract checks
  (must (idwr-vm-reclaim-adaptive-route-admitted? 1 1054 290 400 0 1 600 1 0 0) "req25 valid low-p")
  (must (idwr-vm-reclaim-adaptive-route-admitted? 1 880 295 400 1 0 288 1 0 0) "req25 valid high-p")
  (must (not (idwr-vm-reclaim-adaptive-route-admitted? 0 1054 290 400 0 1 600 1 0 0)) "req25 reject malloc-leak")
  (must (not (idwr-vm-reclaim-adaptive-route-admitted? 1 1054 1050 400 0 1 600 1 0 0)) "req25 reject no-reclaim")
  (must (not (idwr-vm-reclaim-adaptive-route-admitted? 1 1054 290 400 1 1 832 1 0 0)) "req25 reject ignore-pressure")
  (displayln "P28_CONTRACT_REQ_IDWR_25_OK")

  (let* ((port 19428)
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

    (let* ((coord-rss-start (quotient (c-kont-idwr-phys-footprint-kb) 1024))
           (client (make-remote-moe-worker-client port "127.0.0.1"))
           (shut-done? #f))
      (try
        (displayln "Coordinator OS process (0 MB GPU weights): rss=" coord-rss-start " MiB")
        (must (<= coord-rss-start 256) "Coordinator baseline RSS > 256 MiB")

        ;; Task 1: Low desktop pressure -> Slot 1 (Gemma-4-26B 30L Full-1CB, 832 MiB slab)
        (let ((r1 (remote-moe-route-step! client 1 #f 0 0)))
          (report-route "1-route-gemma30L-cold" r1)
          (must (and (= (cdr (assq 'chosen-slot r1)) 1) (= (cdr (assq 'chosen-mode r1)) 1)
                     (cdr (assq 'swapped r1)) (= (cdr (assq 'nan-inf r1)) 0)
                     (cdr (assq 'req25-ok r1))) "task 1 failed"))

        ;; Task 2: Same regime, low pressure -> ZERO swap overhead (`swapped = #f`)!
        (let ((r2 (remote-moe-route-step! client 1 #f 0 0)))
          (report-route "2-route-gemma30L-hit" r2)
          (must (and (= (cdr (assq 'chosen-slot r2)) 1) (not (cdr (assq 'swapped r2)))
                     (= (cdr (assq 'nan-inf r2)) 0) (cdr (assq 'req25-ok r2))) "task 2 zero-swap failed"))

        ;; Task 3: Regime switch -> Slot 2 (Qwen4-35B 40L Full-1CB, 600 MiB slab)
        ;; MUST PROVE INSTANT KERNEL VM-LEDGER PHYSICAL RECLAMATION >= 400 MiB!!
        (let* ((r3 (remote-moe-route-step! client 2 #f 0 400))
               (r3b (remote-moe-route-step! client 2 #f 0 0)))
          (report-route "3-swap->qwen40L-reclaim" r3)
          (report-route "4-route-qwen40L-hit" r3b)
          (must (>= (cdr (assq 'rss-reclaimed r3)) 400)
                "mmap/munmap failed to reclaim >= 400 MiB on Gemma-4 unload!" (cdr (assq 'rss-reclaimed r3)))
          (must (and (= (cdr (assq 'chosen-slot r3)) 2) (= (cdr (assq 'chosen-mode r3)) 1)
                     (cdr (assq 'req25-ok r3)) (not (cdr (assq 'swapped r3b)))
                     (= (cdr (assq 'nan-inf r3b)) 0)) "task 3 failed"))

        ;; Task 4: HIGH DESKTOP MEMORY PRESSURE -> Autonomous throttle to Ultra-Lean 288 MiB Sliding!
        ;; MUST PROVE INSTANT PHYSICAL RECLAMATION >= 350 MiB AND worker_rss <= 700 MiB!!
        (let ((r4 (remote-moe-route-step! client 1 #t 0 350)))
          (report-route "5-pressure-high->lean288" r4)
          (must (>= (cdr (assq 'rss-reclaimed r4)) 350)
                "mmap/munmap failed to reclaim >= 350 MiB on Qwen4 unload!" (cdr (assq 'rss-reclaimed r4)))
          (must (and (= (cdr (assq 'chosen-mode r4)) 0)
                     (<= (cdr (assq 'chosen-slab r4)) 320)
                     (<= (cdr (assq 'rss-after-mb r4)) 700)
                     (= (cdr (assq 'nan-inf r4)) 0)
                     (cdr (assq 'req25-ok r4))) "task 4 pressure throttle failed"))

        (let* ((shut-ok (remote-moe-shutdown! client))
               (_ (set! shut-done? #t))
               (status (process-status proc))
               (coord-rss-end (quotient (c-kont-idwr-phys-footprint-kb) 1024)))
          (displayln "  [6-shutdown] worker_exit=" status
                     " coord_rss=" coord-rss-end " MiB (delta=" (- coord-rss-end coord-rss-start) " MiB, 0 MB GPU!)")
          (must (and shut-ok (= status 0) (<= coord-rss-end (+ coord-rss-start 32))) "shutdown check failed"))
        (finally
          (unless shut-done? (with-catch void (lambda () (remote-moe-shutdown! client))))
          (with-catch void (lambda () (close-port proc)))))))
  (displayln "\nHARNESS-OK"))

(run-phase28-tests!)
