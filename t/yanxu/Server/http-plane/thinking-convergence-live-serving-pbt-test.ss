;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Stage II Multi-VP (`-:p4`) Adversarial PBT for Live Server Thinking
;;; Convergence, Real `reasoning_spec` Ascent Goal Certification, Ephemeral
;;; `<think>` KV Isolation, Response Receipt & `/metrics` Wiring.

(import :std/test
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/reasoning/temporal-causality/think-deduction
        :tao3k/kontinuum/reasoning/temporal-causality/think-stream
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-row-scratch
        :tao3k/kontinuum/runtime/inference-engine/block-isolated-kv-attention
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/think-convergence-plane
        :tao3k/kontinuum/server/wire/spec-decode-step)

(export thinking-convergence-live-serving-pbt-test)

(def thinking-convergence-live-serving-pbt-test
  (test-suite "Live Server Thinking Convergence & Ephemeral CoT KV Isolation PBT"

    (test-case "S2-1: explicit exact-lossless firewall blocks early spin/ascent closure"
      (reset-thinking-convergence-plane-metrics!)
      (let* ((rid "req-lossless-1")
             (obj (hash ("thinking_mode" "exact-lossless")
                        ("reasoning_spec"
                         (hash ("known_facts" '(("a" "p" "b")))
                               ("goals" '(("a" "p" "b")))))))
             (gov (resolve-req-thinking-governance obj #t 64)))
        (try
          (attach-req-thinking-governance! rid gov #f)
          (check (req-thinking-governance-explicit-lossless? rid) => #t)
          (let lp ((i 0))
            (when (fx< i 48)
              (check (req-thinking-governance-observe-token!
                       rid (vector-ref #(3 4 5) (fxmodulo i 3)) " fact(a,p,b)." #f #f)
                     => #f)
              (lp (fx+ i 1))))
          (check (req-thinking-governance-should-force-now? rid) => #f)
          (req-thinking-governance-on-closed! rid 48 #f)
          (let ((al (req-thinking-governance-receipt-alist rid)))
            (check (cdr (assq 'thinking-mode al)) => "exact-lossless")
            (check (cdr (assq 'thinking-convergence-reason al)) => "natural-close"))
          (finally
            (detach-req-thinking-governance! rid #f)))))

    (test-case "S2-2: certified-shortcircuit breaks periodic spin loop & populates response meta + /metrics"
      (reset-thinking-convergence-plane-metrics!)
      (let* ((rid "req-spin-2")
             (obj (hash ("thinking_mode" "certified-shortcircuit")
                        ("thinking_min_budget" 32)
                        ("thinking_spin_threshold" 4)))
             (gov (resolve-req-thinking-governance obj #t 256)))
        (try
          (attach-req-thinking-governance! rid gov #f)
          (check (req-thinking-governance-explicit-lossless? rid) => #f)
          (let lp ((i 0))
            (when (and (fx< i 64) (not (req-thinking-governance-should-force-now? rid)))
              (let ((tid (if (fx< i 20) (fx+ 200 i) (vector-ref #(7 8 9) (fxmodulo i 3))))
                    (pc  (if (fx= (fxmodulo i 3) 2) "." " w")))
                (req-thinking-governance-observe-token! rid tid pc #f #f))
              (lp (fx+ i 1))))
          (check (req-thinking-governance-should-force-now? rid) => #t)
          (req-thinking-governance-on-closed! rid 50 #t)
          (let* ((al (req-thinking-governance-receipt-alist rid))
                 (info (append al
                               `((ttl-hit? . #f) (ttl-cached . 0) (global-spine-hit? . #f)
                                 (spec-w . 0) (spec-branches . 1) (adaptive-cutoff . 0.0)
                                 (spec-drafted . 0) (spec-accepted . 0) (spec-passes . 1)
                                 (spec-tree-hits . 0) (spec-throttled . 0)
                                 (spec-propose-us . 0.0) (spec-propose-calls . 0)
                                 (verify-logits? . #f) (logits-chain . #f) (n-gen . 60)
                                 (receipt-obj . #f) (queue-wait-ms . 0.0) (prefill-ms . 1.0)
                                 (decode-ms . 2.0) (pin-ms . 0.0) (spec-verify-ms . 0.0)
                                 (gpu-active-ms . 1.0) (gpu-union-ms . 1.0) (gpu-gap-ms . 0.0)
                                 (gpu-cmds . 1) (cpu-sched-ms . 0.1) (peak-slabs . 1)
                                 (thinking-tokens . 40) (thinking-budget . 256)
                                 (thinking-budget-forced? . #t))))
                 (meta (build-kont-response-meta info 32 #f 0.1))
                 (th   (hash-get meta "thinking"))
                 (pm   (thinking-convergence-plane-metrics-hash)))
            (check (hash-get th "thinking_mode") => "certified-shortcircuit")
            (check (hash-get th "convergence_reason") => "spin-loop-collapsed")
            (check (fx> (hash-get th "think_tokens_saved_est") 180) => #t)
            (check (fx>= (hash-get pm "spin_early_closes") 1) => #t))
          (finally
            (detach-req-thinking-governance! rid #f)))))

    (test-case "S2-3: live reasoning_spec attaches real Ascent stream & triggers ascent-goal-certified close"
      (reset-thinking-convergence-plane-metrics!)
      (let* ((rid "req-ascent-3")
             (obj (hash ("reasoning_spec"
                         (hash ("known_facts" '(("tx" "signed_by" "alice")))
                               ("implications" '(("signed_by" "verified_by")))
                               ("goals" '(("tx" "verified_by" "alice")))))))
             (gov (resolve-req-thinking-governance obj #t 200)))
        (try
          (attach-req-thinking-governance! rid gov #f)
          ;; Real Ascent stream attached (NOT empty stub!)
          (check (ascent-think-stream? (lookup-req-ascent-think-stream rid)) => #t)
          (let lp ((i 0))
            (when (fx< i 32)
              (let ((pc (cond ((fx= i 0) "<think> ")
                              ((fx= i 31) "fact(tx, signed_by, alice).")
                              (else " step"))))
                (req-thinking-governance-observe-token! rid (fx+ 300 i) pc #f #f))
              (lp (fx+ i 1))))
          (check (req-thinking-governance-should-force-now? rid) => #t)
          (let ((al (req-thinking-governance-receipt-alist rid)))
            (check (cdr (assq 'thinking-convergence-reason al)) => "ascent-goal-certified")
            (check (cdr (assq 'thinking-tokens-saved-est al)) => 168))
          (finally
            (detach-req-thinking-governance! rid #f)
            (check (lookup-req-ascent-think-stream rid) => #f)))))

    (test-case "S2-4: isolate_thinking_kv attaches ephemeral layout on live seq, retracts on close & cleans up on detach"
      (reset-thinking-convergence-plane-metrics!)
      (let* ((rid "req-iso-kv-4")
             (nl 2) (hdim 32) (vsz 64)
             (m (model-create-gqa-moe nl hdim 4 2 1 4 2 16 16 vsz 8 20261801))
             (akv (emmu-arena-create 128 (max 1024 (model-kv-block-bytes m))))
             (seq (emmu-seq-create akv 16))
             (sc  (make-empty-forward-row-scratch))
             (obj (hash ("isolate_thinking_kv" #t) ("thinking_mode" "certified-shortcircuit")))
             (gov (resolve-req-thinking-governance obj #t 128)))
        (try
          (attach-req-thinking-governance! rid gov #f)
          (req-thinking-governance-begin-span! rid seq 3)
          (let ((lay (seq-block-isolated-layout seq)))
            (check (block-isolated-kv-layout? lay) => #t)
            ;; Prefill prompt [0..3) and think [3..6)
            (let lp ((p 0))
              (when (fx< p 6)
                (forward-row-step! m seq p (fx+ 5 p) #f #f 0 nl sc)
                (lp (fx+ p 1))))
            ;; Close think span at pos 6 -> automatically retracts [3..6) from active view!
            (req-thinking-governance-on-closed! rid 6 #f)
            (check (block-isolated-think-span-retracted? lay) => #t)
            (check (block-isolated-allows-key? lay 6 4) => #f)
            ;; Audit view restores forensic visibility with 0 KV recompute!
            (block-isolated-set-audit-view! lay #t)
            (check (block-isolated-allows-key? lay 6 4) => #t)
            (let ((al (req-thinking-governance-receipt-alist rid))
                  (pm (thinking-convergence-plane-metrics-hash)))
              (check (cdr (assq 'thinking-kv-isolated? al)) => #t)
              (check (cdr (assq 'thinking-kv-retracted? al)) => #t)
              (check (fx>= (hash-get pm "kv_spans_retracted") 1) => #t)))
          (finally
            (detach-req-thinking-governance! rid seq)
            (check (seq-block-isolated-layout seq) => #f)
            (emmu-seq-release-all! seq)
            (check (emmu-arena-live-blocks akv) => 0)
            (emmu-arena-destroy! akv)))))))
