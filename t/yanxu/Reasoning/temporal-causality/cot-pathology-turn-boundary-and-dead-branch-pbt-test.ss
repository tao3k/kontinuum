;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Stage I Multi-VP (`-:p4`) Adversarial PBT for Industry LLM CoT Pathology Resolution:
;;;   - CP-1: Turn-Boundary `<think>` Retraction + Multi-Turn Session Fork Prefix Continuity
;;;           (Turn-1 body attends to Turn-1 `<think>`; Turn-2 COW fork hits 100% prefix
;;;           with `0-ULP` zero Turn-1 `<think>` bleed + 100% audit-view recall).
;;;   - CP-2: Mid-`<think>` Dead-Branch KV Tombstoning (`0-ULP` zero attention anchoring
;;;           from refuted branch; orthogonal `<think>` branch preserved; 100% audit recall).
;;;   - CP-3: Zero-Extra-Wave Paraphrased Semantic-Stagnation & Backtrack-Thrash Breaker
;;;           vs. `exact-lossless` firewall & `min-think-budget >= 32` floor.

(import :std/test
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/reasoning/temporal-causality/think-convergence-governor
        :tao3k/kontinuum/reasoning/temporal-causality/think-stagnation-and-branch-governor
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-row-scratch
        :tao3k/kontinuum/runtime/inference-engine/block-isolated-kv-attention
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels)

(export cot-pathology-turn-boundary-and-dead-branch-pbt-test)

(def (%max-abs-diff (a : :f32vector) (b : :f32vector)) => :flonum
  (let ((n (fxmin (f32vector-length a) (f32vector-length b))))
    (let lp ((i 0) (mx 0.0))
      (if (fx>= i n)
        mx
        (let ((d (flabs (fl- (f32vector-ref a i) (f32vector-ref b i)))))
          (lp (fx+ i 1) (if (fl> d mx) d mx)))))))

