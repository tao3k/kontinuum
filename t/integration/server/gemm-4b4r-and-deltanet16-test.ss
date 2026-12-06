;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; True-SMP Integration & 0-ULP Parity Tests (`ADR-0088`):
;;;   - Hardware IEEE FP16 scale decode + K-tiled 4-batch x 32-row / 4-row Q4_0 GEMM
;;;   - K-tiled 4-batch x 4-row Q8_0 GEMM (Qwen4 & Gemma-4 LM Head / MoE shapes)
;;;   - Non-multiple-of-4/32 row remainders & non-multiple-of-4 batch tails (B=1,4,5,8,12)
;;;   - Multi-thread pool invariance (1T == NT) under concurrent Gambit-SMP workers

(import :std/test
        :tao3k/kontinuum/csrc/ffi)

(export gemm-4b4r-and-deltanet16-test)

(def gemm-4b4r-and-deltanet16-test
  (test-suite "ADR-0088 Q4_0/Q8_0 4b4r GEMM, Hardware FP16 & 16-Col DeltaNet 0-ULP Parity"
    (test-case "Q4_0 32-row panel + 4-row tile + 1-row tail parity across Qwen4 & Gemma-4 dims"
      ;; kont_verify_cpu_simd_q4_parity tests N = dim + 3 (exercises 32-row panel,
      ;; 4-row tile, and 1-row tail), 1-row == 4-row/4b32r, B=1 == B slot 0 & last,
      ;; and 1-thread == multi-thread pool with literal memcmp == 0.
      (for-each
        (lambda (dim)
          (for-each
            (lambda (b)
              (check (c-kont-verify-cpu-simd-q4-parity dim b) => 1))
            '(1 4 5 8 12)))
        '(64 256 2048 3840)))

    (test-case "CPU backend Q4_0 (dt=2) and Q8_0 (dt=6) 4b4r 0-ULP verification"
      (for-each
        (lambda (dt)
          (for-each
            (lambda (dim)
              (for-each
                (lambda (b)
                  (check (c-kont-backend-verify-0ulp "cpu" 3 dt dim b) => 1))
                '(1 4 5 8 12)))
            '(256 512 2048)))
        '(2 6)))

    (test-case "Gemma-4 H=3840 Q4_0 and Q8_0 batched verification (B=4, B=8)"
      (check (c-kont-backend-verify-0ulp "cpu" 3 2 3840 4) => 1)
      (check (c-kont-backend-verify-0ulp "cpu" 3 2 3840 8) => 1)
      (check (c-kont-backend-verify-0ulp "cpu" 3 6 3840 4) => 1)
      (check (c-kont-backend-verify-0ulp "cpu" 3 6 3840 8) => 1))

    (test-case "Qwen4 Hybrid SSM 16-col cache-line-tiled NEON Gated DeltaNet 0-ULP & SIMD lineage"
      (check (c-kont-verify-hybrid-ssm-0ulp "cpu") => 1)
      (check (c-kont-verify-hybrid-ssm-simd-lineage-0ulp "cpu") => 1))))
