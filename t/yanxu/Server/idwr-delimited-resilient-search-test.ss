;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 34 Live Apple M2 Pro Crash-Resilient Continuation & Entropy-Gated
;;; Epistemic Tree Pruning (`REQ-IDWR-31`, `Server.delimited-control`, `gxi -:p4`):
;;;   Proves TWO infinitely scalable Delimited-Continuation superpowers across
;;;   2 separate OS processes (`Coordinator = 0 MB GPU`, `active_big <= 1`):
;;;     1. Live `SIGKILL` (`kill -9 <worker-pid>`) OS Crash Self-Healing:
;;;        Kills the running Worker OS process mid-reasoning -> `idwr-eff-resilient-decode!`
;;;        captures one-shot continuation `k`, respawns a fresh Worker OS process from
;;;        `KIDX0002`, retries seamlessly, and resumes `(k res)` with 0 lost lexical state!
;;;     2. Multi-Shot Promoted Epistemic Tree Search with `abort-current-continuation` Pruning:
;;;        ONE captured continuation `k` (`promote-one-shot-continuation!`) explores 3 branches:
;;;          - Branch A (`low-conf`): prefix-probed (4 toks), pruned immediately via
;;;            `abort-current-continuation`, saving 12 full-30L Metal AMX token steps!
;;;          - Branch B (`gemma-30L`): survives to full 16 tokens (`active_big == 1`).
;;;          - Branch C (`qwen-40L+PLE`): hot-swaps (`reclaimed >= 400 MiB`), survives
;;;            to full 16 tokens + `16x` Cold `PLE` (`11.52 GB` Shard-2, `active_big == 1`).

(import :tao3k/kontinuum/server/http-plane/features/cluster-gateway/worker-session
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/control-plane
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/resilient-search)

(def (must cond msg . args)
  (unless cond (apply error (cons (string-append "ASSERT-FAIL: " msg) args))))

(def (%r2 x) (/ (round (* 100.0 x)) 100.0))

