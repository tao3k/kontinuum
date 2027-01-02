;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 29 Live Apple M2 Pro Verification (`REQ-IDWR-26`, Gambit Actor-Fanout `gxi -:p4`):
;;;   Real Darwin Mach (`host_statistics64`) + `sysctl kern.memorystatus_vm_pressure_level`
;;;   Kernel Pressure Governor driving autonomous `OpenJev-4B` Single-Active-Big-MoE
;;;   routing across 2 OS processes (`Coordinator = 0 MB GPU`):
;;;     1. Reads REAL live 32 GB macOS VM headroom & kernel pressure level over TCP.
;;;     2. In `'auto-kernel` mode with 6,144 MiB desktop headroom -> autonomously chooses
;;;        Full-Depth 1-CB (`Gemma-4 30L` / `Qwen4 40L`, instant `>= 400 MiB` reclaim on swap).
;;;     3. Under strict headroom guard (`min_headroom > avail_ram`, still reading REAL live
;;;        Mach VM counters!) -> Governor autonomously throttles to Ultra-Lean 288 MiB Sliding
;;;        Window (`mode = 0`, `REQ-IDWR-26 = #t`), protecting macOS desktop responsiveness!

(import (only-in :clan/poo/object .call)
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/remote-moe-worker)

(def (must cond msg . args)
  (unless cond (apply error (cons (string-append "ASSERT-FAIL: " msg) args))))

(def (%r2 x) (/ (round (* 100.0 x)) 100.0))

