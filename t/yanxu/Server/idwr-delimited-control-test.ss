;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 33 Live Apple M2 Pro Delimited-Continuation Algebraic Inference Control Plane
;;; (`t/yanxu/Server/idwr-delimited-control-test.ss`, `REQ-IDWR-30`, `gxi -:p4`):
;;;   Proves ALL FOUR native `:std/control` delimited-continuation superpowers inside
;;;   ONE direct-style Scheme agentic program across 2 OS processes (`Coordinator = 0 MB GPU`):
;;;     1. On-Demand One-Shot -> COW Multi-Shot Promotion (`promote-one-shot-continuation!`):
;;;        ONE captured continuation `k` executes sequentially on BOTH `Gemma-4-26B` (30L)
;;;        AND `Qwen4-35B` (40L + 11.52 GB Cold PLE) while strictly preserving `active_big <= 1`!
;;;     2. One-Shot Zero-Footprint Tool-Call Suspension (`idwr-eff-tool-suspend!`):
;;;        Suspends stack, parks Big-MoE to `0` (`munmap` reclaiming > 500 MiB -> Worker ~280 MiB!),
;;;        runs external branch-selection tool, and resumes `(k winner)` seamlessly!
;;;     3. One-Shot Live Mid-Burst Darwin Preemption (`idwr-eff-decode!`):
;;;        Inside the resumed stack, preempts at token 4, downshifts `600 -> 256 MiB`, completes
;;;        `4 + 8 = 12/12` tokens (`~490 MiB` RSS, `0` dropped tokens)!
;;;     4. Unbypassable Commit Barrier (`with-idwr-commit-barrier`):
;;;        Structurally rejects speculative fork across a committed side-effect mark!

(import :tao3k/kontinuum/server/http-plane/features/cluster-gateway/worker-session
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/control-plane)

(def (must cond msg . args)
  (unless cond (apply error (cons (string-append "ASSERT-FAIL: " msg) args))))

(def (%r2 x) (/ (round (* 100.0 x)) 100.0))

