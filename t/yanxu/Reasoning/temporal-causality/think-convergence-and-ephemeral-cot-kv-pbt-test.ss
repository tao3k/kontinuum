;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Stage I Multi-VP (`-:p4`) Adversarial PBT for Beyond-Transformer Thinking
;;; Convergence (`think-convergence-governor`) & Ephemeral `<think>` KV Block
;;; Isolation (`block-isolated-kv-attention` + real `forward-gqa-slab-sdpa!` neural forward).

(import :std/test
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/reasoning/temporal-causality/think-deduction
        :tao3k/kontinuum/reasoning/temporal-causality/think-convergence-governor
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-row-scratch
        :tao3k/kontinuum/runtime/inference-engine/block-isolated-kv-attention
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels)

(export think-convergence-and-ephemeral-cot-kv-pbt-test)

(def (%max-abs-diff (a : :f32vector) (b : :f32vector)) => :flonum
  (let ((n (fxmin (f32vector-length a) (f32vector-length b))))
    (let lp ((i 0) (mx 0.0))
      (if (fx>= i n)
        mx
        (let ((d (flabs (fl- (f32vector-ref a i) (f32vector-ref b i)))))
          (lp (fx+ i 1) (if (fl> d mx) d mx)))))))

(def think-convergence-and-ephemeral-cot-kv-pbt-test
  (test-suite "Beyond-Transformer Thinking Convergence & Ephemeral CoT KV Isolation PBT"

    (test-case "TCC-1: exact-lossless firewall NEVER early-closes even under cyclic spin or Ascent goal"
      (reset-think-convergence-metrics!)
      (let* ((pol (make-exact-lossless-convergence-policy max-think-budget: 48))
             (st  (create-think-convergence-state pol))
             (forced-any? #f))
        (let lp ((i 0))
          (when (fx< i 64)
            (let* ((tid (vector-ref #(11 12 13) (fxmodulo i 3)))
                   (res (think-convergence-observe-token!
                          st tid "." ascent-goal-certified?: #t)))
              (when (think-convergence-step-result-force-close? res)
                (set! forced-any? #t)))
            (lp (fx+ i 1))))
        (check forced-any? => #f)
        (check (think-convergence-state-closed? st) => #f)
        (check (fx> (cdr (assq 'lossless-firewalls (think-convergence-metrics))) 0) => #t)))

    (test-case "TCC-2: certified-shortcircuit breaks periodic spin loops cleanly at sentence boundary after min-budget"
      (reset-think-convergence-metrics!)
      (let* ((pol (make-certified-convergence-policy
                    min-think-budget: 32 max-think-budget: 256
                    spin-threshold: 4 boundary-grace: 6))
             (st  (create-think-convergence-state pol))
             (closed-at -1)
             (reason 'active))
        (let lp ((i 0))
          (when (and (fx< i 80) (fx< closed-at 0))
            (let* ((tid (if (fx< i 24)
                          (fx+ 100 i) ;; diverse non-repeating exploration
                          (vector-ref #(7 8 9) (fxmodulo i 3)))) ;; periodic spin loop
                   (piece (if (fx= (fxmodulo i 3) 2) "." " word"))
                   (res (think-convergence-observe-token! st tid piece)))
              (if (think-convergence-step-result-force-close? res)
                (begin
                  (set! closed-at (think-convergence-step-result-tokens-observed res))
                  (set! reason (think-convergence-step-result-reason res)))
                (lp (fx+ i 1))))))
        (check reason => 'spin-loop-collapsed)
        (check (fx>= closed-at 32) => #t)
        (check (fx< closed-at 60) => #t)
        (check (fx> (think-convergence-state-tokens-saved-est st) 180) => #t)))

    (test-case "TCC-2B: parse-ascent-think-spec-from-hash compiles live JSON reasoning_spec & Ascent goal closes early"
      (let* ((spec (parse-ascent-think-spec-from-hash
                     (hash ("known_facts" '(("alpha" "is_a" "beta")))
                           ("implications" '(("is_a" "satisfies")))
                           ("goals" '(("alpha" "satisfies" "beta"))))))
             (empty-spec (parse-ascent-think-spec-from-hash (hash))))
        (check (ascent-think-spec? spec) => #t)
        (check empty-spec => #f)
        (let* ((vd (ascent-deduce-think-state spec '() #f #t #f 0 3))
               (pol (make-certified-convergence-policy
                      min-think-budget: 32 max-think-budget: 192))
               (st  (create-think-convergence-state pol)))
          (check (ascent-think-verdict-action vd) => 'short-circuit-think)
          ;; Before min-budget=32, Ascent goal waits for min-budget floor!
          (let lp ((i 0))
            (when (fx< i 31)
              (let ((r (think-convergence-observe-token!
                         st (fx+ 500 i) " x" ascent-goal-certified?: #t)))
                (check (think-convergence-step-result-force-close? r) => #f))
              (lp (fx+ i 1))))
          ;; At token 32, Ascent goal immediately closes `<think>`!
          (let ((r32 (think-convergence-observe-token!
                       st 999 "." ascent-goal-certified?: #t)))
            (check (think-convergence-step-result-force-close? r32) => #t)
            (check (think-convergence-step-result-reason r32) => 'ascent-goal-certified)
            (check (think-convergence-state-tokens-saved-est st) => 160)))))

    (test-case "TCC-3: Ephemeral <think> KV span achieves 0-ULP zero active bleed & 100% audit-view recall on live neural SDPA"
      (let* ((nl 2) (hdim 32) (vsz 64)
             (m (model-create-gqa-moe nl hdim 4 2 1 4 2 16 16 vsz 8 20261701))
             (akv (emmu-arena-create 128 (max 1024 (model-kv-block-bytes m))))
             (seq-eph (emmu-seq-create akv 16))
             (seq-no-think (emmu-seq-create akv 16))
             (sc-eph (make-empty-forward-row-scratch))
             (sc-ref (make-empty-forward-row-scratch))
             ;; Shared prompt [0..3), ephemeral <think> [3..7) (4 toks), body token at pos 7
             (lay-eph (create-block-isolated-kv-layout 3 '() audit-view?: #f))
             (lay-ref (create-block-isolated-kv-layout 3 '() audit-view?: #f))
             (prompt-toks '(5 7 11))
             (think-toks  '(13 17 19 23))
             (body-tok    41))
        (try
          (attach-seq-block-isolated-layout! seq-eph lay-eph)
          (attach-seq-block-isolated-layout! seq-no-think lay-ref)
          ;; Prefill shared prompt [0..3) on both sequences
          (let lp ((xs prompt-toks) (p 0))
            (unless (null? xs)
              (forward-row-step! m seq-eph p (car xs) #f #f 0 nl sc-eph)
              (forward-row-step! m seq-no-think p (car xs) #f #f 0 nl sc-ref)
              (lp (cdr xs) (fx+ p 1))))
          ;; Open ephemeral <think> span [3..7) on both (full causal self-visibility during think!)
          (block-isolated-begin-think-span! lay-eph 3)
          (block-isolated-begin-think-span! lay-ref 3)
          (check (block-isolated-allows-key? lay-eph 5 3) => #t)
          (check (block-isolated-allows-key? lay-eph 5 6) => #f)
          (let lp ((xs think-toks) (p 3))
            (unless (null? xs)
              (forward-row-step! m seq-eph p (car xs) #f #f 0 nl sc-eph)
              (forward-row-step! m seq-no-think p 2 #f #f 0 nl sc-ref)
              (lp (cdr xs) (fx+ p 1))))
          ;; Before retracting <think>: body decode at pos=7 sees different <think> spans -> MUST differ!
          (block-isolated-close-think-span! lay-eph 7 retract?: #f)
          (block-isolated-close-think-span! lay-ref 7 retract?: #f)
          (let-values (((_tb1 _lb1 fnv-visible-eph) (forward-row-step! m seq-eph 7 body-tok #f #t 0 nl sc-eph))
                       ((_tb2 _lb2 fnv-visible-ref) (forward-row-step! m seq-no-think 7 body-tok #f #t 0 nl sc-ref)))
            (check (not (= fnv-visible-eph fnv-visible-ref)) => #t)
            ;; Retract ephemeral <think> span [3..7) on both in O(1) (0 KV recompute)!
            (block-isolated-retract-think-span! lay-eph)
            (block-isolated-retract-think-span! lay-ref)
            (check (block-isolated-think-span-retracted? lay-eph) => #t)
            (check (block-isolated-allows-key? lay-eph 7 4) => #f)
            ;; Active body decode at pos=7: 0-ULP bit-identical logits despite completely different <think> tokens!
            (let-values (((t-e lg-e fnv-ret-eph) (forward-row-step! m seq-eph 7 body-tok #f #t 0 nl sc-eph))
                         ((t-r lg-r fnv-ret-ref) (forward-row-step! m seq-no-think 7 body-tok #f #t 0 nl sc-ref)))
              (check t-e => t-r)
              (check fnv-ret-eph => fnv-ret-ref)
              (check (fl= (%max-abs-diff lg-e lg-r) 0.0) => #t))
            ;; Toggle audit-view? = #t: forensic recall matches original visible <think> FNV-64 with 0 KV recompute!
            (block-isolated-set-audit-view! lay-eph #t)
            (check (block-isolated-allows-key? lay-eph 7 4) => #t)
            (let-values (((_ta _la fnv-audit-eph) (forward-row-step! m seq-eph 7 body-tok #f #t 0 nl sc-eph)))
              (check fnv-audit-eph => fnv-visible-eph)))
          (finally
            (detach-seq-block-isolated-layout! seq-eph)
            (detach-seq-block-isolated-layout! seq-no-think)
            (emmu-seq-release-all! seq-eph)
            (emmu-seq-release-all! seq-no-think)
            (check (emmu-arena-live-blocks akv) => 0)
            (emmu-arena-destroy! akv)))))))