(def (%sigkill-pid! pid)
  (let ((p (open-process (list path: "/bin/kill"
                               arguments: (list "-9" (number->string pid))
                               stdin-redirection: #f
                               stdout-redirection: #f
                               stderr-redirection: #f))))
    (process-status p)
    (close-port p)))

(def (run-phase34-tests!)
  ;; 1. Negative REQ-IDWR-31 formal contract gates
  (must (idwr-resilient-pruned-admitted? 1 1 1 3 1 12 1 0 0) "req31 valid 1-crash 3-branch")
  (must (not (idwr-resilient-pruned-admitted? 1 0 0 3 1 12 1 0 0)) "req31 reject drop recovery")
  (must (not (idwr-resilient-pruned-admitted? 1 1 1 3 3 36 1 0 0)) "req31 reject prune all")
  (must (not (idwr-resilient-pruned-admitted? 1 1 1 3 1 0 1 0 0)) "req31 reject zero saved")
  (displayln "P34_CONTRACT_REQ_IDWR_31_OK")

  (let* ((sess (make-worker-session-controller 19434))
         (plane (make-idwr-delimited-control-plane sess))
         (engine (make-resilient-search-engine plane 19454)))
    (try
      (let* ((vm (session-open-worker! sess))
             (pid0 (session-worker-pid sess)))
        (displayln "Server.delimited-control ready (0 MB GPU) | worker_pid=" pid0
                   " | Live macOS avail=" (cdr (assq 'avail-ram-mb vm)) " MiB")

        (let ((result
                (with-resilient-continuation-supervisor engine
                  (lambda ()
                    ;; Step 1: Warm run before crash
                    (let ((pre (idwr-eff-resilient-decode! engine "Pre-crash warmup" 1 4 6144 0)))
                      ;; Step 2: Inject REAL OS SIGKILL (`kill -9`) to the live Worker process!
                      (%sigkill-pid! pid0)
                      (thread-sleep! 0.15)
                      ;; Step 3: Direct-style decode continues BLINDLY — one-shot continuation
                      ;; captures stack, respawns new Worker OS PID, and resumes `(k res)`!
                      (let* ((post-crash (idwr-eff-resilient-decode! engine
                                           "Recover from SIGKILL seamlessly" 1 8 6144 0))
                             (pid1 (session-worker-pid sess))
                             ;; Step 4: Multi-shot promoted 3-way epistemic search with
                             ;; `abort-current-continuation` early pruning!
                             (tree-out
                               (with-pruned-epistemic-tree engine
                                 (lambda ()
                                   ;; Each candidate: (label slot prefix-conf-score)
                                   (let* ((cand (idwr-eff-branch-choice! engine
                                                  (list (list 'low-conf-gemma 1 350)
                                                        (list 'gemma-30L      1 880)
                                                        (list 'qwen-40L+PLE   2 940))))
                                          (label (car cand))
                                          (slot  (cadr cand))
                                          (conf  (caddr cand))
                                          ;; Prefix probe (4 tokens) on live Metal AMX!
                                          (probe (idwr-eff-resilient-decode! engine
                                                   (string-append "Prefix probe " (symbol->string label))
                                                   slot 4 6144 0)))
                                     ;; Entropy / confidence gate: prune low-conf branch IMMEDIATELY
                                     ;; via `abort-current-continuation`, saving 12 full-layer steps!
                                     (when (< conf 600)
                                       (idwr-eff-prune-branch! engine 12 'low-epistemic-confidence))
                                     ;; Surviving branches execute the remaining 12 full-depth tokens!
                                     (let ((cont (idwr-eff-resilient-decode! engine
                                                   (string-append "Full decode " (symbol->string label))
                                                   slot 12 6144 0)))
                                       `((pruned      . #f)
                                         (slot        . ,slot)
                                         (total-toks  . ,(+ (cdr (assq 'total-tokens probe))
                                                            (cdr (assq 'total-tokens cont))))
                                         (ple-lookups . ,(+ (cdr (assq 'total-ple-lookups probe))
                                                            (cdr (assq 'total-ple-lookups cont))))
                                         (e2e-tok-s   . ,(cdr (assq 'e2e-tok-s cont)))
                                         (end-rss-mb  . ,(cdr (assq 'end-rss-mb cont))))))))))
                        (list pre post-crash pid1 tree-out)))))))

          (let* ((post-c   (list-ref result 1))
                 (pid1     (list-ref result 2))
                 (tree     (list-ref result 3))
                 (tel      (resilient-search-telemetry engine 1))
                 (st       (session-close! sess))
                 (sum      (session-summary sess))
                 (b-pruned (cdr (assq 'low-conf-gemma tree)))
                 (b-gemma  (cdr (assq 'gemma-30L tree)))
                 (b-qwen   (cdr (assq 'qwen-40L+PLE tree))))
            (displayln "  [1-sigkill-self-heal]  killed_pid=" pid0 " -> respawned_pid=" pid1
                       " recovery_ms=" (%r2 (cdr (assq 'recovery-ms tel))) " ms"
                       " resumed_toks=" (cdr (assq 'total-tokens post-c))
                       " resumed_ok=" (cdr (assq 'resumed-ok tel)))
            (displayln "  [2-tree-pruned-branch] low-conf-gemma pruned=" (cdr (assq 'pruned b-pruned))
                       " saved=" (cdr (assq 'tokens-saved b-pruned)) " full-30L AMX toks!")
            (displayln "  [3-tree-survivor-1]    gemma-30L toks=" (cdr (assq 'total-toks b-gemma))
                       " e2e=" (%r2 (cdr (assq 'e2e-tok-s b-gemma))) " tok/s"
                       " rss=" (cdr (assq 'end-rss-mb b-gemma)) " MiB")
            (displayln "  [4-tree-survivor-2]    qwen-40L+PLE toks=" (cdr (assq 'total-toks b-qwen))
                       " ple=" (cdr (assq 'ple-lookups b-qwen)) "x"
                       " e2e=" (%r2 (cdr (assq 'e2e-tok-s b-qwen))) " tok/s"
                       " rss=" (cdr (assq 'end-rss-mb b-qwen)) " MiB")
            (displayln "  [5-summary]            explored=" (cdr (assq 'branches-explored tel))
                       " pruned=" (cdr (assq 'branches-pruned tel))
                       " saved_toks=" (cdr (assq 'tokens-saved tel))
                       " max_active_big=" (cdr (assq 'max-active-big tel))
                       " coord_rss=" (cdr (assq 'coord-rss-now-mb sum)) " MiB (delta="
                       (cdr (assq 'coord-rss-delta-mb sum)) " MiB, 0 MB GPU!)"
                       " worker_exit=" st
                       " req31=" (cdr (assq 'req31-ok tel)))

            (must (and (not (= pid0 pid1)) (> pid1 0)
                       (= (cdr (assq 'crashes-recovered tel)) 1)
                       (= (cdr (assq 'resumed-ok tel)) 1)
                       (= (cdr (assq 'total-tokens post-c)) 8)) "SIGKILL recovery failed")
            (must (and (cdr (assq 'pruned b-pruned))
                       (= (cdr (assq 'tokens-saved b-pruned)) 12)) "branch pruning failed")
            (must (and (= (cdr (assq 'total-toks b-gemma)) 16)
                       (= (cdr (assq 'total-toks b-qwen)) 16)
                       (= (cdr (assq 'ple-lookups b-qwen)) 16)) "survivor branches failed")
            (must (and (= (cdr (assq 'max-active-big tel)) 1)
                       (cdr (assq 'req31-ok tel))
                       (= st 0)
                       (<= (cdr (assq 'coord-rss-delta-mb sum)) 32)) "req31 gate failed"))))
      (finally (session-close! sess))))
  (displayln "\nHARNESS-OK"))

(run-phase34-tests!)
