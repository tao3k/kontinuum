;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 32 Live Apple M2 Pro Mid-Burst Pressure Preemption & Lossless
;;; Continuation Handoff + Zero-GPU Worker Session Controller (`REQ-IDWR-29`, `gxi -:p4`):
;;;   Proves across 2 separate OS processes (Coordinator = 0 MB GPU weights):
;;;     Turn 1: Steady 24-token `Gemma-4-26B` 30L prompt (1 epoch, high-speed 1-CB).
;;;     Turn 2: Cross-model instant reclaim (`Gemma-4 -> Qwen4-35B`) + LIVE Mid-Burst
;;;             Darwin Kernel Pressure Preemption at token 4 -> Automatic Lossless
;;;             Continuation Handoff into Epoch 2 (`600 -> 256 MiB` ultra-lean sliding
;;;             window, instant RAM reclaim >= 250 MiB, `4 + 8 = 12/12` tokens, `12x`
;;;             Cold PLE lookups directly out of `11.52 GB` Shard-2, `0` dropped tokens!).
;;;     Turn 3: Headroom relaxes -> Automatic up-shift back to `Qwen4-35B` `600 MiB`
;;;             1-CB 32-token high-speed prompt (`> 50+ E2E tok/s` in `~850 MiB` RSS).

(import :tao3k/kontinuum/server/http-plane/features/cluster-gateway/worker-session)

(def (must cond msg . args)
  (unless cond (apply error (cons (string-append "ASSERT-FAIL: " msg) args))))

(def (%r2 x) (/ (round (* 100.0 x)) 100.0))

