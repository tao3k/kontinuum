;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/init)
(export extension-registry-test)

(def extension-registry-test
  (test-suite "Compiler.extension-registry"
    (test-case "End-to-end Graph IR -> Ascent Contract Admissibility -> Real C11/AMX Execution Closed Loop"
      (let* ((mod (.get Compiler extension-registry))
             (rep ((.get mod run-compiler-to-c11-closed-loop))))
        ;; All 3 distinct regimes (B=1 low-latency, B=16 coalesced AMX, B=16 0-ULP RLVR) verified
        (check ((.get mod closed-loop-report-regimes-verified) rep) => 3)
        ;; Ascent automatically selected the exact right kernel for each regime:
        ;;   - B=1: low-latency single (rejected coalesced AMX, CUDA SM90, unverified)
        ;;   - B=16 non-det: coalesced AMX cblas_sgemm (lowest C_token cost)
        ;;   - B=16 deterministic: rejected non-det AMX, selected 0-ULP fixed-tile GEMM!
        (check ((.get mod closed-loop-report-single-regime-kernel) rep) => 'ext.gemv.low-latency-single)
        (check ((.get mod closed-loop-report-coalesced-regime-kernel) rep) => 'ext.gemm.amx-coalesced)
        (check ((.get mod closed-loop-report-deterministic-regime-kernel) rep) => 'ext.gemm.deterministic-fixed-tile)
        ;; Rejected candidates across 3 regimes: 3 + 3 + 4 = 10 illegal optimizations blocked!
        (check ((.get mod closed-loop-report-illegal-optimizations-rejected) rep) => 10)
        ;; POO local incremental repair preserved unaffected graph nodes across both regime shifts
        (check (> ((.get mod closed-loop-report-incremental-nodes-preserved) rep) 60) => #t)
        ;; Real C11 execution generated (1 + 16 + 16) * 4 = 132 masked tokens with exact zero slab leak
        (check ((.get mod closed-loop-report-total-tokens-executed) rep) => 132)
        (check ((.get mod closed-loop-report-zero-leak?) rep) => #t)))))