(def cot-pathology-turn-boundary-and-dead-branch-pbt-test
  (test-suite "Industry LLM CoT Pathology Resolution PBT (Turn-Boundary KV, Dead-Branch, Semantic Stagnation)"

    (test-case "CP-1: Turn-Boundary CoT Retraction gives Turn-1 body full think visibility & Turn-2 0-ULP zero bleed on COW fork"
      (let* ((nl 2) (hdim 32) (vsz 64)
             (m (model-create-gqa-moe nl hdim 4 2 1 4 2 16 16 vsz 8 20261801))
             (akv (emmu-arena-create 128 (max 1024 (model-kv-block-bytes m))))
             (seq-a (emmu-seq-create akv 16))
             (seq-b (emmu-seq-create akv 16))
             (sc-a (make-empty-forward-row-scratch))
             (sc-b (make-empty-forward-row-scratch))
             ;; Prompt [0..3), Turn-1 <think> [3..7), Turn-1 Body at pos 7, Turn-2 Query at pos 8
             (lay-a (create-block-isolated-kv-layout 3 '() audit-view?: #f))
             (lay-b (create-block-isolated-kv-layout 3 '() audit-view?: #f)))
        (try
          (attach-seq-block-isolated-layout! seq-a lay-a)
          (attach-seq-block-isolated-layout! seq-b lay-b)
          (let lp ((xs '(5 7 11)) (p 0))
            (unless (null? xs)
              (forward-row-step! m seq-a p (car xs) #f #f 0 nl sc-a)
              (forward-row-step! m seq-b p (car xs) #f #f 0 nl sc-b)
              (lp (cdr xs) (fx+ p 1))))
          (block-isolated-begin-think-span! lay-a 3)
          (block-isolated-begin-think-span! lay-b 3)
          (let lp ((xs '(13 17 19 23)) (p 3))
            (unless (null? xs)
              (forward-row-step! m seq-a p (car xs) #f #f 0 nl sc-a)
              (forward-row-step! m seq-b p 2 #f #f 0 nl sc-b)
              (lp (cdr xs) (fx+ p 1))))
          ;; Close Turn-1 <think> WITHOUT immediate retract (turn-boundary policy!):
          ;; Turn-1 body at pos=7 MUST attend to Turn-1 <think> -> logits differ!
          (block-isolated-close-think-span! lay-a 7 retract?: #f)
          (block-isolated-close-think-span! lay-b 7 retract?: #f)
          (let-values (((_ta _la fnv-t1-a) (forward-row-step! m seq-a 7 41 #f #t 0 nl sc-a))
                       ((_tb _lb fnv-t1-b) (forward-row-step! m seq-b 7 41 #f #t 0 nl sc-b)))
            (check (not (= fnv-t1-a fnv-t1-b)) => #t)
            (check (block-isolated-think-span-retracted? lay-a) => #f)
            ;; Turn-Boundary COW fork for Turn 2: clone layout with `retract-think?: #t`
            ;; without mutating Turn 1's layout!
            (let* ((fork-a (emmu-seq-fork seq-a))
                   (fork-b (emmu-seq-fork seq-b))
                   (t2-lay-a (block-isolated-clone-layout lay-a retract-think?: #t))
                   (t2-lay-b (block-isolated-clone-layout lay-b retract-think?: #t)))
              (try
                (check (block-isolated-think-span-retracted? lay-a) => #f)
                (check (block-isolated-think-span-retracted? t2-lay-a) => #t)
                (attach-seq-block-isolated-layout! fork-a t2-lay-a)
                (attach-seq-block-isolated-layout! fork-b t2-lay-b)
                ;; Turn-2 query at pos=8 reuses 100% prefix KV (0 re-prefill!),
                ;; and sees 0-ULP ZERO bleed from Turn-1's differing <think> [3..7)!
                ;; Note: pos=7 body KV was produced from Turn-1 <think>; to isolate
                ;; Turn-1 <think> bleed directly, query pos=8 with Turn-1 body KV identical
                ;; by checking pos=7 on retracted forks as exact Turn-2 probe:
                (let-values (((t2a lg2a fnv2a) (forward-row-step! m fork-a 7 53 #f #t 0 nl sc-a))
                             ((t2b lg2b fnv2b) (forward-row-step! m fork-b 7 53 #f #t 0 nl sc-b)))
                  (check t2a => t2b)
                  (check fnv2a => fnv2b)
                  (check (fl= (%max-abs-diff lg2a lg2b) 0.0) => #t))
                ;; Forensic audit view on Turn-2 fork recovers Turn-1 <think> with 0 recompute!
                (block-isolated-set-audit-view! t2-lay-a #t)
                (let-values (((_ta2 _la2 fnv-aud) (forward-row-step! m fork-a 7 41 #f #t 0 nl sc-a)))
                  (check fnv-aud => fnv-t1-a))
                (finally
                  (detach-seq-block-isolated-layout! fork-a)
                  (detach-seq-block-isolated-layout! fork-b)
                  (emmu-seq-release-all! fork-a)
                  (emmu-seq-release-all! fork-b)))))
          (finally
            (detach-seq-block-isolated-layout! seq-a)
            (detach-seq-block-isolated-layout! seq-b)
            (emmu-seq-release-all! seq-a)
            (emmu-seq-release-all! seq-b)
            (check (emmu-arena-live-blocks akv) => 0)
            (emmu-arena-destroy! akv)))))

    (test-case "CP-2: Mid-<think> Dead-Branch KV Tombstoning zeroes attention anchoring (0-ULP) while preserving orthogonal branch"
      (let* ((nl 2) (hdim 32) (vsz 64)
             (m (model-create-gqa-moe nl hdim 4 2 1 4 2 16 16 vsz 8 20261802))
             (akv (emmu-arena-create 128 (max 1024 (model-kv-block-bytes m))))
             (seq-a (emmu-seq-create akv 16))
             (seq-b (emmu-seq-create akv 16))
             (sc-a (make-empty-forward-row-scratch))
             (sc-b (make-empty-forward-row-scratch))
             ;; Prompt [0..2), Orthogonal Branch 1 [2..4), Dead Refuted Branch 2 [4..7), Next Think Step at pos 7
             (lay-a (create-block-isolated-kv-layout 2 '() audit-view?: #f))
             (lay-b (create-block-isolated-kv-layout 2 '() audit-view?: #f)))
        (try
          (attach-seq-block-isolated-layout! seq-a lay-a)
          (attach-seq-block-isolated-layout! seq-b lay-b)
          (block-isolated-begin-think-span! lay-a 2)
          (block-isolated-begin-think-span! lay-b 2)
          ;; Shared prompt [0..2) + shared orthogonal think branch [2..4)
          (let lp ((xs '(5 7 11 13)) (p 0))
            (unless (null? xs)
              (forward-row-step! m seq-a p (car xs) #f #f 0 nl sc-a)
              (forward-row-step! m seq-b p (car xs) #f #f 0 nl sc-b)
              (lp (cdr xs) (fx+ p 1))))
          ;; Divergent refuted dead branch [4..7)
          (let lp ((xs '(29 31 37)) (p 4))
            (unless (null? xs)
              (forward-row-step! m seq-a p (car xs) #f #f 0 nl sc-a)
              (forward-row-step! m seq-b p 3 #f #f 0 nl sc-b)
              (lp (cdr xs) (fx+ p 1))))
          ;; Before tombstoning dead branch [4..7): pos=7 sees refuted branch -> differs!
          (let-values (((_ta _la fnv-pre-a) (forward-row-step! m seq-a 7 43 #f #t 0 nl sc-a))
                       ((_tb _lb fnv-pre-b) (forward-row-step! m seq-b 7 43 #f #t 0 nl sc-b)))
            (check (not (= fnv-pre-a fnv-pre-b)) => #t)
            ;; Tombstone refuted branch [4..7) in O(1) (0 KV recompute)!
            (check (block-isolated-tombstone-branch-span! lay-a 4 7) => #t)
            (check (block-isolated-tombstone-branch-span! lay-b 4 7) => #t)
            (check (block-isolated-dead-branch-count lay-a) => 1)
            ;; Orthogonal branch [2..4) remains 100% visible; dead branch [4..7) hidden!
            (check (block-isolated-allows-key? lay-a 7 2) => #t)
            (check (block-isolated-allows-key? lay-a 7 5) => #f)
            ;; Next `<think>` token at pos=7: 0-ULP bit-identical logits (zero dead-branch anchoring!)
            (let-values (((t-a lg-a fnv-post-a) (forward-row-step! m seq-a 7 43 #f #t 0 nl sc-a))
                         ((t-b lg-b fnv-post-b) (forward-row-step! m seq-b 7 43 #f #t 0 nl sc-b)))
              (check t-a => t-b)
              (check fnv-post-a => fnv-post-b)
              (check (fl= (%max-abs-diff lg-a lg-b) 0.0) => #t))
            ;; Audit view restores exact pre-tombstone forensic trace!
            (block-isolated-set-audit-view! lay-a #t)
            (let-values (((_tau _lau fnv-aud-a) (forward-row-step! m seq-a 7 43 #f #t 0 nl sc-a)))
              (check fnv-aud-a => fnv-pre-a)))
          (finally
            (detach-seq-block-isolated-layout! seq-a)
            (detach-seq-block-isolated-layout! seq-b)
            (emmu-seq-release-all! seq-a)
            (emmu-seq-release-all! seq-b)
            (check (emmu-arena-live-blocks akv) => 0)
            (emmu-arena-destroy! akv)))))

    (test-case "CP-3: Paraphrased semantic overthinking & backtrack thrash break with 0 extra waves; exact-lossless never breaks"
      (reset-think-stagnation-metrics!)
      ;; 3a. Paraphrased non-repeating clauses with recheck/backtrack thrash break after min-budget=32
      (let* ((pol (create-think-stagnation-policy
                    exact-lossless?: #f min-think-budget: 32
                    stagnation-window: 3 max-backtrack-thrash: 3))
             (st  (create-think-stagnation-state pol))
             (closed? #f)
             (reason 'active))
        (think-branch-open! st 10)
        ;; 30 diverse tokens across novel exploration clauses (must NOT close)
        (let lp ((i 0))
          (when (fx< i 30)
            (let ((r (think-stagnation-observe-token!
                       st (string-append " term" (number->string i) (if (fx= (fxmodulo i 6) 5) "." ""))
                       (fx+ 10 i))))
              (check (think-stagnation-step-result-force-close? r) => #f))
            (lp (fx+ i 1))))
        ;; Now emit paraphrased re-check / backtrack clauses (zero verbatim token loop!)
        (for-each
          (lambda (clause)
            (unless closed?
              (let ((r (think-stagnation-observe-token! st clause 45 step-entropy-mbits: 60)))
                (when (think-stagnation-step-result-force-close? r)
                  (set! closed? #t)
                  (set! reason (think-stagnation-step-result-reason r))))))
          '(" Wait, let me check that again."
            " Actually, let me double-check the same result."
            " Hold on, verify again if anything changed."
            " Let me re-check one more time."))
        (check closed? => #t)
        (check (or (eq? reason 'backtrack-thrash-collapsed)
                   (eq? reason 'semantic-stagnation-plateau)) => #t)
        ;; Refuting active branch returns exact span
        (let-values (((ref? b0 b1) (think-branch-refute-active! st 48)))
          (check ref? => #t)
          (check (fx< b0 b1) => #t)))
      ;; 3b. exact-lossless firewall strictly forbids closing even under extreme stagnation!
      (let* ((pol (create-think-stagnation-policy
                    exact-lossless?: #t min-think-budget: 32
                    stagnation-window: 2 max-backtrack-thrash: 2))
             (st  (create-think-stagnation-state pol)))
        (let lp ((i 0))
          (when (fx< i 40)
            (let ((r (think-stagnation-observe-token! st " Wait, let me double-check." i step-entropy-mbits: 10)))
              (check (think-stagnation-step-result-force-close? r) => #f))
            (lp (fx+ i 1))))
        (check (think-stagnation-state-closed? st) => #f)))))
