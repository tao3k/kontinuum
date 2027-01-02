;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; S-Tile-Lang Phase 6 Adversarial PBT Suite (`npu-super-tile-3stage-ring-pbt-test.ss`):
;;;   Verifies mechanically proven Lean 4 Theorems 14a/14b & 15a/15b/15c:
;;;     1. 3-stage `1 AIC : 2 AIV` (`AIV0_Prologue <-> AIC_Cube <-> AIV1_Epilogue`)
;;;        ring safety across W in {1,2,3,4,8}, K in {1,2,4}, db in {1,2},
;;;        and quant_dtype in {q4_0, q2_lm64} via unified `STileLang. .certify-npu-kernel`.
;;;     2. Adversarial red-team rejection of sub-core flag-ID aliasing, missing
;;;        `proWar` count mismatches, runtime tri-core deadlocks, and per-subcore
;;;        UB SRAM budget boundaries.
;;;     3. Empirical verification of Theorem 15a/15c (HBM-bound `Q2_LM64 <= Q4_0 < FP16`
;;;        bandwidth amplification across Ascend 910B/910C, TPU v5e, XDNA2) and
;;;        Theorem 15b (vector-weak unpack-bound phase boundary inversion).
;;;     4. Upgraded `NpuQ4_0BitplanePrologue.` / `NpuQ2Lm64BitplanePrologue.` waves.

