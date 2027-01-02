;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 30 Live Apple M2 Pro Unified 5-Stage End-to-End Pipeline (`REQ-IDWR-27`, `gxi -:p4`):
;;;   Proves the COMPLETE Formalized Systems Magic stack across 2 OS processes:
;;;     Stage 1: Live `OpenJev-4B` Metal GPU inline semantic routing
;;;     Stage 2: Live Darwin Mach/sysctl Kernel Memory Pressure Governor (`'auto-kernel`)
;;;     Stage 3: Instant `mmap(MAP_ANON)/munmap` VM-Ledger Physical RAM Reclamation
;;;     Stage 4: Zero-Cache-Pollution `F_NOCACHE` `256 B` Cold `PLE` Lookup (`11.52 GB` Shard-2!)
;;;     Stage 5: Full-Depth 30L `Gemma-4-26B` & 40L `Qwen4-35B` Zero-Copy 1-CB Metal 3 AMX!

(import :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/remote-moe-worker)

(def (must cond msg . args)
  (unless cond (apply error (cons (string-append "ASSERT-FAIL: " msg) args))))

(def (%r2 x) (/ (round (* 100.0 x)) 100.0))

(def (report-e2e tag r)
  (displayln "  [" tag "] slot=" (cdr (assq 'chosen-slot r))
             " layers=" (cdr (assq 'total-layers r))
             " mode=" (if (= (cdr (assq 'chosen-mode r)) 1) "full-1cb" "lean-sliding")
             " slab=" (cdr (assq 'chosen-slab r)) " MiB"
             " swapped=" (cdr (assq 'swapped r))
             " reclaimed=" (cdr (assq 'reclaimed-mb r)) " MiB"
             " ple=" (if (cdr (assq 'ple-required r))
                        (string-append (number->string (cdr (assq 'ple-us r))) "us(ok="
                                       (if (cdr (assq 'ple-ok r)) "1" "0") ")")
                        "none")
             " moe=" (%r2 (cdr (assq 'moe-wall-ms r))) " ms"
             " total_turn=" (%r2 (cdr (assq 'total-turn-ms r))) " ms"
             " rss=" (cdr (assq 'rss-mb r)) " MiB"
             " nan=" (cdr (assq 'nan-inf r))
             " req27=" (cdr (assq 'req27-ok r))))

(def (run-phase30-tests!)
  ;; 1. Negative REQ-IDWR-27 formal contract gates
  (must (idwr-unified-e2e-pipeline-admitted? 1 0 1 0 0 0 30 0 1 1056 6144) "req27 valid gemma")
  (must (idwr-unified-e2e-pipeline-admitted? 1 0 1 1 1 256 40 0 1 812 6144) "req27 valid qwen+ple")
  (must (not (idwr-unified-e2e-pipeline-admitted? 1 0 0 1 1 256 40 0 1 812 6144)) "req27 reject skip-openjev")
  (must (not (idwr-unified-e2e-pipeline-admitted? 1 0 1 1 0 0 40 0 1 812 6144)) "req27 reject skip-ple")
  (must (not (idwr-unified-e2e-pipeline-admitted? 1 0 1 1 1 256 40 0 0 812 6144)) "req27 reject bypass-gov")
  (displayln "P30_CONTRACT_REQ_IDWR_27_OK")

  (let* ((port 19430)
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

          ;; Turn 1: Gemma-4-26B 30L Full-Depth E2E
          (let* ((t1a (remote-moe-e2e-turn! client 1024 1 'auto-kernel 6144))
                 (t1b (remote-moe-e2e-turn! client 1025 1 'auto-kernel 6144)))
            (report-e2e "1-e2e-gemma30L-warm" t1b)
            (must (and (= (cdr (assq 'total-layers t1b)) 30)
                       (not (cdr (assq 'ple-required t1b)))
                       (not (cdr (assq 'swapped t1b)))
                       (= (cdr (assq 'nan-inf t1b)) 0)
                       (cdr (assq 'req27-ok t1b))) "turn 1 gemma E2E failed"))

          ;; Turn 2 & 3: Hot-Swap -> Qwen4-35B 40L + Real 11.52 GB Cold PLE Lookup!
          (let* ((t2 (remote-moe-e2e-turn! client 2048 2 'auto-kernel 6144))
                 (t3 (remote-moe-e2e-turn! client 4096 2 'auto-kernel 6144)))
            (report-e2e "2-e2e-swap->qwen40L+PLE" t2)
            (report-e2e "3-e2e-qwen40L+PLE-steady" t3)
            (must (>= (cdr (assq 'reclaimed-mb t2)) 400) "expected >= 400 MiB instant reclaim")
            (must (and (= (cdr (assq 'total-layers t3)) 40)
                       (cdr (assq 'ple-required t3))
                       (cdr (assq 'ple-ok t3))
                       (not (cdr (assq 'swapped t3)))
                       (= (cdr (assq 'nan-inf t3)) 0)
                       (cdr (assq 'req27-ok t3))) "turn 3 qwen+PLE E2E failed"))

          ;; Turn 4: Strict Desktop Headroom -> Autonomous Throttle to Ultra-Lean 288 MiB!
          (let* ((strict-hr (min 16384 (max 4096 (+ av 1024))))
                 (t4 (remote-moe-e2e-turn! client 512 1 'auto-kernel strict-hr)))
            (report-e2e "4-e2e-strict-throttle288" t4)
            (must (and (>= (cdr (assq 'reclaimed-mb t4)) 350)
                       (= (cdr (assq 'chosen-mode t4)) 0)
                       (<= (cdr (assq 'chosen-slab t4)) 320)
                       (<= (cdr (assq 'rss-mb t4)) 700)
                       (= (cdr (assq 'nan-inf t4)) 0)
                       (cdr (assq 'req27-ok t4))) "turn 4 strict throttle failed")))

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

(run-phase30-tests!)
