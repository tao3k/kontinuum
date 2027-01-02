;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Stage II Multi-VP (`-:p4`) Live Serving PBT for Industry CoT Pathology Resolution:
;;;   - S2C-1: `thinking_retract_policy: "turn-boundary"` keeps Turn-1 `<think>` visible
;;;            for Turn-1 body, then clones & retracts Turn-1 `<think>` onto pinned COW
;;;            session KV so Turn-2 inherits 100% prefix hit + 0-ULP zero bleed!
;;;   - S2C-2: Live `ascent-think` contradiction (`early-rewind-contradiction`) mid-`<think>`
;;;            tombstones the refuted branch span in O(1) on `block-isolated-kv-layout`.
;;;   - S2C-3: Paraphrased semantic overthinking / backtrack thrash closes cleanly via
;;;            live `think-convergence-plane`, exposes full `kontinuum_meta.thinking` +
;;;            `/metrics`, while `exact-lossless` strictly forbids early closure.

(import :std/test
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-row-scratch
        :tao3k/kontinuum/runtime/inference-engine/block-isolated-kv-attention
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/think-convergence-plane
        :tao3k/kontinuum/server/wire/spec-decode-step)

(export cot-pathology-live-serving-pbt-test)

(def (%max-abs-diff (a : :f32vector) (b : :f32vector)) => :flonum
  (let ((n (fxmin (f32vector-length a) (f32vector-length b))))
    (let lp ((i 0) (mx 0.0))
      (if (fx>= i n)
        mx
        (let ((d (flabs (fl- (f32vector-ref a i) (f32vector-ref b i)))))
          (lp (fx+ i 1) (if (fl> d mx) d mx)))))))