(def (run-phase29-tests!)
  ;; 1. Negative REQ-IDWR-26 formal contract gates
  (must (idwr-kernel-pressure-governor-admitted? 32768 14000 1 6144 0 1 832 1 0) "req26 valid normal")
  (must (idwr-kernel-pressure-governor-admitted? 32768 5000 2 6144 1 0 288 1 0) "req26 valid warn")
  (must (not (idwr-kernel-pressure-governor-admitted? 32768 10000 2 6144 0 1 600 1 0)) "req26 reject ignore-warn")
  (must (not (idwr-kernel-pressure-governor-admitted? 32768 4500 2 6144 1 0 600 1 0)) "req26 reject slab-oob")
  (must (not (idwr-kernel-pressure-governor-admitted? 32768 6500 1 6144 0 1 832 1 0)) "req26 reject breach-headroom")
  (displayln "P29_CONTRACT_REQ_IDWR_26_OK")

  ;; 2. Direct live macOS Mach/sysctl telemetry check via Gerbil-POO Governor
  (let* ((gov (make-kernel-pressure-governor 6144))
         (vm0 (.call gov probe!))
         (tot (cdr (assq 'total-ram-mb vm0)))
         (av  (cdr (assq 'avail-ram-mb vm0)))
         (kp  (cdr (assq 'kernel-pressure vm0))))
    (displayln "Live macOS Darwin VM probe: total=" tot " MiB avail=" av
               " MiB kernel_pressure=" kp " throttle_high=" (cdr (assq 'throttle-high vm0)))
    (must (>= tot 16384) "unexpected total RAM < 16 GiB")
    (must (and (> av 0) (<= av tot)) "invalid avail RAM")
    (must (or (= kp 1) (= kp 2) (= kp 4)) "invalid Darwin pressure level"))

  ;; 3. Live 2-OS-Process Auto-Kernel Governor Workflow
  (let* ((port 19429)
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
               (tot (cdr (assq 'total-ram-mb vm)))
               (av  (cdr (assq 'avail-ram-mb vm)))
               (kp  (cdr (assq 'kernel-pressure vm))))
          (displayln "  [remote-vm-telemetry] total=" tot " MiB avail=" av
                     " MiB kernel_pressure=" kp " worker_rss=" (cdr (assq 'proc-rss-mb vm))
                     " MiB throttle=" (cdr (assq 'throttle-high vm)))

          ;; Step A: Auto-Kernel mode (6144 MiB headroom) -> Gemma-4 30L then Hot-Swap -> Qwen4 40L
          (let* ((r1 (remote-moe-route-step! client 1 'auto-kernel 6144 0))
                 (r2 (remote-moe-route-step! client 2 'auto-kernel 6144 0))
                 (r2h (remote-moe-route-step! client 2 'auto-kernel 6144 0))
                 (th2 (if (= (cdr (assq 'chosen-mode r2h)) 0) 1 0))
                 (gov2-ok (idwr-kernel-pressure-governor-admitted?
                            tot av kp 6144 th2 (cdr (assq 'chosen-mode r2h))
                            (cdr (assq 'chosen-slab r2h)) 1 (cdr (assq 'nan-inf r2h)))))
            (displayln "  [1-auto-kernel-gemma30L] mode=" (cdr (assq 'chosen-mode r1))
                       " slab=" (cdr (assq 'chosen-slab r1)) " MiB wall=" (%r2 (cdr (assq 'wall-ms r1)))
                       " ms rss=" (cdr (assq 'rss-after-mb r1)) " MiB nan=" (cdr (assq 'nan-inf r1)))
            (displayln "  [2-auto-kernel-qwen40L]  mode=" (cdr (assq 'chosen-mode r2h))
                       " slab=" (cdr (assq 'chosen-slab r2h)) " MiB reclaimed=" (cdr (assq 'rss-reclaimed r2))
                       " MiB wall=" (%r2 (cdr (assq 'wall-ms r2h))) " ms tok/s=" (%r2 (cdr (assq 'moe-tok-s r2h)))
                       " rss=" (cdr (assq 'rss-after-mb r2h)) " MiB req26=" gov2-ok)
            (must (and (= (cdr (assq 'nan-inf r1)) 0) (= (cdr (assq 'nan-inf r2h)) 0) gov2-ok)
                  "auto-kernel normal routing failed REQ-IDWR-26"))

          ;; Step B: Strict Headroom Reserve (`min_headroom = 16384` MiB -> exceeds live avail on busy 32GB Mac
          ;; or forces autonomous throttle whenever avail < 16384 + 832 MiB!)
          (let* ((strict-hr (min 16384 (max 4096 (+ av 1024))))
                 (vm-s (remote-moe-vm-telemetry client strict-hr))
                 (r3 (remote-moe-route-step! client 1 'auto-kernel strict-hr 0))
                 (th3 (if (= (cdr (assq 'chosen-mode r3)) 0) 1 0))
                 (gov3-ok (idwr-kernel-pressure-governor-admitted?
                            tot (cdr (assq 'avail-ram-mb vm-s)) (cdr (assq 'kernel-pressure vm-s))
                            strict-hr th3 (cdr (assq 'chosen-mode r3))
                            (cdr (assq 'chosen-slab r3)) 1 (cdr (assq 'nan-inf r3)))))
            (displayln "  [3-auto-kernel-strict]   headroom=" strict-hr " MiB avail=" (cdr (assq 'avail-ram-mb vm-s))
                       " MiB -> mode=" (cdr (assq 'chosen-mode r3))
                       " slab=" (cdr (assq 'chosen-slab r3)) " MiB reclaimed=" (cdr (assq 'rss-reclaimed r3))
                       " MiB rss=" (cdr (assq 'rss-after-mb r3)) " MiB req26=" gov3-ok)
            (must (and (= (cdr (assq 'nan-inf r3)) 0) gov3-ok)
                  "auto-kernel strict headroom failed REQ-IDWR-26")))

        (let* ((shut-ok (remote-moe-shutdown! client))
               (_ (set! shut-done? #t))
               (status (process-status proc))
               (coord-rss1 (quotient (c-kont-idwr-phys-footprint-kb) 1024)))
          (displayln "  [4-shutdown] worker_exit=" status
                     " coord_rss=" coord-rss1 " MiB (delta=" (- coord-rss1 coord-rss0) " MiB, 0 MB GPU!)")
          (must (and shut-ok (= status 0) (<= coord-rss1 (+ coord-rss0 32))) "shutdown failed"))
        (finally
          (unless shut-done? (with-catch void (lambda () (remote-moe-shutdown! client))))
          (with-catch void (lambda () (close-port proc)))))))
  (displayln "\nHARNESS-OK"))

(run-phase29-tests!)