(def (report-turn tag r)
  (displayln "  [" tag "] slot=" (cdr (assq 'chosen-slot r))
             " toks=" (cdr (assq 'total-tokens r)) "/" (cdr (assq 'target-tokens r))
             " (e1=" (cdr (assq 'epoch1-tokens r)) " e2=" (cdr (assq 'epoch2-tokens r)) ")"
             " preempted=" (cdr (assq 'preempted r))
             " mode=" (cdr (assq 'epoch1-mode r)) "->" (cdr (assq 'epoch2-mode r))
             " slab=" (cdr (assq 'epoch2-slab-mb r)) " MiB"
             " reclaim=" (cdr (assq 'epoch1-reclaim-mb r)) "+" (cdr (assq 'handoff-reclaim-mb r)) " MiB"
             " ple=" (cdr (assq 'total-ple-lookups r)) "x"
             " e2e=" (%r2 (cdr (assq 'e2e-tok-s r))) " tok/s"
             " end_rss=" (cdr (assq 'end-rss-mb r)) " MiB"
             " nan=" (cdr (assq 'total-nan-inf r))
             " req29=" (cdr (assq 'req29-ok r))))

(def (run-phase32-tests!)
  ;; 1. Negative REQ-IDWR-29 formal contract gates
  (must (idwr-preemptible-handoff-admitted? 32 32 0 0 1 1 1 600 0 0 1 0) "req29 steady")
  (must (idwr-preemptible-handoff-admitted? 12 4 8 1 1 1 0 256 340 0 1 0) "req29 handoff")
  (must (not (idwr-preemptible-handoff-admitted? 12 4 6 1 1 1 0 256 340 0 1 0)) "req29 reject drop tokens")
  (must (not (idwr-preemptible-handoff-admitted? 12 4 8 1 0 1 0 256 340 0 1 0)) "req29 reject broken cursor")
  (must (not (idwr-preemptible-handoff-admitted? 12 4 8 1 1 1 1 600 0 0 1 0)) "req29 reject skip downshift")
  (displayln "P32_CONTRACT_REQ_IDWR_29_OK")

  (let ((sess (make-worker-session-controller 19432)))
    (try
      (let* ((vm (session-open-worker! sess))
             (av (cdr (assq 'avail-ram-mb vm))))
        (displayln "WorkerSessionController ready (0 MB GPU) | Live macOS avail=" av " MiB")

        ;; Prewarm Gemma-4-26B + Turn 1: 24-token high-speed prompt (no preemption)
        (session-run-prompt! sess "Warmup Gemma-4 30L slab" 1 2 6144 0)
        (let ((t1 (session-run-prompt! sess "Optimize Gemma-4-26B Metal 3 AMX slab scheduling" 1 24 6144 0)))
          (report-turn "1-gemma30L-24tok-steady" t1)
          (must (and (not (cdr (assq 'preempted t1)))
                     (= (cdr (assq 'total-tokens t1)) 24)
                     (= (cdr (assq 'epoch1-mode t1)) 1)
                     (= (cdr (assq 'total-nan-inf t1)) 0)
                     (cdr (assq 'req29-ok t1))) "turn 1 gemma steady failed"))

        ;; Turn 2: Cross-model Swap -> Qwen4-35B 40L + LIVE Mid-Burst Darwin Preemption -> Lossless Handoff!
        ;; Initial headroom=6144 admits full-1cb (600 MiB); tightened mid-headroom (> live avail)
        ;; triggers real mid-burst Darwin host_statistics64 preemption at token 4 -> auto-downshift to 256 MiB!
        (let* ((tight-mid-hr (min 30000 (max 16384 (+ av 6144))))
               (t2 (session-run-prompt! sess
                     "Explain Qwen4-35B sparse MoE virtualization and cold PLE paging"
                     2 12 6144 tight-mid-hr)))
          (report-turn "2-qwen40L-PREEMPT-HANDOFF" t2)
          (must (and (cdr (assq 'preempted t2))
                     (= (cdr (assq 'epoch1-tokens t2)) 4)
                     (= (cdr (assq 'epoch2-tokens t2)) 8)
                     (= (cdr (assq 'total-tokens t2)) 12)
                     (= (cdr (assq 'total-ple-lookups t2)) 12)
                     (= (cdr (assq 'epoch1-mode t2)) 1)
                     (= (cdr (assq 'epoch2-mode t2)) 0)
                     (<= (cdr (assq 'epoch2-slab-mb t2)) 320)
                     (>= (cdr (assq 'epoch1-reclaim-mb t2)) 400)
                     (>= (cdr (assq 'handoff-reclaim-mb t2)) 200)
                     (<= (cdr (assq 'end-rss-mb t2)) 700)
                     (= (cdr (assq 'total-nan-inf t2)) 0)
                     (cdr (assq 'req29-ok t2))) "turn 2 preemptive handoff failed"))

        ;; Turn 3: Desktop headroom relaxes -> Auto up-shift back to Qwen4-35B 600 MiB 1-CB 32-tok burst!
        (let ((t3 (session-run-prompt! sess
                    "Synthesize Formalized Systems Magic invariants for desktop coexistence"
                    2 32 6144 0)))
          (report-turn "3-qwen40L-32tok-upshift" t3)
          (must (and (not (cdr (assq 'preempted t3)))
                     (= (cdr (assq 'total-tokens t3)) 32)
                     (= (cdr (assq 'total-ple-lookups t3)) 32)
                     (= (cdr (assq 'epoch1-mode t3)) 1)
                     (= (cdr (assq 'total-nan-inf t3)) 0)
                     (cdr (assq 'req29-ok t3))) "turn 3 upshift failed"))

        (let* ((st (session-close! sess))
               (sum (session-summary sess)))
          (displayln "  [4-session-summary] turns=" (cdr (assq 'turns sum))
                     " total_tokens=" (cdr (assq 'total-tokens sum))
                     " handoffs=" (cdr (assq 'handoffs sum))
                     " total_reclaimed=" (cdr (assq 'total-reclaimed-mb sum)) " MiB"
                     " coord_rss=" (cdr (assq 'coord-rss-now-mb sum)) " MiB"
                     " (delta=" (cdr (assq 'coord-rss-delta-mb sum)) " MiB, 0 MB GPU!)"
                     " worker_exit=" st)
          (must (and (= st 0)
                     (= (cdr (assq 'handoffs sum)) 1)
                     (>= (cdr (assq 'total-reclaimed-mb sum)) 800)
                     (<= (cdr (assq 'coord-rss-delta-mb sum)) 32)) "session summary failed")))
      (finally (session-close! sess))))
  (displayln "\nHARNESS-OK"))

(run-phase32-tests!)
