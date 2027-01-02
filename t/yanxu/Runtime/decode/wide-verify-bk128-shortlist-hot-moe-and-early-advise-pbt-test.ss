;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Tests for Wide-Verify (`B = 9..16`) Single-Read `BK = 128`
;;; Dense & Hot-MoE 4-Warp Tiles, Single-Pass `BM = 16` Closed-Set Shortlist
;;; LM-Head, AMX Router Admission, and Early Overlapped Background Advise
;;; (`WideVerifyBk128ShortlistHotMoeAndEarlyAdviseLaw.lean`).

(import :std/test
        (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/per-expert-sliced-moe-coalesced-ind-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-pipeline-objects
        :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-cost-model
        :tao3k/kontinuum/std/decoding/objects
        :tao3k/kontinuum/std/algorithms/expert-slab-single-cb-and-cold-boot-policy
        :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/inram-strided-policy
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-spec)

(export wide-verify-bk128-shortlist-hot-moe-and-early-advise-pbt-test)

(def wide-verify-bk128-shortlist-hot-moe-and-early-advise-pbt-test
  (test-suite "Wide-Verify BK=128 Dense/Hot-MoE, BM=16 Shortlist, AMX Router & Early Advise PBT"
    (test-case "1. Early single-flight interruptible In-RAM background advise guard"
      (check (inram-bg-advise-launch-admissible? #t #f #f #t #t 0) => #t)
      (check (inram-bg-advise-launch-admissible? #t #f #f #t #t 1) => #f)
      (check (inram-bg-advise-launch-admissible? #t #f #f #t #f 1) => #t)
      (check (inram-bg-advise-launch-admissible? #f #f #f #t #t 0) => #f)
      (check (inram-bg-advise-launch-admissible? #t #t #f #t #t 0) => #f)
      (check (inram-bg-advise-launch-admissible? #t #f #t #t #t 0) => #f)
      (check (inram-bg-advise-launch-admissible? #t #f #f #f #t 0) => #f))

    (test-case "2. Single-pass BM=16 Closed-Set Shortlist LM-head & AMX router admission"
      (for-each
        (lambda (lmB)
          (let* ((tm (lmhead-shortlist-tile-m lmB #t))
                 (passes (fxquotient (fx+ lmB (fx- tm 1)) tm)))
            (check passes => 1)
            (check (if (fx>= lmB 9) tm 8) => (if (fx>= lmB 9) 16 8))))
        '(1 2 4 8 9 10 12 14 16))
      ;; Fail-closed when v16 PSO is unavailable
      (check (lmhead-shortlist-tile-m 16 #f) => 8)
      (check (lmhead-shortlist-tile-m 12 #f) => 8)
      ;; AMX router admission aligned with full dyadic b-cls=8 class (B >= 5, H % 32 == 0)
      (check (router-proj-amx-admissible? 4 2816) => #f)
      (check (router-proj-amx-admissible? 5 2816) => #t)
      (check (router-proj-amx-admissible? 7 2816) => #t)
      (check (router-proj-amx-admissible? 8 2816) => #t)
      (check (router-proj-amx-admissible? 16 2816) => #t)
      (check (router-proj-amx-admissible? 8 2800) => #f))

    (test-case "3. BM=16 BK=128 & W4 dense verify tile schedules, Pareto solver & CST validation"
      (check (tile-solver-q4k-bk128-bn32-admissible? 8 32 128 4 2816) => #t)
      (check (tile-solver-q4k-bk128-bn32-admissible? 16 32 128 4 2816) => #t)
      (check (tile-solver-q4k-bk128-bn32-admissible? 32 32 128 4 2816) => #f)
      (check (tile-solver-q4k-bk128-bn32-sram-bytes 16 32 128 4) => 12672)
      ;; Verify tile-op catalog contains all new v16 prototypes & validates CST
      (let* ((all-ops (append +paired-k-verify-op-catalog+ +paired-k-shortlist-op-catalog+))
             (names   (map (lambda (op) (.@ op pso-name)) all-ops))
             (want    '("mg_qmm_pk_v16_f32_q4_k_bk128_bn32"
                        "mg_qmm_pk_v16_f16_q6_k_bk128"
                        "mg_qmm_pk_v16_f32_q6_k_bk128"
                        "mg_qmm_pk_v16_f16_q5_0_w4"
                        "mg_qmm_pk_v16_f16_q8_0_w4"
                        "mg_lmhead_shortlist_r1_pk_v16_f16_q6_k"
                        "mg_lmhead_shortlist_r1_pk_v16_f16_q4_0")))
        (for-each
          (lambda (nm)
            (check (and (member nm names) #t) => #t))
          want)
        ;; Lower and validate C-AST + resource bounds for every new v16 tile op
        (for-each
          (lambda (op)
            (when (member (.@ op pso-name) want)
              (let ((rep (analyze-tile-op-resources op MetalTileLowering.)))
                (check (<= (c-tree-resource-report-sram-bytes rep) 16384) => #t))))
          all-ops))
      ;; Pareto solver selects 5-TG/core W4 compact-SRAM tiles on M2 Pro (32 KiB SRAM, min-tgs=3)
      ;; while keeping 256t BN=64 on wide-N Q4_K where 4-warp BK=128 (12,672 B) drops to 2 TGs/core!
      (flush-graph-dispatch-spec-cache!)
      (for-each
        (lambda (B)
          (let ((p-q4k-2k (spec-qmm-plan 12 B #t 2048 2816))
                (p-q4k-4k (spec-qmm-plan 12 B #t 4096 2816))
                (p-q6k    (spec-qmm-plan 14 B #t 2048 2816))
                (p-q50    (spec-qmm-plan 6  B #t 2816 2112))
                (p-q80    (spec-qmm-plan 8  B #t 2816 2112)))
            (check (plan-name p-q4k-2k) => "mg_qmm_pk_v16_f16_q4_k_w4")
            (check (plan-name p-q4k-4k) => "mg_qmm_pk_v16_f16_q4_k")
            (check (plan-name p-q6k)    => "mg_qmm_pk_v16_f16_q6_k_w4")
            (check (plan-name p-q50)    => "mg_qmm_pk_v16_f16_q5_0_w4")
            (check (plan-name p-q80)    => "mg_qmm_pk_v16_f16_q8_0_w4")))
        '(12 16)))

    (test-case "4. Wide-verify B=9..16 Hot-MoE w4_v16 disjointness, KMSL seal & C-AST validation"
      (for-each
        (lambda (B)
          (let ((v8?  (wavefront-coal-hot-pk-w4-admissible? B 2816 704))
                (v16? (wavefront-coal-hot-pk-w4-v16-admissible? B 2816 704))
                (b16? (wavefront-coal-hot-pk-w4-bk128-v16-admissible? B 2816 704)))
            (check (and v8? v16?) => #f)
            (check (or (not b16?) v16?) => #t)))
        '(1 2 3 4 8 9 10 12 14 16 17))
      (check (wavefront-coal-hot-pk-w4-bk128-v16-admissible? 16 2816 704) => #t)
      (check (wavefront-coal-hot-pk-w4-bk128-v16-admissible? 8  2816 704) => #f)
      (check (wavefront-coal-hot-pk-w4-bk128-v16-admissible? 16 2688 704) => #f)
      ;; Validate emitted MSL AST contains all new w4_v16 symbols & passes c-tree-validate!
      (let* ((asts (emit-per-expert-sliced-moe-coalesced-ind-tiles-ast MetalTileLowering.))
             (tree (sexpr->c-tree (cons 'msl-unit asts) #f))
             (msl  (begin (c-tree-validate! tree) (c-tree->string tree)))
             (req  '("mg_moe_gu_ind_hot_pk_w4_bk128_v16_f32_q4_k"
                     "mg_moe_gu_ind_hot_pk_w4_v16_f32_q4_0"
                     "mg_moe_down_ind_hot_pk_w4_v16_f32_q8_0"
                     "mg_moe_down_ind_hot_pk_w4_v16_f32_q5_0"
                     "mg_moe_down_ind_hot_pk_w4_v16_f32_q4_0"
                     "mg_moe_down_ind_hot_pk_w4_v16_f32_q4_k"
                     "mg_moe_down_ind_hot_pk_w4_v16_f32_q6_k")))
        (check (kmsl-payload-missing-symbols msl req) => '())
        ;; All required symbols must be sealed into +kmsl-required-batch-symbols+
        (let ((sealed (kmsl-required-batch-symbols)))
          (for-each (lambda (s) (check (and (member s sealed) #t) => #t)) req))))))
