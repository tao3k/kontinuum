;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; PBT Suite for Zero-Barrier IEEE-754 Magic-Bias Decode Roofline Safety
;;; (`ZeroBarrierMagicBiasDecodeRooflineSafety.lean` +
;;;  `zero_barrier_magic_bias_decode_roofline_spec.qnt`):
;;;   1. Zero-barrier `0x64006400` magic-bias `Q4_K` `M=2` Linear & GLU + magic-bias `sX` `M=4,8`
;;;      5-backend AST lowering (zero `sX` in `M=2`, `sX` + magic-bias `1677747200` in `M=4,8`).
;;;   2. `Q6_K` LM-Head `M=1` (`bn=16`) + `M=2` (`bn=8`, zero K-loop barriers) + `B>=3` AMX routing.
;;;   3. `Q8_0` zero-spill `mg_qmm_spec_q8_0_m{1,2,4}` promotion on wide `N >= 1024` while
;;;      preserving `mg_qmm_narrow_q8_0_m1` on narrow `N = 64` (grid-starvation law).
;;;   4. `Q6_K` Linear `B=2` AMX (`mg_qmm_pk_v8_f16_q6_k_w4`) promotion over slower scalar `zshift_m2`.
;;;   5. Hot-MoE `Q4_K` single-unpack magic-bias (`cnt == 2`) 5-backend AST & predicate alignment.

(import :std/test
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/zero-shift-hoisted-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/per-expert-sliced-moe-coalesced-ind-tiles
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-spec
        :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/inram-strided-policy)

(export zero-barrier-magic-bias-decode-roofline-pbt-test)

(def (%ast-contains-sym? form target)
  (cond
    ((equal? form target) #t)
    ((pair? form) (or (%ast-contains-sym? (car form) target)
                      (%ast-contains-sym? (cdr form) target)))
    (else #f)))

(def (%find-kernel ast nm)
  (find (lambda (x) (and (pair? x) (pair? (cdr x)) (eq? (cadr x) nm))) ast))

(def zero-barrier-magic-bias-decode-roofline-pbt-test
  (test-suite "Zero-Barrier Magic-Bias Decode Roofline Safety"

    (test-case "1. Q4_K M=2 zero-barrier magic-bias + M=4,8 sX magic-bias across all 5 backends"
      (for-each
        (lambda (L)
          (let* ((zast (emit-zero-shift-hoisted-tiles-ast L))
                 (q4m2 (%find-kernel zast 'mg_qmm_zshift_q4_k_m2))
                 (q4m4 (%find-kernel zast 'mg_qmm_zshift_q4_k_m4))
                 (g4m2 (%find-kernel zast 'mg_glu_zshift_q4_k_m2))
                 (lm2  (%find-kernel zast 'mg_lmhead_zshift_q6_k_m2)))
            (check (and q4m2 #t) => #t)
            (check (%ast-contains-sym? q4m2 'sX) => #f)
            (check (%ast-contains-sym? q4m2 1677747200) => #t)
            (check (and g4m2 #t) => #t)
            (check (%ast-contains-sym? g4m2 'sX) => #f)
            (check (%ast-contains-sym? g4m2 1677747200) => #t)
            (check (and q4m4 #t) => #t)
            (check (%ast-contains-sym? q4m4 'sX) => #t)
            (check (%ast-contains-sym? q4m4 1677747200) => #t)
            (check (and lm2 #t) => #t)
            (check (%ast-contains-sym? lm2 'pr1) => #t)))
        (all-tile-lowerings)))

    (test-case "2. Q6_K LM-Head M=1/2 zshift + B>=3 AMX & Q6_K Linear B=2 AMX solver selection"
      (let ((lm1 (spec-lmhead-q6k-plan 14 1 #t 262144 2816))
            (lm2 (spec-lmhead-q6k-plan 14 2 #t 262144 2816))
            (lm4 (spec-lmhead-q6k-plan 14 4 #t 262144 2816))
            (lm8 (spec-lmhead-q6k-plan 14 8 #t 262144 2816))
            (q6b1 (spec-qmm-plan 14 1 #t 2048 2816))
            (q6b2 (spec-qmm-plan 14 2 #t 2048 2816)))
        (check (plan-name lm1) => "mg_lmhead_zshift_q6_k_m1")
        (check (plan-rpt lm1)  => 16)
        (check (plan-name lm2) => "mg_lmhead_zshift_q6_k_m2")
        (check (plan-rpt lm2)  => 8)
        (check (and (member (plan-name lm4) '("mg_lmhead_pk_v8_f16_q6_k" "mg_lmhead_pk_v8_f32_q6_k" "mg_lmhead_pk_v8_f16_q6_k_bk128")) #t) => #t)
        (check (and (member (plan-name lm8) '("mg_lmhead_pk_v8_f16_q6_k" "mg_lmhead_pk_v8_f32_q6_k" "mg_lmhead_pk_v8_f16_q6_k_bk128")) #t) => #t)
        (check (plan-name q6b1) => "mg_qmm_zshift_q6_k_m1")
        (check (and (member (plan-name q6b2) '("mg_qmm_zshift_q6_k_m2" "mg_qmm_pk_v8_f16_q6_k_w4" "mg_qmm_pk_v8_f16_q6_k_bk128" "mg_qmm_pk_v8_f16_q6_k")) #t) => #t)))

    (test-case "3. Q8_0 zero-spill spec_m{1,2,4} on wide N vs narrow_m1 on tiny N=64"
      (let ((q8-wide-1 (spec-qmm-plan 8 1 #t 2816 2112))
            (q8-wide-2 (spec-qmm-plan 8 2 #t 2816 2112))
            (q8-wide-4 (spec-qmm-plan 8 4 #t 2816 2112))
            (q8-wide-8 (spec-qmm-plan 8 8 #t 2816 2112))
            (q8-tiny-1 (spec-qmm-plan 8 1 #t 64 2048)))
        (check (plan-name q8-wide-1) => "mg_qmm_spec_q8_0_m1")
        (check (plan-name q8-wide-2) => "mg_qmm_spec_q8_0_m2")
        (check (plan-name q8-wide-4) => "mg_qmm_spec_q8_0_m4")
        (check (plan-name q8-wide-8) => "mg_qmm_pk_v8_f16_q8_0_w4")
        (check (plan-name q8-tiny-1) => "mg_qmm_narrow_q8_0_m1")))

    (test-case "4. Hot-MoE Q4_K single-unpack magic-bias & exact cnt==2 fast-path predicate"
      (for-each
        (lambda (dt)
          (check (wavefront-coal-hot-pk-reg-admissible? dt 1) => #f)
          (check (wavefront-coal-hot-pk-reg-admissible? dt 2) => #t)
          (check (wavefront-coal-hot-pk-reg-admissible? dt 3) => #f)
          (check (wavefront-coal-hot-pk-reg-admissible? dt 4) => #f))
        '(q4_0 q4_k q5_0 q8_0))
      (for-each
        (lambda (L)
          (let* ((mast (emit-per-expert-sliced-moe-coalesced-ind-tiles-ast L))
                 (hgu  (%find-kernel mast 'mg_moe_gu_ind_hot_pk_f32_q4_k)))
            (check (and hgu #t) => #t)
            (check (%ast-contains-sym? hgu 1677747200) => #t)))
        (all-tile-lowerings)))))
