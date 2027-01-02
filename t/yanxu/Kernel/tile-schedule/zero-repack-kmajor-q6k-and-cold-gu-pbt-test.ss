;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Test: Zero-Repack K-Major Prefetched Q6_K (LM-Head Shortlist/Full + Linear),
;;; Dense Q8_0 / Q5_0 Linear, and 16-Lane Cold MoE Q4_K GU Kernels.

(import :std/test
        (only-in :clan/poo/object .call .@)
        :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-solver
        :tao3k/kontinuum/kernel/tile-schedule/tile-descriptor-catalog
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/kmajor-prefetch-q6k-linear-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/kmajor-prefetch-moe-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-pipeline-objects
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/profiles/platforms/objects)

(export zero-repack-kmajor-q6k-and-cold-gu-pbt-test)

(def (str-contains? hay needle)
  (let ((hn (string-length hay)) (nn (string-length needle)))
    (let lp ((i 0))
      (cond ((> (+ i nn) hn) #f)
            ((string=? (substring hay i (+ i nn)) needle) #t)
            (else (lp (+ i 1)))))))

(def zero-repack-kmajor-q6k-and-cold-gu-pbt-test
  (test-suite "zero-repack K-major Q6_K, dense Q8_0/Q5_0, and 16-lane cold GU PBT"
    (test-case "active machine profile and solver select K-major Q6_K, Q8_0, Q5_0 at B=5..8"
      (let ((mach (active-machine-profile)))
        (for-each
          (lambda (b)
            (let* ((p-q6  (.call mach .solve-tile 'linear 'q6_k b 1024 2816 #t #f))
                   (p-lm  (.call mach .solve-tile 'lm-head 'q6_k b 262144 2816 #t #f))
                   (p-q8  (.call mach .solve-tile 'linear 'q8_0 b 2816 2048 #t #f))
                   (p-q5  (.call mach .solve-tile 'linear 'q5_0 b 2816 2048 #t #f)))
              (check (tile-dispatch-plan-pso-name p-q6) => "mg_qmm_kmajor_pf_f32_q6_k_m8")
              (check (tile-dispatch-plan-pso-name p-lm) => "mg_lmhead_kmajor_pf_f32_q6_k_m8")
              (check (tile-dispatch-plan-pso-name p-q8) => "mg_qmm_kmajor_pf_f32_q8_0_m8")
              (check (tile-dispatch-plan-pso-name p-q5) => "mg_qmm_kmajor_pf_f32_q5_0_m8")))
          '(5 6 7 8))))

    (test-case "alignment guards reject non-256 Q6_K and non-64 Q8_0/Q5_0"
      (let* ((mach  (active-machine-profile))
             (p-q6  (.call mach .solve-tile 'linear 'q6_k 8 1024 384 #t #f))
             (p-lm  (.call mach .solve-tile 'lm-head 'q6_k 8 65536 384 #t #f))
             (p-q8  (.call mach .solve-tile 'linear 'q8_0 8 2816 96 #t #f))
             (p-q5  (.call mach .solve-tile 'linear 'q5_0 8 2816 96 #t #f)))
        (check (not (and p-q6 (string=? (tile-dispatch-plan-pso-name p-q6) "mg_qmm_kmajor_pf_f32_q6_k_m8"))) => #t)
        (check (not (and p-lm (string=? (tile-dispatch-plan-pso-name p-lm) "mg_lmhead_kmajor_pf_f32_q6_k_m8"))) => #t)
        (check (not (and p-q8 (string=? (tile-dispatch-plan-pso-name p-q8) "mg_qmm_kmajor_pf_f32_q8_0_m8"))) => #t)
        (check (not (and p-q5 (string=? (tile-dispatch-plan-pso-name p-q5) "mg_qmm_kmajor_pf_f32_q5_0_m8"))) => #t)))

    (test-case "portable s-tile-lang emission and KMSL batch symbol sealing"
      (let* ((src  (.call GraphKernelPipelineBase. .emit-batch-msl))
             (req  (kmsl-required-batch-symbols)))
        (for-each
          (lambda (sym)
            (check (str-contains? src sym) => #t)
            (check (and (member sym req) #t) => #t))
          '("mg_qmm_kmajor_pf_f32_q6_k_m8"
            "mg_lmhead_kmajor_pf_f32_q6_k_m8"
            "mg_lmhead_shortlist_kmajor_pf_f32_q6_k_m8"
            "mg_lmhead_shortlist_kmajor_pf_f32_q6_k_m16"
            "mg_qmm_kmajor_pf_f32_q8_0_m8"
            "mg_qmm_kmajor_pf_f32_q5_0_m8"
            "mg_moe_gu_ind_coal_16l_q4_k"))))))