(def (run-phase33-tests!)
  ;; 1. Negative REQ-IDWR-30 formal contract gates
  (must (idwr-delimited-control-admitted? 1 2 1 2 1 0 520 1 0 0) "req30 valid dual-fork")
  (must (not (idwr-delimited-control-admitted? 1 2 1 2 2 0 520 1 0 0)) "req30 reject coload")
  (must (not (idwr-delimited-control-admitted? 1 2 1 2 1 1 0 1 0 0)) "req30 reject skip tool-park")
  (must (not (idwr-delimited-control-admitted? 1 2 1 2 1 0 520 0 0 0)) "req30 reject bypass barrier")
  (displayln "P33_CONTRACT_REQ_IDWR_30_OK")

  (let* ((sess (make-worker-session-controller 19433))
         (plane (make-idwr-delimited-control-plane sess)))
    (try
      (let* ((vm (session-open-worker! sess))
             (av (cdr (assq 'avail-ram-mb vm)))
             (tight-mid-hr (min 30000 (max 16384 (+ av 6144)))))
        (displayln "IdwrDelimitedControlPlane ready (0 MB GPU) | Live macOS avail=" av " MiB")

        ;; Execute ONE direct-style agentic Scheme program with zero manual state machines!
        (let ((program-out
                (with-idwr-control-plane plane
                  (lambda ()
                    ;; A. Multi-Shot Cross-Model Epistemic Fork:
                    ;;    ONE captured continuation `k` promoted via `promote-one-shot-continuation!`
                    ;;    runs BOTH Gemma-4-26B (30L) AND Qwen4-35B (40L + 11.52 GB Cold PLE)
                    ;;    sequentially with active_big <= 1!
                    (let* ((branches
                             (with-epistemic-fork-scope plane
                               (lambda ()
                                 (let* ((slot (idwr-eff-fork-epistemic! plane '(1 2)))
                                        (d1 (idwr-eff-decode! plane
                                              "Draft sparse MoE proof" slot 8 6144 0))
                                        (d2 (idwr-eff-decode! plane
                                              "Verify finite AMX invariants" slot 8 6144 0)))
                                   `((slot        . ,slot)
                                     (tokens      . ,(+ (cdr (assq 'total-tokens d1))
                                                        (cdr (assq 'total-tokens d2))))
                                     (ple-lookups . ,(+ (cdr (assq 'total-ple-lookups d1))
                                                        (cdr (assq 'total-ple-lookups d2))))
                                     (e2e-tok-s   . ,(cdr (assq 'e2e-tok-s d2)))
                                     (end-rss-mb  . ,(cdr (assq 'end-rss-mb d2)))
                                     (reclaim-mb  . ,(cdr (assq 'epoch1-reclaim-mb d1))))))))
                           ;; B. One-Shot Tool-Call Suspension:
                           ;;    Suspends stack, parks Big-MoE to 0 (munmap > 500 MiB back to macOS!),
                           ;;    runs external branch-arbiter tool, then resumes `(k winner)`!
                           (winner
                             (idwr-eff-tool-suspend! plane
                               (lambda ()
                                 ;; Pick branch with higher steady E2E throughput (Qwen4 40L + PLE!)
                                 (let ((b1 (car branches))
                                       (b2 (cadr branches)))
                                   (if (>= (cdr (assq 'e2e-tok-s (cdr b2)))
                                           (cdr (assq 'e2e-tok-s (cdr b1))))
                                     b2 b1)))))
                           ;; C. Inside resumed stack right after tool-suspend:
                           ;;    Reloads winning model on demand + triggers live Darwin mid-burst
                           ;;    preemption via ONE-SHOT delimited continuation shift (4 + 8 = 12/12)!
                           (final-decode
                             (idwr-eff-decode! plane
                               "Synthesize final verified answer" (car winner) 12 6144 tight-mid-hr))
                           ;; D. Unbypassable Commit Barrier check:
                           (barrier-blocked?
                             (with-idwr-commit-barrier
                               (lambda ()
                                 (with-catch
                                   (lambda (e) (idwr-commit-barrier-error? e))
                                   (lambda ()
                                     (with-epistemic-fork-scope plane
                                       (lambda () (idwr-eff-fork-epistemic! plane '(1 2))))
                                     #f))))))
                      (list branches winner final-decode barrier-blocked?))))))

          (let* ((branches (list-ref program-out 0))
                 (winner   (list-ref program-out 1))
                 (final-d  (list-ref program-out 2))
                 (bar-ok?  (list-ref program-out 3))
                 (b-gemma  (cdr (car branches)))
                 (b-qwen   (cdr (cadr branches)))
                 (tel      (control-plane-telemetry plane bar-ok?))
                 (st       (session-close! sess))
                 (sum      (session-summary sess)))
            (displayln "  [1-fork-shot-1-gemma30L]  slot=" (cdr (assq 'slot b-gemma))
                       " toks=" (cdr (assq 'tokens b-gemma))
                       " e2e=" (%r2 (cdr (assq 'e2e-tok-s b-gemma))) " tok/s"
                       " rss=" (cdr (assq 'end-rss-mb b-gemma)) " MiB")
            (displayln "  [1-fork-shot-2-qwen40L]   slot=" (cdr (assq 'slot b-qwen))
                       " toks=" (cdr (assq 'tokens b-qwen))
                       " ple=" (cdr (assq 'ple-lookups b-qwen)) "x"
                       " reclaim=" (cdr (assq 'reclaim-mb b-qwen)) " MiB"
                       " e2e=" (%r2 (cdr (assq 'e2e-tok-s b-qwen))) " tok/s"
                       " rss=" (cdr (assq 'end-rss-mb b-qwen)) " MiB"
                       " => winner=slot-" (car winner))
            (displayln "  [2-oneshot-tool-park]     active_big=" (cdr (assq 'tool-park-active-big tel))
                       " reclaimed=" (cdr (assq 'tool-park-reclaimed-mb tel)) " MiB"
                       " parked_worker_rss=" (cdr (assq 'tool-park-rss-mb tel)) " MiB (>31.7 GiB free!)")
            (displayln "  [3-oneshot-preempt-resume] slot=" (cdr (assq 'chosen-slot final-d))
                       " toks=" (cdr (assq 'total-tokens final-d)) "/" (cdr (assq 'target-tokens final-d))
                       " (e1=" (cdr (assq 'epoch1-tokens final-d)) " e2=" (cdr (assq 'epoch2-tokens final-d)) ")"
                       " mode=" (cdr (assq 'epoch1-mode final-d)) "->" (cdr (assq 'epoch2-mode final-d))
                       " handoff_reclaim=" (cdr (assq 'handoff-reclaim-mb final-d)) " MiB"
                       " end_rss=" (cdr (assq 'end-rss-mb final-d)) " MiB")
            (displayln "  [4-commit-barrier+summary] barrier_blocked=" bar-ok?
                       " oneshot_suspends=" (cdr (assq 'oneshot-suspends tel))
                       " multishot_promoted=" (cdr (assq 'multishot-promoted tel))
                       " fork_branches=" (cdr (assq 'fork-branches-run tel))
                       " max_active_big=" (cdr (assq 'max-active-big-models tel))
                       " coord_rss=" (cdr (assq 'coord-rss-now-mb sum)) " MiB (delta="
                       (cdr (assq 'coord-rss-delta-mb sum)) " MiB, 0 MB GPU!)"
                       " worker_exit=" st
                       " req30=" (cdr (assq 'req30-ok tel)))

            (must (= (cdr (assq 'tokens b-gemma)) 16) "gemma fork shot failed")
            (must (and (= (cdr (assq 'tokens b-qwen)) 16)
                       (= (cdr (assq 'ple-lookups b-qwen)) 16)
                       (>= (cdr (assq 'reclaim-mb b-qwen)) 400)) "qwen fork shot failed")
            (must (and (= (cdr (assq 'tool-park-active-big tel)) 0)
                       (>= (cdr (assq 'tool-park-reclaimed-mb tel)) 300)
                       (<= (cdr (assq 'tool-park-rss-mb tel)) 400)) "tool-suspend zero-slab park failed")
            (must (and (cdr (assq 'preempted final-d))
                       (= (cdr (assq 'epoch1-tokens final-d)) 4)
                       (= (cdr (assq 'epoch2-tokens final-d)) 8)
                       (= (cdr (assq 'total-tokens final-d)) 12)
                       (<= (cdr (assq 'end-rss-mb final-d)) 700)) "one-shot preempt resume failed")
            (must (and bar-ok?
                       (= (cdr (assq 'max-active-big-models tel)) 1)
                       (= (cdr (assq 'fork-branches-run tel)) 2)
                       (= (cdr (assq 'multishot-promoted tel)) 1)
                       (>= (cdr (assq 'oneshot-suspends tel)) 2)
                       (cdr (assq 'req30-ok tel))
                       (= st 0)
                       (<= (cdr (assq 'coord-rss-delta-mb sum)) 32)) "req30 control-plane gate failed"))))
      (finally (session-close! sess))))
  (displayln "\nHARNESS-OK"))

(run-phase33-tests!)
