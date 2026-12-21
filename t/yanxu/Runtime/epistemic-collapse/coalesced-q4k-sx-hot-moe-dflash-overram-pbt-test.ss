;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; PBT Suite for the Four Holistic Decode Breakthroughs
;;; (`CoalescedQ4kSxHotMoeDflashWidthAndOverramSlabSafety.lean` +
;;;  `coalesced_q4k_sx_hot_moe_dflash_and_overram_slab_spec.qnt`):
;;;   1. Coalesced 32-threads/row shared-`sX` Q4_K Linear/GLU (`M in {2, 4, 8}`) 5-backend AST & solver selection;
;;;   2. Coalesced 32-threads/row shared-`sX` Hot-MoE (`cnt in 2..8`, Q4_K GU + Q8_0 DN) 5-backend AST & predicate;
;;;   3. Shannon Renewal-Reward DFlash `B_d = 8, K_fr = 8192` contract compliance;
;;;   4. Over-RAM budget-consistent `be-cap` (`<= hcap`, clears `>= 28%` Single-CB cliff) & non-punitive cooldown.

(import :std/test
        (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/zero-shift-hoisted-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/per-expert-sliced-moe-coalesced-ind-tiles
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-spec
        :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/inram-strided-policy
        :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/slab-convergence
        :tao3k/kontinuum/runtime/epistemic-collapse/speculative-roi-gate
        :tao3k/kontinuum/profiles/inference/epistemic-collapse-think-oopp)

(export coalesced-q4k-sx-hot-moe-dflash-overram-pbt-test)

(def (%ast-has-kernel? asts sym)
  (let lp ((xs asts))
    (cond
      ((null? xs) #f)
      ((and (pair? (car xs)) (eq? (cadar xs) sym)) #t)
      (else (lp (cdr xs))))))

(def coalesced-q4k-sx-hot-moe-dflash-overram-pbt-test
  (test-suite "Coalesced Q4_K sX, Hot-MoE sX, DFlash B_d=8 & Over-RAM Slab Safety"

    (test-case "Pillar 1: Q4_K Shared-sX Linear & GLU M in {1,2,4,8} 5-backend AST & solver selection"
      (let ((m-asts (emit-zero-shift-hoisted-tiles-ast MetalTileLowering.))
            (c-asts (emit-zero-shift-hoisted-tiles-ast CudaTileLowering.)))
        (for-each
          (lambda (sym)
            (check (%ast-has-kernel? m-asts sym) => #t)
            (check (%ast-has-kernel? c-asts sym) => #t))
          '(mg_qmm_zshift_q4_k_m1 mg_qmm_zshift_q4_k_m2 mg_qmm_zshift_q4_k_m4 mg_qmm_zshift_q4_k_m8
            mg_glu_zshift_q4_k_m1 mg_glu_zshift_q4_k_m2 mg_glu_zshift_q4_k_m4 mg_glu_zshift_q4_k_m8)))
      (let ((p2 (spec-qmm-plan 12 2 #t 4096 2816))
            (p4 (spec-qmm-plan 12 4 #t 4096 2816))
            (p8 (spec-qmm-plan 12 8 #t 4096 2816))
            (g8 (spec-glu-plan 12 8 #t 2112 2816)))
        (check (plan-name p2) => "mg_qmm_zshift_q4_k_m2")
        (check (plan-rpt p2)  => 8)
        (check (plan-name p4) => "mg_qmm_zshift_q4_k_m4")
        (check (plan-rpt p4)  => 8)
        ;; At B=8, silicon-calibrated solver selects Paired-K AMX `mg_qmm_pk_v8_f16_q4_k_{bk128,w4}`
        ;; for Linear and `mg_glu_pk_v8_f16_q4_k` for GLU while `m8` kernels remain registered for exact-FP32.
        (check (and (member (plan-name p8) '("mg_qmm_pk_v8_f16_q4_k_bk128" "mg_qmm_pk_v8_f16_q4_k_w4")) #t) => #t)
        (check (plan-name g8) => "mg_glu_pk_v8_f16_q4_k")))

    (test-case "Pillar 2: Hot-MoE Shared-sX (cnt in 2..8) predicate & 5-backend AST lowering"
      (for-each
        (lambda (dt)
          (check (wavefront-coal-hot-pk-sx-stream-admissible? dt 1) => #f)
          (for-each
            (lambda (c) (check (wavefront-coal-hot-pk-sx-stream-admissible? dt c) => #t))
            '(2 3 4 5 6 7 8))
          (check (wavefront-coal-hot-pk-sx-stream-admissible? dt 9) => #f)
          (check (wavefront-coal-hot-pk-sx-stream-admissible? dt 16) => #f))
        '(q4_k q8_0))
      (check (wavefront-coal-hot-pk-sx-stream-admissible? 'q4_0 4) => #f)
      (check (wavefront-coal-hot-pk-sx-stream-admissible? 'q6_k 4) => #f)
      (let ((m-asts (emit-per-expert-sliced-moe-coalesced-ind-tiles-ast MetalTileLowering.))
            (c-asts (emit-per-expert-sliced-moe-coalesced-ind-tiles-ast CudaTileLowering.)))
        (for-each
          (lambda (sym)
            (check (%ast-has-kernel? m-asts sym) => #t)
            (check (%ast-has-kernel? c-asts sym) => #t))
          '(mg_moe_gu_ind_hot_pk_f32_q4_k mg_moe_down_ind_hot_pk_f32_q8_0))))

    (test-case "Pillar 3: DFlash B_d=16, K_fr=32768 & Over-RAM handoff/cap/ROI spec validity"
      (let ((sp (validate-epistemic-collapse-think-oopp-spec! EpistemicCollapseThinkOoppSpec.)))
        (check (.@ sp dflash-block-size) => 16)
        (check (.@ sp dflash-frspec-k) => 32768)
        (check (.@ sp over-ram-max-cap-pct) => 50)
        (check (.@ sp over-ram-prefill-handoff-max-per-layer) => 16)
        (check (.@ sp split-ind-max-layer-misses) => 6))
      (for-each
        (lambda (pol)
          (check (speculative-roi-policy-valid?
                   (.@ pol min-obs) (.@ pol margin-bp) (.@ pol min-backoff) (.@ pol max-backoff)) => #t)
          (check (.@ pol min-obs) => 2)
          (check (.@ pol probe-waves) => 1)
          (check (.@ pol min-backoff) => 64)
          (check (.@ pol max-backoff) => 256))
        (list OverramFastExitSpeculativeRoiPolicy. OverramSuffixSpeculativeRoiPolicy.)))

    (test-case "Pillar 4: Over-RAM consistent be-cap budget & non-punitive split-ind cooldown"
      ;; Always <= hcap and >= min(hcap, um2a-fl)
      (check (overram-consistent-be-cap-budget-mib 7100 9225 21300) => 9225)
      (check (overram-consistent-be-cap-budget-mib 15241 9225 21300) => 15241)
      (check (overram-consistent-be-cap-budget-mib 25000 9225 21300) => 21300)
      (check (overram-consistent-be-cap-budget-mib 5000 12000 8000) => 8000)
      ;; Qwen4-35B consistent budget clears 28% Single-CB cliff (cap >= 82/256 = 32.0%)
      (let* ((bud (overram-consistent-be-cap-budget-mib 7100 9225 21300))
             (cap (quotient (* (- bud 2794) 1048576) (* 40 2039808))))
        (check (>= (* cap 100) (* 256 28)) => #t))
      ;; Non-punitive split-ind bailout cooldown
      (check (split-ind-bailout-cooldown 0) => 1)
      (check (split-ind-bailout-cooldown 1) => 0)
      (check (split-ind-bailout-cooldown 4) => 0))))