(def cot-pathology-live-serving-pbt-test
  (test-suite "Server Live Serving Industry CoT Pathology Resolution PBT"

    (test-case "S2C-1: turn-boundary policy preserves Turn-1 body visibility & retracts on Turn-2 COW prefix pin (0-ULP)"
      (reset-thinking-convergence-plane-metrics!)
      (let* ((nl 2) (hdim 32) (vsz 64)
             (m (model-create-gqa-moe nl hdim 4 2 1 4 2 16 16 vsz 8 20261811))
             (akv (emmu-arena-create 128 (max 1024 (model-kv-block-bytes m))))
             (seq1 (emmu-seq-create akv 16))
             (seq2 (emmu-seq-create akv 16))
             (sc1  (make-empty-forward-row-scratch))
             (sc2  (make-empty-forward-row-scratch))
             (obj  (hash ("thinking_retract_policy" "turn-boundary")
                         ("thinking_mode" "certified-shortcircuit")))
             (rid1 "req-tb-1")
             (rid2 "req-tb-2"))
        (try
          (attach-req-thinking-governance! rid1 (resolve-req-thinking-governance obj #t 128) #f)
          (attach-req-thinking-governance! rid2 (resolve-req-thinking-governance obj #t 128) #f)
          ;; Prefill identical prompt [0..3)
          (let lp ((xs '(5 7 11)) (p 0))
            (unless (null? xs)
              (forward-row-step! m seq1 p (car xs) #f #f 0 nl sc1)
              (forward-row-step! m seq2 p (car xs) #f #f 0 nl sc2)
              (lp (cdr xs) (fx+ p 1))))
          ;; Begin Turn-1 `<think>` span [3..6) with divergent `<think>` tokens
          (req-thinking-governance-begin-span! rid1 seq1 3)
          (req-thinking-governance-begin-span! rid2 seq2 3)
          (let lp ((xs '(13 17 19)) (p 3))
            (unless (null? xs)
              (forward-row-step! m seq1 p (car xs) #f #f 0 nl sc1)
              (forward-row-step! m seq2 p 2 #f #f 0 nl sc2)
              (lp (cdr xs) (fx+ p 1))))
          ;; Close Turn-1 `<think>`: under `turn-boundary`, NOT retracted yet -> Turn-1 body attends!
          (req-thinking-governance-on-closed! rid1 6 #f)
          (req-thinking-governance-on-closed! rid2 6 #f)
          (check (block-isolated-think-span-retracted? (seq-block-isolated-layout seq1)) => #f)
          (let-values (((_t1 _l1 fnv-t1-a) (forward-row-step! m seq1 6 41 #f #t 0 nl sc1))
                       ((_t2 _l2 fnv-t1-b) (forward-row-step! m seq2 6 41 #f #t 0 nl sc2)))
            (check (not (= fnv-t1-a fnv-t1-b)) => #t)
            ;; Pin Turn-1 COW session fork -> Turn-2 inherits retracted layout!
            (let ((pin1 (emmu-seq-fork seq1))
                  (pin2 (emmu-seq-fork seq2)))
              (try
                (check (req-thinking-governance-prepare-session-pin! rid1 pin1) => #t)
                (check (req-thinking-governance-prepare-session-pin! rid2 pin2) => #t)
                (let ((t2-child1 (emmu-seq-fork pin1))
                      (t2-child2 (emmu-seq-fork pin2)))
                  (try
                    (check (req-thinking-governance-inherit-prefix-layout! pin1 t2-child1) => #t)
                    (check (req-thinking-governance-inherit-prefix-layout! pin2 t2-child2) => #t)
                    ;; Turn-2 queries get 0-ULP ZERO bleed from Turn-1's `<think>`!
                    (let-values (((ta la fnva) (forward-row-step! m t2-child1 6 53 #f #t 0 nl sc1))
                                 ((tb lb fnvb) (forward-row-step! m t2-child2 6 53 #f #t 0 nl sc2)))
                      (check ta => tb)
                      (check fnva => fnvb)
                      (check (fl= (%max-abs-diff la lb) 0.0) => #t))
                    (finally
                      (detach-seq-block-isolated-layout! t2-child1)
                      (detach-seq-block-isolated-layout! t2-child2)
                      (emmu-seq-release-all! t2-child1)
                      (emmu-seq-release-all! t2-child2))))
                (finally
                  (detach-seq-block-isolated-layout! pin1)
                  (detach-seq-block-isolated-layout! pin2)
                  (emmu-seq-release-all! pin1)
                  (emmu-seq-release-all! pin2)))))
          (let* ((al (req-thinking-governance-receipt-alist rid1))
                 (pm (thinking-convergence-plane-metrics-hash)))
            (check (cdr (assq 'thinking-retract-policy al)) => "turn-boundary")
            (check (cdr (assq 'thinking-turn-boundary-retracted? al)) => #t)
            (check (fx>= (hash-get pm "turn_boundary_pins") 2) => #t))
          (finally
            (detach-req-thinking-governance! rid1 seq1)
            (detach-req-thinking-governance! rid2 seq2)
            (emmu-seq-release-all! seq1)
            (emmu-seq-release-all! seq2)
            (check (emmu-arena-live-blocks akv) => 0)
            (emmu-arena-destroy! akv)))))

    (test-case "S2C-2: Live Ascent contradiction mid-<think> tombstones refuted branch on block-isolated-kv-layout"
      (reset-thinking-convergence-plane-metrics!)
      (let* ((rid "req-contra-branch-2")
             (nl 2) (hdim 32) (vsz 64)
             (m (model-create-gqa-moe nl hdim 4 2 1 4 2 16 16 vsz 8 20261812))
             (akv (emmu-arena-create 64 (max 1024 (model-kv-block-bytes m))))
             (seq (emmu-seq-create akv 8))
             (obj (hash ("thinking_retract_policy" "turn-boundary")
                        ("reasoning_spec"
                         (hash ("known_facts" '(("env" "status" "down")))
                               ("contradictions" '(("status" "healthy")))
                               ("goals" '(("env" "resolved" "ok"))))))))
        (try
          (attach-req-thinking-governance! rid (resolve-req-thinking-governance obj #t 128) #f)
          (req-thinking-governance-begin-span! rid seq 4)
          (req-thinking-governance-observe-token! rid 10 "<think> " #f #f 4 -1)
          (req-thinking-governance-observe-token! rid 11 "hypothesis " #f #f 5 -1)
          (req-thinking-governance-observe-token! rid 12 "fact(env, healthy, down)." #f #f 8 -1)
          (let ((lay (seq-block-isolated-layout seq))
                (al  (req-thinking-governance-receipt-alist rid)))
            (check (block-isolated-kv-layout? lay) => #t)
            (check (fx>= (block-isolated-dead-branch-count lay) 1) => #t)
            (check (fx>= (cdr (assq 'thinking-dead-branches-tombstoned al)) 1) => #t)
            (check (block-isolated-allows-key? lay 9 5) => #f))
          (finally
            (detach-req-thinking-governance! rid seq)
            (emmu-seq-release-all! seq)
            (check (emmu-arena-live-blocks akv) => 0)
            (emmu-arena-destroy! akv)))))

    (test-case "S2C-3: Paraphrased semantic overthinking closes & populates kontinuum_meta.thinking; exact-lossless blocks"
      (reset-thinking-convergence-plane-metrics!)
      (let* ((rid-cert "req-stag-cert-3")
             (rid-loss "req-stag-loss-3")
             (obj-cert (hash ("thinking_mode" "certified-shortcircuit")
                             ("thinking_retract_policy" "turn-boundary")
                             ("thinking_stagnation_window" 3)
                             ("thinking_max_backtrack_thrash" 3)))
             (obj-loss (hash ("thinking_mode" "exact-lossless")
                             ("thinking_stagnation_window" 2)
                             ("thinking_max_backtrack_thrash" 2))))
        (try
          (attach-req-thinking-governance! rid-cert (resolve-req-thinking-governance obj-cert #t 200) #f)
          (attach-req-thinking-governance! rid-loss (resolve-req-thinking-governance obj-loss #t 200) #f)
          (let lp ((i 0))
            (when (fx< i 30)
              (let ((pc (string-append " tok" (number->string i) (if (fx= (fxmodulo i 6) 5) "." ""))))
                (req-thinking-governance-observe-token! rid-cert (fx+ 200 i) pc #f #f (fx+ 10 i) -1)
                (req-thinking-governance-observe-token! rid-loss (fx+ 200 i) pc #f #f (fx+ 10 i) -1))
              (lp (fx+ i 1))))
          (for-each
            (lambda (clause)
              (req-thinking-governance-observe-token! rid-cert 901 clause #f #f 45 40)
              (req-thinking-governance-observe-token! rid-loss 901 clause #f #f 45 40))
            '(" Wait, let me check that again."
              " Actually, let me double-check the same result."
              " Hold on, verify again if anything changed."
              " Let me re-check one more time."))
          (check (req-thinking-governance-should-force-now? rid-cert) => #t)
          (check (req-thinking-governance-should-force-now? rid-loss) => #f)
          (let* ((info (append (req-thinking-governance-receipt-alist rid-cert)
                               '((ttl-hit? . #f) (ttl-cached . 0) (global-spine-hit? . #f)
                                 (spec-w . 0) (spec-branches . 1) (adaptive-cutoff . 0.0)
                                 (spec-drafted . 0) (spec-accepted . 0) (spec-passes . 1)
                                 (spec-tree-hits . 0) (spec-throttled . 0)
                                 (spec-propose-us . 0.0) (spec-propose-calls . 0)
                                 (verify-logits? . #f) (logits-chain . #f) (n-gen . 50)
                                 (receipt-obj . #f) (queue-wait-ms . 0.0) (prefill-ms . 1.0)
                                 (decode-ms . 2.0) (pin-ms . 0.0) (spec-verify-ms . 0.0)
                                 (gpu-active-ms . 1.0) (gpu-union-ms . 1.0) (gpu-gap-ms . 0.0)
                                 (gpu-cmds . 1) (cpu-sched-ms . 0.1) (peak-slabs . 1)
                                 (thinking-tokens . 34) (thinking-budget . 200)
                                 (thinking-budget-forced? . #t))))
                 (meta (build-kont-response-meta info 32 #f 0.1))
                 (th   (hash-get meta "thinking"))
                 (pm   (thinking-convergence-plane-metrics-hash)))
            (check (hash-get th "retract_policy") => "turn-boundary")
            (check (or (string=? (hash-get th "convergence_reason") "backtrack-thrash-collapsed")
                       (string=? (hash-get th "convergence_reason") "semantic-stagnation-plateau")) => #t)
            (check (fx>= (hash-get pm "stagnation_closes") 1) => #t))
          (finally
            (detach-req-thinking-governance! rid-cert #f)
            (detach-req-thinking-governance! rid-loss #f)))))))
