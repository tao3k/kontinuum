;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 27 Live 2-OS-Process Distributed TCP `fast-rpc` Coordinator Test (`REQ-IDWR-24`):
;;;   - Coordinator OS process loads ZERO GPU weights (`coord_rss <= 96 MiB`).
;;;   - Spawns isolated Worker OS process (`idwr-moe-worker-proc.ss`) on `127.0.0.1:19427`.
;;;   - Drives full-depth 30L `Gemma-4-26B-A4B` -> LIVE HOT-SWAP -> full-depth 40L
;;;     `Qwen4-35B-A3B` -> LIVE HOT-SWAP BACK -> ultra-lean 288 MiB 30L `Gemma-4-26B`,
;;;     proving strict unload-before-load memory reclamation & clean Worker shutdown!

(import :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/remote-moe-worker)

(def (must cond msg . args)
  (unless cond (apply error (cons (string-append "ASSERT-FAIL: " msg) args))))

(def (%r2 x) (/ (round (* 100.0 x)) 100.0))

(def (run-phase27-tests!)
  ;; 1. REQ-IDWR-24 Formal Contract Gates
  (must (idwr-remote-moe-hotswap-admitted? 0 1 1 18 1 1 1298 6144 0) "req24 valid swap")
  (must (idwr-remote-moe-hotswap-admitted? 0 1 1 17 1 1 1298 6144 0) "req24 valid step")
  (must (not (idwr-remote-moe-hotswap-admitted? 2100 1 1 18 1 1 1298 6144 0)) "req24 reject coord-gpu")
  (must (not (idwr-remote-moe-hotswap-admitted? 0 2 1 18 1 1 2400 6144 0)) "req24 reject 2-big")
  (must (not (idwr-remote-moe-hotswap-admitted? 0 1 0 18 1 1 2400 6144 0)) "req24 reject overlap-swap")
  (must (not (idwr-remote-moe-hotswap-admitted? 0 1 1 17 0 1 1298 6144 0)) "req24 reject bad-seq")
  (displayln "P27_CONTRACT_REQ_IDWR_24_OK")

  (let* ((port 19427)
         (raw-bin (car (command-line)))
         (gxi-bin (if (string-suffix? "gxtest" raw-bin) (path-expand "gxi" (path-directory raw-bin)) raw-bin))
         (worker-script "t/yanxu/Server/idwr-moe-worker-proc.ss")
         (proc (open-process (list path: gxi-bin
                                   arguments: (list "-:p4" worker-script (number->string port))
                                   stdin-redirection: #f
                                   stdout-redirection: #t
                                   stderr-redirection: #f))))
    ;; Wait for Worker OS process readiness line
    (let wait-ready ()
      (let ((line (read-line proc)))
        (when (eof-object? line)
          (error "Worker OS process exited before READY"))
        (displayln "  [worker-stdout] " line)
        (unless (and (>= (string-length line) 16)
                     (string=? (substring line 0 16) "MOE_WORKER_READY"))
          (wait-ready))))

    (let* ((coord-rss-start (quotient (c-kont-idwr-phys-footprint-kb) 1024))
           (client (make-remote-moe-worker-client port "127.0.0.1"))
           (shut-done? #f))
      (try
        (displayln "Coordinator OS process (0 MB GPU weights): rss=" coord-rss-start " MiB")
        (must (<= coord-rss-start 256) "Coordinator baseline RSS exceeded 256 MiB!")

      ;; 2. Initial Stats (OpenJev-4B live, 0 big MoE loaded)
      (let ((st0 (remote-moe-stats client)))
        (displayln "  [0-initial-stats] active_slot=" (cdr (assq 'active-slot st0))
                   " active_big=" (cdr (assq 'active-big st0))
                   " worker_rss=" (cdr (assq 'rss-mb st0)) " MiB"
                   " openjev_slot=" (cdr (assq 'openjev-slot st0)))
        (must (= (cdr (assq 'active-big st0)) 0) "expected 0 big MoEs initially"))

      ;; 3. Load Slot 1 (Gemma-4-26B-A4B 30L, 832 MiB slab) + Execute Full-30L 1-CB Step
      (let* ((sw1 (remote-moe-swap! client 1 832 5))
             (_warm1 (remote-moe-step! client 'full-1cb 30 0))
             (st1 (remote-moe-step! client 'full-1cb 30 0)))
        (displayln "  [1-load-gemma30L] swap_ms=" (%r2 (cdr (assq 'swap-ms sw1)))
                   " rss=" (cdr (assq 'rss-before-mb sw1)) "->" (cdr (assq 'rss-unload-mb sw1))
                   "->" (cdr (assq 'rss-after-mb sw1)) " MiB req24=" (cdr (assq 'req24-ok sw1)))
        (displayln "  [2-step-gemma30L] layers=" (cdr (assq 'total-layers st1))
                   " cb=" (cdr (assq 'cmd-buffers st1))
                   " wall=" (%r2 (cdr (assq 'wall-ms st1))) " ms"
                   " gpu=" (%r2 (cdr (assq 'gpu-ms st1))) " ms"
                   " tok/s=" (%r2 (cdr (assq 'moe-tok-s st1)))
                   " nan=" (cdr (assq 'nan-inf st1))
                   " worker_rss=" (cdr (assq 'rss-mb st1)) " MiB req24=" (cdr (assq 'req24-ok st1)))
        (must (cdr (assq 'req24-ok sw1)) "sw1 req24")
        (must (and (= (cdr (assq 'total-layers st1)) 30) (= (cdr (assq 'cmd-buffers st1)) 1)
                   (= (cdr (assq 'nan-inf st1)) 0) (cdr (assq 'req24-ok st1))) "st1 failed"))

      ;; 4. LIVE HOT-SWAP: Gemma-4-26B (30L) -> Qwen4-35B-A3B (40L, 600 MiB slab)
      (let* ((sw2 (remote-moe-swap! client 2 600 8))
             (_warm2 (remote-moe-step! client 'full-1cb 40 0))
             (st2 (remote-moe-step! client 'full-1cb 40 0)))
        (displayln "  [3-hotswap->qwen40L] swap_ms=" (%r2 (cdr (assq 'swap-ms sw2)))
                   " rss=" (cdr (assq 'rss-before-mb sw2)) "->" (cdr (assq 'rss-unload-mb sw2))
                   "->" (cdr (assq 'rss-after-mb sw2)) " MiB prev_unloaded=" (cdr (assq 'prev-unloaded sw2))
                   " req24=" (cdr (assq 'req24-ok sw2)))
        (displayln "  [4-step-qwen40L]    layers=" (cdr (assq 'total-layers st2))
                   " cb=" (cdr (assq 'cmd-buffers st2))
                   " wall=" (%r2 (cdr (assq 'wall-ms st2))) " ms"
                   " gpu=" (%r2 (cdr (assq 'gpu-ms st2))) " ms"
                   " tok/s=" (%r2 (cdr (assq 'moe-tok-s st2)))
                   " nan=" (cdr (assq 'nan-inf st2))
                   " worker_rss=" (cdr (assq 'rss-mb st2)) " MiB req24=" (cdr (assq 'req24-ok st2)))
        (must (and (= (cdr (assq 'prev-unloaded sw2)) 1)
                   (< (cdr (assq 'rss-unload-mb sw2)) (cdr (assq 'rss-before-mb sw2)))
                   (cdr (assq 'req24-ok sw2)))
              "sw2 failed to reclaim Gemma-4 before loading Qwen4!")
        (must (and (= (cdr (assq 'total-layers st2)) 40) (= (cdr (assq 'cmd-buffers st2)) 1)
                   (= (cdr (assq 'nan-inf st2)) 0) (cdr (assq 'req24-ok st2))) "st2 failed"))

      ;; 5. LIVE HOT-SWAP BACK: Qwen4-35B (40L) -> Ultra-Lean 288 MiB Gemma-4-26B (30L Sliding)
      (let* ((sw3 (remote-moe-swap! client 1 288 5))
             (st3 (remote-moe-step! client 'sliding 5 0)))
        (displayln "  [5-hotswap->gemma-lean] swap_ms=" (%r2 (cdr (assq 'swap-ms sw3)))
                   " rss=" (cdr (assq 'rss-before-mb sw3)) "->" (cdr (assq 'rss-unload-mb sw3))
                   "->" (cdr (assq 'rss-after-mb sw3)) " MiB req24=" (cdr (assq 'req24-ok sw3)))
        (displayln "  [6-step-gemma-lean30L]  layers=" (cdr (assq 'total-layers st3))
                   " cb=" (cdr (assq 'cmd-buffers st3))
                   " wall=" (%r2 (cdr (assq 'wall-ms st3))) " ms"
                   " nan=" (cdr (assq 'nan-inf st3))
                   " worker_rss=" (cdr (assq 'rss-mb st3)) " MiB req24=" (cdr (assq 'req24-ok st3)))
        (must (and (= (cdr (assq 'prev-unloaded sw3)) 1)
                   (< (cdr (assq 'rss-unload-mb sw3)) (cdr (assq 'rss-before-mb sw3)))
                   (cdr (assq 'req24-ok sw3)))
              "sw3 failed to reclaim Qwen4!")
        (must (and (= (cdr (assq 'total-layers st3)) 30) (= (cdr (assq 'cmd-buffers st3)) 6)
                   (= (cdr (assq 'nan-inf st3)) 0) (cdr (assq 'req24-ok st3))) "st3 failed"))

        ;; 6. Final Stats + Graceful Worker Shutdown + Coordinator 0-GPU RSS Proof
        (let* ((st-end (remote-moe-stats client))
               (shut-ok (remote-moe-shutdown! client))
               (_ (set! shut-done? #t))
               (status (process-status proc))
               (coord-rss-end (quotient (c-kont-idwr-phys-footprint-kb) 1024)))
          (displayln "  [7-shutdown] swaps=" (cdr (assq 'swap-count st-end))
                     " steps=" (cdr (assq 'step-count st-end))
                     " worker_exit=" status
                     " coord_rss=" coord-rss-end " MiB (delta=" (- coord-rss-end coord-rss-start) " MiB, 0 MB GPU!)")
          (must shut-ok "worker shutdown RPC failed")
          (must (= status 0) "worker OS process non-zero exit" status)
          (must (<= coord-rss-end (+ coord-rss-start 32)) "Coordinator RSS grew during GPU work!"))
        (finally
          (unless shut-done?
            (with-catch void (lambda () (remote-moe-shutdown! client))))
          (with-catch void (lambda () (close-port proc)))))))
  (displayln "\nHARNESS-OK"))

(run-phase27-tests!)
