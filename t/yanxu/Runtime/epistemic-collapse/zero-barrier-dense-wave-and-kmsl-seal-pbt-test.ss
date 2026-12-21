;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yanxu Property-Based Tests for `ZeroBarrierDenseWaveAndKmslSealLaw` (`ZB-1..ZB-4`).

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/zero-shift-hoisted-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-pipeline-objects
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-solver
        :tao3k/kontinuum/profiles/platforms/objects
        :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/inram-strided-policy)

(export zero-barrier-dense-wave-and-kmsl-seal-pbt-test)

(def (%find-k ast nm)
  (let lp ((xs ast))
    (cond ((null? xs) #f)
          ((and (pair? (car xs)) (eq? (cadar xs) nm)) (car xs))
          (else (lp (cdr xs))))))

(def (%has-sym? tree sym)
  (cond ((eq? tree sym) #t)
        ((pair? tree) (or (%has-sym? (car tree) sym) (%has-sym? (cdr tree) sym)))
        (else #f)))

(def zero-barrier-dense-wave-and-kmsl-seal-pbt-test
  (test-suite "ZeroBarrierDenseWaveAndKmslSealLaw (ZB-1..ZB-4)"

    (test-case "ZB-1: Under-occupancy penalty refutes wide-BN AMX on narrow N and favors narrow-BN w4 at B=8"
      (check (tile-solver-underoccupancy-penalty 1024 64 20 2) => 2.50)
      (check (tile-solver-underoccupancy-penalty 1024 4  20 2) => 1.0)
      (check (tile-solver-underoccupancy-penalty 2048 64 20 2) => 1.25)
      (check (tile-solver-underoccupancy-penalty 2048 4  20 2) => 1.0)
      (check (tile-solver-underoccupancy-penalty 4096 64 20 2) => 1.0)
      ;; Live solver selects sX-staged Q4_K M=4 at B=4 and narrow-BN w4 over BN=64 at B=8
      (let* ((prof (.@ (active-machine-profile) hardware))
             (p4k  (solve-tile-dispatch-plan prof 'linear 'q4_k 4 2048 2816 #t #t))
             (p8k  (solve-tile-dispatch-plan prof 'linear 'q4_k 8 2048 2816 #t #t))
             (g4k  (solve-tile-dispatch-plan prof 'gated-linear-unit 'q4_k 4 2112 2816 #t #t))
             (g8k  (solve-tile-dispatch-plan prof 'gated-linear-unit 'q4_k 8 2112 2816 #t #t)))
        (check (tile-dispatch-plan-pso-name p4k) => "mg_qmm_zshift_q4_k_m4")
        (check (tile-dispatch-plan-pso-name p8k) => "mg_qmm_pk_v8_f32_q4_k_bk128")
        (check (tile-dispatch-plan-pso-name g4k) => "mg_glu_zshift_q4_k_m4")
        (check (tile-dispatch-plan-pso-name g8k) => "mg_glu_pk_v8_f32_q4_k")))

    (test-case "ZB-2: Q4_K M=2 emits zero-barrier sb2 AST while M=4 preserves cooperative sX[4][256] across all 5 backends"
      (for-each
        (lambda (L)
          (let ((zast (emit-zero-shift-hoisted-tiles-ast L)))
            (for-each
              (lambda (knm)
                (let ((k (%find-k zast knm)))
                  (check (and k #t) => #t)
                  (check (%has-sym? k 'sX) => #f)
                  (check (%has-sym? k 'barrier) => #f)
                  (check (%has-sym? k 1677747200) => #t)))
              '(mg_qmm_zshift_q4_k_m2 mg_glu_zshift_q4_k_m2))
            (for-each
              (lambda (knm)
                (let ((k (%find-k zast knm)))
                  (check (and k #t) => #t)
                  (check (%has-sym? k 'sX) => #t)
                  (check (%has-sym? k 1677747200) => #t)))
              '(mg_qmm_zshift_q4_k_m4 mg_glu_zshift_q4_k_m4))))
        (all-tile-lowerings)))

    (test-case "ZB-3: O(N) single-pass KMSL symbol verifier & fail-closed header symbol-seal guard"
      (check (kmsl-symbol-seal-admissible? 1001 1001 5005 5005) => #t)
      (check (kmsl-symbol-seal-admissible? 1001 1002 5005 5005) => #f)
      (check (kmsl-symbol-seal-admissible? 1001 1001 0    5005) => #f)
      (check (kmsl-symbol-seal-admissible? 1001 1001 5005 5006) => #f)
      (let ((sample "kernel void mg_alpha(device float* a) {}\nkernel void mg_beta(device float* b) {}\n"))
        (check (kmsl-payload-missing-symbols sample '("mg_alpha" "mg_beta")) => '())
        (check (kmsl-payload-missing-symbols sample '("mg_alpha" "mg_missing" "mg_beta")) => '("mg_missing"))))

    (test-case "ZB-4: Shannon-envelope adaptive wave-union cap is ZeroUlp-unbounded and monotone across [1500, 2500]"
      (check (wavefront-inram-adaptive-union-cap-pct 2 #t 500  150) => 0)
      (check (wavefront-inram-adaptive-union-cap-pct 0 #t 1200 200) => 125)
      (check (wavefront-inram-adaptive-union-cap-pct 0 #t 1500 200) => 125)
      (check (wavefront-inram-adaptive-union-cap-pct 0 #t 2000 200) => 150)
      (check (wavefront-inram-adaptive-union-cap-pct 0 #t 3000 200) => 200))))
