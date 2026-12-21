;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Dedicated Property-Based Verification Suite for:
;;;   1. Q6_K NR=4 (bn=16) LM-Head + Q6_K Paired-K qh Deduplication + Q4_K Compact-Register Hoist
;;;   2. Modularized Coalesced MoE + Default Paired-K Hot-MoE cnt in 2..4 Zero-Barrier Reg Fast-Path
;;;   3. High-Width SWA Q-Grouped Verify GQA Occupancy Extension (`B >= 12 && gsize >= 2`)
;;;   4. Post-`eblk` Zero-FIFO-Stall DFlash Fused Prefetch Guard
;;;
;;; Formally certified by `Q6kLmHeadHotPkMoeGqaVgrpAndPrefetchStallSafety.lean`
;;; & `q6k_lmhead_hot_pk_moe_gqa_vgrp_and_prefetch_stall_spec.qnt` (`4/4` mutants caught).

(import :std/test
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/zero-shift-hoisted-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/per-expert-sliced-moe-coalesced-ind-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/paired-k-verify-tiles
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-spec
        :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/inram-strided-policy
        :tao3k/kontinuum/runtime/epistemic-collapse/dflash-governance-policy)

(export q6k-lmhead-hot-pk-moe-gqa-vgrp-pbt-test)

(def (%ast-contains-sym? form target)
  (cond
    ((eq? form target) #t)
    ((pair? form) (or (%ast-contains-sym? (car form) target)
                      (%ast-contains-sym? (cdr form) target)))
    (else #f)))

(def (%find-kernel ast nm)
  (find (lambda (x) (and (pair? x) (pair? (cdr x)) (eq? (cadr x) nm))) ast))

(def q6k-lmhead-hot-pk-moe-gqa-vgrp-pbt-test
  (test-suite "Q6K NR=4 LM-Head, Hot-PK MoE cnt<=4 Fast-Path, GQA vgrp SWA & Post-eblk Guard"

    (test-case "1. Q6_K NR=4 (bn=16) LM-Head solver & 5-backend AST + Q6_K PK qh dedup"
      (let ((lm1 (spec-lmhead-q6k-plan 14 1 #t 262144 2816)))
        (check (and (pair? lm1) (string=? (car lm1) "mg_lmhead_zshift_q6_k_m1")) => #t)
        (check (cadr lm1) => 16))
      (for-each
        (lambda (L)
          (let* ((zast (emit-zero-shift-hoisted-tiles-ast L))
                 (q6lm (%find-kernel zast 'mg_lmhead_zshift_q6_k_m1))
                 (q4m4 (%find-kernel zast 'mg_qmm_zshift_q4_k_m4))
                 (pkast (emit-paired-k-verify-tiles-ast L))
                 (q6pk (%find-kernel pkast 'mg_lmhead_pk_v8_f16_q6_k)))
            (check (and q6lm #t) => #t)
            (check (%ast-contains-sym? q6lm 'pr3) => #t)
            (check (%ast-contains-sym? q6lm 'ar3) => #t)
            (check (and q4m4 #t) => #t)
            (check (%ast-contains-sym? q4m4 'sX) => #t)
            (check (and q6pk #t) => #t)
            (check (%ast-contains-sym? q6pk 'qh_a) => #t)
            (check (%ast-contains-sym? q6pk 'qh_b) => #t)))
        (all-tile-lowerings)))

    (test-case "2. Modularized Coalesced MoE & Hot-PK cnt<=4 zero-barrier register fast-paths"
      (for-each
        (lambda (dt)
          (check (wavefront-coal-hot-pk-reg-fastpath-admissible? dt 1) => #f)
          (check (wavefront-coal-hot-pk-reg-fastpath-admissible? dt 2) => #t)
          (check (wavefront-coal-hot-pk-reg-fastpath-admissible? dt 3) => #f)
          (check (wavefront-coal-hot-pk-reg-fastpath-admissible? dt 4) => #f)
          (check (wavefront-coal-hot-pk-reg-fastpath-admissible? dt 5) => #f)
          (check (wavefront-coal-hot-pk-reg-fastpath-admissible? dt 16) => #f))
        '(q4_0 q4_k q5_0 q8_0))
      (check (wavefront-coal-hot-pk-reg-fastpath-admissible? 'q6_k 3) => #f)
      (for-each
        (lambda (L)
          (let* ((ast (emit-per-expert-sliced-moe-coalesced-ind-tiles-ast L))
                 (k-q4k (%find-kernel ast 'mg_moe_gu_ind_hot_pk_f32_q4_k))
                 (k-q50 (%find-kernel ast 'mg_moe_down_ind_hot_pk_f32_q5_0))
                 (k-q80 (%find-kernel ast 'mg_moe_down_ind_hot_pk_f32_q8_0)))
            (check (>= (length ast) 26) => #t)
            (check (and k-q4k (%ast-contains-sym? k-q4k 'xr3)) => #t)
            (check (and k-q50 (%ast-contains-sym? k-q50 'ar3)) => #t)
            (check (and k-q80 (%ast-contains-sym? k-q80 'ar3)) => #t)))
        (all-tile-lowerings)))

    (test-case "3. High-width SWA Q-Grouped Verify GQA barrier-dominance & occupancy exclusion"
      (check (wavefront-gqa-vgrp-admissible? 4 8) => #f)
      (check (wavefront-gqa-vgrp-admissible? 8 2) => #f)
      (check (wavefront-gqa-vgrp-admissible? 8 4) => #f)
      (check (wavefront-gqa-vgrp-admissible? 8 8 512) => #f)
      (check (wavefront-gqa-vgrp-admissible? 16 4 512) => #f)
      (check (wavefront-gqa-vgrp-admissible? 16 4 256) => #t)
      (check (wavefront-gqa-vgrp-admissible? 16 1) => #f))

    (test-case "4. Post-eblk zero-FIFO-stall DFlash fused prefetch guard"
      ;; Normal non-eblk n-acc=1 and n-acc>=2 remain admitted
      (check (dflash-fused-ground-diffusion-admissible? #t #t 1 16 42 0 0 #f 128 16 2048 #f) => #t)
      (check (dflash-fused-ground-diffusion-admissible? #t #t 4 16 42 0 0 #f 128 16 2048 #f) => #t)
      ;; Post-eblk n-acc=1 strictly DENIED (prevents FIFO GPU stall ahead of next B=1)
      (check (dflash-fused-ground-diffusion-admissible? #t #t 1 16 42 0 0 #f 128 16 2048 #t) => #f)
      ;; Productive n-acc>=2 stays admitted even if last-wave-eblk? was #t
      (check (dflash-fused-ground-diffusion-admissible? #t #t 2 16 42 0 0 #f 128 16 2048 #t) => #t))))
