;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Tests for Zero-Repack K-Major Non-Transposed Software-Prefetched
;;; Raw `Q4_K` Linear MMA (`t/yanxu/Kernel/tile-schedule/zero-repack-kmajor-q4k-pbt-test.ss`).
;;;
;;; Mirrors `dev/proofs/lean/ZeroRepackKMajorQ4kPrefetchSafety.lean`
;;; and `dev/proofs/quint/zero_repack_kmajor_q4k_prefetch_spec.qnt`.

(import :std/test
        (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/kmajor-prefetch-q4k-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/kmajor-prefetch-moe-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-pipeline-objects
        :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-solver
        :tao3k/kontinuum/profiles/platforms/objects)

(export zero-repack-kmajor-q4k-pbt-test)

(def zero-repack-kmajor-q4k-pbt-test
  (test-suite "zero-repack-kmajor-q4k-pbt"
    (test-case "strides, bank padding, and KMSL sealing invariants"
      (check +kmajor-pf-sa-stride+ => 68)
      (check +kmajor-pf-sb-stride+ => 36)
      (check (modulo +kmajor-pf-sa-stride+ 32) => 4)
      (check (modulo +kmajor-pf-sb-stride+ 32) => 4)
      (let ((asts (emit-kmajor-prefetch-q4k-tiles-ast MetalTileLowering.))
            (masts (emit-kmajor-prefetch-moe-tiles-ast MetalTileLowering.))
            (syms (kmsl-required-batch-symbols)))
        (check (length asts) => 3)
        (check (length masts) => 5)
        (for-each
          (lambda (nm)
            (check (and (member nm syms) #t) => #t))
          '("mg_qmm_kmajor_pf_f32_q4_k_m8"
            "mg_qmm_kmajor_pf_f32_q4_k_m16"
            "mg_glu_kmajor_pf_f32_q4_k_m8"
            "mg_moe_gu_ind_hot_kmajor_pf_w8_f32_q4_k"
            "mg_moe_down_ind_hot_kmajor_pf_w4_f32_q8_0"
            "mg_moe_down_ind_hot_kmajor_pf_w4_f32_q5_0"))))

    (test-case "hoisted-header reread exemption preserves non-hoisted BK=64 penalty"
      ;; Hoisted K-major prefetch pays 1.0x (1 header load per 256-weight superblock).
      (check (tile-solver-q4k-superblock-reread-factor #t 'q4_k 1 64 2816 32 4096 19 #t) => 1.0)
      ;; Non-hoisted BK=64 still pays 1.12x reread penalty.
      (check (tile-solver-q4k-superblock-reread-factor #t 'q4_k 1 64 2816 32 4096 19 #f) => 1.12)
      ;; Dual-weight GLU BK=128 stays unaffected (1.0x).
      (check (tile-solver-q4k-superblock-reread-factor #t 'q4_k 2 128 2816 32 4096 19 #f) => 1.0))

    (test-case "Pareto solver and active machine profile select K-major prefetch raw Q4_K linear for B=5..16"
      (let* ((mach (active-machine-profile))
             (prof (.@ mach hardware)))
        (for-each
          (lambda (B)
            (let ((p  (solve-tile-dispatch-plan prof 'linear 'q4_k B 4096 2816 #t #t))
                  (pm (.call mach .solve-tile 'linear 'q4_k B 4096 2816 #t #f)))
              (check (tile-dispatch-plan? p) => #t)
              (check (tile-dispatch-plan-pso-name p) => "mg_qmm_kmajor_pf_f32_q4_k_m8")
              (check (tile-dispatch-plan? pm) => #t)
              (check (tile-dispatch-plan-pso-name pm) => "mg_qmm_kmajor_pf_f32_q4_k_m8")))
          '(5 6 7 8))
        (for-each
          (lambda (B)
            (let ((p  (solve-tile-dispatch-plan prof 'linear 'q4_k B 4096 2816 #t #t))
                  (pm (.call mach .solve-tile 'linear 'q4_k B 4096 2816 #t #f)))
              (check (tile-dispatch-plan? p) => #t)
              (check (tile-dispatch-plan-pso-name p) => "mg_qmm_kmajor_pf_f32_q4_k_m16")
              (check (tile-dispatch-plan? pm) => #t)
              (check (tile-dispatch-plan-pso-name pm) => "mg_qmm_kmajor_pf_f32_q4_k_m16")))
          '(9 10 12 16))
        ;; Non-multiple-of-256 K must fail closed out of K-major prefetch.
        (let ((p (solve-tile-dispatch-plan prof 'linear 'q4_k 8 4096 384 #t #t)))
          (check (and p (not (string=? (tile-dispatch-plan-pso-name p) "mg_qmm_kmajor_pf_f32_q4_k_m8"))) => #t))
        ;; Dual Gate+Up (GLU) B=8 now selects K-major prefetched 3-TG/core w8_bk64 (1.54x faster on M2 Pro).
        (let ((p  (solve-tile-dispatch-plan prof 'gated-linear-unit 'q4_k 8 2112 2816 #t #t))
              (pm (.call mach .solve-tile 'gated-linear-unit 'q4_k 8 2112 2816 #t #f)))
          (check (tile-dispatch-plan? p) => #t)
          (check (tile-dispatch-plan-pso-name p) => "mg_glu_kmajor_pf_f32_q4_k_m8")
          (check (tile-dispatch-plan? pm) => #t)
          (check (tile-dispatch-plan-pso-name pm) => "mg_glu_kmajor_pf_f32_q4_k_m8"))
        ;; B=2 remains on zero-shift hoisted GEMV.
        (let ((p (solve-tile-dispatch-plan prof 'linear 'q4_k 2 4096 2816 #t #t)))
          (check (tile-dispatch-plan? p) => #t)
          (check (tile-dispatch-plan-pso-name p) => "mg_qmm_zshift_q4_k_m2"))))))