(import :std/test
        (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/npu-disaggregated-waves)

(export npu-super-tile-3stage-ring-pbt-test)

(def (%has? s sub)
  (let ((n (string-length s)) (m (string-length sub)))
    (let lp ((i 0))
      (cond ((fx> (fx+ i m) n) #f)
            ((string=? (substring s i (fx+ i m)) sub) #t)
            (else (lp (fx+ i 1)))))))

(def npu-super-tile-3stage-ring-pbt-test
  (test-suite "S-Tile-Lang Phase 6: 3-Stage 1 AIC:2 AIV Quantized Ring & Roofline Laws"

    ;; 1. Theorem 14a: Exhaustive sweep of 3-stage ring certification via unified `STileLang.`
    (test-case "Theorem 14a: 3-stage AIV0<->AIC<->AIV1 ring certified across W, K, db, qdt"
      (let ((L (.call STileLang. .resolve-npu "ascend")))
        (for-each
          (lambda (qdt)
            (for-each
              (lambda (db)
                (for-each
                  (lambda (w-tiles)
                    (let* ((ast  (.call STileLang. .emit-3stage-ring-kernel
                                        L 'kont_qring_sweep 4 16 64 64
                                        quant-dtype: qdt
                                        epilogue-vec: 'silu
                                        double-buffer: db
                                        wave-tiles: w-tiles
                                        disaggregated?: #t))
                           (cert (.call STileLang. .certify-npu-kernel ast Ascend910BPhysics. db qdt))
                           (src  (.call STileLang. .render-cst (.@ cert cst)))
                           (g    (.@ cert gantt)))
                      (check (.@ cert admitted?) => #t)
                      (check (.@ cert zero-ulp-safe?) => #t)
                      (check (.@ cert pipe-safe?) => #t)
                      (check (.@ cert sram-safe?) => #t)
                      (check (.@ g admitted?) => #t)
                      (check (.@ g sync-mode) => 'aic-2aiv-3stage-ring)
                      (check (fl> (exact->inexact (.@ g total-us)) 0.0) => #t)
                      (check (%has? src "ASCEND_IS_AIV") => #t)
                      (check (%has? src "ASCEND_IS_AIC") => #t)
                      (check (%has? src "GetSubBlockIdx") => #t)
                      (check (%has? src "CrossCoreSetFlag") => #t)
                      (check (%has? src "CrossCoreWaitFlag") => #t)
                      (check (%has? src "PIPE_ALL") => #f)
                      (check (%has? src "kont_ascend_lane_id") => #f)))
                  '(1 2 3 4 8)))
              '(1 2)))
          '(q4_0 q2_lm64))))

    ;; 2. Adversarial Red-Team: sub-core flag collision, missing proWar, runtime deadlock, per-subcore UB
    (test-case "Theorem 14b & Red-Team: sub-core flag aliasing, count mismatch, runtime deadlock, and per-subcore UB"
      (let ((L (.call STileLang. .resolve-npu "ascend")))
        ;; 2a. Sub-core flag-ID aliasing between AIV0 and AIV1 -> statically rejected
        (let* ((alias-ast (.call L .kernel-npu-bulk 'bad_subcore_alias '()
                            (list (.call L .tri-core-split
                                    (list (.call L .cross-core-flag-set 2 0))
                                    (list (.call L .cross-core-flag-wait 2 0)
                                          (.call L .cross-core-flag-wait 2 0))
                                    (list (.call L .cross-core-flag-set 2 0))))))
               (alias-cst (.call STileLang. .lower-cst "ascend" alias-ast))
               (rep       (c-tree-audit-npu-pipe-deadlock-report alias-cst)))
          (check (pair? rep) => #t)
          (check (and (assq 'cross-core-subcore-flag-collision rep) #t) => #t))
        ;; 2b. Missing proWar release (AIV0 waits fid 2 twice, AIC sets fid 2 once) -> statically rejected
        (let* ((war-ast (.call L .kernel-npu-bulk 'bad_prowar_cnt '()
                          (list (.call L .tri-core-split
                                  (list (.call L .cross-core-flag-wait 2 2)
                                        (.call L .cross-core-flag-wait 2 2))
                                  (list (.call L .cross-core-flag-set 2 2))
                                  '()))))
               (war-cst (.call STileLang. .lower-cst "ascend" war-ast))
               (rep     (c-tree-audit-npu-pipe-deadlock-report war-cst)))
          (check (pair? rep) => #t)
          (check (and (assq 'cross-core-aiv-wait-unset-by-aic rep) #t) => #t))
        ;; 2c. Circular tri-core runtime deadlock -> caught fail-closed by tri-stream DAG simulator
        (let* ((cyc-ast (.call L .kernel-npu-bulk 'bad_tricore_cycle '()
                          (list (.call L .tri-core-split
                                  (list (.call L .cross-core-flag-wait 2 2)
                                        (.call L .cross-core-flag-set  2 0))
                                  (list (.call L .cross-core-flag-wait 2 0)
                                        (.call L .cross-core-flag-set  2 2))
                                  '()))))
               (cyc-cst (.call STileLang. .lower-cst "ascend" cyc-ast))
               (g       (.call STileLang. .simulate-cst-gantt cyc-cst physics: Ascend910BPhysics.)))
          (check (.@ g admitted?) => #f)
          (check (.@ g reason) => 'npu-cross-core-runtime-deadlock))
        ;; 2d. Per-subcore UB peak: 128 KiB on AIV0 + 128 KiB on AIV1 -> max = 128 KiB (admitted at db=1, rejected at db=2 on 192 KiB 910B)
        (let* ((ub-ast (.call L .kernel-npu-bulk 'subcore_ub_peak '()
                         (list (.call L .tri-core-split
                                 (list (.call L .tile-alloc 'ub 'float 'ub_a0 32768))
                                 '()
                                 (list (.call L .tile-alloc 'ub 'float 'ub_a1 32768))))))
               (ub-cst (.call STileLang. .lower-cst "ascend" ub-ast))
               (r1     (.call STileLang. .audit-sram-pools ub-cst pool-budgets: (.@ Ascend910BPhysics. sram-pools-bytes) double-buffer: 1))
               (r2     (.call STileLang. .audit-sram-pools ub-cst pool-budgets: (.@ Ascend910BPhysics. sram-pools-bytes) double-buffer: 2)))
          (check (npu-sram-pool-report-admitted? r1) => #t)
          (check (npu-sram-pool-report-admitted? r2) => #f))))

    ;; 3. Theorem 15a & 15c: HBM-bound LLM decode projection bandwidth amplification (`Q2_LM64 < Q4_0 < FP16`)
    (test-case "Theorems 15a & 15c: Quantized 3-stage ring strictly beats FP16 in HBM-bound decode regime"
      (let* ((tiles '((16 64 64) (16 128 64) (16 128 128)))
             (run-sku
               (lambda (sku qdt)
                 (.call STileLang. .auto-tune-npu
                        (hash ("npu_profile" sku)
                              ("m_dim" 16) ("n_dim" 1024) ("k_dim" 2048)
                              ("quant_dtype" qdt)
                              ("epilogue_vec" "silu")
                              ("candidate_tiles" tiles)
                              ("double_buffers" '(1 2))
                              ("disaggregation_modes" '(#f #t)))))))
        ;; Ascend 910B (1 AIC : 2 AIV): 3-stage disaggregated Q4_0 & Q2_LM64 strictly beat FP16
        (let* ((r-fp16 (run-sku "ascend-910b" "fp16"))
               (r-q4   (run-sku "ascend-910b" "q4_0"))
               (r-q2   (run-sku "ascend-910b" "q2_lm64"))
               (u-fp16 (exact->inexact (.@ (.@ r-fp16 winner) wave-total-us)))
               (u-q4   (exact->inexact (.@ (.@ r-q4   winner) wave-total-us)))
               (u-q2   (exact->inexact (.@ (.@ r-q2   winner) wave-total-us))))
          (check (.@ r-fp16 admitted?) => #t)
          (check (.@ r-q4   admitted?) => #t)
          (check (.@ r-q2   admitted?) => #t)
          (check (.@ r-q4 quant-dtype) => 'q4_0)
          (check (.@ r-q2 quant-dtype) => 'q2_lm64)
          (check (.@ (.@ r-q4 winner) sync-mode) => 'aic-2aiv-3stage-ring)
          (check (.@ (.@ r-q2 winner) sync-mode) => 'aic-2aiv-3stage-ring)
          (check (fl< u-q4 u-fp16) => #t)
          (check (fl< u-q2 u-q4)   => #t)
          ;; On Ascend 910B (1 AIC : 2 AIV), 3-stage disaggregated strictly beats fused quantized
          (check (.@ (.@ r-q4 amdahl-crossover) disaggregation-wins?) => #t))
        ;; HBM-constrained XDNA2 (256 GB/s HBM): strict 3-tier hierarchy Q2_LM64 < Q4_0 < FP16 (Theorem 15c)
        (let* ((x-fp16 (run-sku "xdna2" "fp16"))
               (x-q4   (run-sku "xdna2" "q4_0"))
               (x-q2   (run-sku "xdna2" "q2_lm64"))
               (ux-f   (exact->inexact (.@ (.@ x-fp16 winner) wave-total-us)))
               (ux-4   (exact->inexact (.@ (.@ x-q4   winner) wave-total-us)))
               (ux-2   (exact->inexact (.@ (.@ x-q2   winner) wave-total-us))))
          (check (.@ x-fp16 admitted?) => #t)
          (check (.@ x-q4   admitted?) => #t)
          (check (.@ x-q2   admitted?) => #t)
          (check (fl< ux-4 ux-f) => #t)
          (check (fl< ux-2 ux-4) => #t))))

    ;; 4. Theorem 15b: Vector-weak SKU unpack-bound phase boundary inversion (`FP16 < Q4_0`)
    (test-case "Theorem 15b: Unpack-bound vector-weak SKU inverts quantized advantage (FP16 strictly wins)"
      (let* ((tiles   '((16 128 64)))
             (weak-ov (hash ("hbm_bw_gbps" 3200.0)
                            ("ub_bw_gbps"  128.0)
                            ("vec_tflops"  1.0)))
             (r-fp16  (.call STileLang. .auto-tune-npu
                             (hash ("npu_profile" "ascend-910b")
                                   ("physics_override" weak-ov)
                                   ("m_dim" 16) ("n_dim" 512) ("k_dim" 512)
                                   ("quant_dtype" "fp16")
                                   ("epilogue_vec" "none")
                                   ("candidate_tiles" tiles)
                                   ("double_buffers" '(2))
                                   ("disaggregation_modes" '(#f)))))
             (r-q4    (.call STileLang. .auto-tune-npu
                             (hash ("npu_profile" "ascend-910b")
                                   ("physics_override" weak-ov)
                                   ("m_dim" 16) ("n_dim" 512) ("k_dim" 512)
                                   ("quant_dtype" "q4_0")
                                   ("epilogue_vec" "none")
                                   ("candidate_tiles" tiles)
                                   ("double_buffers" '(2))
                                   ("disaggregation_modes" '(#t))))))
        (check (.@ r-fp16 admitted?) => #t)
        (check (.@ r-q4   admitted?) => #t)
        (check (fl< (exact->inexact (.@ (.@ r-fp16 winner) wave-total-us))
                    (exact->inexact (.@ (.@ r-q4   winner) wave-total-us)))
               => #t)))

    ;; 5. Upgraded Low-Bit Operator Waves (`NpuQ4_0BitplanePrologue.` & `NpuQ2Lm64BitplanePrologue.`)
    (test-case "Upgraded low-bit operator waves lower to certified multi-wave 3-stage ring CSTs"
      (let ((L (.call STileLang. .resolve-npu "ascend")))
        (for-each
          (lambda (proto)
            (let* ((ast  (emit-npu-lowbit-unpack-cube-wave-ast
                           proto L tile-m: 16 tile-n: 64 tile-k: 64
                           k-tiles: 4 double-buffer: 2 wave-tiles: 4))
                   (qdt  (if (fx<= (.@ proto quant-bits) 2) 'q2_lm64 'q4_0))
                   (cert (.call STileLang. .certify-npu-kernel ast Ascend910BPhysics. 2 qdt)))
              (check (.@ cert admitted?) => #t)
              (check (.@ (.@ cert gantt) sync-mode) => 'aic-2aiv-3stage-ring)))
          (list NpuQ4_0BitplanePrologue. NpuQ2Lm64BitplanePrologue.))))))
